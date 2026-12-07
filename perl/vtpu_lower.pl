#!/usr/bin/env perl
# SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-SnapKitty-Opaque-1.0
# FORGE v2 lowering: tile S-expression -> ATS proof gate -> C++ tile call.
# Input form (exact integers, ternary weights):
#   (vtpu (tile ROWS COLS) (in N...) (weights N...) (expect N...))
# out[j] = sum_i in[i] * weights[i*COLS+j], checked signed-64.
# Gate order, hard fail before emission:
#   1. Perl exact BigInt evaluation; expect must match byte-for-byte.
#   2. Per-module ATS proof term: each out[j] as eval(Plus(Times...))
#      over proof/ForgeSexpr.sats; patscc -tcats must exit 0.
#   3. Only then emit C++ including v2/forge_vtpu.hpp with handles at
#      capability kCapProved (the ATS gate is what earns PROVED).
# Usage:
#   vtpu_lower.pl                  self-test: gate+emit+compile+run
#   vtpu_lower.pl IN.sexpr OUT.cpp gate+emit (proof term beside OUT)
use strict;
use warnings;
use Math::BigInt;
use FindBin qw($Bin);
use File::Basename qw(dirname basename);
use File::Path qw(make_path);
use File::Spec ();

my $ROOT = dirname($Bin);
my $I64_MIN = Math::BigInt->new('-9223372036854775808');
my $I64_MAX = Math::BigInt->new('9223372036854775807');

sub die_gate { die "vtpu_lower gate: $_[0]\n" }
sub check_i64 {
    my ($v) = @_;
    die_gate("overflow: $v outside signed 64")
        if $v->bcmp($I64_MIN) < 0 || $v->bcmp($I64_MAX) > 0;
    return $v;
}

# ---------- S-expression parser (atoms / lists only) ----------
sub parse {
    my ($src) = @_;
    my @tok;
    while ($src =~ /\G\s*(?:;.*\n|(\()|(\))|([^\s()]+))/gc) {
        my $t = $1 // $2 // $3;
        push @tok, $t if defined $t;
    }
    my $pos = 0;
    my $one;
    $one = sub {
        die_gate("unexpected EOF") if $pos > $#tok;
        my $t = $tok[$pos++];
        return $t if $t ne '(' && $t ne ')';
        die_gate("unexpected )") if $t eq ')';
        my @kids;
        while (1) {
            die_gate("unclosed (") if $pos > $#tok;
            last if $tok[$pos] eq ')';
            push @kids, $one->();
        }
        $pos++;
        return \@kids;
    };
    my $ast = $one->();
    die_gate("trailing tokens") if $pos <= $#tok;
    return $ast;
}
sub head { my ($n) = @_; return (ref $n eq 'ARRAY' && @$n && !ref $n->[0]) ? $n->[0] : undef }
sub int_atom {
    my ($a) = @_;
    die_gate("expected integer atom, got " . (ref $a ? "list" : $a))
        unless defined $a && !ref $a && $a =~ /\A-?(?:0|[1-9][0-9]*)\z/;
    return check_i64(Math::BigInt->new($a));
}

# ---------- validate + exact evaluate ----------
sub load_tile {
    my ($src) = @_;
    my $ast = parse($src);
    die_gate("top form is not vtpu") unless (head($ast) // '') eq 'vtpu';
    my %sec;
    for my $s (@$ast[1 .. $#$ast]) {
        my $h = head($s) // die_gate("section is not a list");
        die_gate("unknown section $h")
            unless $h =~ /\A(?:tile|in|weights|expect)\z/;
        die_gate("duplicate section $h") if $sec{$h};
        $sec{$h} = $s;
    }
    die_gate("missing tile/in/weights/expect")
        unless $sec{tile} && $sec{in} && $sec{weights} && $sec{expect};
    my (undef, $rows_a, $cols_a, @extra) = @{$sec{tile}};
    die_gate("tile takes ROWS COLS") if @extra || !defined $cols_a;
    my $rows = int_atom($rows_a)->numify;
    my $cols = int_atom($cols_a)->numify;
    die_gate("tile dims must be 1..64") if $rows < 1 || $rows > 64 || $cols < 1 || $cols > 64;
    my @in      = map { int_atom($_) } @{$sec{in}}[1 .. $#{$sec{in}}];
    my @weights = map { int_atom($_) } @{$sec{weights}}[1 .. $#{$sec{weights}}];
    my @expect  = map { int_atom($_) } @{$sec{expect}}[1 .. $#{$sec{expect}}];
    die_gate("in length " . scalar(@in) . " != rows $rows")   unless @in == $rows;
    die_gate("weights length " . scalar(@weights) . " != rows*cols " . ($rows * $cols))
        unless @weights == $rows * $cols;
    die_gate("expect length " . scalar(@expect) . " != cols $cols") unless @expect == $cols;
    for my $w (@weights) {
        die_gate("weight $w not ternary -1/0/+1")
            if $w->bcmp(-1) < 0 || $w->bcmp(1) > 0;
    }
    my @out;
    for my $j (0 .. $cols - 1) {
        my $acc = Math::BigInt->new(0);
        for my $i (0 .. $rows - 1) {
            $acc->badd($in[$i]->copy->bmul($weights[$i * $cols + $j]));
            check_i64($acc);
        }
        push @out, $acc;
        die_gate("expect[$j]=$expect[$j] != computed $acc")
            if $acc->bcmp($expect[$j]) != 0;
    }
    return { rows => $rows, cols => $cols, in => \@in,
             weights => \@weights, out => \@out };
}

# ---------- ATS per-module proof term ----------
sub ats_int { my ($v) = @_; my $s = $v->bstr; $s =~ s/\A-/~ /; $s =~ s/ //; return $s }
sub ats_expr {
    my ($t, $j) = @_;
    my @terms = map {
        "Times (Lit " . ats_int($t->{in}[$_]) . ", Lit "
            . ats_int($t->{weights}[$_ * $t->{cols} + $j]) . ")"
    } 0 .. $t->{rows} - 1;
    my $e = pop @terms;
    $e = "Plus ($_, $e)" for reverse @terms;
    return $e;
}
sub ats_proof_term {
    my ($t, $j) = @_;
    my @terms = ("EvalTimes (EvalLit (), EvalLit ())") x $t->{rows};
    my $p = pop @terms;
    $p = "EvalPlus ($_, $p)" for reverse @terms;
    return $p;
}
sub emit_ats {
    my ($t, $path) = @_;
    open my $fh, '>', $path or die_gate("write $path: $!");
    print $fh "(* generated by perl/vtpu_lower.pl; do not edit *)\n";
    my $rel = File::Spec->abs2rel("$ROOT/proof/ForgeSexpr.sats",
                                  dirname(File::Spec->rel2abs($path)));
    print $fh "staload \"$rel\"\n";
    for my $j (0 .. $t->{cols} - 1) {
        print $fh "prval vtpu_out_$j : eval (", ats_expr($t, $j), ", ",
            ats_int($t->{out}[$j]), ") = ", ats_proof_term($t, $j), "\n";
    }
    close $fh or die_gate("close $path: $!");
}
sub ats_gate {
    my ($t, $dats_path) = @_;
    emit_ats($t, $dats_path);
    my $patscc = $ENV{FORGE_PATSCC} // 'patscc';
    # ATS staload paths resolve relative to cwd, not the .dats file.
    require Cwd;
    my $cwd = Cwd::getcwd();
    chdir dirname(File::Spec->rel2abs($dats_path))
        or die_gate("chdir for patscc: $!");
    my $rc = system($patscc, '-tcats', basename($dats_path));
    chdir $cwd or die_gate("chdir back: $!");
    die_gate("patscc exit " . ($rc >> 8) . " on $dats_path; no C++ emitted")
        if $rc != 0;
    print "ats_gate=exit0 proof=$dats_path\n";
}

# ---------- C++ emission ----------
sub cpp_list { join ', ', map { $_->bstr } @{$_[0]} }
sub emit_cpp {
    my ($t, $path) = @_;
    my ($r, $c) = ($t->{rows}, $t->{cols});
    my $cycles = $r + $c - 1;
    my $macs = $r * $c;
    open my $fh, '>', $path or die_gate("write $path: $!");
    print $fh <<"CPP";
/* generated by perl/vtpu_lower.pl after ATS proof gate; do not edit */
#include "forge_vtpu.hpp"
#include <cstdio>
#include <cstring>
using namespace forge;
static Handle mk(int64_t *d, uint64_t region, uint64_t len) {
  Handle h{}; h.desc.region_id = region; h.desc.len = len;
  h.desc.capacity = len; h.desc.span = len; h.desc.rank = 1;
  h.desc.borrow_state = kOwned; h.desc.generation_id = 7;
  h.data = d; h.capability = kCapProved; /* earned at ATS gate */
  return h;
}
int main() {
  int64_t in_v[$r] = {${\cpp_list($t->{in})}};
  int64_t w_v[$macs] = {${\cpp_list($t->{weights})}};
  int64_t out_v[$c] = {};
  int64_t expect_v[$c] = {${\cpp_list($t->{out})}};
  Handle in = mk(in_v, 1, $r), w = mk(w_v, 2, $macs), out = mk(out_v, 3, $c);
  Vtpu<$r, $c> tpu;
  int st = tpu.run(in, w, out, 7);
  std::printf("status=%d out=", st);
  for (int j = 0; j < $c; ++j) std::printf("%s%lld", j ? "," : "", (long long)out_v[j]);
  std::printf(" cycles=%llu macs=%llu\\n",
              (unsigned long long)tpu.cycles, (unsigned long long)tpu.macs);
  if (st != kOk) return st;
  if (std::memcmp(out_v, expect_v, sizeof expect_v) != 0) return 72;
  if (tpu.cycles != $cycles || tpu.macs != $macs) return 73;
  if (in.desc.borrow_state != kOwned || out.desc.borrow_state != kOwned) return 74;
  std::printf("PASS vtpu_lower\\n");
  return 0;
}
CPP
    close $fh or die_gate("close $path: $!");
    print "emitted=$path tile=${r}x${c} cycles=$cycles macs=$macs\n";
}

sub lower {
    my ($src, $out_cpp) = @_;
    my $t = load_tile($src);
    print "perl_eval=ok out=", join(',', map { $_->bstr } @{$t->{out}}), "\n";
    (my $dats = $out_cpp) =~ s/\.(?:cpp|cxx|cc)\z//;
    ats_gate($t, "$dats.dats");
    emit_cpp($t, $out_cpp);
    return $t;
}

if (!@ARGV) {
    my $src = <<'SEXPR';
(vtpu (tile 4 4)
  (in 3 -5 8 2)
  (weights 1 0 -1 1  0 1 1 0  -1 1 0 0  1 -1 1 -1)
  (expect -3 1 -6 1))
SEXPR
    make_path("$ROOT/build");
    lower($src, "$ROOT/build/vtpu_lower.cpp");
    my $cxx = $ENV{FORGE_CXX} // 'g++';
    my @cc = ($cxx, '-std=c++17', '-Wall', '-Wextra', '-Werror', '-O2',
              "-I$ROOT/v2", "$ROOT/build/vtpu_lower.cpp",
              '-o', "$ROOT/build/vtpu_lower");
    system(@cc) == 0 or die_gate("compile failed: @cc");
    print "compile=exit0\n";
    system("$ROOT/build/vtpu_lower") == 0 or die_gate("run failed");
    # Reject path: non-ternary weight must die before any emission.
    my $bad = $src =~ s/weights 1/weights 2/r;
    my $ok = eval { load_tile($bad); 1 };
    die_gate("non-ternary weight was accepted") if $ok;
    print "reject_non_ternary=ok\n";
    print "PASS vtpu_lower self-test\n";
    exit 0;
}
die "usage: vtpu_lower.pl [IN.sexpr OUT.cpp]\n" unless @ARGV == 2;
open my $fh, '<', $ARGV[0] or die_gate("read $ARGV[0]: $!");
local $/;
my $src = <$fh>;
close $fh;
lower($src, $ARGV[1]);
