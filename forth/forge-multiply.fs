\ forge-multiply.fs -- Gforth engine for FORGE-IR v1, multiply fixture.
\
\ Grounded in the repo, not invented:
\ - spec/forge-core-v1.txt and spec/kernel.ir: canonical IR v1 is
\   FORGE-IR 1 / MODULE <id> / FUNC <id> <argc> <regc> /
\   CONST / MOVE / ADD / SUB / MUL / RETURN / ENDFUNC / ENDMODULE.
\   Values are signed 64-bit, arithmetic is checked, RETURN is final,
\   register IDs are zero-based.
\ - tests/fixtures/multiply.fir (the only positive fixture):
\     FORGE-IR 1
\     MODULE 1
\     FUNC 0 0 3
\     CONST 0 12
\     CONST 1 8
\     MUL 2 0 1
\     RETURN 2
\     ENDFUNC
\     ENDMODULE
\   Expected result: 96 (12 * 8), from tests/fixtures/multiply.forge.
\
\ Registers are a 256-cell array, matching the 256-register limit in
\ tools/ir_x64.c. Words take their operands in IR field order.
\ Run: gforth forge-multiply.fs   (prints 96, exits 0)

256 CELLS CONSTANT REGS-SIZE
CREATE REGS  REGS-SIZE ALLOT
REGS REGS-SIZE ERASE

\ IR opcode names CONST and MOVE collide with Gforth built-ins;
\ silencing the "redefined" warnings, which are expected here.
warnings off

: REG@ ( n -- x )  CELLS REGS + @ ;
: REG! ( x n -- )  CELLS REGS + ! ;

\ CONST ( imm dst -- )  -- CONST <dst> <imm> in IR order on the stack
: CONST ( imm dst -- )  REG! ;

\ MOVE ( dst src -- )
: MOVE ( dst src -- )  REG@ SWAP REG! ;

\ ADD ( dst lhs rhs -- )  -- regs[dst] := regs[lhs] + regs[rhs]
: ADD ( dst lhs rhs -- )  >R REG@ R> REG@ + SWAP REG! ;

\ SUB ( dst lhs rhs -- )  -- regs[dst] := regs[lhs] - regs[rhs]
: SUB ( dst lhs rhs -- )  >R REG@ R> REG@ - SWAP REG! ;

\ MUL ( dst lhs rhs -- )  -- regs[dst] := regs[lhs] * regs[rhs]
: MUL ( dst lhs rhs -- )  >R REG@ R> REG@ * SWAP REG! ;

\ RETURN ( src -- )  -- print the RETURN value, as the C --run mode does
: RETURN ( src -- )  REG@ . CR ;

\ The multiply fixture: CONST 0 12, CONST 1 8, MUL 2 0 1, RETURN 2
12 0 CONST
8 1 CONST
2 0 1 MUL
2 RETURN

BYE
