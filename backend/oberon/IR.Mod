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

MODULE IR;

CONST
  MaxFunctions* = 64;
  MaxInstructions* = 4096;
  MaxRegisters* = 256;
  Const* = 1;
  Move* = 2;
  Add* = 3;
  Sub* = 4;
  Mul* = 5;
  Return* = 6;

TYPE
  Instruction* = RECORD
    op*: INTEGER;
    dst*, a*, b*: INTEGER;
    imm*: INTEGER
  END;
  Function* = RECORD
    id*, argc*, regc*, count*: INTEGER;
    code*: ARRAY MaxInstructions OF Instruction
  END;
  Module* = RECORD
    id*, count*: INTEGER;
    funcs*: ARRAY MaxFunctions OF Function
  END;

VAR
  error*: BOOLEAN;
  message*: ARRAY 128 OF CHAR;

PROCEDURE Fail*(msg: ARRAY OF CHAR);
(* OBNC has no predeclared COPY; copy by hand. Truncates (instead of
   trapping) only if a message reached 127 chars; no message here does. *)
VAR i: INTEGER;
BEGIN
  error := TRUE;
  i := 0;
  WHILE (i < LEN(message)-1) & (msg[i] # 0X) DO
    message[i] := msg[i]; INC(i)
  END;
  message[i] := 0X
END Fail;

PROCEDURE Init*(VAR m: Module);
BEGIN
  error := FALSE;
  message := "";
  m.id := -1;
  m.count := 0
END Init;

PROCEDURE AddFunction*(VAR m: Module; id, argc, regc: INTEGER);
VAR f: Function;
BEGIN
  (* OBNC allows RETURN only as the last statement of a procedure, so the
     original early returns are restructured as an ELSIF chain; the order
     of checks and the first failure reported are unchanged. *)
  IF ~error THEN
    IF m.count >= MaxFunctions THEN Fail("function capacity exceeded")
    ELSIF id < 0 THEN Fail("negative function ID")
    ELSIF (argc < 0) OR (regc < argc) OR (regc < 1) OR (regc > MaxRegisters) THEN
      Fail("invalid function register declaration")
    ELSIF (m.count > 0) & (id <= m.funcs[m.count-1].id) THEN
      Fail("function IDs must be ascending")
    ELSE
      f.id := id; f.argc := argc; f.regc := regc; f.count := 0;
      m.funcs[m.count] := f;
      INC(m.count)
    END
  END
END AddFunction;

PROCEDURE AddInstruction*(VAR f: Function; op, dst, a, b: INTEGER; imm: INTEGER);
VAR x: Instruction;
BEGIN
  IF ~error THEN
    IF f.count >= MaxInstructions THEN Fail("instruction capacity exceeded")
    ELSE
      x.op := op; x.dst := dst; x.a := a; x.b := b; x.imm := imm;
      f.code[f.count] := x;
      INC(f.count)
    END
  END
END AddInstruction;

PROCEDURE ValidateFunction*(VAR f: Function);
VAR i: INTEGER; x: Instruction;
BEGIN
  (* Same early-return restructure as AddFunction: no RETURN mid-procedure. *)
  IF ~error THEN
    IF f.count = 0 THEN Fail("empty function")
    ELSE
      FOR i := 0 TO f.count-1 DO
        x := f.code[i];
        (* OBNC has no ELSE clause in CASE, so this is an IF chain; the
           arms are the same disjoint opcode tests as the original CASE. *)
        IF x.op = Const THEN
          IF (x.dst < 0) OR (x.dst >= f.regc) THEN Fail("CONST destination out of range") END
        ELSIF x.op = Move THEN
          IF (x.dst < 0) OR (x.dst >= f.regc) OR (x.a < 0) OR (x.a >= f.regc) THEN Fail("MOVE register out of range") END
        ELSIF (x.op = Add) OR (x.op = Sub) OR (x.op = Mul) THEN
          IF (x.dst < 0) OR (x.dst >= f.regc) OR (x.a < 0) OR (x.a >= f.regc) OR (x.b < 0) OR (x.b >= f.regc) THEN Fail("arithmetic register out of range") END
        ELSIF x.op = Return THEN
          IF (x.a < 0) OR (x.a >= f.regc) THEN Fail("RETURN register out of range") END;
          IF i # f.count-1 THEN Fail("RETURN must be final instruction") END
        ELSE
          Fail("unknown opcode")
        END
      END;
      IF f.code[f.count-1].op # Return THEN Fail("function missing RETURN") END
    END
  END
END ValidateFunction;

PROCEDURE Validate*(VAR m: Module);
VAR i: INTEGER;
BEGIN
  IF m.id < 0 THEN Fail("invalid module ID") END;
  IF m.count # 1 THEN Fail("IR v1 requires exactly one entry function") END;
  IF (m.funcs[0].id # 0) OR (m.funcs[0].argc # 0) THEN
    Fail("IR v1 requires zero-argument entry function ID 0")
  END;
  FOR i := 0 TO m.count-1 DO ValidateFunction(m.funcs[i]) END
END Validate;

END IR.
