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

// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-SnapKitty-Opaque-1.0
staload "ForgeBorrow.sats"

// Impossibility lemmas by inversion: each =/=> clause names a step
// constructor whose indices cannot match the lemma; patscc checks
// every clause is dead. No praxi / axiom anywhere in this file.
primplement consumed_no_borrow_shared (pf) =
  case+ pf of
  | StepBorrowSharedOwned () =/=> ()
  | StepBorrowSharedAgain () =/=> ()
primplement consumed_no_borrow_mut (pf) =
  case+ pf of | StepBorrowMut () =/=> ()
primplement consumed_no_release (pf) =
  case+ pf of
  | StepReleaseShared () =/=> ()
  | StepReleaseMut () =/=> ()
primplement consumed_no_read (pf) =
  case+ pf of
  | StepReadOwned () =/=> ()
  | StepReadShared () =/=> ()
  | StepReadMut () =/=> ()
primplement consumed_no_write (pf) =
  case+ pf of | StepWriteMut () =/=> ()
primplement consumed_no_consume (pf) =
  case+ pf of | StepConsume () =/=> ()
primplement consumed_no_ring0 (pf) =
  case+ pf of | StepRing0 () =/=> ()
primplement no_double_mut (pf) =
  case+ pf of | StepBorrowMut () =/=> ()
primplement no_mut_over_shared (pf) =
  case+ pf of | StepBorrowMut () =/=> ()
primplement no_shared_over_mut (pf) =
  case+ pf of
  | StepBorrowSharedOwned () =/=> ()
  | StepBorrowSharedAgain () =/=> ()
primplement consume_only_owned (pf) =
  case+ pf of | StepConsume () =/=> ()
primplement ring0_only_owned (pf) =
  case+ pf of | StepRing0 () =/=> ()
primplement write_only_mut (pf) =
  case+ pf of | StepWriteMut () =/=> ()

primplement trace_shared () = StepBorrowSharedOwned ()
primplement trace_mut_write () = StepWriteMut ()
primplement trace_consume () = StepConsume ()
primplement trace_ring0 () = StepRing0 ()
