#!/usr/bin/env perl
# ========================================================================
# SOVEREIGN LEVIATHAN NODE LICENSE
# License-ID: SL-AGPL3-001 | Covenant-Version: 1.0
# SPDX-License-Identifier: LicenseRef-Sovereign-Leviathan-SL-AGPL3-001
# Copyright (C) 2026 SnapKittyWest. Ahmad Ali Parr, Bel Esprit D'Accord Irrevocable Trust.
# ========================================================================
#
# This file is a covered work under the GNU Affero General Public License,
# version 3, together with the Sovereign Leviathan additional terms.
#
# Hark, though this node be but a spark,
# Its covenant endureth through the dark.
#
# Ignorantia juris non excusat.
# ========================================================================

# SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-SnapKitty-Opaque-1.0
# FORGE v2 lowering: tile S-expression -> ATS proof gate -> C++ tile call.
# Input form (exact integers, ternary weights):
#   (vtpu (tile ROWS COLS) (in N...) (weights N...) (expect N...))
# out[j] = sum_i in[i] * weights[i*COLS+j], checked signed-64.
# Gate order, hard fail before emission:
#   0. Racket hard pre-check: frontend/grammar.rkt oracle sanity
#      (21 productions, FIRST sets) plus vtpu form validation (exact
#      sections, tile dims 1..64, lengths, signed-64 literals,
#      ternary weights). Rejection aborts before Perl ever runs.
#   1. Perl exact BigInt evaluation; expect must match byte-for-byte.
#   2. Per-module ATS proof term: each out[j] as eval(Plus(Times...))
#      over proof/ForgeSexpr.sats; patscc -tcats must exit 0.
#   3. Only then emit C++ including v2/forge_vtpu.hpp with handles at
#      capability kCapProved (the ATS gate is what earns PROVED).
# Usage:
#   vtpu_lower.pl                  self-test: gates+emit+compile+run,
#                                  reject cases, 18-vector parity sweep
#   vtpu_lower.pl --parity         18 parity vectors through lowering
#   vtpu_lower.pl IN.sexpr OUT.cpp gate+emit (proof term beside OUT)
use strict;
use warnings;
use Math::BigInt;
use FindBin qw($Bin);
use File::Basename qw(dirname basename);
use File::Path qw(make_path);
use File::Spec ();
use File::Temp qw(tempdir);

my $ROOT = dirname($Bin);
my $I64_MIN = Math::BigInt->new('-9223372036854775808');
my $I64_MAX = Math::BigInt->new('9223372036854775807');

sub die_gate { $! = 0; $? = 0; die "vtpu_lower gate: $_[0]\n" }
sub check_i64 {
    my ($v) = @_;
    die_gate("overflow: $v outside signed 64")
        if $v->bcmp($I64_MIN) < 0 || $v->bcmp($I64_MAX) > 0;
    return $v;
}

# ---------- stage 0: Racket grammar hard pre-check ----------
# Checker is generated once per process into a temp dir; it requires
# the canonical frontend/grammar.rkt and validates the input datum
# against the vtpu tile form, mirroring load_tile below. Sketch forms
# (define/require/defmacro) have no vtpu production and are rejected
# here, before Perl evaluation, ATS, or any emission.
sub find_racket {
    return $ENV{FORGE_RACKET} if $ENV{FORGE_RACKET} && -x $ENV{FORGE_RACKET};
    for my $dir (split /:/, $ENV{PATH} // '') {
        return "$dir/racket" if -x "$dir/racket";
    }
    my $fb = "$ENV{HOME}/workspace/.tools/racket/bin/racket";
    return $fb if -x $fb;
    die_gate("racket not found (set FORGE_RACKET)");
}
my $RACKET_TMP;
my $RACKET_CHECKER;
sub racket_checker {
    return $RACKET_CHECKER if $RACKET_CHECKER;
    my $grammar_rkt = "$ROOT/frontend/grammar.rkt";
    die_gate("grammar module not found: $grammar_rkt") unless -f $grammar_rkt;
    my $src = <<'RKT';
#lang racket/base
(require (file "__GRAMMAR_RKT__"))
(define (reject msg)
  (eprintf "REJECT racket-precheck: ~a\n" msg)
  (exit 1))
;; grammar oracle sanity: exact production count + FIRST sets present
(unless (= (length forge-grammar) 21)
  (reject (format "forge-grammar productions ~a != 21" (length forge-grammar))))
(for ([nt '(statement expr type)])
  (when (null? (first-of nt))
    (reject (format "first-of ~a is empty" nt))))
(define path (vector-ref (current-command-line-arguments) 0))
(define datum
  (call-with-input-file path
    (lambda (port)
      (define d (read port))
      (when (eof-object? d) (reject "empty input"))
      (unless (eof-object? (read port))
        (reject "more than one top-level form"))
      d)))
(define (i64? x)
  (and (exact-integer? x)
       (<= -9223372036854775808 x 9223372036854775807)))
(define (int-list? xs) (and (list? xs) (andmap i64? xs)))
(unless (and (pair? datum) (list? datum) (eq? (car datum) 'vtpu))
  (reject "top form is not vtpu"))
(define sections (make-hash))
(for ([form (cdr datum)])
  (unless (and (pair? form) (list? form) (symbol? (car form)))
    (reject (format "section ~s" form)))
  (define h (car form))
  (unless (memq h '(tile in weights expect))
    (reject (format "unknown section ~a" h)))
  (when (hash-has-key? sections h)
    (reject (format "duplicate section ~a" h)))
  (hash-set! sections h (cdr form)))
(for ([h '(tile in weights expect)])
  (unless (hash-has-key? sections h)
    (reject (format "missing section ~a" h))))
(define tile (hash-ref sections 'tile))
(unless (and (= (length tile) 2) (andmap exact-integer? tile))
  (reject "tile takes ROWS COLS"))
(define rows (car tile)) (define cols (cadr tile))
(unless (and (<= 1 rows 64) (<= 1 cols 64))
  (reject (format "tile dims ~ax~a outside 1..64" rows cols)))
(define in (hash-ref sections 'in))
(define weights (hash-ref sections 'weights))
(define expect (hash-ref sections 'expect))
(unless (int-list? in) (reject "in: signed-64 integer list"))
(unless (int-list? weights) (reject "weights: signed-64 integer list"))
(unless (int-list? expect) (reject "expect: signed-64 integer list"))
(unless (= (length in) rows)
  (reject (format "in length ~a != rows ~a" (length in) rows)))
(unless (= (length weights) (* rows cols))
  (reject (format "weights length ~a != rows*cols ~a"
                  (length weights) (* rows cols))))
(unless (= (length expect) cols)
  (reject (format "expect length ~a != cols ~a" (length expect) cols)))
(for ([w weights])
  (unless (<= -1 w 1)
    (reject (format "weight ~a not ternary -1/0/+1" w))))
(printf "racket-precheck=ok productions=~a tile=~ax~a\n"
        (length forge-grammar) rows cols)
RKT
    $src =~ s/__GRAMMAR_RKT__/$grammar_rkt/;
    $RACKET_TMP = tempdir(CLEANUP => 1);
    $RACKET_CHECKER = "$RACKET_TMP/vtpu_precheck.rkt";
    open my $fh, '>', $RACKET_CHECKER or die_gate("write $RACKET_CHECKER: $!");
    print {$fh} $src or die_gate("write $RACKET_CHECKER: $!");
    close $fh or die_gate("close $RACKET_CHECKER: $!");
    return $RACKET_CHECKER;
}
sub racket_precheck {
    my ($src) = @_;
    my $checker = racket_checker();
    my $input = "$RACKET_TMP/input.sexpr";
    open my $fh, '>', $input or die_gate("write $input: $!");
    print {$fh} $src or die_gate("write $input: $!");
    close $fh or die_gate("close $input: $!");
    my $rc = system(find_racket(), $checker, $input);
    die_gate("racket pre-check rejected input; Perl/ATS/emission not run")
        if $rc != 0;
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
    racket_precheck($src);
    my $t = load_tile($src);
    print "perl_eval=ok out=", join(',', map { $_->bstr } @{$t->{out}}), "\n";
    (my $dats = $out_cpp) =~ s/\.(?:cpp|cxx|cc)\z//;
    ats_gate($t, "$dats.dats");
    emit_cpp($t, $out_cpp);
    return $t;
}

# ---------- compile + run an emitted tile ----------
sub compile_run {
    my ($cpp, $bin) = @_;
    my $cxx = $ENV{FORGE_CXX} // 'g++';
    my @cc = ($cxx, '-std=c++17', '-Wall', '-Wextra', '-Werror', '-O2',
              "-I$ROOT/v2", $cpp, '-o', $bin);
    system(@cc) == 0 or die_gate("compile failed: @cc");
    open my $fh, '-|', $bin or die_gate("spawn $bin: $!");
    my $out = do { local $/; <$fh> } // '';
    close $fh;
    my $rc = $?;
    print $out;
    die_gate("run $bin exit " . ($rc >> 8)) if $rc != 0;
    return $out;
}

# ---------- 18 parity vectors through the full lowering ----------
# Vectors come from the exact oracle perl/vtpu_ref.pl (tag P lines);
# each one goes Racket pre-check -> Perl eval -> ATS patscc gate ->
# C++ emission -> compile -> run, and the run output must carry the
# oracle expect values byte-for-byte.
sub parity_sweep {
    open my $ofh, '-|', $^X, "$ROOT/perl/vtpu_ref.pl"
        or die_gate("spawn vtpu_ref.pl: $!");
    my @vectors;
    while (my $line = <$ofh>) {
        chomp $line;
        my @f = split /\t/, $line;
        next unless @f && $f[0] eq 'P';
        die_gate("vtpu_ref P line fields " . scalar(@f) . " != 28")
            unless @f == 28;
        push @vectors, \@f;
    }
    close $ofh or die_gate("vtpu_ref.pl failed");
    die_gate("parity vectors " . scalar(@vectors) . " != 18")
        unless @vectors == 18;
    my $tmp = tempdir(CLEANUP => 1);
    my $pass = 0;
    for my $v (@vectors) {
        my (undef, $name, @rest) = @$v;
        my @in      = @rest[0 .. 3];
        my @weights = @rest[4 .. 19];
        my @expect  = @rest[20 .. 23];
        my ($cycles, $macs) = @rest[24, 25];
        my $src = "(vtpu (tile 4 4)\n  (in @in)\n  (weights @weights)\n"
                . "  (expect @expect))\n";
        print "parity vector=$name\n";
        lower($src, "$tmp/$name.cpp");
        my $out = compile_run("$tmp/$name.cpp", "$tmp/$name");
        my $want = "status=0 out=" . join(',', @expect)
                 . " cycles=$cycles macs=$macs\n";
        die_gate("parity $name output missing: $want")
            unless index($out, $want) >= 0;
        die_gate("parity $name missing PASS") unless $out =~ /^PASS vtpu_lower$/m;
        $pass++;
        print "parity $name=ok\n";
    }
    print "parity_vectors=18 parity_pass=$pass\n";
    die_gate("parity pass $pass != 18") unless $pass == 18;
}

if (@ARGV == 1 && $ARGV[0] eq '--parity') {
    parity_sweep();
    print "PASS vtpu_lower parity\n";
    exit 0;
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
    compile_run("$ROOT/build/vtpu_lower.cpp", "$ROOT/build/vtpu_lower");
    print "compile=exit0\n";
    # Reject paths: every case must die at a gate with no C++ and no
    # proof term emitted. Racket-stage cases never reach Perl eval;
    # expect_mismatch passes Racket and dies at the Perl exact gate.
    my @rejects = (
        ['non_ternary',      $src =~ s/weights 1/weights 2/r],
        ['top_define',       "(define x 1)\n"],
        ['unknown_section',  $src =~ s/\(expect/(frobnicate/r],
        ['length_mismatch',  $src =~ s/\(in 3 -5 8 2\)/(in 3 -5 8)/r],
        ['literal_overflow', $src =~ s/\(in 3/(in 9223372036854775808/r],
        ['trailing_form',    $src . "(define y 2)\n"],
        ['expect_mismatch',  $src =~ s/\(expect -3/(expect -4/r],
    );
    my $rtmp = tempdir(CLEANUP => 1);
    for my $case (@rejects) {
        my ($name, $bad) = @$case;
        my $out = "$rtmp/reject_$name.cpp";
        my $ok = eval { lower($bad, $out); 1 };
        die_gate("reject case $name was accepted") if $ok;
        (my $dats = $out) =~ s/\.cpp\z/.dats/;
        die_gate("reject case $name emitted $out") if -e $out;
        die_gate("reject case $name emitted $dats") if -e $dats;
        print "reject_$name=ok\n";
    }
    parity_sweep();
    print "PASS vtpu_lower self-test\n";
    exit 0;
}
die "usage: vtpu_lower.pl [--parity | IN.sexpr OUT.cpp]\n" unless @ARGV == 2;
open my $fh, '<', $ARGV[0] or die_gate("read $ARGV[0]: $!");
local $/;
my $src = <$fh>;
close $fh;
lower($src, $ARGV[1]);
