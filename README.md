# Forge-IR

Forge-IR is a small compiler pipeline built around a canonical text
intermediate representation. A closed source language, FORGE Core v1, is
expanded by a Racket program into canonical IR v1. That IR is the contract
between three consumers: an Oberon-07 backend that emits x86-64 NASM
assembly, a Factor virtual machine and runtime, and an ATS2 heap proof
boundary. A separate opcode engine, shipped as a prebuilt x86-64 binary
with a validation record, exercises a fixed set of numeric invariants
outside the IR pipeline.

The v1 profile is deliberately narrow: it pins down the exact IR bytes, the checking rules on both sides of it, and the native lowering before any wider language is layered on top. Where a component has not been compiled or run, that is stated rather than implied.

## Layout

| Path | Contents |
|---|---|
| `spec/forge-core-v1.txt` | Source grammar and canonical IR v1 definition |
| `spec/kernel.ir` | The IR record shapes, one per line, with named fields |
| `docs/stages-3-5.md` | Stage notes: Racket, Oberon, conformance |
| `compiler/expand.rkt` | Lexer, parser, checks, IR emission |
| `compiler/expand-tests.rkt` | Fixture equality and rejection tests for the expander |
| `backend/oberon/*.Mod` | Oberon-07 IR model, parser, x86-64 emitter, and driver |
| `runtime/forge/ir/reader.factor` | Factor reader for canonical IR instructions |
| `runtime/forge/vm/vm.factor` | Factor virtual machine with heap and collector |
| `runtime/forge/runtime/runtime.factor` | Second Factor runtime and typed heap |
| `proof/ForgeHeap.sats` | ATS2 abstract heap state and transition witnesses |
| `proof/forge_gc_kernel.dats` | ATS2 typed heap and GC proof kernel |
| `opcode-engine/` | Prebuilt engine binary, hex listing, and `validation.json` |
| `tests/fixtures/` | Source, IR, assembly, and heap-event test vectors |
| `tests/scripts/run-conformance.sh` | End-to-end comparison script |
| `Makefile` | `source-test`, `conformance`, and `clean` targets |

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

`forge.ir.reader` (91 lines) parses canonical IR instruction lines, checking canonical integers by round-tripping through `number>string`, single-space field joins, operand counts, and register ranges, for exactly the six IR v1 opcodes. The file ends with a stray markdown fence line.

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
pasted prose and ATS source, which Factor would attempt to parse as
words. All three files also begin with an un-commented copyright line
before the SPDX comment lines, which Factor likewise parses as words.
As shipped, these files need header and trailing-content fixes before
a Factor image will load them.

Neither vocabulary includes a command-line entry that reads a `.fir`
file and prints its result; that adapter is part of the conformance
setup described below and does not exist yet.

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
with stated invariants, not implemented in ATS. Note that
`docs/stages-3-5.md` and `proof/README.md` both say there is no `.dats`
implementation in the package; that text predates
`forge_gc_kernel.dats` and is stale on that point. The collector is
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

Neither adapter exists yet, so the conformance script cannot complete as shipped. The `Makefile` exposes this: `source-test` runs the Racket tests, `conformance` runs the script with its requirements in a comment, and `clean` removes the generated module files. No Python component is used in the pipeline.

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

The Oberon and Factor toolchains are not installed locally, so the
Oberon backend and the Factor vocabularies were not compiled or loaded
in this environment. The engine result needs care: `validation.json`
describes the original stripped ELF passing 278 invariants with exit
0, while the locally rebuilt `engine.elf` segfaults with exit 139.
Those are different binaries, and the record does not transfer to the
rebuild.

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
`runtime/` vocabulary root, which will fail until the un-commented
copyright header lines are fixed.

## License

The root `LICENSE` file is the GNU Affero General Public License,
version 3. The Factor and ATS source headers carry the SPDX identifier
`AGPL-3.0-only OR LicenseRef-Commercial` and point at `LICENSE-AGPL`
and `LICENSE-COMMERCIAL` files; those two files are not present in
this repository, so the root `LICENSE` is the only license text
shipped.
