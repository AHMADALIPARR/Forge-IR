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

Forge-IR is a compiler pipeline built around a canonical text
intermediate representation. A closed source language, FORGE Core v1,
is expanded by a Racket program into canonical IR v1. That IR is the
contract between three consumers: an Oberon-07 backend that emits
x86-64 NASM assembly, a Factor virtual machine and runtime, and an
ATS2 heap proof boundary. A C adapter re-implements the Oberon
backend's documented semantics and runs the same pipeline end to end.
A separate opcode engine, shipped as a prebuilt x86-64 binary with a
validation record, exercises a fixed set of numeric invariants outside
the IR pipeline. A vetted SHA-256 hash-CTR stream cipher is built in
C and in SUBLEQ, and the two implementations agree on every keystream
block tested.

The pipeline as merged:

```text
FORGE Core v1 source (.forge)
  -> Racket expander (compiler/expand.rkt)
  -> canonical IR v1 (.fir)
  -> Oberon-07 backend (backend/oberon/, 64-bit OBNC)
       or C adapter (tools/ir_x64.c)
  -> NASM assembly (.asm)
  -> nasm -f elf64 -> cc -no-pie -> native binary
  -> native binary exits with the IR result (96 for the fixture)
```

`build-full.sh` (also `make full`) runs the whole chain and every
check in the tree, for real, and logs every step to
`build-full/build-full.log`. Full measured results, with screenshots
of the runs, are in the Benchmarks section below and in
`docs/full-compiler-report.md`.

## Layout

| Path | Contents |
|---|---|
| `spec/forge-core-v1.txt` | Source grammar and canonical IR v1 definition |
| `spec/kernel.ir` | The IR record shapes, one per line, with named fields |
| `docs/stages-3-5.md` | Stage notes: Racket, Oberon, conformance |
| `compiler/expand.rkt` | Lexer, parser, checks, IR emission |
| `tests/expand-tests.rkt` | Fixture equality and rejection tests for the expander |
| `backend/oberon/*.Mod` | Oberon-07 IR model, parser, x86-64 emitter, driver, `Texts`, `Main` |
| `tools/ir_x64.c` | C IR adapter: parser/validator, NASM emitter, `--run` interpreter |
| `cipher/` | Vetted SHA-256 hash-CTR stream cipher (C and SUBLEQ) |
| `tests/v2/` | vTPU parity and tile tests |
| `docs/full-compiler-report.md` | Full-compiler integration report and measured results |
| `docs/oberon-obnc64-report.md` | Oberon backend port to 64-bit OBNC |
| `docs/ats2-report.md` | ATS2 0.4.2 install and proof-file typechecks |
| `docs/assets/` | Screenshots of the runs in the Benchmarks section |
| `build-full.sh` | Full build: every compilable part and every test, for real |
| `runtime/forge/ir/reader.factor` | Factor reader for canonical IR instructions |
| `runtime/forge/vm/vm.factor` | Factor virtual machine with heap and collector |
| `runtime/forge/runtime/runtime.factor` | Second Factor runtime and typed heap |
| `proof/ForgeHeap.sats` | ATS2 abstract heap state and transition witnesses |
| `proof/forge_gc_kernel.dats` | ATS2 typed heap and GC proof kernel |
| `opcode-engine/` | Prebuilt engine binary, hex listing, and `validation.json` |
| `tests/fixtures/` | Source, IR, assembly, and heap-event test vectors |
| `tests/scripts/run-conformance.sh` | End-to-end comparison script |
| `Makefile` | `source-test`, `conformance`, `clean`, `full`, `ir-adapter` |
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

`tests/expand-tests.rkt` checks three things with rackunit: the
fixture source expands to exactly the fixture IR bytes, changing the
assertion from 96 to 95 raises an exception, and changing `TIMES` to
`PLUS` raises an exception. `make source-test` runs it and passes.

## Stage 4: Oberon-07 native backend

`backend/oberon/` holds the Oberon-07 modules targeting x86-64 Linux,
ELF64, NASM syntax, and the System V AMD64 ABI. The backend compiles
and runs under a 64-bit OBNC 0.17.2 build; the stock OBNC install has
32-bit `INTEGER`, which is not sufficient for the 64-bit IR values, so
a private build with `--c-int-type=longlong` is required. Full detail
is in `docs/oberon-obnc64-report.md`.

`IR.Mod` is the bounded in-memory model: at most 64 functions, 4096 instructions per function, 256 registers per function, opcodes numbered 1 to 6. `AddFunction` rejects negative or non-ascending function IDs and invalid register declarations. `ValidateFunction` checks every register operand, requires `RETURN` to be final, and rejects unknown opcodes. `Validate` requires exactly one zero-argument function with ID 0. Errors go through a module-level `error` flag and 128-character `message`.

`Parser.Mod` reads canonical IR through the Oberon `Texts` reader:
`FORGE-IR`, version `1`, `MODULE`, then `FUNC` blocks of instructions
until `ENDFUNC`, then `ENDMODULE`, with trailing data rejected. Numbers
are read as `INTEGER` with a range check. `X64.Mod` emits NASM. Each virtual register is a 64-bit stack slot at
`[rbp-(r+1)*8]`; the frame size is the register count times eight,
rounded up to a multiple of 16. `RAX` is the working and return
register. `ADD`, `SUB`, and `MUL` emit `add`, `sub`, and `imul`
followed by `jo` to a per-function overflow label, which returns
status 70. A `main` wrapper pushes `rbp`, calls `forge_fn_0`, and
returns its value, so the process exit status is the IR result for
values that fit. `Driver.Mod` ties it together: `Driver.Compile`
loads an IR text by name, parses and validates it, and, if no error
was recorded, emits and stores the assembly. `Main.Mod` is the
command-line entry: `Main <source.fir> <out.asm>`. `Texts.Mod` is a
minimal `Texts` module providing exactly the API the backend uses:
`Text`/`Reader`/`Writer`, `Load`/`Store`, `ReadString`/`ReadInt`,
`WriteString`/`WriteInt`/`Write`, `OpenReader`/`OpenWriter`/
`CloseWriter`/`Append`, `Writer.buf`.

`tests/fixtures/multiply.expected.asm` shows the expected fixture output: 32-byte frame, constants at `[rbp-8]` and `[rbp-16]`, `imul` with overflow jump, result at `[rbp-24]`, overflow returning 70. Assemble with `nasm -f elf64`, link with `cc -no-pie`.

Three latent bugs in the original backend were found and fixed while
porting it, because the original had never compiled: `Parser.Number`
mis-parsed every number (the reader was already positioned past the
token); `X64.Long` assumed truncating MOD (OBNC `DIV`/`MOD` are
floor-based, so the original emitted wrong digits and looped forever);
and OBNC's `OBNC_DIV` miscompiles near `MIN(INTEGER)`, which is
worked around in the backend by extracting digits from the positive
magnitude and emitting `MIN(INTEGER)` as a literal. The Oberon
backend's emitted NASM is byte-identical to the C adapter's output,
and the native binary exits 96.

## C IR adapter

`tools/ir_x64.c` is a C re-implementation of the Oberon backend's
documented semantics, integer-only, compiling under gcc 13.3 and
clang-23 with `-Wall -Wextra -Werror -O2`. Parsing and validation
mirror `Parser.Mod` + `IR.Mod` (64 functions, 4096
instructions/function, 256 registers, ascending IDs, `RETURN` final,
exactly one zero-argument entry function ID 0), canonical integers
are checked the way the Factor reader checks them (no leading zeros,
no `+`, no `-0`, round-trip), and NASM emission mirrors `X64.Mod`
(stack slots `[rbp-(r+1)*8]`, frame `regc*8` rounded to 16, `RAX`,
`jo` to `.Lforge_overflow_<id>` returning 70). One documented
1-byte difference: `X64.Mod` writes a blank line after each function;
the checked-in fixture `multiply.expected.asm` (449 bytes) ends
without it, so the adapter emits the separator only between functions
and matches the fixture byte-for-byte.

`--run` mode executes the IR with checked int64 arithmetic and
prints the result, as a cross-check on the native binary: the
interpreter prints 96 for the fixture, and both the interpreter and
the native binary exit 70 on overflow (`4611686018427387904 * 4`).
A canonical-int violation such as `012` is rejected with `bad CONST`.

## Factor runtime

`runtime/forge/` contains three Factor vocabularies. The vocabulary
root is `runtime/`, giving `forge.ir.reader`, `forge.vm`, and
`forge.runtime`.

`forge.ir.reader` (91 lines) parses canonical IR instruction lines, checking canonical integers by round-tripping through `number>string`, single-space field joins, operand counts, and register ranges, for exactly the six IR v1 opcodes.

`forge.vm` (704 lines) is a register-and-stack virtual machine with a
wider opcode set than IR v1: 31 opcodes numbered 0 to 30, from
`OP-CONST`, arithmetic including `OP-DIV` and `OP-MOD`, stack operations
`OP-PUSH` through `OP-OVER`, `OP-COMPARE`, three jumps, heap operations
`OP-ALLOC`, `OP-FREE`, `OP-LOAD`, `OP-STORE`, `OP-CALL`, `OP-RETURN`,
`OP-HALT`, bitwise operations, and `OP-COLLECT`. Limits are 65536 stack
entries, 256 registers, 4096 frames, and 10000000 instructions. It
defines instruction, function, frame, type, object, heap, and VM
tuples; a typed heap with allocation, field load and store, and roots;
data-stack and register accessors; per-opcode execution words; and
`vm-step`, `vm-run`, and `vm-start`. Collection is precise mark and
sweep: `collect-heap` walks from the root set through pointer fields
of allocated objects, marks reachable object IDs in a hashtable, frees
every unmarked object, and increments the collection count.

`forge.runtime` (1190 lines) is a second, overlapping runtime: 30
opcodes numbered 0 to 29 (the same list without `OP-COLLECT`), limits
of 256 registers, 65536 stack entries, 65536 heap objects, and 4096
functions, a typed heap with type descriptors carrying size, alignment,
fields, and pointer maps, root registration, quotations with
`quotation-execute` and combinators, and `forge-runtime-version`
returning `FORGE FACTOR RUNTIME 0.1.0` as the `MAIN:` entry. Only the
first 697 lines are Factor; the remaining 492 lines after `MAIN:` are
additional material Factor would parse as
words. All three files also begin with an un-commented copyright line
before the SPDX comment lines, which Factor likewise parses as words.
As shipped, these files need header and trailing-content fixes before
a Factor image will load them.

Neither vocabulary includes a command-line entry that reads a `.fir`
file and prints its result, and no Factor language runtime is
installed for the build, so the Factor leg is not run: no `.factor`
file was loaded, and `make conformance` does not complete. The C
`--run` mode is the working substitute, not a claim that Factor ran.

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

ATS2 0.4.2 is installed and all 8 proof files typecheck with
`patscc -tcats`, exit 0, silent output: `ForgeHeap.sats`,
`ForgeSexpr.sats`, `ForgeSexpr.dats`, `ForgeBorrow.sats`,
`ForgeBorrow.dats`, `ForgeArray.sats`, `ForgeArray.dats`, and
`forge_gc_kernel.dats`. Typechecking passing means the declarations
and the existing `.dats` files are well-typed, nothing more.
`ForgeHeap.sats` is an interface only; there is intentionally no
`.dats` implementation yet. One version quirk: `patsopt --version`
prints `ATS/Postiats version 0.4.1` (a hardcoded banner); the
tarball's `VERSION` file says 0.4.2 and its MD5/SHA1 match the
published 0.4.2 release, so this is the genuine 0.4.2 release with a
stale banner. Full detail is in `docs/ats2-report.md`.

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

The shipped `opcode-engine/engine.elf` runs and prints 278 `P`
bytes and a newline, exit 0, matching `validation.json`. A locally
rebuilt `engine.elf` is a different binary: it segfaults with exit
139, as recorded in the earlier measured results, and that result is
not the shipped binary's result.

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
`perl/driver.pl` exits 0: stage 0 Racket pre-check ok (21
productions), stage 1 Perl evaluation result 96, stage 2 ATS gate
exit 0, stage 3 NASM + `ld` producing an 8544-byte ELF with SHA-256
`31316306c698f43c2801da2f06b5a92653fac5ed6fecddd3ca1490731356638a`,
stage 4 ELF exit 96 against expected 96.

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
value. The sealed Merkle root is
`5bf230512324ce0313872315f6b9a6b4746af6710ab2b58426d52c37c087b81c`.
Lowering through this script checks unsigned-64 literal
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
it does not reproduce the computation in `engine.bin`. The harness
assembles, links, and runs with 278 `P`, 0 `F`, exit 0, and the same
output under `seccomp_run`.

## CUDA and PTX

`isa/array_rtx.h` mirrors the 96-byte array descriptor in C with
compile-time offset and size assertions; `perl/array_rtx_check.pl`
compares its offsets against `isa/array.inc` (15 of 15 match).
`cuda/array_rtx.cu` is a gather kernel source that re-checks borrow
state, generation, rank, length, span, and index bounds, writing
status 71 on a violation.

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

No CUDA driver, `nvcc`, or `ptxas` is present, so the PTX has not
been assembled or run on a GPU. The loader compiles and exits 2
with the `dlopen` error when `libcuda` is absent.

## v2 vTPU

`v2/forge_vtpu.hpp` is a 4x4 ternary tile with borrow and capability
gates. `tests/v2/test_parity.cpp` checks 24 checks: 18 parity vectors
plus 512 fuzz vectors from `perl/vtpu_ref.pl`, 0 mismatches.
`tests/v2/test_vtpu.cpp` checks 16 checks on the tile:
`out=-3,1,-6,1 cycles=7 macs=16 steps=7`. `perl/vtpu_lower.pl`
lowers the tile through the ATS gate and passes its self-test: 18 of
18 parity vectors, 19 `ats_gate=exit0` lines (1 main + 18 vectors).

## Stream cipher

`cipher/` is a vetted SHA-256 hash-CTR stream cipher, in C and in
SUBLEQ. No cipher and no hash was invented.

```text
keystream block i = SHA-256(key || counter_be64)
ciphertext        = plaintext XOR keystream
```

Key: 32 bytes. Counter: 64-bit big-endian, starting at 0,
incremented per 32-byte block, one SHA-256 output per block.
Decryption is the identical operation (XOR again). Integer-only, no
float, no Python anywhere in the deliverable. This is a stream cipher
primitive only: it provides confidentiality under a unique
(key, counter) pair and no authentication. It must not be used with a
reused key/counter pair, and any use that needs tamper detection must
add a MAC/AEAD layer on top.

The C implementation (`cipher/sha256.c`, `cipher/hash_ctr.c`) writes
SHA-256 from scratch from FIPS 180-4: initial hash values H(0),
round constants K, message schedule and compression function, and
padding, using only `uint32_t`/`uint64_t` integer arithmetic. It
builds under gcc 13.3 and clang-23 with `-std=c11 -Wall -Wextra
-Werror -O2`. (GCC 13 does not accept `-std=c23`; the code uses no
C23-only features, so it is built as C11. With GCC 14+ the same
sources compile under `-std=c23`.)

The SUBLEQ implementation (`cipher/hash_ctr_subleq.rkt`) computes
keystream blocks by running the SUBLEQ SHA-256 image (433,968
cells) on the directive machine, cross-checked against Racket's
built-in `sha256-bytes`, an independent implementation. The
subleq-implementations repository's own keystream program is
explicitly a toy cipher, not secure (Numerical Recipes LCG + add
mod 2^32), and was not used as the cipher; only its streaming shape
(counter, block, XOR, round-trip) was reused, with the hash as the
generator.

Keystream blocks for the fixed test key `0x00..0x1f`, identical in
both implementations and matching `sha256sum` on the 40-byte
`key || counter_be64` inputs:

| Counter | Keystream block |
|---|---|
| 0 | `a9d6e500293a88bd38cbe213d07ab71f8cb2258552072a01bdf1c40be527f4d0` |
| 1 | `6061c4386d7a1788ba52e2e8b2ee6fe6137644ec75a70bf7042cfd67a1e57bd3` |
| 2 | `7365a07b4571dc929c3629031f2b3b815637f619ae346d4a72c408ddbd3980e3` |

SHA-256 known-answer tests, both implementations:

| Message | SHA-256 |
|---|---|
| `""` (empty) | `e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855` |
| `"abc"` | `ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad` |
| 1,000,000 x `'a'` | `cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0` |

Round-trips of 0, 33, and 1000 bytes are identical after
decrypt(encrypt(x)). Determinism holds: the same key, starting
counter, and plaintext encrypt to the same ciphertext twice. A key
differing in one bit produces different ciphertext, and a different
starting counter produces different ciphertext. Tamper: flipping
one bit of the ciphertext (byte 17, bit 0) changes exactly that byte
of the decrypted output (`plain[17]` `0x3a` -> `0x3b`) and nothing
else — the expected XOR-malleability of a stream cipher.

## Conformance and Makefile

`tests/scripts/run-conformance.sh` is the end-to-end check. It requires
`racket`, `cmp`, `nasm`, and `cc` on the path, plus two variables
that name adapter commands: `FORGE_OBERON_COMPILE`, a shell
command that invokes the compiled Oberon driver with input and output
file arguments, and `FORGE_FACTOR_RUN`, a shell command that loads the
Factor VM, executes the supplied IR file, and prints only its integer
result. The script expands the fixture with Racket, byte-compares the
result against `multiply.fir`, runs the Oberon adapter, assembles and
links the native binary, requires exit status 96, runs the Factor
adapter on the same IR, and requires it to print `96`.

`make conformance` exits 2: the `FORGE_FACTOR_RUN` adapter does not
exist, because the Factor leg is not run. The Oberon adapter exists
as `backend/oberon/Main.Mod` and as the C adapter. The `Makefile`
exposes `source-test` (Racket tests, passes), `conformance` (the
script above), `clean` (removes the generated module files), `full`
(`./build-full.sh`), and `ir-adapter` (builds `tools/ir_x64.c`).
No Python component is used in the pipeline.

## Benchmarks

Every number in this section was observed by running the named
command on 2026-12-28. Nothing here is a projection, a claim from
another document, or a number that was not run. The screenshots are
captures of the actual terminal output of those runs; each is
captioned with the exact command that produced it. Benchmark
conditions: Racket v8.18 [cs] (minimal), gcc/cc 13.3.0, NASM 2.16.01,
perl v5.38.2, ATS2 0.4.2, 64-bit OBNC 0.17.2, AMD EPYC 9D25,
4 logical CPUs. Wall-clock figures from the SUBLEQ bench script are
medians of 3 runs, as that script reports them.

### Full build

`./build-full.sh` runs every compilable part and every test in the
tree, for real, in 22.5 seconds: **51 PASS, 0 FAIL, 1 NOT-RUN**,
exit 0. The single NOT-RUN is the Factor runtime leg, which is not
run (see above). `make source-test` passes separately: the Racket
FORGE expansion tests, 3 checks.

![Full build run](docs/assets/run-build-full.jpg)

*Screenshot: `./build-full.sh` — 51 PASS, 0 FAIL, 1 NOT-RUN (Factor runtime), exit 0.*

### Stream cipher

The C cipher tests, rebuilt from clean with
`gcc -std=c11 -Wall -Wextra -Werror -O2`, and the SUBLEQ cipher
driver, agree on every keystream block:

| Implementation | Result |
|---|---|
| C `cipher/test_hash_ctr.c` | **13 PASS, 0 FAIL**, exit 0 |
| SUBLEQ `cipher/hash_ctr_subleq.rkt` | **13 checks, 0 failures**, 5.7 s |

![Stream cipher tests](docs/assets/run-cipher.jpg)

*Screenshot: `./test_hash_ctr` (C, rebuilt from clean) and `racket cipher/hash_ctr_subleq.rkt` — 13 PASS in C, 13 checks with 0 failures in SUBLEQ, identical keystream blocks.*

### SUBLEQ benchmarks

Run in the `subleq-implementations` repository (head `64413bf`),
Racket only; the Forth, Factor, and Lean engines were not run
(their toolchains are not installed). The IBX-1 radix-2 butterfly
is the main benchmark: the SUBLEQ directive machine executes one
butterfly in 41 steps with the correct result, and the pure Racket
and C23 versions agree on the energy invariant.

| Benchmark | Result |
|---|---|
| `make ibx` (Racket) | PASS — small vector + N=1024 energy invariant, energy 24654 → 25245696 (scale 1024) |
| `make ibx-c23` (C23 baseline, gcc `-std=c2x -O2`) | PASS — small vector PASS, N=1024 energy 24654 → 25245696, scale 1024 PASS |
| `make ibx-subleq` (directive SUBLEQ) | `(1 2 3 4) -> (-3 5 5 -1)` in **41 steps**, exit 0 |
| `make test-racket` | **189 tests passed**, exit 0 |
| `racket bench/sha256-vectors.rkt --only racket` | **9 checks, 0 failures**, 8.7 s |
| `racket bench/killer-app.rkt --only racket` | **12 checks, 0 failures**, 18.7 s |
| `racket bench/bench.rkt --only racket` | **failures=0**, 24.8 s |

![SUBLEQ IBX-1 butterfly](docs/assets/run-subleq-ibx.jpg)

*Screenshot: `make ibx`, `make ibx-c23`, and `make ibx-subleq` in `subleq-implementations`.*

One defect in that repository is recorded, not hidden: `make
ibx-subleq` prints `Expected native: (-1 5 5 -1)`, which is wrong
(1 − 4 = −3, not −1), and the program performs no comparison, so its
exit 0 does not certify that printed expectation. The butterfly
result itself, `(-3 5 5 -1)` in 41 steps, is correct and matches the
Racket and C23 results.

![SUBLEQ tests and SHA-256 vectors](docs/assets/run-subleq-tests.jpg)

*Screenshot: `make test-racket` (189 tests passed) and `racket bench/sha256-vectors.rkt --only racket` (9 checks, 0 failures).*

SHA-256 instruction counts on the SUBLEQ directive machine
(SHA-256 image: 433,968 cells for every message):

| Message | Bytes | Blocks | Directive STEPS | Original STEPS | Difference |
|---|---|---|---|---|---|
| NIST `""` | 0 | 1 | 101,967 | 102,977 | +0.99% |
| NIST `"abc"` | 3 | 1 | 102,856 | 103,842 | +0.96% |
| NIST 448-bit | 56 | 2 | 206,160 | 208,678 | +1.22% |
| random 55 | 55 | 1 | 103,684 | 105,153 | +1.42% |
| random 119 | 119 | 2 | 207,561 | 210,603 | +1.47% |
| random 183 | 183 | 3 | 311,966 | 316,490 | +1.45% |
| random 247 | 247 | 4 | 416,161 | 422,169 | +1.44% |

Marginal cost per SHA-256 block is about 104,159 steps. Keystream
marginal cost per word: directive machine 102.000 steps, original
machine 178.893 steps, ratio 1.754. Wall clock, in-process rows
(secondary data from the bench script): SHA-256 on a 4087-byte
message (64 blocks), 6,661,851 steps in 200.5 ms, 33,232,057
instructions per second; keystream of 10,000 words, 1,020,014
steps in 25.9 ms, 39,429,016 instructions per second.

The debugger oracle sweep in that repository also ran:
`make -f Makefile.debugger test`, exit 0 — audit-checked PASS
(0 failures), debugger tests fails=0, oracle sweep 131,128 runs,
0 fails (u16toa steps min 396 max 1223 mean 934; i16toa min 411
max 1266 mean 945, 65536 values each).

The 10000x hyperfine benchmark results recorded in
`subleq-implementations/benchmarks/` are that repository's recorded
numbers and were not re-run for this README.

### Not run

- **Factor runtime**: not run. No `.factor` file was loaded and the
  `FORGE_FACTOR_RUN` adapter does not exist.
- **SUBLEQ Turing**: not re-run. The Racket files in
  `subleq-turing` require a sibling repository, `subleq-isa-racket`,
  that does not exist, and the `nova-elf` content was not run,
  loaded, or built. The shipped artifact hashes were checked
  without executing anything and match the manifest:
  `turing_increment.nova.elf` (2,672 B) SHA-256
  `db67a7a8493da66f6151607426fc6e6d705d15fd3ea54d3ac058722ea84cfc63`.
  The repository's own claims (0 mismatches over 256 inputs, Rosette
  proofs) are its claims, not re-runs.
- **CUDA/PTX**: not run on a GPU. No CUDA driver is present;
  `ptx_load` exits 2 when `libcuda` is absent.
- **SUBLEQ Forth/Factor/Lean engines**: not run; only the Racket
  engines were benchmarked.

## Measured results, 2026-12-28

The full build was run on 2026-12-28. Anything not listed was
not run.

| Check | Result |
|---|---|
| `./build-full.sh` | 51 PASS, 0 FAIL, 1 NOT-RUN (Factor runtime), exit 0, 22.5 s |
| `make source-test` | exit 0, Racket FORGE expansion tests passed (3 checks) |
| Racket expand fixture, `cmp` against `multiply.fir` | exit 0, byte-identical |
| C adapter emit, `cmp` against `multiply.expected.asm` | exit 0, byte-identical |
| Native binary from C adapter | exit 96 |
| C adapter `--run` interpreter | prints 96; overflow exits 70 in both interpreter and native |
| Oberon backend, 64-bit OBNC | compiles, exit 0; emitted NASM byte-identical to C adapter; native exit 96 |
| `perl perl/ebnf_dag.pl` | exit 0, 42 productions, 171 nodes, 191 edges, 61 shared, acyclic |
| `perl perl/dag_seal.pl` | exit 0, Merkle root `5bf23051…87b81c` |
| `perl perl/borrow_check.pl` | exit 0, 12 rejection cases |
| `perl perl/array_check.pl` | exit 0, 17 rejection cases |
| `perl perl/array_rtx_check.pl` | exit 0, 15 of 15 descriptor offsets match |
| `perl perl/ptx_diff.pl` | exit 0, 6 value cases and 7 rejection cases |
| `perl perl/forge_sexpr.pl --check` | exit 0, multiply 96 |
| `perl perl/driver.pl` | exit 0, Perl result 96, ELF 8544 bytes, ELF exit 96 |
| `perl perl/vtpu_lower.pl` | exit 0, 18 of 18 parity vectors, 19 ATS gate lines |
| `perl perl/forge_sexpr.pl --build` | exit 0, ELF 8544 bytes, exit 96 |
| ATS2 0.4.2, `patscc -tcats` on all 8 proof files | exit 0 each, silent output |
| NASM harness `isa/forge.asm`, assemble, link, run | exit 0, 278 `P`, 0 `F`; same under seccomp |
| `opcode-engine/engine.elf`, run | exit 0, 278 `P`, 0 `F` |
| `tests/v2/test_parity.cpp` | 24 of 24 checks, 18 parity + 512 fuzz vectors, 0 mismatches |
| `tests/v2/test_vtpu.cpp` | 16 of 16 checks, `out=-3,1,-6,1 cycles=7 macs=16 steps=7` |
| Cipher C tests, rebuilt from clean | 13 PASS, 0 FAIL, exit 0 |
| Cipher SUBLEQ tests | 13 checks, 0 failures |
| `cc -std=c11 -Wall -Wextra -Werror -O2 cuda/ptx_load.c -ldl`, run | compile exit 0; run exit 2, `libcuda` absent |
| `make conformance` | exit 2, `FORGE_FACTOR_RUN` adapter does not exist |

## License

Forge-IR is licensed under the GNU Affero General Public License,
version 3. The `LICENSE` file is the plain GNU AGPLv3 text.

The Sovereign Leviathan Node License header (License-ID
SL-AGPL3-001, Covenant-Version 1.0, SPDX
`LicenseRef-Sovereign-Leviathan-SL-AGPL3-001`, Copyright (C) 2026
SnapKittyWest. Ahmad Ali Parr, Bel Esprit D'Accord Irrevocable
Trust) is applied to the source files, each in its own comment
syntax, stating that the file is a covered work under the GNU
Affero General Public License, version 3, together with the
Sovereign Leviathan additional terms.

Stated plainly: many files already carry a different SPDX line
(`AGPL-3.0-only OR LicenseRef-SnapKitty-Opaque-1.0`, or
`OR LicenseRef-Commercial` referencing `LICENSE-AGPL` /
`LICENSE-COMMERCIAL` files that do not exist in the repository).
Those lines were left untouched; whether the new header supersedes
them is a licensing decision, not resolved in this repository.
