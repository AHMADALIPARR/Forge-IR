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

Canonical intermediate representation, native x86-64 lowering, register-based
virtual machines, typed heap boundaries, and deterministic array descriptors.

```text
+------------------+---------------------------------------+
| PROPERTY         | VALUE                                 |
+------------------+---------------------------------------+
| Source language  | FORGE Core v1                         |
| Canonical IR     | FORGE-IR 1                            |
| Frontend         | Racket / Perl                         |
| Native backend   | Oberon-07 / C / NASM                  |
| Native target    | x86-64 Linux / ELF64 / System V AMD64 |
| Virtual machines | Factor VM / Factor Runtime            |
| Proof boundary   | ATS2                                  |
| Array target     | CUDA / PTX sm_86                      |
| Opcode oracle    | 278 numeric invariants                |
| Source fixture   | 12 * 8 = 96                           |
+------------------+---------------------------------------+
```

## Architecture

```mermaid
flowchart TD
    S[FORGE Core v1] --> R[Racket expander]
    R --> IR[Canonical IR v1]
    IR --> O[Oberon-07 backend]
    IR --> C[C adapter]
    O --> N[NASM assembly]
    C --> N
    N --> E[Native ELF64]
    C --> I[C interpreter]
    IR --> F[Factor IR reader]
    F --> V[Factor VM]
    F --> T[Factor Runtime]
    P[ATS2 heap contract] -.-> V
    P -.-> T
    E --> X[Fixture result 96]
    I --> X
    V --> X
    T --> X
    Q[Sealed opcode oracle] --> Z[Independent 278-check attestation]
```

The canonical IR is the shared execution contract. The ATS2 heap interface
specifies proof obligations; it is not an executable IR consumer. The sealed
opcode engine is an independent oracle, not an IR compilation target.

## Execution and benchmark receipts

```text
+------------------------------+---------------------+---------+
| EXECUTION PATH               | OBSERVED RESULT     | RECEIPT |
+------------------------------+---------------------+---------+
| Racket fixture expansion     | Byte-identical IR   | PASS    |
| Oberon-07 / C lowering       | Byte-identical NASM | PASS    |
| Native multiply fixture      | Process exit 96     | PASS    |
| C IR interpreter             | Result 96           | PASS    |
| Perl S-expression evaluator  | Result 96           | PASS    |
| Perl driver native ELF       | Process exit 96     | PASS    |
| Factor 0.99 vocabularies     | Load exit 0         | PASS    |
| Factor VM                    | Result 96 / 4 steps | PASS    |
| Factor Runtime               | Result 96 / 4 steps | PASS    |
| Factor arithmetic traps      | Exit 2 / both VMs   | PASS    |
| Sealed opcode oracle         | 278/278 / exit 0    | PASS    |
| NASM identity harness        | 278/278 / exit 0    | PASS    |
| Pinned baseline check        | Exit 0              | PASS    |
| ATS2 proof typechecks        | Exit 0              | PASS    |
| EBNF DAG seal                | Exit 0              | PASS    |
| EBNF seal tamper detection   | Exit 1              | PASS    |
| Borrow checker               | 12 rejection cases  | PASS    |
| Array checker                | 17 rejection cases  | PASS    |
| Array descriptor parity      | 15/15 offsets       | PASS    |
| PTX algorithm parity         | 6 value / 7 reject  | PASS    |
| SHA-256 stream cipher        | C 13 / SUBLEQ 13    | PASS    |
| Historical local ELF rebuild | Segfault / exit 139 | FAIL    |
| CUDA loader build            | Compile exit 0      | PASS    |
| CUDA device execution        | libcuda absent      | NOT RUN |
| Unified conformance script   | Adapters required   | NOT RUN |
+------------------------------+---------------------+---------+
```

### Factor benchmark | 2026-12-28

```text
+---------------+------------+-----------+--------+
| RUNTIME       | ITERATIONS | NS / ITER | RESULT |
+---------------+------------+-----------+--------+
| forge.vm      | 1000       | 8,642     | 96     |
| forge.runtime | 100        | 22,181    | 96     |
+---------------+------------+-----------+--------+
```

Benchmark harness: `tools/factor-dry-run.sh`  
Receipt: `build/factor-dry-run-receipt.txt`

Results are from the repository reports supplied for 2026-12-07 and the
2026-12-28 Factor update. The different Factor iteration counts are retained;
no cross-machine performance comparison is implied. The historical failed ELF
rebuild is distinct from the pinned oracle that passed its attestation.

## Canonical execution contract

### FORGE Core v1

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

### Canonical IR v1

```text
FORGE-IR 1
MODULE 1
FUNC 0 0 3
CONST 0 12
CONST 1 8
MUL 2 0 1
RETURN 2
ENDFUNC
ENDMODULE
```

```text
+------------------------+--------------------------------------+
| CONTRACT               | RULE                                 |
+------------------------+--------------------------------------+
| Encoding               | UTF-8 / LF / final LF required       |
| Field separator        | Exactly one ASCII space              |
| Whitespace             | No blank lines or trailing spaces    |
| Comments               | Not permitted                        |
| Integer representation | Canonical signed decimal / int64     |
| Source literal range   | 0 .. 9223372036854775807             |
| Arithmetic             | Checked signed 64-bit                |
| Function IDs           | Unique / ascending                   |
| Registers              | Zero-based                           |
| Entry function         | ID 0 / zero arguments                |
| Source profile         | One type / functor / program / call  |
| Source verification    | EXECUTE = PROVE; assertion = product |
+------------------------+--------------------------------------+
```

```text
+--------+-------------+------------------------+
| OPCODE | OPERANDS    | SEMANTICS              |
+--------+-------------+------------------------+
| CONST  | dst value   | Load signed integer    |
| MOVE   | dst src     | Copy register          |
| ADD    | dst lhs rhs | Checked addition       |
| SUB    | dst lhs rhs | Checked subtraction    |
| MUL    | dst lhs rhs | Checked multiplication |
| RETURN | src         | Final function return  |
+--------+-------------+------------------------+
```

The closed source profile is defined in `spec/forge-core-v1.txt`.
The record shapes are defined in `spec/kernel.ir`. Full unsigned-64
arithmetic, branches, multiple calls, and heap opcodes are not IR v1 features.

## Compiler and native lowering

```text
+---------------------------+--------------------------------------+
| COMPONENT                 | RESPONSIBILITY                       |
+---------------------------+--------------------------------------+
| compiler/expand.rkt       | Lexer, parser, checks, canonical IR  |
| backend/oberon/IR.Mod     | Bounded IR model and validation      |
| backend/oberon/Parser.Mod | IR text parser                       |
| backend/oberon/X64.Mod    | Native NASM emission                 |
| backend/oberon/Driver.Mod | Parse, validate, emit                |
| tools/ir_x64.c            | C validator, emitter, interpreter    |
| perl/forge_sexpr.pl       | Canonical AST, evaluation, lowering  |
| perl/driver.pl            | Grammar, ATS gate, native ELF parity |
+---------------------------+--------------------------------------+
```

```text
+--------------------------+--------------------+
| NATIVE PROPERTY          | VALUE              |
+--------------------------+--------------------+
| Functions                | 64 maximum         |
| Instructions / function  | 4096 maximum       |
| Registers / function     | 256 maximum        |
| Virtual register storage | 8-byte stack slots |
| Frame alignment          | 16 bytes           |
| Result register          | RAX                |
| Overflow status          | 70                 |
| Fixture frame            | 32 bytes           |
+--------------------------+--------------------+
```

The native emitter uses checked `add`, `sub`, and `imul` operations. The
Racket expander validates argument identity and declaration order, checks
constant overflow, and rejects mismatched proof expressions and assertions.
The 64-bit OBNC port and C adapter are reported to emit identical NASM.

## Factor virtual machines

```text
+---------------------+-------------------+--------------------+
| PROPERTY            | forge.vm          | forge.runtime      |
+---------------------+-------------------+--------------------+
| Opcode count        | 31                | 30                 |
| Opcode range        | 0..30             | 0..29              |
| Register limit      | 256               | 256                |
| Stack limit         | 65536             | 65536              |
| Frame limit         | 4096              | Not specified      |
| Function limit      | Not specified     | 4096               |
| Heap object limit   | Not specified     | 65536              |
| Instruction limit   | 10000000          | Not specified      |
| ALU                 | Register-register | Register-register  |
| Typed heap          | Yes               | Yes                |
| Explicit OP-COLLECT | Yes               | No                 |
| Fault behavior      | Direct throw      | Record and rethrow |
+---------------------+-------------------+--------------------+
```

```mermaid
flowchart LR
    A[Canonical IR] --> B[forge.ir.reader]
    B --> C[Register instructions]
    C --> D[forge.vm]
    C --> E[forge.runtime]
    D --> F[Typed heap]
    E --> G[Typed heap and quotations]
    F --> H[Precise mark and sweep]
    D --> I[Result or trap]
    E --> I
```

The Factor ISA is wider than canonical IR v1. Both runtimes support checked
signed-64 arithmetic, including the `MIN_I64 / -1` division overflow case.
`SHL` is unchecked. The VM collector walks roots and pointer fields, then
releases unmarked objects. Borrow and array ISA rules are outside these VMs.

## ATS2 proof boundary

```mermaid
flowchart TD
    H[Linear heap ownership] --> A[Allocate]
    A --> L[Live object token]
    L --> F[Checked field access]
    L --> R[Register root]
    L --> X[Consume ownership]
    X --> Y[Free]
    R --> G[Collector boundary]
    G -.-> O[External heap-wide obligations]
```

```text
+---------------------------+------------------------------+
| PROOF PROPERTY            | BOUNDARY                     |
+---------------------------+------------------------------+
| Allocation size           | Descriptor size equality     |
| Double free               | Linear ownership consumption |
| Use after free            | Linear token discipline      |
| Field access              | Offset + size <= object size |
| Borrow pair legality      | ATS2 transition relation     |
| Memo generation identity  | ATS2 proof relation          |
| Memo purity               | ATS2 proof relation          |
| Consume from owned        | ATS2 proof relation          |
| Heap descriptor validity  | External obligation / praxi  |
| Mark completeness         | External obligation / praxi  |
| Sweep soundness           | External obligation / praxi  |
| Write barrier correctness | External obligation / praxi  |
+---------------------------+------------------------------+
```

`proof/ForgeHeap.sats` defines the abstract transition contract;
`proof/forge_gc_kernel.dats` implements the typed ownership kernel. The
collector is not fully formally verified: four heap-wide obligations are
axiomatized. Mark, sweep, and write-barrier operations remain external.

## Grammar DAG and deterministic seal

```mermaid
flowchart LR
    E[EBNF productions] --> A[Canonical AST]
    A --> D[Hash-consed DAG]
    D --> I[Inverted leaf index]
    D --> H[SHA-256 node digests]
    H --> M[Merkle root]
    M --> G{Seal matches}
    G -->|Yes| P[ATS and semantic gates]
    G -->|No| R[Reject]
    P --> N[NASM output]
```

```text
+---------------------------+-----------------------+
| GRAMMAR PROPERTY          | VALUE                 |
+---------------------------+-----------------------+
| Productions / version     | 21                    |
| Total productions         | 42                    |
| AST DAG nodes             | 171                   |
| AST DAG edges             | 191                   |
| Shared nodes              | 61                    |
| AST DAG cycles            | 0                     |
| Recursive reference SCCs  | 1 per grammar version |
| Undefined refs / v0.1     | 2                     |
| Undefined refs / original | 5                     |
| Seal digest               | SHA-256 / Merkle root |
+---------------------------+-----------------------+
```

`perl/ebnf_dag.pl` constructs the shared graph. `perl/dag_seal.pl` checks
counts, acyclicity, and the sealed root before proof-gated lowering. The
Racket frontend exposes the production data and FIRST sets; the Perl driver
checks the evaluated result against the native ELF exit status.

## Borrow state and array ABI

```mermaid
stateDiagram-v2
    [*] --> OWNED
    OWNED --> BORROWED_SHARED: acquire shared
    BORROWED_SHARED --> BORROWED_SHARED: additional shared borrow
    BORROWED_SHARED --> OWNED: release final shared borrow
    OWNED --> BORROWED_MUT: acquire mutable
    BORROWED_MUT --> OWNED: release mutable
    OWNED --> CONSUMED: consume valid generation
    CONSUMED --> [*]
```

```text
+-----------------------+-------------------------------------+
| ABI PROPERTY          | VALUE                               |
+-----------------------+-------------------------------------+
| Borrow slot size      | 24 bytes                            |
| Array descriptor size | 96 bytes                            |
| Maximum array rank    | 8                                   |
| View transformations  | Transpose / reverse without copying |
| Fold traversal        | Logical row-major order             |
| Memoization           | Pure nodes / generation-aware keys  |
| Write invalidation    | Generation increment                |
| Descriptor parity     | 15/15 C / NASM offsets              |
| Borrow violation      | Status 71                           |
+-----------------------+-------------------------------------+
```

The checkers reject mutable aliasing, stale generation tokens, use after
consume, scope leaks, invalid privilege transitions, and array descriptors
outside their valid bounds. The ATS2 borrow and array relations define legal
transitions and selected impossibility lemmas.

## CUDA / PTX array lowering

```mermaid
flowchart TD
    D[96-byte array descriptor] --> C[C ABI layout checks]
    D --> P[PTX gather kernel]
    D --> R[Perl reference]
    P --> A[Algorithm parity checks]
    R --> A
    P --> L[CUDA Driver API loader]
    L --> G[GPU execution when available]
```

```text
+-------------------+------------------------------+
| ARRAY COMPONENT   | VALUE                        |
+-------------------+------------------------------+
| C descriptor      | isa/array_rtx.h              |
| CUDA source       | cuda/array_rtx.cu            |
| PTX target        | sm_86                        |
| PTX kernel        | cuda/forge_array.ptx         |
| Driver loader     | cuda/ptx_load.c              |
| Reference checker | perl/ptx_diff.pl             |
| Value cases       | 6                            |
| Rejection cases   | 7                            |
| Device execution  | Not run in supplied receipts |
+-------------------+------------------------------+
```

The loader resolves CUDA Driver API functions dynamically. Its 13 vectors
compare output images and status words against expected results; two
out-of-bounds cases permit a final status of either 0 or 71 due to thread
ordering. The PTX reference checks are not GPU execution evidence.

## Sealed opcode engine

```text
+---------------------------+--------+
| BINARY PROPERTY           | VALUE  |
+---------------------------+--------+
| engine.bin bytes          | 117487 |
| Decoded instructions      | 25377  |
| Distinct mnemonics        | 65     |
| Calls                     | 282    |
| Jumps                     | 240    |
| Returns                   | 4      |
| Syscalls                  | 2      |
| Numeric invariants        | 278    |
| Oracle passing checks     | 278    |
| Bad decodes               | 0      |
| Unresolved branch targets | 0      |
+---------------------------+--------+
```

Independent decoding: GNU objdump 2.44 and Capstone 5.0.9. The oracle covers
checksums, hashes, number theory, sorting, matrix multiplication, and SSE2
lane operations. The original engine is distributed as a binary, not source.
The NASM harness separately checks 278 identity values and does not reproduce
the original engine computations.

Baseline: `opcode-engine/pinned-baseline.txt`  
Validation: `opcode-engine/validation.json`

## Status codes

```text
+--------------------+--------------------------------------+
| STATUS             | MEANING                              |
+--------------------+--------------------------------------+
| 0                  | Successful check / clean attestation |
| 2                  | Factor trap or missing CUDA driver   |
| 70                 | Native arithmetic overflow           |
| 71                 | Borrow / array ABI violation         |
| 96                 | Native multiply fixture result       |
| 203                | Seccomp pre-exec gate denial         |
| min(failures, 255) | Opcode engine attestation status     |
+--------------------+--------------------------------------+
```

## Repository map

```text
+------------------------+---------------------------------------+
| PATH                   | CONTENTS                              |
+------------------------+---------------------------------------+
| spec/                  | Source and IR contracts               |
| compiler/              | Racket expander and checks            |
| backend/oberon/        | Native Oberon-07 backend              |
| frontend/              | Grammar and FIRST sets                |
| grammar/               | EBNF and S-expression specifications  |
| perl/                  | AST, DAG, driver, borrow, array tools |
| runtime/forge/ir/      | Factor IR reader                      |
| runtime/forge/vm/      | Register VM and collector             |
| runtime/forge/runtime/ | Typed runtime and quotations          |
| proof/                 | ATS2 relations and typed kernels      |
| isa/                   | x86-64 ISA, ABI and seccomp harness   |
| cuda/                  | CUDA / PTX gather and driver loader   |
| cipher/                | SHA-256 hash-CTR / C and SUBLEQ       |
| opcode-engine/         | Sealed oracle and validation record   |
| tools/                 | C adapter, dry-run, baseline checker  |
| tests/fixtures/        | Source, IR, ASM and heap vectors      |
| tests/v2/              | vTPU parity and tile tests            |
| tests/scripts/         | Conformance harness                   |
| docs/                  | Technical specifications and reports  |
| build/                 | Generated ELF, NASM and receipts      |
+------------------------+---------------------------------------+
```

## Build and verification

```sh
make source-test
make full
sh tools/factor-dry-run.sh
sh tools/check-pinned-baseline.sh
```

The integrated build covers native compilation, interpreter parity, ATS2
checks, proof-gated Perl lowering, and the C/SUBLEQ cipher tests. The cipher
uses SHA-256 counter-derived keystream blocks and XOR; parity tests do not
establish independent cryptographic security.

The unified conformance entry point remains separate:

```sh
make conformance
```

```text
+----------------------+-------------------------------------+
| CONFORMANCE INPUT    | REQUIRED INTERFACE                  |
+----------------------+-------------------------------------+
| FORGE_OBERON_COMPILE | IR input / NASM output paths        |
| FORGE_FACTOR_RUN     | IR input / integer result on stdout |
| Native fixture       | Exit status 96                      |
| Factor fixture       | Print 96                            |
+----------------------+-------------------------------------+
```

The conformance adapters are not shipped in the supplied README. The Factor
dry-run harness is not a drop-in `.fir` command-line adapter.

Technical references:
[IR specification](spec/forge-core-v1.txt) |
[ISA](isa/FORGE-ISA.md) |
[Full compiler report](docs/full-compiler-report.md) |
[Oberon backend](docs/oberon-obnc64-report.md) |
[ATS2 report](docs/ats2-report.md)
