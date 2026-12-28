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
staload "ForgeArray.sats"

// Impossibility lemmas by inversion: each =/=> clause names a
// constructor whose indices cannot match the lemma; patscc checks
// every clause is dead. No praxi / axiom anywhere in this file.
primplement no_mut_mut_overlap (pf) =
  case+ pf of
  | LegalSharedShared () =/=> ()
  | LegalSharedDisjoint () =/=> ()
  | LegalMutDisjoint () =/=> ()
  | LegalMutSharedDisjoint () =/=> ()
  | LegalSharedMutDisjoint () =/=> ()
  | LegalOwnedAny () =/=> ()
  | LegalAnyOwned () =/=> ()
primplement no_mut_shared_overlap (pf) =
  case+ pf of
  | LegalSharedShared () =/=> ()
  | LegalSharedDisjoint () =/=> ()
  | LegalMutDisjoint () =/=> ()
  | LegalMutSharedDisjoint () =/=> ()
  | LegalSharedMutDisjoint () =/=> ()
  | LegalOwnedAny () =/=> ()
  | LegalAnyOwned () =/=> ()
primplement no_shared_mut_overlap (pf) =
  case+ pf of
  | LegalSharedShared () =/=> ()
  | LegalSharedDisjoint () =/=> ()
  | LegalMutDisjoint () =/=> ()
  | LegalMutSharedDisjoint () =/=> ()
  | LegalSharedMutDisjoint () =/=> ()
  | LegalOwnedAny () =/=> ()
  | LegalAnyOwned () =/=> ()

primplement shared_overlap_ok () = LegalSharedShared ()
primplement disjoint_mut_ok () = LegalMutDisjoint ()

primplement no_stale_memo (pf) =
  case+ pf of | MemoHit () =/=> ()
primplement memo_same_gen () = MemoHit ()

primplement no_memo_impure (pf) =
  case+ pf of | MemoizablePure () =/=> ()
primplement pure_ok () = MemoizablePure ()

primplement transpose_mode_involution () = ()
primplement reverse_mode_involution () = ()
primplement reverse_offset_involution () = ()

primplement index_in_bounds () = ()
primplement view_len_preserved () = ()
primplement span_in_capacity () = ()

primplement no_consume_shared (pf) =
  case+ pf of | ConsumeOwned () =/=> ()
primplement no_consume_mut (pf) =
  case+ pf of | ConsumeOwned () =/=> ()
primplement no_consume_consumed (pf) =
  case+ pf of | ConsumeOwned () =/=> ()
primplement consume_bumps_gen () = ConsumeOwned ()

primplement fold_deterministic (pf) = pf
