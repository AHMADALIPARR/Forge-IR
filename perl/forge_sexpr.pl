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
# FORGE S-expression canonical AST, macro expansion, exact evaluator.
# Semantics mirror grammar/grammar.v0.1.ebnf S-expression form
# (grammar.ebnf lines 25-37) and spec/forge-core-v1.txt checked
# signed-64 arithmetic. Anything outside v0.1 is rejected; the
# Racket sketches (grammar.ebnf lines 39-1246) live quarantined in
# docs/sketches/ and are not accepted here.
# Usage:
#   forge_sexpr.pl                      run self-tests
#   forge_sexpr.pl --check FILE         validate v0.1 + evaluate
#   forge_sexpr.pl --emit-nasm IN OUT   S-expr -> forge.inc NASM
#   forge_sexpr.pl --build IN OUT.elf [RECEIPT]
#       ATS proof gate -> NASM -> ld static ELF64 + SHA-256 receipt
use strict;
use warnings;
use Math::BigInt;
use Digest::SHA qw(sha256_hex);
use FindBin qw($Bin);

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

# ---------- v0.1 validation (reject anything outside) ----------
# Whitelist mirrors grammar/grammar.v0.1.ebnf: forge-ir / version /
# module / types / functor(exec,prove) / program, statements
# let/invoke/assert/into, expressions lit/ref/result and the
# PLUS/MINUS/TIMES/DIVIDED-BY/REMAINDER + comparison operators.
# Sketch forms (define, require, provide, struct, #lang, ...) die.
my %BINOP = map { $_ => 1 } qw(plus minus times divided-by remainder);
my %CMPOP = map { $_ => 1 } qw(equals not-equals less-than greater-than);

sub v01_die { die "outside FORGE v0.1: $_[0]\n" }
sub is_ident { defined $_[0] && $_[0] =~ /\A[A-Za-z_][A-Za-z0-9_-]*\z/ }

sub validate_expr {
    my ($n) = @_;
    if (is_atom($n)) {
        return if $n->[1] eq 'result' || $n->[1] =~ /\A-?[0-9]+\z/;
        v01_die("bare atom $n->[1]");
    }
    my $h = head($n) // v01_die('expression without head');
    my @a = (kids($n))[1 .. $#{$n->[1]}];
    if ($h eq 'lit') {
        v01_die('lit arity') unless @a == 1 && is_atom($a[0]) && $a[0][1] =~ /\A-?[0-9]+\z/;
        check_i64($a[0][1]);
    } elsif ($h eq 'ref') {
        v01_die('ref arity') unless @a == 1 && is_atom($a[0]) && is_ident($a[0][1]);
    } elsif ($h eq 'result') {
        v01_die('result arity') unless @a == 0;
    } elsif ($BINOP{$h} || $CMPOP{$h}) {
        v01_die("$h arity") unless @a == 2;
        validate_expr($_) for @a;
    } else {
        v01_die("operator $h");
    }
}

sub validate_type {
    my ($n) = @_;
    return if is_atom($n) && is_ident($n->[1]);
    my $h = head($n) // v01_die('type without head');
    my @a = (kids($n))[1 .. $#{$n->[1]}];
    if ($h eq 'unsigned') {
        v01_die('unsigned width') unless @a == 1 && is_atom($a[0])
            && $a[0][1] =~ /\A[0-9]+\z/ && $a[0][1] >= 1 && $a[0][1] <= 64;
    } elsif ($h eq 'bool') {
        v01_die('bool arity') unless @a == 0;
    } else {
        v01_die("type $h");
    }
}

sub validate_stmt {
    my ($n) = @_;
    my $h = head($n) // v01_die('statement without head');
    my @a = (kids($n))[1 .. $#{$n->[1]}];
    if ($h eq 'let') {
        v01_die('let form') unless (@a == 2 || @a == 3) && is_atom($a[0]) && is_ident($a[0][1]);
        validate_type($a[1]) if @a == 3;
        validate_expr($a[-1]);
    } elsif ($h eq 'into') {
        v01_die('into form') unless @a == 2 && is_atom($a[0]) && is_ident($a[0][1]);
        validate_expr($a[1]);
    } elsif ($h eq 'invoke') {
        v01_die('invoke form') unless @a >= 1 && is_atom($a[0]) && is_ident($a[0][1]);
        validate_expr($a[$_]) for 1 .. $#a;
    } elsif ($h eq 'assert') {
        v01_die('assert arity') unless @a == 1;
        validate_expr($a[0]);
    } else {
        v01_die("statement $h");
    }
}

sub validate_forge_ir {
    my ($n) = @_;
    v01_die('top form is not forge-ir') unless (head($n) // '') eq 'forge-ir';
    my ($seen_program, $seen_version) = (0, 0);
    for my $form ((kids($n))[1 .. $#{$n->[1]}]) {
        my $h = head($form) // v01_die('top-level atom');
        my @a = (kids($form))[1 .. $#{$form->[1]}];
        if ($h eq 'version') {
            v01_die('version') unless @a == 1 && is_atom($a[0]) && $a[0][1] eq '1';
            $seen_version++;
        } elsif ($h eq 'module') {
            v01_die('module') unless @a == 1 && is_atom($a[0]) && is_ident($a[0][1]);
        } elsif ($h eq 'types') {
            for my $td (@a) {
                my @t = kids($td);
                v01_die('type-def') unless @t == 2 && is_atom($t[0]) && is_ident($t[0][1]);
                validate_type($t[1]);
            }
        } elsif ($h eq 'functor') {
            v01_die('functor form') unless @a == 5;
            my ($name, $params, $ret, $exec, $prove) = @a;
            v01_die('functor name') unless is_atom($name) && is_ident($name->[1]);
            v01_die('functor params') unless is_list($params);
            for my $p (kids($params)) {
                my @pp = kids($p);
                v01_die('param') unless @pp == 2 && is_atom($pp[0]) && is_ident($pp[0][1]);
                validate_type($pp[1]);
            }
            validate_type($ret);
            v01_die('exec block')  unless (head($exec)  // '') eq 'exec';
            v01_die('prove block') unless (head($prove) // '') eq 'prove';
            validate_stmt($_) for (kids($exec))[1 .. $#{$exec->[1]}];
            validate_stmt($_) for (kids($prove))[1 .. $#{$prove->[1]}];
        } elsif ($h eq 'program') {
            v01_die('program form') unless @a >= 1 && is_atom($a[0]) && is_ident($a[0][1]);
            validate_stmt($a[$_]) for 1 .. $#a;
            $seen_program++;
        } else {
            v01_die("top-level form $h");
        }
    }
    v01_die('missing (version 1)') unless $seen_version == 1;
    v01_die('missing program')     unless $seen_program >= 1;
    return 1;
}

# Parse a sequence of top forms: (defmacro ...) * (forge-ir ...)
sub parse_all {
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
        $pos++;
        return ['list', \@kids];
    };
    my @forms;
    push @forms, $parse_one->() while $pos <= $#tok;
    return @forms;
}

# Expand macros, validate v0.1, evaluate (prove/assert gate in Perl).
# Returns (expanded_ast, result_bigint).
sub compile_source {
    my ($src) = @_;
    my $ir;
    for my $form (parse_all($src)) {
        my $expanded = expand($form);
        if ((head($form) // '') eq 'defmacro') { next; }
        v01_die('multiple forge-ir forms') if $ir;
        $ir = $expanded;
    }
    v01_die('no forge-ir form') unless $ir;
    validate_forge_ir($ir);
    %FUNCTOR = ();
    my $result = eval_forge_ir($ir);
    return ($ir, $result);
}

# ---------- NASM codegen (forge.inc macros) ----------
# rax = expression value; named values in FORGE slots (forge_slots);
# result slot is the program result. Checked signed-64: overflow
# exits 70, failed assert/prove exits 71, both write "F\n" first.
# Invoke is inlined; one shared result slot, as in the evaluator's
# program environment.
my %SLOT;
my $NEXT_SLOT;
sub slot_for {
    my ($name) = @_;
    return $SLOT{$name} if exists $SLOT{$name};
    die "slot overflow: more than 64 named values\n" if $NEXT_SLOT >= 64;
    return $SLOT{$name} = $NEXT_SLOT++;
}

sub emit_expr {
    my ($n, $out) = @_;
    if (is_atom($n)) {
        if ($n->[1] eq 'result') {
            push @$out, '    FORGE_SLOT_LOAD rax, ' . slot_for('result');
        } else {
            push @$out, '    mov rax, ' . check_i64($n->[1])->bstr;
        }
        return;
    }
    my $h = head($n);
    my @a = (kids($n))[1 .. $#{$n->[1]}];
    if ($h eq 'lit') {
        push @$out, '    mov rax, ' . check_i64($a[0][1])->bstr;
        return;
    }
    if ($h eq 'ref' || $h eq 'result') {
        my $name = $h eq 'result' ? 'result' : $a[0][1];
        push @$out, '    FORGE_SLOT_LOAD rax, ' . slot_for($name);
        return;
    }
    emit_expr($a[0], $out);
    push @$out, '    push rax';
    emit_expr($a[1], $out);
    push @$out, '    mov rcx, rax', '    pop rax';
    if    ($h eq 'plus')  { push @$out, '    add rax, rcx', '    jo forge_overflow'; }
    elsif ($h eq 'minus') { push @$out, '    sub rax, rcx', '    jo forge_overflow'; }
    elsif ($h eq 'times') { push @$out, '    imul rax, rcx', '    jo forge_overflow'; }
    elsif ($h eq 'divided-by' || $h eq 'remainder') {
        push @$out,
            '    test rcx, rcx',
            '    jz forge_overflow',
            '    cmp rcx, -1',
            '    jne .div_ok_' . scalar(@$out),
            '    mov rdx, -9223372036854775808',
            '    cmp rax, rdx',
            '    je forge_overflow',
            '.div_ok_' . scalar(@$out) . ':',
            '    cqo',
            '    idiv rcx';
        push @$out, '    mov rax, rdx' if $h eq 'remainder';
    } elsif ($CMPOP{$h}) {
        my %cc = (equals => 'sete', 'not-equals' => 'setne',
                  'less-than' => 'setl', 'greater-than' => 'setg');
        push @$out, '    cmp rax, rcx', "    $cc{$h} al", '    movzx eax, al';
    } else {
        v01_die("codegen operator $h");
    }
}

sub emit_stmt {
    my ($n, $out) = @_;
    my $h = head($n);
    my @a = (kids($n))[1 .. $#{$n->[1]}];
    if ($h eq 'let') {
        emit_expr($a[-1], $out);
        push @$out, '    FORGE_SLOT_STORE ' . slot_for($a[0][1]) . ', rax';
    } elsif ($h eq 'into') {
        emit_expr($a[1], $out);
        push @$out, '    FORGE_SLOT_STORE ' . slot_for($a[0][1]) . ', rax';
    } elsif ($h eq 'assert') {
        emit_expr($a[0], $out);
        push @$out, '    cmp rax, 1', '    jne forge_assert_fail';
    } elsif ($h eq 'invoke') {
        my $f = $FUNCTOR{$a[0][1]} // die "unknown functor: $a[0][1]\n";
        my (undef, undef, $params, undef, $exec, $prove) = kids($f);
        my @pnames = map { $_->[1][0][1] } kids($params);
        die "invoke arity\n" unless @a - 1 == @pnames;
        for my $i (1 .. $#a) { emit_expr($a[$i], $out); push @$out, '    push rax'; }
        for (my $i = $#pnames; $i >= 0; $i--) {
            push @$out, '    pop rax',
                        '    FORGE_SLOT_STORE ' . slot_for($pnames[$i]) . ', rax';
        }
        emit_stmt($_, $out) for (kids($exec))[1 .. $#{$exec->[1]}];
        emit_stmt($_, $out) for (kids($prove))[1 .. $#{$prove->[1]}];
    } else {
        v01_die("codegen statement $h");
    }
}

sub emit_nasm {
    my ($ir) = @_;
    %SLOT = (); $NEXT_SLOT = 0;
    %FUNCTOR = ();
    for my $form ((kids($ir))[1 .. $#{$ir->[1]}]) {
        $FUNCTOR{(kids($form))[1][1]} = $form if (head($form) // '') eq 'functor';
    }
    slot_for('result');    # slot 0, deterministic
    my @body;
    for my $form ((kids($ir))[1 .. $#{$ir->[1]}]) {
        next unless (head($form) // '') eq 'program';
        emit_stmt($_, \@body) for (kids($form))[2 .. $#{$form->[1]}];
    }
    my @lines = (
        '; Generated by perl/forge_sexpr.pl from FORGE v0.1 S-expression.',
        '; ABI/macros: isa/forge.inc. Overflow exit 70, assert exit 71.',
        '%include "forge.inc"',
        '',
        'global _start',
        'global forge_slots',
        'global forge_result',
        '',
        'section .rodata',
        'forge_fail_msg: db "F", 10',
        '',
        'section .bss',
        'forge_slots:  resq FORGE_SLOT_COUNT',
        'forge_result: resb FORGE_RESULT_LEN',
        '',
        'section .text',
        '_start:',
        '    FORGE_ZERO_REGS',
        @body,
        '    FORGE_SLOT_LOAD rax, ' . $SLOT{result},
        '    mov rdi, rax',
        '    cmp rdi, 255',
        '    jle .exit_lo',
        '    mov edi, 255',
        '    jmp .exit_done',
        '.exit_lo:',
        '    cmp rdi, 0',
        '    jge .exit_done',
        '    xor edi, edi',
        '.exit_done:',
        '    FORGE_EXIT_MIN255',
        '',
        'forge_assert_fail:',
        '    FORGE_WRITE forge_fail_msg, 2',
        '    mov edi, 71',
        '    FORGE_EXIT_MIN255',
        '',
        'forge_overflow:',
        '    FORGE_WRITE forge_fail_msg, 2',
        '    mov edi, 70',
        '    FORGE_EXIT_MIN255',
        '',
        'section .note.GNU-stack noalloc noexec nowrite progbits',
    );
    return join("\n", @lines) . "\n";
}

# ---------- build: ATS gate -> NASM -> ld static ELF64 ----------
sub slurp {
    my ($path) = @_;
    open my $fh, '<', $path or die "open $path: $!\n";
    binmode $fh;
    local $/;
    my $data = <$fh>;
    close $fh;
    return defined $data ? $data : '';
}
sub write_file {
    my ($path, $data) = @_;
    open my $fh, '>', $path or die "open $path: $!\n";
    binmode $fh;
    print {$fh} $data or die "write $path: $!\n";
    close $fh or die "close $path: $!\n";
}
sub run_cmd {
    my (@cmd) = @_;
    print '+ ', join(' ', @cmd), "\n";
    my $rc = system(@cmd);
    die "command failed (rc=$rc): @cmd\n" if $rc != 0;
}
sub find_nasm {
    return $ENV{FORGE_NASM} if $ENV{FORGE_NASM};
    for my $dir (split /:/, $ENV{PATH} // '') {
        return "$dir/nasm" if -x "$dir/nasm";
    }
    my $local = "$ENV{HOME}/workspace/.tools/nasm-root/usr/bin/nasm";
    return $local if -x $local;
    die "nasm not found (set FORGE_NASM)\n";
}

sub build_elf {
    my ($in, $elf, $receipt) = @_;
    my $root = "$Bin/..";
    my ($ir, $result) = compile_source(slurp($in));
    # ATS proof gate: S-expression semantics proof terms must typecheck.
    # ForgeSexpr.dats staloads "ForgeSexpr.sats", so run inside proof/.
    my $cwd = $ENV{PWD} // '.';
    chdir "$root/proof" or die "chdir $root/proof: $!\n";
    run_cmd('patscc', '-tcats', 'ForgeSexpr.sats');
    run_cmd('patscc', '-tcats', 'ForgeSexpr.dats');
    chdir $cwd or die "chdir $cwd: $!\n";
    my $asm = $elf;
    $asm =~ s/\.elf\z/.asm/ or $asm .= '.asm';
    my $obj = $elf;
    $obj =~ s/\.elf\z/.o/ or $obj .= '.o';
    write_file($asm, emit_nasm($ir));
    run_cmd(find_nasm(), '-f', 'elf64', "-i$root/isa/", '-o', $obj, $asm);
    run_cmd('ld', '-s', '--build-id=none', '-o', $elf, $obj);
    my $text = join("\n",
        'FORGE BUILD RECEIPT 1',
        "input=$in",
        'input_sha256=' . sha256_hex(slurp($in)),
        "asm=$asm",
        'asm_sha256=' . sha256_hex(slurp($asm)),
        "elf=$elf",
        'elf_sha256=' . sha256_hex(slurp($elf)),
        'elf_bytes=' . (-s $elf),
        "expected_result=$result",
        'ats_gate=patscc -tcats proof/ForgeSexpr.sats proof/ForgeSexpr.dats exit 0',
        'link=ld -s --build-id=none (static ELF64, write/exit syscalls only)',
        '') . "\n";
    write_file($receipt, $text) if $receipt;
    print $text;
    return $result;
}

# ---------- CLI ----------
if (@ARGV) {
    my $cmd = shift @ARGV;
    if ($cmd eq '--check' && @ARGV == 1) {
        my (undef, $result) = compile_source(slurp($ARGV[0]));
        print "result=$result\nPASS check $ARGV[0]\n";
    } elsif ($cmd eq '--emit-nasm' && @ARGV == 2) {
        my ($ir, undef) = compile_source(slurp($ARGV[0]));
        write_file($ARGV[1], emit_nasm($ir));
        print "wrote $ARGV[1]\n";
    } elsif ($cmd eq '--build' && (@ARGV == 2 || @ARGV == 3)) {
        build_elf($ARGV[0], $ARGV[1], $ARGV[2]);
    } else {
        die "usage: forge_sexpr.pl [--check FILE | --emit-nasm IN OUT | --build IN OUT.elf [RECEIPT]]\n";
    }
    exit 0;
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

# v0.1 lock: fixture validates; sketch/unknown forms are rejected.
validate_forge_ir($ast);
print "v0.1 fixture=accepted\n";
for my $bad ('(define x 1)', '(require "tokens.rkt")',
             '(forge-ir (version 1) (program Main (assert (frobnicate (lit 1)))))',
             '(forge-ir (version 2) (program Main))') {
    my $ok = eval { my ($ir) = compile_source($bad); 1 };
    die "outside-v0.1 not rejected: $bad\n" if $ok;
}
print "outside-v0.1=rejected\n";

my $nasm = emit_nasm($ast);
die "codegen missing forge.inc macros\n"
    unless $nasm =~ /FORGE_ZERO_REGS/ && $nasm =~ /FORGE_SLOT_STORE/
        && $nasm =~ /imul rax, rcx/ && $nasm =~ /FORGE_EXIT_MIN255/;
print "codegen forge.inc macros=ok\n";
print "PASS forge_sexpr\n";
