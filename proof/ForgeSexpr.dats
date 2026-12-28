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
staload "ForgeSexpr.sats"
primplement multiply_96 () = EvalTimes (EvalLit (), EvalLit ())
primplement square_9_81 () = EvalTimes (EvalLit (), EvalLit ())
primplement equals_96 () =
  EvalEqualsTrue (EvalTimes (EvalLit (), EvalLit ()), EvalLit ())
primplement expand_preserves (pf1, pf2) =
  case+ pf1 of ExpandSquare () => pf2
