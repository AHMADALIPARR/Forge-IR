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
MODULE Main;
(* Entry point for the Oberon-07 backend under OBNC: Main <source.fir> <out.asm>.
   Exit 0 on success; on usage error or IR failure it prints a message and
   traps via ASSERT (OBNC has no HALT; a trap exits 1). *)

IMPORT Driver, IR, Out, extArgs;

VAR src, dst: ARRAY 1024 OF CHAR; res: INTEGER;

BEGIN
  IF extArgs.count # 2 THEN
    Out.String("usage: Main <source.fir> <out.asm>"); Out.Ln;
    ASSERT(FALSE)
  END;
  extArgs.Get(0, src, res);
  extArgs.Get(1, dst, res);
  Driver.Compile(src, dst);
  IF IR.error THEN
    Out.String("error: "); Out.String(IR.message); Out.Ln;
    ASSERT(FALSE)
  END
END Main.
