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

MODULE Driver;

IMPORT IR, Parser, X64, Texts;

VAR source, assembly: Texts.Text;
    m: IR.Module;
(* m is module-level, not a local of Compile: one IR.Module is
   ~10 MB (64 functions x 4096 instructions), which would overflow the
   default 8 MB stack as a local. Compile is not reentrant; Parser
   re-initialises m via IR.Init on every call, so this changes no
   observable behaviour. *)

PROCEDURE Compile*(sourceName, assemblyName: ARRAY OF CHAR);
BEGIN
  Texts.Load(sourceName, source);
  Parser.Parse(source, m);
  IF ~IR.error THEN
    X64.Emit(m, assembly);
    Texts.Store(assemblyName, assembly)
  END
END Compile;

END Driver.
