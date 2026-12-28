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

(require rackunit racket/file racket/runtime-path racket/string "../compiler/expand.rkt")

(define-runtime-path here ".")
(define fixture (file->string (build-path here "fixtures/multiply.forge")))
(define expected (file->bytes (build-path here "fixtures/multiply.fir")))
(check-equal? (forge-source->ir fixture) expected)

(check-exn exn:fail?
  (lambda ()
    (forge-source->ir
     (string-replace fixture "ASSERT RESULT EQUALS 96" "ASSERT RESULT EQUALS 95"))))

(check-exn exn:fail?
  (lambda ()
    (forge-source->ir
     (string-replace fixture "a TIMES b INTO RESULT" "a PLUS b INTO RESULT"))))

(displayln "Racket FORGE expansion tests passed")
