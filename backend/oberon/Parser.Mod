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

MODULE Parser;

IMPORT IR, Texts;

VAR R: Texts.Reader;
    token: ARRAY 256 OF CHAR;
    number: INTEGER;
    failed: BOOLEAN;

PROCEDURE Next;
BEGIN
  Texts.ReadString(R, token)
END Next;

PROCEDURE Expect(s: ARRAY OF CHAR);
BEGIN
  IF token # s THEN IR.Fail("unexpected IR token"); failed := TRUE ELSE Next END
END Expect;

PROCEDURE Number(VAR n: INTEGER);
(* Parses the numeric literal already held in `token`.
   The original code called Texts.ReadInt(R, n) here, but the reader is
   already positioned PAST the token (ReadString consumed it), so
   ReadInt would read the FOLLOWING token and mis-parse every number
   (e.g. the module id would read as 0 from "FUNC"). The token is the
   number; parse it in place, then advance. Out-of-range literals clamp
   to MAX/MIN(INTEGER), as in Texts.ReadInt. *)
VAR i: INTEGER; neg, ovf: BOOLEAN; lim, d: INTEGER; x: INTEGER;
BEGIN
  neg := FALSE; ovf := FALSE; x := 0; i := 0;
  IF token[0] = "-" THEN neg := TRUE; i := 1
  ELSIF token[0] = "+" THEN i := 1 END;
  IF neg THEN lim := 8 ELSE lim := 7 END;
  WHILE (token[i] >= "0") & (token[i] <= "9") DO
    d := ORD(token[i]) - ORD("0");
    IF ~ovf THEN
      IF (x < -922337203685477580) OR ((x = -922337203685477580) & (d > lim)) THEN
        ovf := TRUE
      ELSE
        x := x*10 - d
      END
    END;
    INC(i)
  END;
  IF ovf THEN
    IF neg THEN n := -9223372036854775807-1 ELSE n := 9223372036854775807 END
  ELSIF neg THEN n := x
  ELSE n := -x END;
  Next
END Number;

PROCEDURE SmallNumber(VAR n: INTEGER);
(* OBNC has no MIN/MAX/SHORT predeclared procedures. The original check
   narrowed a 64-bit LONGINT token to a 32-bit INTEGER index range; keep
   that exact 32-bit range with literal bounds now that INTEGER is 64-bit,
   so accepted/rejected inputs are unchanged. *)
VAR x: INTEGER;
BEGIN
  Number(x);
  IF (x < -2147483648) OR (x > 2147483647) THEN
    IR.Fail("integer outside Oberon index range"); failed := TRUE
  ELSE n := x END
END SmallNumber;

PROCEDURE Parse*(VAR text: Texts.Text; VAR m: IR.Module);
VAR id, argc, regc, op, dst, a, b: INTEGER;
    imm: INTEGER;
    f: IR.Function;
BEGIN
  IR.Init(m); failed := FALSE;
  Texts.OpenReader(R, text, 0);
  Next;
  Expect("FORGE-IR");
  IF token # "1" THEN IR.Fail("unsupported FORGE IR version"); failed := TRUE ELSE Next END;
  Expect("MODULE"); SmallNumber(m.id);
  WHILE (token = "FUNC") & ~failed DO
    Next; SmallNumber(id); SmallNumber(argc); SmallNumber(regc);
    IR.AddFunction(m, id, argc, regc);
    IF IR.error THEN failed := TRUE ELSE f := m.funcs[m.count-1] END;
    WHILE (token # "ENDFUNC") & (token # "") & ~failed DO
      IF token = "CONST" THEN
        op := IR.Const; Next; SmallNumber(dst); Number(imm);
        IR.AddInstruction(f, op, dst, 0, 0, imm)
      ELSIF token = "MOVE" THEN
        op := IR.Move; Next; SmallNumber(dst); SmallNumber(a);
        IR.AddInstruction(f, op, dst, a, 0, 0)
      ELSIF token = "ADD" THEN
        op := IR.Add; Next; SmallNumber(dst); SmallNumber(a); SmallNumber(b);
        IR.AddInstruction(f, op, dst, a, b, 0)
      ELSIF token = "SUB" THEN
        op := IR.Sub; Next; SmallNumber(dst); SmallNumber(a); SmallNumber(b);
        IR.AddInstruction(f, op, dst, a, b, 0)
      ELSIF token = "MUL" THEN
        op := IR.Mul; Next; SmallNumber(dst); SmallNumber(a); SmallNumber(b);
        IR.AddInstruction(f, op, dst, a, b, 0)
      ELSIF token = "RETURN" THEN
        op := IR.Return; Next; SmallNumber(a);
        IR.AddInstruction(f, op, 0, a, 0, 0)
      ELSE
        IR.Fail("unknown IR instruction"); failed := TRUE
      END
    END;
    IF ~failed THEN
      Expect("ENDFUNC");
      m.funcs[m.count-1] := f;
      IR.ValidateFunction(m.funcs[m.count-1])
    END
  END;
  Expect("ENDMODULE");
  IF token # "" THEN IR.Fail("trailing IR data") END;
  IR.Validate(m)
END Parse;

END Parser.
