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
(* ATS2 borrow-state proof interface for FORGE DAG slots.
   Canonical layout/rules: isa/borrow.inc; executable mirror:
   perl/borrow_check.pl. State tags match the NASM status word:
   OWNED=0 BORROWED_SHARED=1 BORROWED_MUT=2 CONSUMED=3.
   The step dataprop has constructors ONLY for legal transitions,
   so double-mut, shared+mut aliasing, consume-while-borrowed and
   consumed re-entry are unprovable by construction; the prfuns
   below discharge those impossibilities by inversion.
   Scope: state machine only. Shared-borrow counting, generation
   tokens and capability levels are enforced in Perl/NASM. *)

datasort bstate = Owned | BorrowedShared | BorrowedMut | Consumed

datasort bop =
  | BorrowShared | BorrowMut | Release | Read | Write
  | Consume | Ring0

dataprop step (bop, bstate, bstate) =
  | StepBorrowSharedOwned (BorrowShared, Owned, BorrowedShared)
  | StepBorrowSharedAgain (BorrowShared, BorrowedShared, BorrowedShared)
  | StepBorrowMut (BorrowMut, Owned, BorrowedMut)
  | StepReleaseShared (Release, BorrowedShared, Owned)
  | StepReleaseMut (Release, BorrowedMut, Owned)
  | StepReadOwned (Read, Owned, Owned)
  | StepReadShared (Read, BorrowedShared, BorrowedShared)
  | StepReadMut (Read, BorrowedMut, BorrowedMut)
  | StepWriteMut (Write, BorrowedMut, BorrowedMut)
  | StepConsume (Consume, Owned, Consumed)
  | StepRing0 (Ring0, Owned, Consumed)

(* CONSUMED is terminal: no op leaves it (re-entry impossible,
   one inversion lemma per op). *)
prfun consumed_no_borrow_shared {s:bstate}
  (pf: step (BorrowShared, Consumed, s)): [false] unit
prfun consumed_no_borrow_mut {s:bstate}
  (pf: step (BorrowMut, Consumed, s)): [false] unit
prfun consumed_no_release {s:bstate}
  (pf: step (Release, Consumed, s)): [false] unit
prfun consumed_no_read {s:bstate}
  (pf: step (Read, Consumed, s)): [false] unit
prfun consumed_no_write {s:bstate}
  (pf: step (Write, Consumed, s)): [false] unit
prfun consumed_no_consume {s:bstate}
  (pf: step (Consume, Consumed, s)): [false] unit
prfun consumed_no_ring0 {s:bstate}
  (pf: step (Ring0, Consumed, s)): [false] unit

(* No second mutable borrow: BorrowMut has no step from BorrowedMut. *)
prfun no_double_mut {s:bstate}
  (pf: step (BorrowMut, BorrowedMut, s)): [false] unit

(* No mutable borrow over live shared borrows, and vice versa. *)
prfun no_mut_over_shared {s:bstate}
  (pf: step (BorrowMut, BorrowedShared, s)): [false] unit
prfun no_shared_over_mut {s:bstate}
  (pf: step (BorrowShared, BorrowedMut, s)): [false] unit

(* Return-before-exit: consume / ring0 only from OWNED. *)
prfun consume_only_owned {s:bstate}
  (pf: step (Consume, BorrowedMut, s)): [false] unit
prfun ring0_only_owned {s:bstate}
  (pf: step (Ring0, BorrowedShared, s)): [false] unit

(* Write requires the exclusive borrow. *)
prfun write_only_mut {s:bstate}
  (pf: step (Write, BorrowedShared, s)): [false] unit

(* Legal traces exist: shared reads, exclusive write, fold, ring0. *)
prfun trace_shared (): step (BorrowShared, Owned, BorrowedShared)
prfun trace_mut_write (): step (Write, BorrowedMut, BorrowedMut)
prfun trace_consume (): step (Consume, Owned, Consumed)
prfun trace_ring0 (): step (Ring0, Owned, Consumed)
