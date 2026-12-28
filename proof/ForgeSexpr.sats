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
(* ATS2 S-proof interface for FORGE S-expression semantics.
   Mirrors perl/forge_sexpr.pl: lit/ref/result, arithmetic, comparison,
   macro expansion by substitution. Evaluation is a dataprop relation;
   multiply_96 is a proof term, not an axiom. *)

datasort expr =
  | Lit of int
  | Ref of int
  | Result
  | Plus of (expr, expr)
  | Minus of (expr, expr)
  | Times of (expr, expr)
  | Equals of (expr, expr)
  | LessThan of (expr, expr)

(* Environment lookup and result slot are abstract relations supplied
   by the runtime binding; arithmetic rules are exact on int indices. *)
absprop lookup (int, int)
absprop result_is (int)

dataprop eval (expr, int) =
  | {n:int} EvalLit (Lit n, n)
  | {i,v:int} EvalRef (Ref i, v) of lookup (i, v)
  | {v:int} EvalResult (Result, v) of result_is (v)
  | {e1,e2:expr} {a,b:int}
      EvalPlus (Plus (e1, e2), a + b) of (eval (e1, a), eval (e2, b))
  | {e1,e2:expr} {a,b:int}
      EvalMinus (Minus (e1, e2), a - b) of (eval (e1, a), eval (e2, b))
  | {e1,e2:expr} {a,b:int}
      EvalTimes (Times (e1, e2), a * b) of (eval (e1, a), eval (e2, b))
  | {e1,e2:expr} {a:int}
      EvalEqualsTrue (Equals (e1, e2), 1) of (eval (e1, a), eval (e2, a))
  | {e1,e2:expr} {a,b:int | a < b}
      EvalLessThanTrue (LessThan (e1, e2), 1) of (eval (e1, a), eval (e2, b))

(* Macro expansion: (square x) expands to (times x x) by substitution.
   Expansion preserves evaluation. *)
dataprop expands (expr, expr) =
  | {e:expr} ExpandSquare (Times (e, e), Times (e, e))

prfun expand_preserves {e1,e2:expr} {v:int}
  (pf1: expands (e1, e2), pf2: eval (e2, v)): eval (e1, v)

(* The multiply fixture: 12 * 8 = 96, by proof term. *)
prfun multiply_96 (): eval (Times (Lit 12, Lit 8), 96)

prfun square_9_81 (): eval (Times (Lit 9, Lit 9), 81)

prfun equals_96 (): eval (Equals (Times (Lit 12, Lit 8), Lit 96), 1)
