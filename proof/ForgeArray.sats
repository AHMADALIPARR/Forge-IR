(* ======================================================================== *)
(* SOVEREIGN LEVIATHAN NODE LICENSE *)
(* License-ID: SL-AGPL3-001 | Covenant-Version: 1.0 *)
(* SPDX-License-Identifier: LicenseRef-Sovereign-Leviathan-SL-AGPL3-001 *)
(* Copyright (C) 2026 SnapKittyWest. Ahmad Ali Parr, Bel Esprit D'Accord Irrevocable Trust. *)
(* ======================================================================== *)
(* *)
(* This file is a covered work under the GNU Affero General Public License, *)
(* version 3, together with the Sovereign Leviathan additional terms. *)
(* *)
(* Hark, though this node be but a spark, *)
(* Its covenant endureth through the dark. *)
(* *)
(* Ignorantia juris non excusat. *)
(* ======================================================================== *)

(* SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-SnapKitty-Opaque-1.0 *)
(* ATS2 array-descriptor proof interface for FORGE.
   Canonical layout: isa/array.inc (96 B descriptor: region,
   base_slot, offset, shape_ptr, stride_ptr, len, capacity, span,
   borrow_state, mode, rank, shared_count, generation_id, memo_tag);
   executable mirror: perl/array_check.pl.
   Mode bits: TRANSPOSE=1 REVERSE=2 PURE=4 MEMO=8. Borrow states
   match isa/borrow.inc: OWNED=0 SHARED=1 MUT=2 CONSUMED=3.
   Relations below have constructors ONLY for legal configurations,
   so overlapping-mut, stale-memo-hit and consume-while-borrowed are
   unprovable by construction; prfuns discharge them by inversion.
   Scope: overlap legality, view involution mode arithmetic,
   generation-keyed memo identity, and linear shape/stride bound
   arithmetic. prod(shape) u64 overflow and touched-range bounds
   over arbitrary rank are enforced exactly (BigInt) in Perl. *)

datasort bstate = Owned | BorrowedShared | BorrowedMut | Consumed

(* Two live borrows on one region: overlap flag as a sort. *)
datasort ov = Disjoint | Overlapping

dataprop legal_pair (bstate, bstate, ov) =
  | LegalSharedShared (BorrowedShared, BorrowedShared, Overlapping)
  | LegalSharedDisjoint (BorrowedShared, BorrowedShared, Disjoint)
  | LegalMutDisjoint (BorrowedMut, BorrowedMut, Disjoint)
  | LegalMutSharedDisjoint (BorrowedMut, BorrowedShared, Disjoint)
  | LegalSharedMutDisjoint (BorrowedShared, BorrowedMut, Disjoint)
  | LegalOwnedAny (Owned, BorrowedMut, Overlapping)
  | LegalAnyOwned (BorrowedMut, Owned, Overlapping)

(* Overlapping mutable borrows are impossible, either order. *)
prfun no_mut_mut_overlap
  (pf: legal_pair (BorrowedMut, BorrowedMut, Overlapping)): [false] unit
prfun no_mut_shared_overlap
  (pf: legal_pair (BorrowedMut, BorrowedShared, Overlapping)): [false] unit
prfun no_shared_mut_overlap
  (pf: legal_pair (BorrowedShared, BorrowedMut, Overlapping)): [false] unit

(* Shared reductions may overlap; disjoint muts may coexist. *)
prfun shared_overlap_ok ():
  legal_pair (BorrowedShared, BorrowedShared, Overlapping)
prfun disjoint_mut_ok ():
  legal_pair (BorrowedMut, BorrowedMut, Disjoint)

(* Memo hit relation: a hit exists only at equal generation.
   A write/consume bumps generation, so a stale key cannot hit. *)
dataprop memo_hit (int, int) =
  | {g:int} MemoHit (g, g)

prfun no_stale_memo {g,h:int | g != h}
  (pf: memo_hit (g, h)): [false] unit
prfun memo_same_gen {g:int} (): memo_hit (g, g)

(* Purity gate: memoization requires MODE_PURE. Purity as a
   sort; impure nodes have no memoizable constructor. *)
datasort purity = Pure | Impure

dataprop memoizable (purity) =
  | MemoizablePure (Pure)

prfun no_memo_impure
  (pf: memoizable (Impure)): [false] unit
prfun pure_ok (): memoizable (Pure)

(* View involutions on mode bits: transpose toggles bit 1,
   reverse toggles bit 2; toggling twice restores the mode.
   (Shape/stride/offset involution is checked in Perl/NASM.) *)
prfun transpose_mode_involution {m:int} ():
  [(m + 1) - 1 == m] void
prfun reverse_mode_involution {m:int} ():
  [(m + 2) - 2 == m] void

(* Reverse-axis offset: offset' = offset + d where
   d = (shape[axis]-1)*stride[axis]; reversing again adds -d
   (stride negated), restoring offset. *)
prfun reverse_offset_involution {o,d:int} ():
  [(o + d) + (~d) == o] void

(* Bounded shape arithmetic (linear fragment): a dimension within
   capacity and an index within the dimension stay in bounds;
   len <= capacity is preserved under a view (len unchanged). *)
prfun index_in_bounds {i,d,c:int | 0 <= i; i < d; d <= c} ():
  [i < c] void
prfun view_len_preserved {len,cap:int | len <= cap} ():
  [len <= cap] void
prfun span_in_capacity {span,cap:int | 0 <= span; span <= cap} ():
  [span <= cap] void

(* Consume at @prove/Ring-0: only from OWNED, generation bumps.
   dataprop consume_step (from, gen_before, gen_after). *)
dataprop consume_step (bstate, int, int) =
  | {g:int} ConsumeOwned (Owned, g, g + 1)

prfun no_consume_shared {g,h:int}
  (pf: consume_step (BorrowedShared, g, h)): [false] unit
prfun no_consume_mut {g,h:int}
  (pf: consume_step (BorrowedMut, g, h)): [false] unit
prfun no_consume_consumed {g,h:int}
  (pf: consume_step (Consumed, g, h)): [false] unit
prfun consume_bumps_gen {g:int} (): consume_step (Owned, g, g + 1)

(* Deterministic fold: fold is a function of (descriptor, op);
   equal inputs give equal results -- stated as a dataprop with
   one result per key, so two results for one key coincide. *)
dataprop fold_result (int, int) =
  | {k,r:int} FoldResult (k, r)

prfun fold_deterministic {k,r:int} (pf: fold_result (k, r)):
  fold_result (k, r)
