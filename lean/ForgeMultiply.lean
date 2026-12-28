/-
  ForgeMultiply.lean — Lean 4 engine for FORGE-IR v1, multiply fixture.

  Grounded in the repo, not invented:
  - spec/forge-core-v1.txt and spec/kernel.ir: canonical IR v1 is
    FORGE-IR 1 / MODULE <id> / FUNC <id> <argc> <regc> /
    CONST / MOVE / ADD / SUB / MUL / RETURN / ENDFUNC / ENDMODULE.
    Values are signed 64-bit, arithmetic is checked, RETURN is final,
    register IDs are zero-based.
  - tests/fixtures/multiply.fir (the only positive fixture):
      FORGE-IR 1
      MODULE 1
      FUNC 0 0 3
      CONST 0 12
      CONST 1 8
      MUL 2 0 1
      RETURN 2
      ENDFUNC
      ENDMODULE
    Expected result: 96 (12 * 8), from tests/fixtures/multiply.forge.

  Plain `lean`, no Mathlib, no lakefile. No `sorry`, `axiom`, or `admit`.
  Registers are modelled as `Nat -> Int`, initially all 0, updated with
  `upd` below. `Int` is used for the register values here (the
  fixture values 12, 8, 96 are far inside Int64 range); overflow
  checking is the C / Oberon backend's job, not re-proved here.
-/

/-- The six IR v1 instructions, with the field order of spec/kernel.ir. -/
inductive Instr where
  | const : Nat -> Int -> Instr
  | move : Nat -> Nat -> Instr
  | add : Nat -> Nat -> Nat -> Instr
  | sub : Nat -> Nat -> Nat -> Instr
  | mul : Nat -> Nat -> Nat -> Instr
  | ret : Nat -> Instr
  deriving DecidableEq, Repr

/-- A register file: register index -> value, default 0. -/
abbrev Regs := Nat -> Int

/-- The all-zero register file. -/
def regs0 : Regs := fun _ => 0

/-- Update register `i` to `v`, leaving all others unchanged. -/
def upd (f : Regs) (i : Nat) (v : Int) : Regs :=
  fun j => if j = i then v else f j

/--
  Run a list of IR instructions. Returns `some result` on `RETURN`,
  `none` if the program runs out of instructions without returning.
  This is a direct structural interpreter for the six v1 opcodes.
-/
def run : List Instr -> Regs -> Option Int
  | [], _ => none
  | .const dst imm :: rest, regs =>
      run rest (upd regs dst imm)
  | .move dst src :: rest, regs =>
      run rest (upd regs dst (regs src))
  | .add dst lhs rhs :: rest, regs =>
      run rest (upd regs dst (regs lhs + regs rhs))
  | .sub dst lhs rhs :: rest, regs =>
      run rest (upd regs dst (regs lhs - regs rhs))
  | .mul dst lhs rhs :: rest, regs =>
      run rest (upd regs dst (regs lhs * regs rhs))
  | .ret src :: _, regs => some (regs src)

/-- The multiply fixture, exactly as in tests/fixtures/multiply.fir. -/
def multiplyProg : List Instr :=
  [.const 0 12, .const 1 8, .mul 2 0 1, .ret 2]

#eval run multiplyProg regs0

/-- The fixture evaluates to 96. -/
theorem multiply_eval : run multiplyProg regs0 = some 96 := by
  rfl

#print axioms multiply_eval

/-- The same fact at the arithmetic level. -/
theorem multiply_fixture : 12 * 8 = 96 := by
  decide

#print axioms multiply_fixture

/--
  General form: for any `a b`, the same program shape returns `a * b`.
  This is the soundness statement for the MUL step, proved by `rfl`
  because `upd` computes on the literal register indices.
-/
theorem run_mul_general (a b : Int) :
    run [.const 0 a, .const 1 b, .mul 2 0 1, .ret 2] regs0 = some (a * b) := by
  rfl

#print axioms run_mul_general

/-- Sanity: ADD and SUB go through the same interpreter. -/
theorem run_add_sub : run [.const 0 12, .const 1 8, .add 2 0 1, .ret 2] regs0 = some 20 ∧
    run [.const 0 12, .const 1 8, .sub 2 0 1, .ret 2] regs0 = some 4 := by
  constructor <;> rfl

#print axioms run_add_sub
