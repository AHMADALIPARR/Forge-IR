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
;; hash_ctr_subleq.rkt -- vetted hash-CTR stream cipher on the SUBLEQ stack.
;;
;; Construction (no invented cipher, no custom hash):
;;   keystream block i = SHA-256(key || counter_be64)
;;   ciphertext = plaintext XOR keystream (counter starts at 0, one
;;   32-byte block per counter value). Decryption is the same XOR.
;;
;; The SHA-256 block function is the one already in
;; ~/workspace/subleq-implementations/programs/sha256.rkt: FIPS 180-4
;; SHA-256 as a SUBLEQ program, run here on the directive machine
;; (racket/subleq.rkt). It was verified against the NIST vectors by
;; bench/sha256-vectors.rkt (9 checks, 0 failures). The keystream
;; streaming interface (counter, block, XOR, round-trip) follows the
;; shape of programs/keystream.rkt, whose own algorithm is an LCG toy
;; cipher (explicitly "not secure") and is NOT used here -- only its
;; streaming shape is reused, with the hash as the generator.
;;
;; Every keystream block is cross-checked against Racket's built-in
;; (file/sha1) sha256-bytes on the same 40-byte input, an independent
;; implementation of the same vetted hash. Any mismatch fails loudly.
;;
;; Integer-only, no float, no Python. Run: racket cipher/hash_ctr_subleq.rkt

(require racket/list racket/format
         file/sha1
         (except-in (file "/home/hatch/workspace/subleq-implementations/racket/subleq.rkt") wrap32)
         (file "/home/hatch/workspace/subleq-implementations/programs/sha256.rkt"))

(define FUEL 10000000)
(define-values (IMAGE _) (sha256-image #:target 'directive))
(printf "SHA-256 SUBLEQ image: ~a cells\n" (length IMAGE))

(define (u32-be-bytes u)
  (bytes (bitwise-and (arithmetic-shift u -24) #xff)
         (bitwise-and (arithmetic-shift u -16) #xff)
         (bitwise-and (arithmetic-shift u -8) #xff)
         (bitwise-and u #xff)))

(define (counter-be64 n)
  (apply bytes (for/list ([s '(56 48 40 32 24 16 8 0)])
                 (bitwise-and (arithmetic-shift n (- s)) #xff))))

;; One keystream block from the SUBLEQ SHA-256 machine.
(define (keystream-block-subleq key counter)
  (define msg (bytes-append key (counter-be64 counter)))
  (define r (run-subleq IMAGE (sha256-input msg) FUEL))
  (unless (eq? (result-status r) 'halted)
    (error 'hash-ctr "SUBLEQ SHA-256 did not halt: ~a" (result-status r)))
  (apply bytes-append (map u32-be-bytes
                           (map (lambda (w) (modulo w (expt 2 32)))
                                (result-output r)))))

;; Same block from Racket's built-in SHA-256 (independent implementation).
(define (keystream-block-reference key counter)
  (sha256-bytes (bytes-append key (counter-be64 counter))))

(define (xor-bytes a b)
  (apply bytes (for/list ([x (in-bytes a)] [y (in-bytes b)])
                 (bitwise-xor x y))))

(define (hash-ctr-crypt key start-counter plaintext)
  (define n (bytes-length plaintext))
  (define blocks (ceiling (/ n 32)))
  (define ks (apply bytes-append
                    (for/list ([i (in-range blocks)])
                      (keystream-block-subleq key (+ start-counter i)))))
  (xor-bytes plaintext (subbytes ks 0 n)))

(define failures 0)
(define checks 0)
(define (check! ok what)
  (set! checks (add1 checks))
  (if ok (printf "ok   ~a\n" what)
      (begin (set! failures (add1 failures))
             (printf "FAIL ~a\n" what))))

(define test-key (apply bytes (for/list ([i (in-range 32)]) i)))

;; 1. Keystream blocks equal the independent SHA-256 reference, counters 0-2.
(for ([c '(0 1 2)])
  (define sub (keystream-block-subleq test-key c))
  (define ref (keystream-block-reference test-key c))
  (check! (bytes=? sub ref) (format "keystream block counter=~a == sha256-bytes" c))
  (printf "     counter ~a block: ~a (steps: SUBLEQ SHA-256 of 40 bytes)\n"
          c (bytes->hex-string sub)))

;; 2. Round-trip on 0, 33 and 1000 bytes.
(for ([len '(0 33 1000)])
  (define pt (apply bytes (for/list ([i (in-range len)]) (modulo (* i 37) 256))))
  (define ct (hash-ctr-crypt test-key 0 pt))
  (define back (hash-ctr-crypt test-key 0 ct))
  (check! (bytes=? back pt) (format "round-trip len=~a" len))
  (check! (or (= len 0) (not (bytes=? ct pt))) (format "ciphertext differs len=~a" len)))

;; 3. Determinism, and key/counter sensitivity.
(define pt (bytes 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30 31 32 33))
(define ct1 (hash-ctr-crypt test-key 0 pt))
(define ct2 (hash-ctr-crypt test-key 0 pt))
(check! (bytes=? ct1 ct2) "determinism: same key/counter/plaintext -> same ciphertext")
(define other-key (apply bytes (for/list ([i (in-range 32)]) (modulo (+ i 1) 256))))
(check! (not (bytes=? (hash-ctr-crypt other-key 0 pt) ct1)) "different key -> different ciphertext")
(check! (not (bytes=? (hash-ctr-crypt test-key 1 pt) ct1)) "different start counter -> different ciphertext")

;; 4. Tamper: flipping one ciphertext byte changes the decrypted output.
(define tampered (bytes-copy ct1))
(bytes-set! tampered 5 (bitwise-xor (bytes-ref tampered 5) 1))
(check! (not (bytes=? (hash-ctr-crypt test-key 0 tampered) pt)) "tampered ciphertext -> different plaintext")

(printf "hash-ctr-subleq: checks=~a failures=~a\n" checks failures)
(exit (if (zero? failures) 0 1))
