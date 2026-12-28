#lang racket/base
; ========================================================================
; SOVEREIGN LEVIATHAN NODE LICENSE
; License-ID: SL-AGPL3-001 | Covenant-Version: 1.0
; SPDX-License-Identifier: LicenseRef-Sovereign-Leviathan-SL-AGPL3-001
; Copyright (C) 2026 SnapKittyWest. Ahmad Ali Parr, Bel Esprit D'Accord Irrevocable Trust.
; ========================================================================
;
; This file is a covered work under the GNU Affero General Public License,
; version 3, together with the Sovereign Leviathan additional terms.
;
; Hark, though this node be but a spark,
; Its covenant endureth through the dark.
;
; Ignorantia juris non excusat.
; ========================================================================

(provide forge-grammar first-sets first-of)

;; Normative grammar of FORGE v0.1, mirrored by syntax/parser.rkt.
;; Each production names the parser function that implements it.

(define forge-grammar
  '((program ::= module-decl type-section functor-section* program-section)
    (module-decl ::= "MODULE" IDENT)
    (type-section ::= ["TYPE" type-def+])
    (type-def ::= IDENT "=" "UNSIGNED" NUMBER)
    (functor-section::= "FUNCTOR" IDENT accept* return? exec-block prove-block "END")
    (accept ::= "ACCEPT" type IDENT)
    (return ::= "RETURN" type)
    (exec-block ::= "EXECUTE" statement* "END")
    (prove-block ::= "PROVE" contract-expr* "END")
    (program-section::= "PROGRAM" IDENT statement* "END")
    (statement ::= let-stmt / invoke-stmt / assert-stmt / into-stmt)
    (let-stmt ::= "LET" IDENT "BE" expr ["AS" type])
    (invoke-stmt ::= "INVOKE" IDENT ["WITH" expr ("," expr)*])
    (assert-stmt ::= "ASSERT" expr)
    (into-stmt ::= expr "INTO" target)
    (target ::= "RESULT" / IDENT)
    (expr ::= arith [comparison-op arith])
    (arith ::= term (("PLUS"/"MINUS") term)*)
    (term ::= factor (("TIMES"/"DIVIDED-BY"/"REMAINDER") factor)*)
    (factor ::= NUMBER / IDENT / "RESULT" / "(" expr ")")
    (type ::= "UNSIGNED" NUMBER / "BOOLEAN" / IDENT)))

(define first-sets
  '((statement . (LET INVOKE ASSERT NUMBER IDENT RESULT LPAREN))
    (expr . (NUMBER IDENT RESULT LPAREN))
    (type . (UNSIGNED BOOLEAN IDENT))))

(define (first-of nt)
  (cond
    [(assoc nt first-sets) => cdr]
    [else '()]))
