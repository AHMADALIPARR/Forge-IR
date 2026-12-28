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

MODULE X64;

IMPORT IR, Texts;

VAR W: Texts.Writer;

PROCEDURE Put(s: ARRAY OF CHAR);
BEGIN
  Texts.WriteString(W, s)
END Put;

PROCEDURE NL;
(* Oberon string literals have no escapes: the original Put("\n") emits
   a literal backslash followed by "n". Emit a real line feed (0AX). *)
BEGIN
  Texts.Write(W, 0AX)
END NL;

PROCEDURE Int(n: INTEGER);
BEGIN
  Texts.WriteInt(W, n, 0)
END Int;

PROCEDURE Long(n: INTEGER);
(* Decimal rendering of a 64-bit immediate.
   OBNC's OBNC_DIV macro overflows for dividends near MIN(INTEGER):
   it computes (x - MOD(x,10))/10, and x - MOD underflows when
   x < MIN+10 (e.g. x = -9223372036854775807 gives +922337203685477580
   instead of -922337203685477581), so DIV/MOD must never be applied to
   a large negative value. Extract digits from the positive magnitude
   instead (DIV/MOD on x > 0 are exact and overflow-free), and emit
   MIN(INTEGER) as a literal: its magnitude is not representable.
   The earlier floor-DIV form of this procedure is therefore replaced,
   not just adjusted. *)
VAR x: INTEGER; digits: ARRAY 32 OF CHAR; count, d: INTEGER;
BEGIN
  IF n = -9223372036854775807-1 THEN
    Put("-9223372036854775808")
  ELSE
    IF n < 0 THEN Put("-"); x := -n ELSE x := n END;
    count := 0;
    REPEAT
      d := x MOD 10;
      digits[count] := CHR(ORD("0") + d);
      INC(count);
      x := x DIV 10
    UNTIL x = 0;
    WHILE count > 0 DO
      DEC(count); Texts.Write(W, digits[count])
    END
  END
END Long;

PROCEDURE Slot(r: INTEGER);
BEGIN
  Put("[rbp-"); Int((r+1)*8); Put("]")
END Slot;

PROCEDURE EmitInstruction(x: IR.Instruction; functionId: INTEGER);
BEGIN
  (* OBNC has no ELSE clause in CASE; IF chain over the same disjoint
     opcode tests as the original CASE. *)
  IF x.op = IR.Const THEN
    Put("    mov rax, "); Long(x.imm); NL;
    Put("    mov "); Slot(x.dst); Put(", rax"); NL
  ELSIF x.op = IR.Move THEN
    Put("    mov rax, "); Slot(x.a); NL;
    Put("    mov "); Slot(x.dst); Put(", rax"); NL
  ELSIF x.op = IR.Add THEN
    Put("    mov rax, "); Slot(x.a); NL;
    Put("    add rax, "); Slot(x.b); NL;
    Put("    jo .Lforge_overflow_"); Int(functionId); NL;
    Put("    mov "); Slot(x.dst); Put(", rax"); NL
  ELSIF x.op = IR.Sub THEN
    Put("    mov rax, "); Slot(x.a); NL;
    Put("    sub rax, "); Slot(x.b); NL;
    Put("    jo .Lforge_overflow_"); Int(functionId); NL;
    Put("    mov "); Slot(x.dst); Put(", rax"); NL
  ELSIF x.op = IR.Mul THEN
    Put("    mov rax, "); Slot(x.a); NL;
    Put("    imul rax, "); Slot(x.b); NL;
    Put("    jo .Lforge_overflow_"); Int(functionId); NL;
    Put("    mov "); Slot(x.dst); Put(", rax"); NL
  ELSIF x.op = IR.Return THEN
    Put("    mov rax, "); Slot(x.a); NL;
    Put("    leave"); NL; Put("    ret"); NL
  ELSE
    IR.Fail("unsupported x86-64 opcode")
  END
END EmitInstruction;

PROCEDURE EmitFunction(f: IR.Function);
VAR i, frame: INTEGER;
BEGIN
  frame := ((f.regc*8 + 15) DIV 16)*16;
  Put("global forge_fn_"); Int(f.id); NL; Put("forge_fn_"); Int(f.id); Put(":"); NL;
  Put("    push rbp"); NL; Put("    mov rbp, rsp"); NL;
  IF frame > 0 THEN Put("    sub rsp, "); Int(frame); NL END;
  FOR i := 0 TO f.count-1 DO EmitInstruction(f.code[i], f.id) END;
  Put(".Lforge_overflow_"); Int(f.id); Put(":"); NL;
  Put("    mov eax, 70"); NL; Put("    leave"); NL; Put("    ret"); NL
END EmitFunction;

PROCEDURE Emit*(VAR m: IR.Module; VAR out: Texts.Text);
VAR i: INTEGER;
BEGIN
  Texts.OpenWriter(W);
  Put("default rel"); NL; Put("section .text"); NL;
  Put("global main"); NL; Put("main:"); NL;
  Put("    push rbp"); NL; Put("    mov rbp, rsp"); NL;
  Put("    call forge_fn_0"); NL; Put("    leave"); NL; Put("    ret"); NL; NL;
  FOR i := 0 TO m.count-1 DO
    EmitFunction(m.funcs[i]);
    (* Blank line between functions only, matching the C adapter
       (tools/ir_x64.c: `if (fi + 1 < m->count) fprintf(out, "\n")`);
       the original unconditionally emitted one after every function,
       leaving a trailing blank line. Assembly semantics are identical
       either way. *)
    IF i < m.count-1 THEN NL END
  END;
  Texts.CloseWriter(W);
  Texts.Append(out, W.buf)
END Emit;

END X64.
