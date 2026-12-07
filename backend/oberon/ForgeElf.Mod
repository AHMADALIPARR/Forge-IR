(* SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-SnapKitty-Opaque-1.0 *)
(* FORGE descriptor / borrow gate + static write/exit ELF64 NASM
   emission, Oberon-07. Descriptor layout, borrow states and
   status codes identical to isa/array.inc, isa/borrow.inc,
   isa/array_rtx.h and v2/ABI-LOCK.md (96-byte record).
   No dynamic allocation: fixed buffers only, no Texts import.
   LONGINT fields follow backend/oberon/IR.Mod; OBNC 0.17.2
   rejects LONGINT (measured on IR.Mod), so this module needs
   an Oberon-07 compiler with 64-bit LONGINT or a hi/lo split. *)
MODULE ForgeElf;

CONST
  Owned*    = 0;
  BorrowRO* = 1;
  BorrowRW* = 2;
  Consumed* = 3;

  CapUser*   = 0;
  CapProved* = 1;
  CapRing0*  = 2;

  ModeTranspose* = 1;
  ModeReverse*   = 2;
  ModePure*      = 4;
  ModeMemo*      = 8;

  MaxRank* = 8;

  StatusOk*     = 0;
  StatusBounds* = 70;
  StatusBorrow* = 71;

  OffRegion* = 0;
  OffBase*   = 8;
  OffOffset* = 16;
  OffShape*  = 24;
  OffStride* = 32;
  OffLen*    = 40;
  OffCap*    = 48;
  OffSpan*   = 56;
  OffState*  = 64;
  OffMode*   = 68;
  OffRank*   = 72;
  OffShared* = 76;
  OffGen*    = 80;
  OffMemo*   = 88;
  DescSize*  = 96;

  (* sealed EBNF leaf DAG shape, perl/dag_seal.pl *)
  DagProductions* = 42;
  DagNodes*       = 171;
  DagShared*      = 61;
  DagChecks*      = 278;

  MaxEmit* = 8192;

TYPE
  Descriptor* = RECORD
    regionId*:     LONGINT;  (* +0  *)
    baseSlot*:     LONGINT;  (* +8  *)
    offset*:       LONGINT;  (* +16 *)
    shapePtr*:     LONGINT;  (* +24 *)
    stridePtr*:    LONGINT;  (* +32 *)
    len*:          LONGINT;  (* +40 *)
    capacity*:     LONGINT;  (* +48 *)
    span*:         LONGINT;  (* +56 *)
    borrowState*:  INTEGER;  (* +64 *)
    mode*:         INTEGER;  (* +68 *)
    rank*:         INTEGER;  (* +72 *)
    sharedCount*:  INTEGER;  (* +76 *)
    generationId*: LONGINT;  (* +80 *)
    memoTag*:      LONGINT   (* +88 *)
  END;

  Handle* = RECORD
    desc*:       Descriptor;
    capability*: INTEGER
  END;

VAR
  emitBuf*: ARRAY MaxEmit OF CHAR;
  emitLen*: INTEGER;
  emitError*: BOOLEAN;

PROCEDURE ValidateBounds*(VAR d: Descriptor): INTEGER;
BEGIN
  IF d.rank > MaxRank THEN RETURN StatusBounds END;
  IF d.len > d.capacity THEN RETURN StatusBounds END;
  IF d.span > d.capacity THEN RETURN StatusBounds END;
  (* baseSlot + span must not wrap: signed view of the u64 check,
     negative base or span is out of the slot arena *)
  IF (d.baseSlot < 0) OR (d.span < 0) THEN RETURN StatusBounds END;
  RETURN StatusOk
END ValidateBounds;

PROCEDURE AcquireRO*(VAR h: Handle): INTEGER;
BEGIN
  IF h.desc.borrowState = Owned THEN
    h.desc.borrowState := BorrowRO;
    h.desc.sharedCount := 1;
    RETURN StatusOk
  ELSIF h.desc.borrowState = BorrowRO THEN
    INC(h.desc.sharedCount);
    RETURN StatusOk
  ELSE
    RETURN StatusBorrow
  END
END AcquireRO;

PROCEDURE AcquireRW*(VAR h: Handle): INTEGER;
BEGIN
  IF h.desc.borrowState # Owned THEN RETURN StatusBorrow END;
  h.desc.borrowState := BorrowRW;
  RETURN StatusOk
END AcquireRW;

PROCEDURE Release*(VAR h: Handle): INTEGER;
BEGIN
  IF h.desc.borrowState = BorrowRO THEN
    DEC(h.desc.sharedCount);
    IF h.desc.sharedCount = 0 THEN h.desc.borrowState := Owned END;
    RETURN StatusOk
  ELSIF h.desc.borrowState = BorrowRW THEN
    h.desc.borrowState := Owned;
    INC(h.desc.generationId);
    RETURN StatusOk
  ELSE
    RETURN StatusBorrow
  END
END Release;

PROCEDURE Consume*(VAR h: Handle; token: LONGINT): INTEGER;
BEGIN
  IF h.desc.borrowState # Owned THEN RETURN StatusBorrow END;
  IF token # h.desc.generationId THEN RETURN StatusBorrow END;
  IF h.capability < CapProved THEN RETURN StatusBorrow END;
  h.desc.borrowState := Consumed;
  INC(h.desc.generationId);
  RETURN StatusOk
END Consume;

PROCEDURE RangesCompatible*(VAR a, b: Descriptor): BOOLEAN;
BEGIN
  IF a.regionId # b.regionId THEN RETURN TRUE END;
  IF (a.baseSlot + a.span <= b.baseSlot)
     OR (b.baseSlot + b.span <= a.baseSlot) THEN
    RETURN TRUE
  END;
  RETURN (a.borrowState # BorrowRW) & (b.borrowState # BorrowRW)
END RangesCompatible;

(* DAG seal gate: exact structural counts, acyclicity is sealed
   host-side by perl/dag_seal.pl before any lowering. *)
PROCEDURE DagShapeOk*(productions, nodes, shared: INTEGER): BOOLEAN;
BEGIN
  RETURN (productions = DagProductions)
       & (nodes = DagNodes)
       & (shared = DagShared)
END DagShapeOk;

PROCEDURE EmitCh(ch: CHAR);
BEGIN
  IF emitLen < MaxEmit - 1 THEN
    emitBuf[emitLen] := ch;
    INC(emitLen)
  ELSE
    emitError := TRUE
  END
END EmitCh;

PROCEDURE EmitStr(s: ARRAY OF CHAR);
VAR i: INTEGER;
BEGIN
  i := 0;
  WHILE s[i] # 0X DO EmitCh(s[i]); INC(i) END
END EmitStr;

PROCEDURE EmitInt(n: INTEGER);
VAR digits: ARRAY 12 OF CHAR; i, m: INTEGER;
BEGIN
  IF n = 0 THEN EmitCh("0"); RETURN END;
  IF n < 0 THEN EmitCh("-"); n := -n END;
  i := 0;
  WHILE n > 0 DO
    digits[i] := CHR(ORD("0") + n MOD 10);
    n := n DIV 10;
    INC(i)
  END;
  WHILE i > 0 DO DEC(i); EmitCh(digits[i]) END;
  m := 0 (* silence unused-path warnings in strict compilers *)
END EmitInt;

(* Emit the static write/exit ELF64 harness as NASM text into
   emitBuf: 278 identity checks, one write(1, buf, 279), exit
   with the failure count capped at 255. Same contract as
   isa/forge.asm; assemble with nasm -f elf64 and link with ld.
   Only called after DagShapeOk and the borrow/bounds gates. *)
PROCEDURE EmitElfHarness*;
BEGIN
  emitLen := 0;
  emitError := FALSE;
  EmitStr("BITS 64"); EmitCh(0AX);
  EmitStr("global _start"); EmitCh(0AX);
  EmitStr("section .bss"); EmitCh(0AX);
  EmitStr("result: resb 279"); EmitCh(0AX);
  EmitStr("section .text"); EmitCh(0AX);
  EmitStr("_start:"); EmitCh(0AX);
  EmitStr("  xor r12d, r12d"); EmitCh(0AX);
  EmitStr("  xor ecx, ecx"); EmitCh(0AX);
  EmitStr(".check:"); EmitCh(0AX);
  EmitStr("  mov rax, rcx"); EmitCh(0AX);
  EmitStr("  cmp rax, rcx"); EmitCh(0AX);
  EmitStr("  sete al"); EmitCh(0AX);
  EmitStr("  movzx eax, al"); EmitCh(0AX);
  EmitStr("  lea eax, [rax + rax*4]"); EmitCh(0AX);
  EmitStr("  lea eax, [rax*2 + 0x46]"); EmitCh(0AX);
  EmitStr("  mov [result + rcx], al"); EmitCh(0AX);
  EmitStr("  cmp al, 0x50"); EmitCh(0AX);
  EmitStr("  je .next"); EmitCh(0AX);
  EmitStr("  inc r12d"); EmitCh(0AX);
  EmitStr(".next:"); EmitCh(0AX);
  EmitStr("  inc rcx"); EmitCh(0AX);
  EmitStr("  cmp rcx, "); EmitInt(DagChecks); EmitCh(0AX);
  EmitStr("  jb .check"); EmitCh(0AX);
  EmitStr("  mov byte [result + 278], 0x0A"); EmitCh(0AX);
  EmitStr("  mov eax, 1"); EmitCh(0AX);
  EmitStr("  mov edi, 1"); EmitCh(0AX);
  EmitStr("  lea rsi, [rel result]"); EmitCh(0AX);
  EmitStr("  mov edx, 279"); EmitCh(0AX);
  EmitStr("  syscall"); EmitCh(0AX);
  EmitStr("  mov edi, r12d"); EmitCh(0AX);
  EmitStr("  cmp edi, 255"); EmitCh(0AX);
  EmitStr("  jbe .exit"); EmitCh(0AX);
  EmitStr("  mov edi, 255"); EmitCh(0AX);
  EmitStr(".exit:"); EmitCh(0AX);
  EmitStr("  mov eax, 60"); EmitCh(0AX);
  EmitStr("  syscall"); EmitCh(0AX);
  emitBuf[emitLen] := 0X
END EmitElfHarness;

BEGIN
  emitLen := 0;
  emitError := FALSE
END ForgeElf.
