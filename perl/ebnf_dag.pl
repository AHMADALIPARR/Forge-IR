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
# FORGE EBNF -> AST inverted leaf DAG.
# Parses both production sets in grammar/grammar.ebnf:
#   v0   lines with  name := rhs          (top of file)
#   v0.1 lines with  (name ::= rhs)       (normative forge-grammar list)
# RHS ASTs are hash-consed (interned), so identical subtrees across
# productions and versions share one node: the AST is a DAG, not a tree.
# Edges are then inverted (child -> parents) so any leaf (terminal,
# token class, or nonterminal reference) can walk up to every production
# that can reach it. The production reference graph is checked for
# cycles with Tarjan SCCs; recursion in the grammar shows up there,
# while the interned AST DAG itself must stay acyclic.
use strict;
use warnings;
use FindBin qw($Bin);

my $path = $ARGV[0] // "$Bin/../grammar/grammar.ebnf";
open my $fh, '<', $path or die "open $path: $!";
my @lines = <$fh>;
close $fh;

# ---------- extract productions ----------
# Each: { version, name, rhs, line }
my @prods;
for my $i (0 .. $#lines) {
    my $ln = $lines[$i];
    chomp $ln;
    if ($ln =~ /^([a-z][a-z0-9-]*)\s*:=\s*(.+)$/) {
        my ($name, $rhs) = ($1, $2);
        # Inline nested production, e.g.
        #   expr-into := expr "INTO" target (target := "RESULT" | IDENT)
        if ($rhs =~ s/\(([a-z][a-z0-9-]*)\s*:=\s*([^()]*)\)\s*$//) {
            push @prods, { version => 'v0', name => $1, rhs => $2, line => $i + 1 };
            $rhs =~ s/\s+$//;
        }
        push @prods, { version => 'v0', name => $name, rhs => $rhs, line => $i + 1 };
    }
    elsif ($ln =~ /^\s*'?\(\(?([a-z][a-z0-9-]*)\s*::=\s*(.+)$/) {
        my ($name, $rhs) = ($1, $2);
        # Strip the S-expression closing parens: drop trailing ')' while
        # paren balance outside quoted strings is negative.
        while (1) {
            my $bal = 0;
            my $tmp = $rhs;
            $tmp =~ s/"[^"]*"//g;
            $bal += () = $tmp =~ /\(/g;
            $bal -= () = $tmp =~ /\)/g;
            last if $bal >= 0;
            $rhs =~ s/\)\s*$// or last;
        }
        push @prods, { version => 'v0.1', name => $name, rhs => $rhs, line => $i + 1 };
    }
}
die "no productions found in $path\n" unless @prods;

# ---------- RHS tokenizer / parser ----------
sub tokenize {
    my ($rhs) = @_;
    my @tok;
    while ($rhs =~ /\G\s*(?:"([^"]*)"|([a-z][a-z0-9-]*)|([A-Z][A-Z0-9-]*)|([()\[\]|\/*+?]))/gc) {
        if    (defined $1) { push @tok, ['term',  $1] }
        elsif (defined $2) { push @tok, ['ref',   $2] }
        elsif (defined $3) { push @tok, ['token', $3] }
        else               { push @tok, ['sym',   $4] }
    }
    die "untokenizable RHS tail in: $rhs\n" if pos($rhs) // 0 < length $rhs
        and substr($rhs, pos($rhs) // 0) =~ /\S/;
    return @tok;
}

# ---------- hash-consed AST nodes ----------
# Node: { id, kind, value, children => [ids] }
# kinds: term token ref seq alt opt star plus prod
my @nodes;
my %intern;
sub node {
    my ($kind, $value, $children) = @_;
    my $key = join "\x00", $kind, $value // '', @$children;
    return $intern{$key} if exists $intern{$key};
    my $id = scalar @nodes;
    push @nodes, { id => $id, kind => $kind, value => $value, children => [@$children] };
    $intern{$key} = $id;
    return $id;
}

sub parse_rhs {
    my ($rhs) = @_;
    my @tok = tokenize($rhs);
    my $pos = 0;
    my ($parse_alt, $parse_seq, $parse_postfix, $parse_atom);
    my $peek = sub { $pos <= $#tok ? $tok[$pos] : undef };
    my $is_sym = sub {
        my ($s) = @_;
        my $t = $peek->();
        return $t && $t->[0] eq 'sym' && $t->[1] eq $s;
    };
    $parse_atom = sub {
        my $t = $peek->() or die "unexpected EOF in RHS: $rhs\n";
        if ($t->[0] eq 'sym' && ($t->[1] eq '(' || $t->[1] eq '[')) {
            my $close = $t->[1] eq '(' ? ')' : ']';
            $pos++;
            my $inner = $parse_alt->();
            die "expected $close in RHS: $rhs\n" unless $is_sym->($close);
            $pos++;
            return $close eq ']' ? node('opt', undef, [$inner]) : $inner;
        }
        die "unexpected symbol $t->[1] in RHS: $rhs\n" if $t->[0] eq 'sym';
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
        die "empty sequence in RHS: $rhs\n" unless @items;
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
    die "trailing tokens in RHS: $rhs\n" if $pos <= $#tok;
    return $root;
}

for my $p (@prods) {
    $p->{rhs_id} = parse_rhs($p->{rhs});
    $p->{prod_id} = node('prod', "$p->{version}:$p->{name}", [$p->{rhs_id}]);
}

# ---------- DAG edges + inverted edges ----------
my (%edges, %inverted);
for my $n (@nodes) {
    for my $c (@{ $n->{children} }) {
        next if $edges{ "$n->{id}->$c" }++;
        push @{ $inverted{$c} }, $n->{id};
    }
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

# AST DAG cycle check (DFS colors over child edges)
sub dag_acyclic {
    my %color;
    my $visit;
    $visit = sub {
        my ($id) = @_;
        return 0 if ($color{$id} // 0) == 1;    # back edge: cycle
        return 1 if ($color{$id} // 0) == 2;
        $color{$id} = 1;
        for my $c (@{ $nodes[$id]{children} }) {
            return 0 unless $visit->($c);
        }
        $color{$id} = 2;
        return 1;
    };
    for my $n (@nodes) { return 0 unless $visit->($n->{id}) }
    return 1;
}

# ---------- per-version production reference graph ----------
sub refs_of {
    my ($p) = @_;
    my $reach = reachable($p->{rhs_id});
    my %refs = map { $nodes[$_]{value} => 1 }
        grep { $nodes[$_]{kind} eq 'ref' } keys %$reach;
    return \%refs;
}

sub tarjan_scc {
    my ($graph) = @_;    # name -> [names]
    my (%index, %low, %onstack, @stack, @sccs);
    my $counter = 0;
    my $strong;
    $strong = sub {
        my ($v) = @_;
        $index{$v} = $low{$v} = $counter++;
        push @stack, $v;
        $onstack{$v} = 1;
        for my $w (@{ $graph->{$v} // [] }) {
            next unless exists $graph->{$w};
            if (!exists $index{$w}) {
                $strong->($w);
                $low{$v} = $low{$w} if $low{$w} < $low{$v};
            }
            elsif ($onstack{$w}) {
                $low{$v} = $index{$w} if $index{$w} < $low{$v};
            }
        }
        if ($low{$v} == $index{$v}) {
            my @scc;
            while (1) {
                my $w = pop @stack;
                $onstack{$w} = 0;
                push @scc, $w;
                last if $w eq $v;
            }
            push @sccs, \@scc;
        }
    };
    for my $v (sort keys %$graph) { $strong->($v) unless exists $index{$v} }
    return @sccs;
}

# Leaf -> ancestor productions, walking inverted edges; at a prod node,
# jump to the ref node of the same name/version and keep walking up
# through productions that reference it. Visited set absorbs recursion.
my %ref_node;    # "version:name" -> ref node id
for my $n (@nodes) {
    next unless $n->{kind} eq 'ref';
    $ref_node{ "$_:$n->{value}" } = $n->{id} for qw(v0 v0.1);
}
sub leaf_ancestors {
    my ($version, $leaf_id) = @_;
    my (%seen, %prods_found);
    my @stack = ($leaf_id);
    while (@stack) {
        my $id = pop @stack;
        next if $seen{$id}++;
        my $n = $nodes[$id];
        if ($n->{kind} eq 'prod') {
            my ($v, $name) = split /:/, $n->{value}, 2;
            next if $v ne $version;
            $prods_found{$name} = 1;
            my $rid = $ref_node{"$version:$name"};
            push @stack, $rid if defined $rid;
        }
        push @stack, @{ $inverted{$id} // [] };
    }
    return \%prods_found;
}

# ---------- report ----------
my @versions = qw(v0 v0.1);
my %reach_by_version;
for my $v (@versions) {
    my @vp = grep { $_->{version} eq $v } @prods;
    my $reach = reachable(map { $_->{prod_id} } @vp);
    $reach_by_version{$v} = $reach;
    my @leaves = grep { $reach->{$_} && !@{ $nodes[$_]{children} } } 0 .. $#nodes;
    my %defined = map { $_->{name} => 1 } @vp;
    my (%referenced, %graph);
    for my $p (@vp) {
        my $refs = refs_of($p);
        $referenced{$_} = 1 for keys %$refs;
        $graph{ $p->{name} } = [sort grep { $defined{$_} } keys %$refs];
    }
    my @undefined = sort grep { !$defined{$_} } keys %referenced;
    my @roots = sort grep { !$referenced{$_} } keys %defined;
    my @sccs = grep {
        my $scc = $_;
        @$scc > 1 || grep { $_ eq $scc->[0] } @{ $graph{ $scc->[0] } }
    } tarjan_scc(\%graph);
    my $edge_count = grep {
        my ($a) = split /->/;
        $reach->{$a}
    } keys %edges;

    print "== $v ==\n";
    printf "productions=%d lines=%d-%d ast_nodes=%d edges=%d leaves=%d\n",
        scalar(@vp),
        (sort { $a <=> $b } map { $_->{line} } @vp)[0, -1],
        scalar(keys %$reach), $edge_count, scalar(@leaves);
    print "roots=", join(',', @roots), "\n";
    print "undefined_refs=", join(',', @undefined), "\n";
    print "recursive_sccs=",
        join(' ; ', map { '{' . join(',', sort @$_) . '}' } @sccs), "\n";
    print "inverted_leaf_index:\n";
    for my $lid (sort { $nodes[$a]{kind} cmp $nodes[$b]{kind}
                      || $nodes[$a]{value} cmp $nodes[$b]{value} } @leaves) {
        my $anc = leaf_ancestors($v, $lid);
        printf "  %s:%s -> %d productions [%s]\n",
            $nodes[$lid]{kind}, $nodes[$lid]{value},
            scalar(keys %$anc), join(',', sort keys %$anc);
    }
}

my $shared = grep { $reach_by_version{v0}{$_} && $reach_by_version{'v0.1'}{$_} }
    0 .. $#nodes;
printf "total_productions=%d total_ast_nodes=%d total_edges=%d shared_nodes=%d\n",
    scalar(@prods), scalar(@nodes), scalar(keys %edges), $shared;

# ---------- exact self-checks ----------
my $acyclic = dag_acyclic();
print "ast_dag_acyclic=", $acyclic ? "yes\n" : "NO\n";
die "FAIL ast DAG has a cycle\n" unless $acyclic;

# Every leaf of each version must invert up to at least one production,
# and terminals reachable from program must list program as ancestor.
for my $v (@versions) {
    my @vp = grep { $_->{version} eq $v } @prods;
    my ($program) = grep { $_->{name} eq 'program' } @vp;
    die "FAIL $v has no program production\n" unless $program;
    my $preach = reachable($program->{prod_id});
    for my $id (keys %$preach) {
        next if @{ $nodes[$id]{children} };
        my $anc = leaf_ancestors($v, $id);
        die "FAIL $v leaf $nodes[$id]{value} does not invert to program\n"
            unless $anc->{program};
    }
}
print "PASS ebnf_dag\n";
