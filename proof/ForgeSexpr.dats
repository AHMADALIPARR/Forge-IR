// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-SnapKitty-Opaque-1.0
staload "ForgeSexpr.sats"
primplement multiply_96 () = EvalTimes (EvalLit (), EvalLit ())
primplement square_9_81 () = EvalTimes (EvalLit (), EvalLit ())
primplement equals_96 () =
  EvalEqualsTrue (EvalTimes (EvalLit (), EvalLit ()), EvalLit ())
primplement expand_preserves (pf1, pf2) =
  case+ pf1 of ExpandSquare () => pf2
