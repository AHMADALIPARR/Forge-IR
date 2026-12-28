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
# FORGE driver: Racket grammar hard pre-check, then Perl eval, ATS
# patscc gate, NASM + ld static ELF64, run and compare exit status.
# Stage order is fixed: nothing in Perl/ATS/NASM runs until the
# Racket module frontend/grammar.rkt (forge-grammar, first-sets,
# first-of) accepts the input as FORGE v0.1. A rejected input aborts
# before the Perl stage and no ELF is created or touched.
# Usage:
#   driver.pl [IN.sexpr] [OUT.elf]
#   defaults: tests/fixtures/multiply.sexpr build/multiply.elf
use strict;
use warnings;
use Digest::SHA qw(sha256_hex);
use FindBin qw($Bin);
use File::Temp qw(tempdir);

my $ROOT = "$Bin/..";
my $in   = $ARGV[0] // "$ROOT/tests/fixtures/multiply.sexpr";
my $elf  = $ARGV[1] // "$ROOT/build/multiply.elf";
die "usage: driver.pl [IN.sexpr] [OUT.elf]\n" if @ARGV > 2;
die "input not found: $in\n" unless -f $in;

sub find_tool {
    my ($env, $name, @fallbacks) = @_;
    return $ENV{$env} if $ENV{$env} && -x $ENV{$env};
    for my $dir (split /:/, $ENV{PATH} // '') {
        return "$dir/$name" if -x "$dir/$name";
    }
    for my $p (@fallbacks) { return $p if -x $p; }
    die "$name not found (set $env)\n";
}
sub slurp {
    my ($path) = @_;
    open my $fh, '<', $path or die "open $path: $!\n";
    binmode $fh; local $/;
    my $data = <$fh>; close $fh;
    return defined $data ? $data : '';
}
sub run_stage {
    my ($label, @cmd) = @_;
    print "[$label] + ", join(' ', @cmd), "\n";
    my $rc = system(@cmd);
    return $rc;
}
sub run_capture {
    my ($label, @cmd) = @_;
    print "[$label] + ", join(' ', @cmd), "\n";
    open my $fh, '-|', @cmd or die "spawn @cmd: $!\n";
    my $out = do { local $/; <$fh> } // '';
    close $fh;
    my $rc = $?;
    print $out;
    return ($rc, $out);
}

# ---------- stage 0: Racket grammar hard pre-check ----------
# Checker is generated into a temp dir; it requires the canonical
# frontend/grammar.rkt and validates the input datum against the
# v0.1 S-expression forms (mirroring forge_sexpr.pl validate_*).
# defmacro/define/require sketch forms have no v0.1 production and
# are rejected here, before Perl ever sees the input.
my $racket = find_tool('FORGE_RACKET', 'racket',
    "$ENV{HOME}/workspace/.tools/racket/bin/racket");
my $grammar_rkt = "$ROOT/frontend/grammar.rkt";
die "grammar module not found: $grammar_rkt\n" unless -f $grammar_rkt;

my $checker_src = <<'RKT';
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
(define (ident? x)
  (and (symbol? x)
       (regexp-match? #rx"^[A-Za-z_][A-Za-z0-9_-]*$" (symbol->string x))))
(define binops '(plus minus times divided-by remainder))
(define cmpops '(equals not-equals less-than greater-than))
(define (check-expr e)
  (cond
    [(exact-integer? e)
     (unless (<= -9223372036854775808 e 9223372036854775807)
       (reject (format "literal ~a outside signed 64" e)))]
    [(eq? e 'result) (void)]
    [(and (pair? e) (list? e) (symbol? (car e)))
     (define h (car e)) (define a (cdr e))
     (cond
       [(eq? h 'lit)
        (unless (and (= (length a) 1) (exact-integer? (car a)))
          (reject "lit form"))
        (check-expr (car a))]
       [(eq? h 'ref)
        (unless (and (= (length a) 1) (ident? (car a))) (reject "ref form"))]
       [(eq? h 'result)
        (unless (null? a) (reject "result arity"))]
       [(or (memq h binops) (memq h cmpops))
        (unless (= (length a) 2) (reject (format "~a arity" h)))
        (check-expr (car a)) (check-expr (cadr a))]
       [else (reject (format "operator ~a" h))])]
    [else (reject (format "expression ~s" e))]))
(define (check-type t)
  (cond
    [(ident? t) (void)]
    [(and (pair? t) (list? t) (eq? (car t) 'unsigned))
     (unless (and (= (length (cdr t)) 1) (exact-integer? (cadr t))
                  (<= 1 (cadr t) 64))
       (reject "unsigned width"))]
    [(equal? t '(bool)) (void)]
    [else (reject (format "type ~s" t))]))
(define (check-stmt s)
  (unless (and (pair? s) (list? s) (symbol? (car s)))
    (reject (format "statement ~s" s)))
  (define h (car s)) (define a (cdr s))
  (cond
    [(eq? h 'let)
     (unless (and (or (= (length a) 2) (= (length a) 3)) (ident? (car a)))
       (reject "let form"))
     (when (= (length a) 3) (check-type (cadr a)))
     (check-expr (car (reverse a)))]
    [(eq? h 'into)
     (unless (and (= (length a) 2) (ident? (car a))) (reject "into form"))
     (check-expr (cadr a))]
    [(eq? h 'invoke)
     (unless (and (>= (length a) 1) (ident? (car a))) (reject "invoke form"))
     (for-each check-expr (cdr a))]
    [(eq? h 'assert)
     (unless (= (length a) 1) (reject "assert arity"))
     (check-expr (car a))]
    [else (reject (format "statement ~a" h))]))
(unless (and (pair? datum) (list? datum) (eq? (car datum) 'forge-ir))
  (reject "top form is not forge-ir"))
(define seen-version 0)
(define seen-program 0)
(for ([form (cdr datum)])
  (unless (and (pair? form) (list? form) (symbol? (car form)))
    (reject (format "top-level form ~s" form)))
  (define h (car form)) (define a (cdr form))
  (cond
    [(eq? h 'version)
     (unless (equal? a '(1)) (reject "version"))
     (set! seen-version (add1 seen-version))]
    [(eq? h 'module)
     (unless (and (= (length a) 1) (ident? (car a))) (reject "module"))]
    [(eq? h 'types)
     (for ([td a])
       (unless (and (list? td) (= (length td) 2) (ident? (car td)))
         (reject "type-def"))
       (check-type (cadr td)))]
    [(eq? h 'functor)
     (unless (= (length a) 5) (reject "functor form"))
     (unless (ident? (car a)) (reject "functor name"))
     (unless (list? (cadr a)) (reject "functor params"))
     (for ([p (cadr a)])
       (unless (and (list? p) (= (length p) 2) (ident? (car p)))
         (reject "param"))
       (check-type (cadr p)))
     (check-type (caddr a))
     (define exec (list-ref a 3)) (define prove (list-ref a 4))
     (unless (and (pair? exec) (eq? (car exec) 'exec)) (reject "exec block"))
     (unless (and (pair? prove) (eq? (car prove) 'prove)) (reject "prove block"))
     (for-each check-stmt (cdr exec))
     (for-each check-stmt (cdr prove))]
    [(eq? h 'program)
     (unless (and (>= (length a) 1) (ident? (car a))) (reject "program form"))
     (for-each check-stmt (cdr a))
     (set! seen-program (add1 seen-program))]
    [else (reject (format "top-level form ~a" h))]))
(unless (= seen-version 1) (reject "missing (version 1)"))
(unless (>= seen-program 1) (reject "missing program"))
(printf "racket-precheck=ok productions=~a first-expr=~s\n"
        (length forge-grammar) (first-of 'expr))
RKT
$checker_src =~ s/__GRAMMAR_RKT__/$grammar_rkt/;

my $tmp = tempdir(CLEANUP => 1);
my $checker = "$tmp/forge_precheck.rkt";
open my $cfh, '>', $checker or die "open $checker: $!\n";
print {$cfh} $checker_src or die "write $checker: $!\n";
close $cfh or die "close $checker: $!\n";

my $rc0 = run_stage('0/4 racket-precheck', $racket, $checker, $in);
if ($rc0 != 0) {
    print STDERR "driver: input rejected at Racket pre-check; "
               . "Perl/ATS/NASM stages not run\n";
    exit 1;
}

# ---------- stage 1: Perl eval ----------
my ($rc1, $check_out) = run_capture('1/4 perl-eval',
    $^X, "$ROOT/perl/forge_sexpr.pl", '--check', $in);
die "driver: Perl eval failed (rc=$rc1)\n" if $rc1 != 0;
my ($result) = $check_out =~ /^result=(-?[0-9]+)$/m;
die "driver: no result= line from Perl eval\n" unless defined $result;

# ---------- stage 2: ATS patscc gate ----------
my $patscc = find_tool('FORGE_PATSCC', 'patscc');
my $cwd = $ENV{PWD} // '.';
chdir "$ROOT/proof" or die "chdir $ROOT/proof: $!\n";
for my $f ('ForgeSexpr.sats', 'ForgeSexpr.dats') {
    my $rc = run_stage('2/4 ats-patscc', $patscc, '-tcats', $f);
    die "driver: patscc $f failed (rc=$rc)\n" if $rc != 0;
}
chdir $cwd or die "chdir $cwd: $!\n";

# ---------- stage 3: NASM + ld static ELF64, run ----------
my $asm = $elf; $asm =~ s/\.elf\z/.asm/ or $asm .= '.asm';
my $obj = $elf; $obj =~ s/\.elf\z/.o/   or $obj .= '.o';
my $rc3 = run_stage('3/4 perl-emit-nasm',
    $^X, "$ROOT/perl/forge_sexpr.pl", '--emit-nasm', $in, $asm);
die "driver: emit-nasm failed (rc=$rc3)\n" if $rc3 != 0;
my $nasm = find_tool('FORGE_NASM', 'nasm',
    "$ENV{HOME}/workspace/.tools/nasm-root/usr/bin/nasm");
$rc3 = run_stage('3/4 nasm', $nasm, '-f', 'elf64', "-i$ROOT/isa/", '-o', $obj, $asm);
die "driver: nasm failed (rc=$rc3)\n" if $rc3 != 0;
$rc3 = run_stage('3/4 ld', 'ld', '-s', '--build-id=none', '-o', $elf, $obj);
die "driver: ld failed (rc=$rc3)\n" if $rc3 != 0;

my $elf_path = $elf =~ m{\A/} ? $elf : "./$elf";
my $run_rc = run_stage('4/4 run-elf', $elf_path);
my $exit_code = $run_rc >> 8;
my $expected_exit = $result % 256;
print "elf=$elf elf_bytes=", (-s $elf),
      " elf_sha256=", sha256_hex(slurp($elf)), "\n";
print "perl_result=$result elf_exit=$exit_code expected_exit=$expected_exit\n";
die "driver: ELF exit $exit_code != expected $expected_exit\n"
    if $run_rc & 127 || $exit_code != $expected_exit;
print "PASS driver\n";
exit 0;
