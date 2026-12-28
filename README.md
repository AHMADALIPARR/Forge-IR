<!--
========================================================================
SOVEREIGN LEVIATHAN NODE LICENSE
License-ID: SL-AGPL3-001 | Covenant-Version: 1.0
SPDX-License-Identifier: LicenseRef-Sovereign-Leviathan-SL-AGPL3-001
Copyright (C) 2026 SnapKittyWest. Ahmad Ali Parr, Bel Esprit D'Accord Irrevocable Trust.
========================================================================

This file is a covered work under the GNU Affero General Public License,
version 3, together with the Sovereign Leviathan additional terms.

Hark, though this node be but a spark,
Its covenant endureth through the dark.

Ignorantia juris non excusat.
========================================================================
-->

# Forge-IR

Forge-IR is a small compiler pipeline built around a canonical text
intermediate representation. A closed source language, FORGE Core v1, is
expanded by a Racket program into canonical IR v1. That IR is the contract
between three consumers: an Oberon-07 backend that emits x86-64 NASM
assembly, a Factor virtual machine and runtime, and an ATS2 heap proof
boundary. A separate opcode engine, shipped as a prebuilt x86-64 binary
with a validation record, exercises a fixed set of numeric invariants
outside the IR pipeline.

The v1 profile covers the IR bytes, the checking rules on both sides of it, and the native lowering. Components that were not compiled or run are listed as such in the measured-results section.

## Layout

| Path | Contents |
|---|---|
| `spec/forge-core-v1.txt` | Source grammar and canonical IR v1 definition |
| `spec/kernel.ir` | The IR record shapes, one per line, with named fields |
| `docs/stages-3-5.md` | Stage notes: Racket, Oberon, conformance |
| `compiler/expand.rkt` | Lexer, parser, checks, IR emission |
| `tests/expand-tests.rkt` | Fixture equality and rejection tests for the expander |
| `backend/oberon/*.Mod` | Oberon-07 IR model, parser, x86-64 emitter, driver, and `Texts`/`Main` |
| `tools/ir_x64.c` | C IR adapter: parser/validator, NASM emitter, `--run` interpreter |
| `cipher/` | Vetted SHA-256 hash-CTR stream cipher (C and SUBLEQ) |
| `tests/v2/` | vTPU parity and tile tests |
| `docs/full-compiler-report.md` | Full-compiler integration report and measured results |
| `docs/oberon-obnc64-report.md` | Oberon backend port to 64-bit OBNC |
| `docs/ats2-report.md` | ATS2 0.4.2 install and proof-file typechecks |
| `build-full.sh` | Full build: every compilable part and every test, for real |
| `runtime/forge/ir/reader.factor` | Factor reader for canonical IR instructions |
| `runtime/forge/vm/vm.factor` | Factor virtual machine with heap and collector |
| `runtime/forge/runtime/runtime.factor` | Second Factor runtime and typed heap |
| `proof/ForgeHeap.sats` | ATS2 abstract heap state and transition witnesses |
| `proof/forge_gc_kernel.dats` | ATS2 typed heap and GC proof kernel |
| `opcode-engine/` | Prebuilt engine binary, hex listing, and `validation.json` |
| `tests/fixtures/` | Source, IR, assembly, and heap-event test vectors |
| `tests/scripts/run-conformance.sh` | End-to-end comparison script |
| `Makefile` | `source-test`, `conformance`, and `clean` targets |
| `grammar/grammar.ebnf` | EBNF, S-expression form, and embedded Racket modules, 1466 lines |
| `grammar/grammar.v0.1.ebnf` | Lines 1-37 and 1247-1466 of `grammar.ebnf` |
| `docs/sketches/` | Lines 39-1246 of `grammar.ebnf`, copied verbatim |
| `frontend/grammar.rkt` | `forge-grammar`, `first-sets`, `first-of` |
| `perl/driver.pl` | Racket pre-check, Perl evaluation, ATS gate, NASM, ELF run |
| `perl/forge_sexpr.pl` | S-expression parser, canonical AST, macro expansion, evaluator, NASM emission |
| `perl/ebnf_dag.pl` | EBNF productions as a hash-consed AST DAG with inverted leaf index |
| `perl/dag_seal.pl` | DAG counts, Merkle root, proof-gated lowering, seccomp parity |
| `perl/borrow_check.pl`, `perl/array_check.pl` | Borrow-state and array-descriptor checks |
| `isa/FORGE-ISA.md` | Instruction mix and structure of `opcode-engine/engine.bin` |
| `isa/forge.inc`, `isa/forge.asm` | NASM ABI macros and the 278-check harness |
| `isa/borrow.inc`, `isa/array.inc` | Borrow-state and array-descriptor layouts and macros |
| `isa/seccomp_run.c` | seccomp-bpf supervisor allowing `write`, `exit`, `exit_group` |
| `proof/ForgeSexpr.*`, `proof/ForgeBorrow.*`, `proof/ForgeArray.*` | ATS2 relations and proof terms |
| `isa/array_rtx.h`, `cuda/array_rtx.cu` | Array descriptor layout in C and a CUDA gather kernel source |
| `cuda/forge_array.ptx`, `cuda/ptx_load.c` | PTX gather kernel and CUDA Driver API loader |
| `perl/ptx_diff.pl`, `perl/array_rtx_check.pl` | PTX algorithm diff and descriptor offset check |
| `build/` | Generated `multiply.asm`, `multiply.elf`, and build receipt |

## FORGE Core v1 source profile

The source grammar in `spec/forge-core-v1.txt` is case-sensitive, one
declaration per line, and closed: a module contains exactly one
`UNSIGNED 64` type declaration, one binary multiplication functor, and
one program. The functor accepts two `UNSIGNED 64` arguments, returns
`UNSIGNED 64`, and carries two blocks that must agree. The `EXECUTE`
block states `<a> TIMES <b> INTO RESULT`; the `PROVE` block states
`RESULT EQUALS <a> TIMES <b>`. The program binds two integer constants
with `LET ... BE ...`, invokes the functor once with those two bindings
in declaration order, and asserts the result with
`ASSERT RESULT EQUALS <n>`.

```text
MODULE Arithmetic
TYPE Word = UNSIGNED 64
FUNCTOR Multiply
  ACCEPT UNSIGNED 64 a
  ACCEPT UNSIGNED 64 b
  RETURN UNSIGNED 64
  EXECUTE
    a TIMES b INTO RESULT
  END
  PROVE
    RESULT EQUALS a TIMES b
  END
END
PROGRAM Main
  LET x BE 12
  LET y BE 8
  INVOKE Multiply WITH x, y
  ASSERT RESULT EQUALS 96
END
```

That is `tests/fixtures/multiply.forge`, the single positive source fixture. Although the declared type is `UNSIGNED 64`, v1 literals are restricted to `0..2^63-1` so every source value fits the signed 64-bit IR. Full unsigned-64 arithmetic, multiple calls, branches, and heap opcodes require a separately versioned IR extension.

## Canonical IR v1

Canonical IR is a byte format, not merely a syntax. Encoding is UTF-8
with LF line endings, exactly one ASCII space between fields, no blank
lines, no comments, no trailing spaces, and a required final LF.
Integers are decimal with no leading plus, no leading zero except `0`
itself, and no negative zero. Values are signed 64-bit two's-complement;
arithmetic is checked, and overflow is a compilation or runtime failure.
Function IDs are unique and ascending, register IDs are zero-based, and
v1 has exactly one zero-argument entry function with ID 0.

```text
FORGE-IR 1
MODULE <module-id>
FUNC <function-id> <argument-count> <register-count>
CONST <dst> <signed-integer>
MOVE <dst> <src>
ADD <dst> <lhs> <rhs>
SUB <dst> <lhs> <rhs>
MUL <dst> <lhs> <rhs>
RETURN <src>
ENDFUNC
ENDMODULE
```

The six instructions are `CONST`, `MOVE`, checked `ADD`/`SUB`/`MUL`, and `RETURN`. `spec/kernel.ir` records the same shapes with descriptive field names. `tests/fixtures/multiply.fir` is the canonical form of the source above: module 1, function 0, three registers, constants 12 and 8, `MUL 2 0 1`, `RETURN 2`.

## Stage 3: Racket expander

`compiler/expand.rkt` (173 lines, `#lang racket/base`) implements the
whole front end by hand: a lexer producing tokens with line and column,
a recursive declaration parser, semantic validation, checked constant
evaluation, and canonical IR byte emission. It exports
`forge-source->ir`, which maps a source string to IR bytes, and
`compile-forge`, which reads and writes files. Run as a program it
takes a source path and an optional output path, defaulting to
`module.fir`.

The lexer accepts identifiers, unsigned decimal integers, and the punctuation tokens `,` and `=`; any other character is an error with its position. The parser expects the declaration sequence in fixed order and rejects trailing tokens. Identifiers must match `[A-Za-z_][A-Za-z0-9_]*`; literals must be canonical and at most 9223372036854775807. Functor argument names must be distinct, and `LET` names must not collide with each other or with them.

Validation checks what the grammar cannot: `EXECUTE` and `PROVE` must name the accepted arguments in order, the program must invoke the declared functor with the `LET` bindings in declaration order, the constant product must fit in signed 64 bits, and it must equal the assertion. Emission is fixed-shape: `MODULE 1`, `FUNC 0 0 3`, the two constants, `MUL 2 0 1`, `RETURN 2`.

`compiler/expand-tests.rkt` checks three things with rackunit: the
fixture source expands to exactly the fixture IR bytes, changing the
assertion from 96 to 95 raises an exception, and changing `TIMES` to
`PLUS` raises an exception.

## Stage 4: Oberon-07 native backend

`backend/oberon/` holds four Oberon-07 modules targeting x86-64 Linux,
ELF64, NASM syntax, and the System V AMD64 ABI.

`IR.Mod` is the bounded in-memory model: at most 64 functions, 4096 instructions per function, 256 registers per function, opcodes numbered 1 to 6. `AddFunction` rejects negative or non-ascending function IDs and invalid register declarations. `ValidateFunction` checks every register operand, requires `RETURN` to be final, and rejects unknown opcodes. `Validate` requires exactly one zero-argument function with ID 0. Errors go through a module-level `error` flag and 128-character `message`.

`Parser.Mod` reads canonical IR through the Oberon `Texts` reader:
`FORGE-IR`, version `1`, `MODULE`, then `FUNC` blocks of instructions
until `ENDFUNC`, then `ENDMODULE`, with trailing data rejected. Numbers
are read as `LONGINT` and narrowed to `INTEGER` with a range check.
`X64.Mod` emits NASM. Each virtual register is a 64-bit stack slot at
`[rbp-(r+1)*8]`; the frame size is the register count times eight,
rounded up to a multiple of 16. `RAX` is the working and return
register. `ADD`, `SUB`, and `MUL` emit `add`, `sub`, and `imul`
followed by `jo` to a per-function overflow label, which returns
status 70. A `main` wrapper pushes `rbp`, calls `forge_fn_0`, and
returns its value, so the process exit status is the IR result for
values that fit. `Driver.Mod` ties it together: `Driver.Compile`
loads an IR text by name, parses and validates it, and, if no error
was recorded, emits and stores the assembly.

`tests/fixtures/multiply.expected.asm` shows the expected fixture output: 32-byte frame, constants at `[rbp-8]` and `[rbp-16]`, `imul` with overflow jump, result at `[rbp-24]`, overflow returning 70. Assemble with `nasm -f elf64`, link with `cc -no-pie`.

The backend's external dependency is the `Texts` module: `Parser.Mod`,
`X64.Mod`, and `Driver.Mod` import it, and `backend/oberon/README.md`
states that the exact `Texts` API must be verified against the
selected Oberon runtime, since implementations differ in module
loaders and `Texts`. `IR.Mod` imports nothing.

## Factor runtime

`runtime/forge/` contains three Factor vocabularies. The vocabulary
root is `runtime/`, giving `forge.ir.reader`, `forge.vm`, and
`forge.runtime`.

`forge.ir.reader` (106 lines) parses canonical IR instruction lines, checking canonical integers by round-tripping through `number>string`, single-space field joins, operand counts, and register ranges, for exactly the six IR v1 opcodes.

`forge.vm` (781 lines) is a register-and-stack virtual machine with a
wider opcode set than IR v1: 31 opcodes numbered 0 to 30, from
`OP-CONST`, arithmetic including `OP-DIV` and `OP-MOD`, stack operations
`OP-PUSH` through `OP-OVER`, `OP-COMPARE`, three jumps, heap operations
`OP-ALLOC`, `OP-FREE`, `OP-LOAD`, `OP-STORE`, `OP-CALL`, `OP-RETURN`,
`OP-HALT`, bitwise operations, and `OP-COLLECT`. Limits are 65536 stack
entries, 256 registers, 4096 frames, and 10000000 instructions. It
defines instruction, function, frame, type, object, heap, and VM
tuples; a typed heap with allocation, field load and store, and roots;
data-stack and register accessors; per-opcode execution words; and
`vm-step`, `vm-run`, and `vm-start`. ALU operations are register–register
(`a`/`b` → `dst`); the data stack is only for the explicit stack
operations and, in `forge.runtime`, for `CALL` arguments / `RETURN`
values. Collection is
precise mark and sweep: `collect-heap` walks from the root set through
pointer fields of allocated objects, marks reachable object IDs in a
hashtable, frees every unmarked object, and increments the collection
count. Signed-64 arithmetic is checked: `CONST`, `ADD`, `SUB`, `MUL`,
and `DIV` (`MIN_I64 / -1`) trap with `"integer overflow"` out of range;
`SHL` is the documented exception and is unchecked (see
`isa/FORGE-ISA.md` §4.8).

`forge.runtime` (779 lines) is a second, overlapping runtime: 30
opcodes numbered 0 to 29 (the same list without `OP-COLLECT`), limits
of 256 registers, 65536 stack entries, 65536 heap objects, and 4096
functions, a typed heap with type descriptors carrying size, alignment,
fields, and pointer maps, root registration, quotations with
`quotation-execute` and combinators, and `forge-runtime-version`
returning `FORGE FACTOR RUNTIME 0.1.0` as the `MAIN:` entry. Like
`forge.vm` it is register–register for ALU operations, and
`CALL`/`RETURN`/`ALLOC`/`FREE`/`LOAD`/`STORE` are all dispatched.
Its fault recording differs from `forge.vm`: a trap is recorded via
`vm-fail` (`error>>` set to the trap message, `halted>>` set) and then
rethrown, so the caller still sees the throw and the VM state still
records it; `forge.vm` has no error slot and throws directly.

Factor 0.99 loads all three vocabularies from the `runtime/`
vocabulary root, exit 0, and `forge.runtime` prints
`FORGE FACTOR RUNTIME 0.1.0`. The opcode table for both VMs is
`isa/FORGE-ISA.md` §4.7 (opcodes 0–30, Factor VM numbering, not the
x86 encoding of `engine.bin`); §4.8 documents checked overflow and
§4.9 states that borrow/array rules (`isa/borrow.inc`,
`isa/array.inc`) are out of scope for the Factor VMs.

`tools/factor-dry-run.sh` is the Factor dry-run harness: it parses the
multiply fixture lines with `forge.ir.reader`, runs them through
`forge.vm` and then `forge.runtime`, and writes receipts to
`build/factor-dry-run-receipt.txt`. Both VMs return 96 in 4 steps.
Traps are caught in-Factor and recorded as receipts with exit 2:
division by zero and `"integer overflow"` both trap in both VMs.
Benchmarks from the same harness (fresh run, 2026-12-28):
`forge.vm` 8,642 ns/iter over 1000 iterations,
`forge.runtime` 22,181 ns/iter over 100 iterations.

`opcode-engine/engine.elf` is kept as a sealed oracle, not a Factor
target: it exits 0 with 278 `P` characters, and its hashes are pinned
in `opcode-engine/pinned-baseline.txt` and checked by
`tools/check-pinned-baseline.sh` (exit 0). Fault codes are kept
distinct: the engine attestation exit is `min(failures, 255)`,
borrow/ABI violation is `StatusBorrow = 71`, the seccomp pre-exec
gate denial is 203, and Factor VM traps surface with exit 2.

Neither vocabulary includes a command-line entry that reads a `.fir`
file and prints its result; that adapter is part of the conformance
setup described below and does not exist yet. PR #4 (Factor load
fixes) and PR #5 (Lean/Forth, dry-run, runtime dispatch/ALU,
`vm-fail`, seccomp gate, pinned baseline) are merged; PR #6 (opcode
table and checked overflow) is open.

## ATS2 proof boundary

`proof/ForgeHeap.sats` is an abstract interface. It declares an
abstract linear heap type `heap_vt`, abstract predicates for
well-formedness, liveness, freshness, descriptors, pointer fields,
roots, reachability, open collection epochs, and marks, and a
`dataprop step` whose constructors witness legal transitions:
allocation, reference store, root add, root remove, release of an
unreachable object, and collection. Six `heap_verify_*` functions
consume a step witness and a heap and return the successor heap. The
`.sats` file proves nothing by itself; it is the contract a verifier
implementation must satisfy.

`proof/forge_gc_kernel.dats` (258 lines) is a concrete typed kernel
beside that interface. Field layouts carry the refinement
`off + sz <= n` in their type, so constructing a layout proves the
field fits its object. A `live_obj` is a linear ownership token
holding the at-view permission for the object's bytes; `gc_alloc`
builds one from a type descriptor, `gc_free` consumes it, and root
registration transfers the token into the root set. Four proof
functions record what the type system discharges: allocation size
equals descriptor size, no double-free, no use-after-free, and field
in-bounds. Four obligations are axiomatized with `praxi` and remain
external runtime duties: heap-wide descriptor validity, mark
completeness, sweep soundness, and write-barrier correctness. Mark,
sweep, and write-barrier operations are declared as external functions
with stated invariants, not implemented in ATS. The collector is
not formally verified: the axiomatized obligations are exactly the
parts a complete proof would have to discharge.

The heap fixtures are event traces for this boundary.
`tests/fixtures/heap-valid.events` describes a descriptor, two
allocations, a reference store, a root, a collection that marks both
objects, then root removal, reference clearing, and a second collection
that sweeps both. `tests/fixtures/heap-invalid-sweep.events` marks a
rooted object and then sweeps it in the same epoch, the trace a correct
verifier must reject.

## Opcode engine

`opcode-engine/` ships a prebuilt x86-64 program and its validation
record. `engine.bin` is 117487 bytes; `engine.hex` lists one
instruction per line, 25377 lines; `engine.elf` and `engine.o` are the
linked and object forms. `validation.json` describes the original
stripped static ELF64 executable: entry at `0x401000`, the first byte
of `engine.bin`, `.text` identical to `engine.bin`, a read-write
`.bss` load segment, and only `write(1)` and `exit(60)` syscalls. Two
decoders, GNU objdump 2.44 and Capstone 5.0.9, each decode 25377
instructions covering all 117487 bytes with identical boundaries and
zero bad decodes; static reachability from the entry covers all 25377
instructions with no unresolved branch targets and no privileged or
trap instructions. Execution prints one character per invariant, `P`
for pass and `F` for fail, and exits with the number of failures. The
record lists 278 invariants, each with an expected 64-bit value, and
278 passed with exit code 0. The invariants cover checksums, hashes, number theory, sorting, matrix multiplication, and SSE2 lane operations. There is no engine source in this repository; the binary
and the record are the artifacts.

## Grammar, S-expressions, and driver

`grammar/grammar.ebnf` contains an EBNF grammar (lines 5-24), an
S-expression form of the multiply module (lines 26-37), embedded
Racket modules, and a final grammar module (lines 1429-1466).
`grammar/grammar.v0.1.ebnf` holds lines 1-37 and 1247-1466;
`docs/sketches/grammar-sketches.txt` holds lines 39-1246. The original
file is unchanged.

`frontend/grammar.rkt` provides `forge-grammar` (21 productions),
`first-sets` (3 entries), and `first-of`. Computed FIRST sets match
the declared sets, with `LPAREN` in the declared sets corresponding
to the `"("` terminal. Alternatives are disjoint under LL(1)
lookahead. Production heads `functor-section::=` and
`program-section::=` are single symbols in the data as written, as
are the postfix forms `functor-section*`, `accept*`, `return?`,
`statement*`, `contract-expr*`, and `type-def+`. `comparison-op` and
`contract-expr` have no productions.

`perl/forge_sexpr.pl` parses the S-expression form, prints a canonical
AST, expands `defmacro` forms by substitution, and evaluates with
exact integer arithmetic and signed-64 overflow checks. Inputs outside
the v0.1 forms are rejected. It also emits NASM using the macros in
`isa/forge.inc`. `tests/fixtures/multiply.sexpr` is the multiply
module in S-expression form; it evaluates to 96, and its canonical
form is byte-identical to the Racket `read`/`~s` printing of the same
file.

`perl/driver.pl` runs the stages in order: Racket grammar pre-check,
Perl evaluation, `patscc -tcats` on `proof/ForgeSexpr.sats` and
`proof/ForgeSexpr.dats`, NASM assembly and `ld` link, then execution
of the resulting ELF with its exit status compared to the Perl result.
Inputs that fail the Racket pre-check are rejected before the Perl
stage runs and produce no ELF. The default input is
`tests/fixtures/multiply.sexpr` and the default output is
`build/multiply.elf`, a static ELF64 binary that exits 96. Rebuilds
produce the same SHA-256, recorded in `build/multiply.receipt.txt`.

## EBNF DAG and seal

`perl/ebnf_dag.pl` parses both production sets in `grammar.ebnf`
(21 productions each, 42 total), hash-conses the right-hand-side ASTs
into a shared DAG of 171 nodes with 191 edges and 61 shared nodes,
inverts the edges, and indexes each leaf terminal to the productions
that can reach it. The AST DAG is acyclic. Recursion appears in the
production reference graph as one strongly connected component per
version, the expression cluster. The first production set has three
roots and five undefined references; the v0.1 set has one root,
`program`, and two undefined references.

`perl/dag_seal.pl` computes a SHA-256 digest per node bottom-up from
the leaves and a Merkle root over the 42 production roots. It exits 1
if the production, node, or shared-node count differs from 42, 171,
or 61, if a cycle is present, or if the root differs from the sealed
value. Lowering through this script checks unsigned-64 literal
bounds, runs the ATS gate, evaluates the prove and assert forms in
Perl, and writes the NASM output only after those checks pass.
`isa/seccomp_run.c` runs a static binary under a seccomp-bpf filter
that allows `write`, `exit`, and `exit_group`; other syscalls are
reported to the supervisor and denied, apart from the initial
`execve` used to launch the target.

## Borrow state and array descriptors

`isa/borrow.inc` defines the borrow-state layout: states `OWNED`,
`BORROWED_SHARED`, `BORROWED_MUT`, and `CONSUMED`; capability levels
`USER`, `PROVED`, and `RING0`; and a 24-byte slot record holding a
value, state, shared count, and generation. Macros acquire and
release shared and mutable borrows, check read and write permission,
consume a slot against its generation token, and cross to Ring 0 only
from `OWNED` with a cleared prove status. `perl/borrow_check.pl`
applies the same rules to traces and rejects double mutable borrows,
shared/mutable aliasing, use after consume, stale tokens, leaks at
scope exit, and Ring-0 entry without prove status.
`proof/ForgeBorrow.sats` and `proof/ForgeBorrow.dats` define the
transition relation in ATS2 with constructors for the legal
transitions and impossibility lemmas for the rejected ones.

`isa/array.inc` defines a 96-byte array descriptor: region, base
slot, offset, shape and stride pointers, length, capacity, span,
borrow state, mode, rank, shared count, generation, and memo tag.
Mode bits record transpose, reverse, pure, and memoizable views.
Transpose and reverse change the descriptor without copying elements.
`perl/array_check.pl` checks shape products against unsigned-64
bounds, length against capacity, touched ranges against the region,
rank against a maximum of 8, and overlapping mutable borrows on the
same region. Folds run in logical row-major order under a shared
borrow. Memoization applies to pure nodes keyed by region, offset,
shape, strides, mode, generation, and operation; a write bumps the
generation, so a later lookup recomputes. `proof/ForgeArray.sats`
and `proof/ForgeArray.dats` cover borrow-pair legality, memo
generation identity, the purity condition, and consume-from-owned.

## FORGE ISA and NASM harness

`isa/FORGE-ISA.md` records the structure of
`opcode-engine/engine.bin` from its bytes: 117487 bytes, 25377
instructions, 65 mnemonics, 282 calls, 240 jumps, 4 returns, and 2
syscalls. The main body calls a check routine 278 times with indices
0 to 277 in order; the check writes `P` or `F` into a result array.
The only syscalls are one `write` of 279 bytes and one `exit` with
the failure count capped at 255. Memory references go to a 4 KiB
buffer, a 64-slot array, and the result array.

`isa/forge.inc` defines the corresponding NASM constants and macros:
image size, instruction and check counts, syscall numbers, result
bytes, memory offsets, the LCG constants, and register and slot
mapping. `isa/forge.asm` is a harness using those macros: it zeroes
registers, fills the buffer, runs 278 checks, writes 279 bytes, and
exits with the failure count capped at 255. It checks identity values;
it does not reproduce the computation in `engine.bin`.

## CUDA and PTX

`isa/array_rtx.h` mirrors the 96-byte array descriptor in C with
compile-time offset and size assertions; `perl/array_rtx_check.pl`
compares its offsets against `isa/array.inc`. `cuda/array_rtx.cu` is
a gather kernel source that re-checks borrow state, generation, rank,
length, span, and index bounds, writing status 71 on a violation.

`cuda/forge_array.ptx` is the same gather kernel in PTX
(`.target sm_86`). `perl/ptx_diff.pl` checks the PTX text for the
descriptor offsets and status handling, and compares the PTX
coordinate algorithm against a separate Perl reference on row-major,
transpose, reverse, offset-slice, and strided cases, plus seven
rejection cases. `cuda/ptx_load.c` loads raw PTX through the CUDA
Driver API (`cuModuleLoadData`, `cuLaunchKernel`) resolved with
`dlopen`, with no link-time CUDA dependency. It runs 13 test vectors
with the same descriptor values as the Perl reference and compares
the full output image and status word byte for byte. For the two
out-of-bounds vectors the final status word can be 0 or 71 depending
on thread order; the output slots are still compared exactly.

No CUDA driver, `nvcc`, or `ptxas` is present in this environment, so
the PTX has not been assembled or run on a GPU here. The loader
compiles and exits 2 with the `dlopen` error when `libcuda` is absent.

## Full compiler and stream cipher

`build-full.sh` (also `make full`) runs the integrated pipeline end to
end, for real: FORGE source → Racket expander → canonical IR v1 → C
adapter (`tools/ir_x64.c`, a faithful re-implementation of the Oberon
backend's documented semantics) → NASM + C → native binary, plus a C
`--run` interpreter cross-check. The Oberon backend itself now also
compiles under a 64-bit OBNC build (see `backend/oberon/README.md`)
and emits byte-identical NASM. ATS2 `patscc` typechecks the proof
files and gates `perl/driver.pl`, `perl/vtpu_lower.pl`, and
`perl/forge_sexpr.pl --build`. `cipher/` is a vetted SHA-256 hash-CTR
stream cipher (keystream block `SHA-256(key || counter)`, XOR) in C
and SUBLEQ, with 13 checks each and identical keystream blocks in
both. The Factor runtime leg is run by the dry-run harness
(`sh tools/factor-dry-run.sh`, see Factor runtime above), not by
`make conformance`, which still needs its adapter.
Full measured results are in `docs/full-compiler-report.md`.

## Conformance and Makefile

`tests/scripts/run-conformance.sh` is the end-to-end check. It requires
`racket`, `cmp`, `nasm`, and `cc` on the path, plus two environment
variables that name adapter commands: `FORGE_OBERON_COMPILE`, a shell
command that invokes the compiled Oberon driver with input and output
file arguments, and `FORGE_FACTOR_RUN`, a shell command that loads the
Factor VM, executes the supplied IR file, and prints only its integer
result. The script expands the fixture with Racket, byte-compares the
result against `multiply.fir`, runs the Oberon adapter, assembles and
links the native binary, requires exit status 96, runs the Factor
adapter on the same IR, and requires it to print `96`.

Neither adapter exists yet, so the conformance script cannot complete as shipped. The Factor side is covered separately by `tools/factor-dry-run.sh`, which runs the fixture lines through `forge.ir.reader` into `forge.vm` and `forge.runtime` and records receipts — but it does not take a `.fir` file argument or print only its integer result, so it is not a drop-in `FORGE_FACTOR_RUN` adapter. The `Makefile` exposes this: `source-test` runs the Racket tests, `conformance` runs the script with its requirements in a comment, and `clean` removes the generated module files. No Python component is used in the pipeline.

## Measured results, 2026-12-07

The following were run locally on 2026-12-07. Anything not listed was
not run.

| Check | Result |
|---|---|
| Racket 8.18, `racket compiler/expand-tests.rkt` | exit 0 |
| Racket 8.18, expand fixture and `cmp` against `multiply.fir` | exit 0 |
| NASM 2.16.01, assemble `multiply.expected.asm`, link, run | assemble/link exit 0, native exit 96 |
| ATS2 0.4.2, `patscc -tcats proof/ForgeHeap.sats` | exit 0 |
| ATS2 0.4.2, `patscc -tcats proof/forge_gc_kernel.dats` | exit 0 |
| Locally rebuilt `opcode-engine/engine.elf`, run | segfault, exit 139 |
| `perl perl/forge_sexpr.pl` | exit 0, multiply 96, macro square(9) 81, overflow caught |
| `perl perl/ebnf_dag.pl` | exit 0, 42 productions, 171 nodes, 61 shared, acyclic |
| `perl perl/dag_seal.pl` | exit 0; tampered grammar and extra production exit 1 |
| `perl perl/borrow_check.pl` | exit 0, 12 rejection cases |
| `perl perl/array_check.pl` | exit 0, 17 rejection cases |
| `perl perl/driver.pl` | exit 0, Perl result 96, ELF exit 96; invalid inputs rejected at the Racket stage |
| ATS2 0.4.2, `patscc -tcats` on ForgeSexpr, ForgeBorrow, ForgeArray `.sats`/`.dats` | exit 0 each |
| NASM harness `isa/forge.asm`, assemble, link, run | exit 0, 278 `P` bytes and newline; under seccomp, byte-identical output |
| `perl perl/array_rtx_check.pl` | exit 0, 15 of 15 descriptor offsets match |
| `perl perl/ptx_diff.pl` | exit 0, 6 value cases and 7 rejection cases match the reference |
| `cc -std=c11 -Wall -Wextra -Werror -O2 cuda/ptx_load.c -ldl`, run | compile exit 0; run exit 2, `libcuda` absent |

The Oberon and Factor toolchains are not installed locally, so the
Oberon backend and the Factor vocabularies were not compiled or loaded
in this environment. That was the state on 2026-12-07. Since 2026-12-28,
Factor 0.99 loads all three Factor vocabularies, exit 0 (see Factor
runtime above); the 2026-12-07 rows above remain as run then.
`validation.json`
describes the original stripped ELF passing 278 invariants with exit
0, while the locally rebuilt `engine.elf` segfaults with exit 139.
Those are different binaries.

## Continuous integration

`.github/workflows/forge.yml` defines five jobs. The `racket` job
installs Racket 8.18 and runs the expander tests plus the expand-and-
compare check. The `nasm` job assembles the expected fixture, links
it, and requires exit status 96. The `ats` job installs `ats2-lang` and
typechecks both proof files with `patscc -tcats`. The `oberon` job
builds OBNC 0.17.2 from source and compiles `IR.Mod` only, because
`Parser.Mod`, `X64.Mod`, and `Driver.Mod` import `Texts`, which OBNC's
basic library does not provide; compiling them needs a `Texts` module
first. The `factor` job installs the Factor 0.99 binary tarball, checks
that the interpreter runs, and attempts to load `forge.vm` from the
`runtime/` vocabulary root, which now loads exit 0 under Factor 0.99
(see Factor runtime above).

