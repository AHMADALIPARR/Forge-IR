#!/usr/bin/env perl
# SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-SnapKitty-Opaque-1.0
# FORGE S-expression canonical AST, macro expansion, exact evaluator.
# Semantics mirror grammar/grammar.ebnf S-expression form (lines 25-37)
# and spec/forge-core-v1.txt checked signed-64 arithmetic.
use strict;
use warnings;
use Math::BigInt;

my $I64_MIN = Math::BigInt->new('-9223372036854775808');
my $I64_MAX = Math::BigInt->new('9223372036854775807');

sub check_i64 {
    my ($v) = @_;
    $v = Math::BigInt->new($v) unless ref $v;
    die "overflow: $v outside signed 64\n" if $v->bcmp($I64_MIN) < 0 || $v->bcmp($I64_MAX) > 0;
    return $v;
}

# ---------- tokenizer / parser ----------
# AST node: ['atom', $text] | ['list', \@children]
sub tokenize {
    my ($src) = @_;
    my @tok;
    while ($src =~ /\G\s*(?:;.*\n|(\()|(\))|([^\s()]+))/gc) {
        push @tok, $1 // $2 // $3 if defined($1 // $2 // $3);
    }
    return @tok;
}

sub parse {
    my ($src) = @_;
    my @tok = tokenize($src);
    my $pos = 0;
    my $parse_one;
    $parse_one = sub {
        die "unexpected EOF\n" if $pos > $#tok;
        my $t = $tok[$pos++];
        return ['atom', $t] if $t ne '(' && $t ne ')';
        die "unexpected )\n" if $t eq ')';
        my @kids;
        while (1) {
            die "unclosed (\n" if $pos > $#tok;
            last if $tok[$pos] eq ')';
            push @kids, $parse_one->();
        }
        $pos++;    # consume )
        return ['list', \@kids];
    };
    my $ast = $parse_one->();
    die "trailing tokens\n" if $pos <= $#tok;
    return $ast;
}

sub is_atom { $_[0][0] eq 'atom' }
sub is_list { $_[0][0] eq 'list' }
sub head {
    my ($n) = @_;
    return undef unless is_list($n) && @{$n->[1]} && is_atom($n->[1][0]);
    return $n->[1][0][1];
}
sub kids { @{$_[0][1]} }

# Canonical print: single spaces, atoms verbatim, integers normalized.
sub canon {
    my ($n) = @_;
    if (is_atom($n)) {
        my $a = $n->[1];
        return Math::BigInt->new($a)->bstr if $a =~ /\A-?(?:0|[1-9][0-9]*)\z/;
        return $a;
    }
    return '(' . join(' ', map { canon($_) } kids($n)) . ')';
}

# ---------- macros ----------
# (defmacro name (param...) body) registers; expansion is substitution.
my %MACRO;
sub subst {
    my ($n, $env) = @_;
    return $env->{$n->[1]} // $n if is_atom($n);
    return ['list', [map { subst($_, $env) } kids($n)]];
}
sub expand {
    my ($n) = @_;
    return $n if is_atom($n);
    my $h = head($n);
    if (defined $h && $h eq 'defmacro') {
        my (undef, $name, $params, $body) = kids($n);
        $MACRO{$name->[1]} = [[map { $_->[1] } kids($params)], $body];
        return ['atom', 'defined'];
    }
    if (defined $h && $MACRO{$h}) {
        my ($params, $body) = @{$MACRO{$h}};
        my @args = (kids($n))[1 .. $#{$n->[1]}];
        die "macro $h arity\n" unless @args == @$params;
        my %env;
        $env{$params->[$_]} = expand($args[$_]) for 0 .. $#$params;
        return expand(subst($body, \%env));
    }
    return ['list', [map { expand($_) } kids($n)]];
}

# ---------- evaluator ----------
# env: name -> BigInt; result slot under 'result'; functors: name -> node
my %FUNCTOR;
sub eval_expr {
    my ($n, $env) = @_;
    if (is_atom($n)) {
        return check_i64($n->[1]) if $n->[1] =~ /\A-?[0-9]+\z/;
        die "unbound: $n->[1]\n" unless exists $env->{$n->[1]};
        return $env->{$n->[1]};
    }
    my $h = head($n) // die "bad expr\n";
    my @a = (kids($n))[1 .. $#{$n->[1]}];
    return check_i64($a[0][1]) if $h eq 'lit';
    if ($h eq 'ref') {
        die "unbound ref: $a[0][1]\n" unless exists $env->{$a[0][1]};
        return $env->{$a[0][1]};
    }
    return $env->{result} // die "result unset\n" if $h eq 'result';
    my %bin = (
        plus => sub { $_[0]->copy->badd($_[1]) },
        minus => sub { $_[0]->copy->bsub($_[1]) },
        times => sub { $_[0]->copy->bmul($_[1]) },
        'divided-by' => sub { die "div by zero\n" if $_[1]->is_zero; $_[0]->copy->bdiv($_[1]) },
        remainder => sub { die "div by zero\n" if $_[1]->is_zero; $_[0]->copy->bmod($_[1]) },
    );
    if ($bin{$h}) {
        die "$h arity\n" unless @a == 2;
        return check_i64($bin{$h}->(eval_expr($a[0], $env), eval_expr($a[1], $env)));
    }
    my %cmp = (
        equals => sub { $_[0]->bcmp($_[1]) == 0 },
        'not-equals' => sub { $_[0]->bcmp($_[1]) != 0 },
        'less-than' => sub { $_[0]->bcmp($_[1]) < 0 },
        'greater-than' => sub { $_[0]->bcmp($_[1]) > 0 },
    );
    if ($cmp{$h}) {
        die "$h arity\n" unless @a == 2;
        return Math::BigInt->new($cmp{$h}->(eval_expr($a[0], $env), eval_expr($a[1], $env)) ? 1 : 0);
    }
    die "unknown operator: $h\n";
}

sub eval_stmt {
    my ($n, $env) = @_;
    my $h = head($n) // die "bad stmt\n";
    my @a = (kids($n))[1 .. $#{$n->[1]}];
    if ($h eq 'into') {    # (into result expr) | (into name expr)
        my $v = eval_expr($a[1], $env);
        $env->{$a[0][1]} = $v;
        return $v;
    }
    if ($h eq 'let') {     # (let name (unsigned 64) expr) | (let name expr)
        my $v = eval_expr($a[-1], $env);
        $env->{$a[0][1]} = $v;
        return $v;
    }
    if ($h eq 'invoke') {  # (invoke Name arg...)
        my $f = $FUNCTOR{$a[0][1]} // die "unknown functor: $a[0][1]\n";
        my (undef, undef, $params, undef, $exec, $prove) = kids($f);
        my %local;
        my @pnames = map { $_->[1][0][1] } kids($params);
        die "invoke arity\n" unless @a - 1 == @pnames;
        $local{$pnames[$_]} = eval_expr($a[$_ + 1], $env) for 0 .. $#pnames;
        eval_stmt($_, \%local) for (kids($exec))[1 .. $#{$exec->[1]}];
        for my $p ((kids($prove))[1 .. $#{$prove->[1]}]) {
            die "prove failed: " . canon($p) . "\n" unless eval_stmt($p, \%local)->is_one;
        }
        $env->{result} = $local{result} // die "functor set no result\n";
        return $env->{result};
    }
    if ($h eq 'assert') {
        my $v = eval_expr($a[0], $env);
        die "assert failed: " . canon($n) . "\n" unless $v->is_one;
        return $v;
    }
    return eval_expr($n, $env);
}

sub eval_forge_ir {
    my ($n) = @_;
    die "expected forge-ir\n" unless (head($n) // '') eq 'forge-ir';
    my %env;
    my $last;
    for my $form ((kids($n))[1 .. $#{$n->[1]}]) {
        my $h = head($form) // next;
        if ($h eq 'functor') { $FUNCTOR{(kids($form))[1][1]} = $form; }
        elsif ($h eq 'program') {
            $last = eval_stmt($_, \%env) for (kids($form))[2 .. $#{$form->[1]}];
        }
        # version/module/types: declarations, no evaluation
    }
    return $env{result} // $last;
}

# ---------- tests ----------
my $src = <<'EOF';
(forge-ir (version 1) (module Arithmetic)
  (types (Word (unsigned 64)))
  (functor Multiply ((a Word) (b Word)) Word
    (exec (into result (times (ref a) (ref b))))
    (prove (assert (equals result (times (ref a) (ref b))))))
  (program Main
    (let x (unsigned 64) (lit 12))
    (let y (unsigned 64) (lit 8))
    (invoke Multiply (ref x) (ref y))
    (assert (equals result (lit 96)))))
EOF
my $ast = expand(parse($src));
my $result = eval_forge_ir($ast);
die "multiply != 96: $result\n" unless $result->bcmp(96) == 0;
print "multiply=96\n";
print 'canonical=', canon($ast), "\n";
die "roundtrip\n" unless canon(parse(canon($ast))) eq canon($ast);
print "roundtrip=ok\n";

expand(parse('(defmacro square (x) (times x x))'));
my $sq = eval_expr(expand(parse('(square (lit 9))')), {});
die "square != 81\n" unless $sq->bcmp(81) == 0;
print "macro square(9)=81\n";

my $ovf = eval { eval_expr(parse('(times (lit 9223372036854775807) (lit 2))'), {}); 1 };
die "overflow not caught\n" if $ovf;
print "overflow=caught\n";
print "PASS forge_sexpr\n";
