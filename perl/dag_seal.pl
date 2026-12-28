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
# FORGE EBNF DAG seal gate.
# Structural counts are fixed: 42 productions, 171 hash-consed AST
# nodes, 61 nodes shared between v0 and v0.1, AST DAG acyclic.
# Any deviation, any cycle, or any Merkle digest mismatch against the
# sealed root hard-fails (exit 1) before lowering or execution.
# Merkle digest: SHA-256 bottom-up, leaf terminals first;
#   digest(node) = sha256(kind \0 value \0 digest(child1) ...)
#   seal = sha256 over the 42 production root digests, sorted by
#          "version:name".
# Modes:
#   dag_seal.pl [--grammar PATH]
#       Seal check only.
#   dag_seal.pl --lower IN.sexpr OUT.asm
#       Seal + patscc proof gate + unsigned-64 literal bounds +
#       Perl prove/assert evaluation, then emit forge.inc NASM.
#       OUT.asm is written only if every gate passes.
#   dag_seal.pl --seccomp-run ELF [ARGS...]
#       Run ELF under isa/seccomp_run.c: write/exit/exit_group only
#       (first execve supervised, every other syscall EPERM).
#   dag_seal.pl --parity IN.sexpr ELF
#       Perl evaluator result must equal seccomp ELF exit status.
use strict;
use warnings;
use Digest::SHA qw(sha256 sha256_hex);
use Math::BigInt;
use FindBin qw($Bin);

my $ROOT = "$Bin/..";
my %EXPECT = (productions => 42, nodes => 171, shared => 61);
# Sealed Merkle root for grammar/grammar.ebnf as measured 2026-12-07.
# Recompute only by deliberate re-seal after a reviewed grammar change.
my $SEALED_ROOT = '5bf230512324ce0313872315f6b9a6b4746af6710ab2b58426d52c37c087b81c';

sub hard_fail { print STDERR "SEAL FAIL: $_[0]\n"; exit 1; }

# ---------- production extraction (same rules as ebnf_dag.pl) ----------
sub extract_productions {
    my ($path) = @_;
    open my $fh, '<', $path or hard_fail("open $path: $!");
    my @lines = <$fh>;
    close $fh;
    my @prods;
    for my $i (0 .. $#lines) {
        my $ln = $lines[$i];
        chomp $ln;
        if ($ln =~ /^([a-z][a-z0-9-]*)\s*:=\s*(.+)$/) {
            my ($name, $rhs) = ($1, $2);
            if ($rhs =~ s/\(([a-z][a-z0-9-]*)\s*:=\s*([^()]*)\)\s*$//) {
                push @prods, { version => 'v0', name => $1, rhs => $2, line => $i + 1 };
                $rhs =~ s/\s+$//;
            }
            push @prods, { version => 'v0', name => $name, rhs => $rhs, line => $i + 1 };
        }
        elsif ($ln =~ /^\s*'?\(\(?([a-z][a-z0-9-]*)\s*::=\s*(.+)$/) {
            my ($name, $rhs) = ($1, $2);
            while (1) {
                my $tmp = $rhs;
                $tmp =~ s/"[^"]*"//g;
                my $bal = (() = $tmp =~ /\(/g) - (() = $tmp =~ /\)/g);
                last if $bal >= 0;
                $rhs =~ s/\)\s*$// or last;
            }
            push @prods, { version => 'v0.1', name => $name, rhs => $rhs, line => $i + 1 };
        }
    }
    hard_fail("no productions in $path") unless @prods;
    return @prods;
}

# ---------- hash-consed AST ----------
my (@nodes, %intern);
sub node {
    my ($kind, $value, $children) = @_;
    my $key = join "\x00", $kind, $value // '', @$children;
    return $intern{$key} if exists $intern{$key};
    my $id = scalar @nodes;
    push @nodes, { id => $id, kind => $kind, value => $value, children => [@$children] };
    $intern{$key} = $id;
    return $id;
}

sub tokenize_rhs {
    my ($rhs) = @_;
    my @tok;
    while ($rhs =~ /\G\s*(?:"([^"]*)"|([a-z][a-z0-9-]*)|([A-Z][A-Z0-9-]*)|([()\[\]|\/*+?]))/gc) {
        if    (defined $1) { push @tok, ['term',  $1] }
        elsif (defined $2) { push @tok, ['ref',   $2] }
        elsif (defined $3) { push @tok, ['token', $3] }
        else               { push @tok, ['sym',   $4] }
    }
    hard_fail("untokenizable RHS tail: $rhs")
        if (pos($rhs) // 0) < length $rhs
        and substr($rhs, pos($rhs) // 0) =~ /\S/;
    return @tok;
}

sub parse_rhs {
    my ($rhs) = @_;
    my @tok = tokenize_rhs($rhs);
    my $pos = 0;
    my ($parse_alt, $parse_seq, $parse_postfix, $parse_atom);
    my $peek = sub { $pos <= $#tok ? $tok[$pos] : undef };
    my $is_sym = sub {
        my ($s) = @_;
        my $t = $peek->();
        return $t && $t->[0] eq 'sym' && $t->[1] eq $s;
    };
    $parse_atom = sub {
        my $t = $peek->() or hard_fail("unexpected EOF in RHS: $rhs");
        if ($t->[0] eq 'sym' && ($t->[1] eq '(' || $t->[1] eq '[')) {
            my $close = $t->[1] eq '(' ? ')' : ']';
            $pos++;
            my $inner = $parse_alt->();
            hard_fail("expected $close in RHS: $rhs") unless $is_sym->($close);
            $pos++;
            return $close eq ']' ? node('opt', undef, [$inner]) : $inner;
        }
        hard_fail("unexpected symbol $t->[1] in RHS: $rhs") if $t->[0] eq 'sym';
        $pos++;
        return node($t->[0], $t->[1], []);
    };
    $parse_postfix = sub {
        my $a = $parse_atom->();
        my $t = $peek->();
        if ($t && $t->[0] eq 'sym' && $t->[1] =~ /^[*+?]$/) {
            $pos++;
            my %kind = ('*' => 'star', '+' => 'plus', '?' => 'opt');
            return node($kind{ $t->[1] }, undef, [$a]);
        }
        return $a;
    };
    $parse_seq = sub {
        my @items;
        while (my $t = $peek->()) {
            last if $t->[0] eq 'sym' && $t->[1] =~ /^[|)\/\]]$/;
            push @items, $parse_postfix->();
        }
        hard_fail("empty sequence in RHS: $rhs") unless @items;
        return @items == 1 ? $items[0] : node('seq', undef, \@items);
    };
    $parse_alt = sub {
        my @alts = ($parse_seq->());
        while ($is_sym->('|') || $is_sym->('/')) {
            $pos++;
            push @alts, $parse_seq->();
        }
        return @alts == 1 ? $alts[0] : node('alt', undef, \@alts);
    };
    my $root = $parse_alt->();
    hard_fail("trailing tokens in RHS: $rhs") if $pos <= $#tok;
    return $root;
}

sub reachable {
    my (@starts) = @_;
    my %seen;
    my @stack = @starts;
    while (@stack) {
        my $id = pop @stack;
        next if $seen{$id}++;
        push @stack, @{ $nodes[$id]{children} };
    }
    return \%seen;
}

# ---------- seal: counts + acyclicity + Merkle root ----------
# Digest computation is a pure fold over the loaded DAG: no file or
# network I/O during reduction. (Perl itself allocates; no claim of
# zero allocation is made for the interpreter.)
sub seal_check {
    my ($grammar) = @_;
    @nodes = (); %intern = ();
    my @prods = extract_productions($grammar);
    for my $p (@prods) {
        $p->{rhs_id}  = parse_rhs($p->{rhs});
        $p->{prod_id} = node('prod', "$p->{version}:$p->{name}", [$p->{rhs_id}]);
    }
    my %reach = map {
        my $v = $_;
        $v => reachable(map { $_->{prod_id} } grep { $_->{version} eq $v } @prods)
    } qw(v0 v0.1);
    my $shared = grep { $reach{v0}{$_} && $reach{'v0.1'}{$_} } 0 .. $#nodes;

    printf "productions=%d nodes=%d shared=%d\n",
        scalar(@prods), scalar(@nodes), $shared;
    hard_fail("production count " . scalar(@prods) . " != $EXPECT{productions}")
        unless @prods == $EXPECT{productions};
    hard_fail("node count " . scalar(@nodes) . " != $EXPECT{nodes}")
        unless @nodes == $EXPECT{nodes};
    hard_fail("shared count $shared != $EXPECT{shared}")
        unless $shared == $EXPECT{shared};

    # Acyclicity + bottom-up Merkle digests in one DFS (colors).
    my (%color, @digest);
    my $visit;
    $visit = sub {
        my ($id) = @_;
        hard_fail("cycle at node $id ($nodes[$id]{kind})")
            if ($color{$id} // 0) == 1;
        return $digest[$id] if ($color{$id} // 0) == 2;
        $color{$id} = 1;
        my @child = map { $visit->($_) } @{ $nodes[$id]{children} };
        $color{$id} = 2;
        return $digest[$id] = sha256(join "\x00",
            $nodes[$id]{kind}, $nodes[$id]{value} // '', @child);
    };
    $visit->($_->{id}) for @nodes;
    print "ast_dag_acyclic=yes\n";

    my @roots = sort { $a->{version} cmp $b->{version} || $a->{name} cmp $b->{name} } @prods;
    my $seal = sha256_hex(join "\x00",
        map { "$_->{version}:$_->{name}=" . unpack('H*', $digest[$_->{prod_id}]) } @roots);
    print "merkle_root=$seal\n";
    if ($SEALED_ROOT ne '__SEALED_ROOT__' && $seal ne $SEALED_ROOT) {
        hard_fail("merkle root mismatch: got $seal sealed $SEALED_ROOT");
    }
    print "PASS dag_seal\n";
    return $seal;
}

# ---------- proof-gated lowering ----------
sub run_gate {
    my (@cmd) = @_;
    print '+ ', join(' ', @cmd), "\n";
    my $rc = system(@cmd);
    hard_fail("gate command failed rc=$rc: @cmd") if $rc != 0;
}

sub u64_bounds_check {
    my ($path) = @_;
    open my $fh, '<', $path or hard_fail("open $path: $!");
    local $/;
    my $src = <$fh>;
    close $fh;
    my $max = Math::BigInt->new('18446744073709551615');    # 2^64-1
    my $count = 0;
    while ($src =~ /\(lit\s+(-?[0-9]+)\)/g) {
        my $v = Math::BigInt->new($1);
        hard_fail("literal $1 outside unsigned 64") if $v->is_neg || $v->bcmp($max) > 0;
        $count++;
    }
    print "u64_literals=$count bounds=ok\n";
}

sub lower {
    my ($in, $out) = @_;
    seal_check("$ROOT/grammar/grammar.ebnf");
    u64_bounds_check($in);
    # ATS proof gate: S-expression semantics proof terms typecheck.
    my $cwd = $ENV{PWD} // '.';
    chdir "$ROOT/proof" or hard_fail("chdir $ROOT/proof: $!");
    my $rc1 = system('patscc', '-tcats', 'ForgeSexpr.sats');
    my $rc2 = $rc1 == 0 ? system('patscc', '-tcats', 'ForgeSexpr.dats') : $rc1;
    chdir $cwd or hard_fail("chdir $cwd: $!");
    hard_fail("patscc proof gate failed rc=$rc2") if $rc2 != 0;
    print "patscc_gate=exit0\n";
    # Perl prove/assert evaluation gate (unproved branch aborts here).
    run_gate($^X, "$ROOT/perl/forge_sexpr.pl", '--check', $in);
    # Emit to temp, rename only on full success: OUT untouched on fail.
    my $tmp = "$out.tmp.$$";
    my $rc = system($^X, "$ROOT/perl/forge_sexpr.pl", '--emit-nasm', $in, $tmp);
    if ($rc != 0) { unlink $tmp; hard_fail("emit-nasm failed rc=$rc"); }
    rename $tmp, $out or hard_fail("rename $tmp $out: $!");
    print "lowered=$out\nPASS proof_gated_lowering\n";
}

# ---------- seccomp wrapper ----------
sub seccomp_bin {
    my $bin = "$ROOT/build/seccomp_run";
    my $src = "$ROOT/isa/seccomp_run.c";
    if (!-x $bin || (stat $src)[9] > (stat $bin)[9]) {
        run_gate('cc', '-O2', '-Wall', '-Wextra', '-o', $bin, $src);
    }
    return $bin;
}

sub seccomp_run {
    my (@cmd) = @_;
    hard_fail('seccomp-run: no command') unless @cmd;
    my $bin = seccomp_bin();
    my $rc = system($bin, @cmd);
    my $exit = $rc == -1 ? 127 : ($rc & 127) ? 128 + ($rc & 127) : $rc >> 8;
    print STDERR "seccomp_exit=$exit\n";
    return $exit;
}

sub parity {
    my ($in, $elf) = @_;
    seal_check("$ROOT/grammar/grammar.ebnf");
    my $out = qx($^X "$ROOT/perl/forge_sexpr.pl" --check "$in");
    hard_fail("perl evaluator failed: $out") if $? != 0;
    my ($result) = $out =~ /^result=(-?[0-9]+)$/m;
    hard_fail("no result in evaluator output: $out") unless defined $result;
    my $exit = seccomp_run($elf);
    print "perl_result=$result elf_exit=$exit\n";
    hard_fail("parity mismatch perl=$result elf=$exit")
        unless $result == $exit;
    print "PASS parity\n";
}

# ---------- CLI ----------
my @args = @ARGV;
if (@args && $args[0] eq '--lower') {
    hard_fail('usage: --lower IN.sexpr OUT.asm') unless @args == 3;
    lower($args[1], $args[2]);
} elsif (@args && $args[0] eq '--seccomp-run') {
    shift @args;
    exit seccomp_run(@args);
} elsif (@args && $args[0] eq '--parity') {
    hard_fail('usage: --parity IN.sexpr ELF') unless @args == 3;
    parity($args[1], $args[2]);
} elsif (@args && $args[0] eq '--grammar') {
    hard_fail('usage: --grammar PATH') unless @args == 2;
    seal_check($args[1]);
} elsif (!@args) {
    seal_check("$ROOT/grammar/grammar.ebnf");
} else {
    hard_fail("usage: dag_seal.pl [--grammar PATH | --lower IN OUT | --seccomp-run ELF | --parity IN ELF]");
}
