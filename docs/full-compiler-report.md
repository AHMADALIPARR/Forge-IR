# Forge-IR full compiler + stream cipher — REPORT

Date: 2026-12-27/28 (UTC). Work done locally only: no push, no commit, no PR.
Staging copy: `~/workspace/forge-ir-full-compiler`, fresh `git clone --depth 1`
of AHMADALIPARR/Forge-IR at head `9e298aa` ("gm2 obnc compiled").
The license-header staging copy (`~/workspace/forge-ir-staging`) was NOT
touched. The Sovereign Leviathan header was NOT applied in this copy: the
header is secondary, the compiler is the job, and the header would have
touched files the build reads (fixtures, spec). That decision is recorded,
not hidden.

Rule followed throughout: no mock, no `--dry-run`, no syntax-only
stand-ins. A step that did not actually run is listed as FAIL or NOT-RUN
with the exact reason. Two places where an earlier draft of this work
got this wrong are fixed in the record below (see §9).

Toolchains in use (verified by `which` + `--version` on this VM):
- Racket minimal 8.18 CS, `~/workspace/tools/racket/bin/racket`
  (base only, no GUI/docs; `rackunit` installed via `raco pkg install
  --auto rackunit`, exit 0 — the minimal install does NOT include
  rackunit, so `make source-test` failed until that package landed).
- gcc / g++ 13.3.0, gfortran 13.3.0, clang-23 23.1.8
  (`/usr/local/bin/clang`), coqc 8.18.0, NASM 2.16.01 (Debian
  package, installed by `dpkg -i` after the nasm.us download kept
  truncating), OBNC 0.17.2 (`~/workspace/tools/obnc`, see §5),
  gm2 13.3.0, perl 5.38.2.

## 1. Inventory — what the parts are (from the files, not assumed)

| Part | Files | Role in a full compiler |
|---|---|---|
| Racket front end | `compiler/expand.rkt` (173 lines), `compiler/expand-tests.rkt`, `frontend/lexer.rkt`, `frontend/grammar.rkt`, `frontend/forge-ir-v1.rkt` | Lexer/parser/validator for FORGE Core v1 (closed: one module, one `UNSIGNED 64` type, one binary multiply functor, one program, two `LET` constants, one assertion); emits canonical IR v1 bytes. |
| Canonical IR v1 | `spec/forge-core-v1.txt`, `spec/kernel.ir`, `tests/fixtures/multiply.fir` | Byte format: `FORGE-IR 1`, `MODULE`, `FUNC`, `CONST/MOVE/ADD/SUB/MUL/RETURN`, `ENDFUNC`, `ENDMODULE`. Six opcodes, checked signed-64 arithmetic. |
| Oberon-07 backend | `backend/oberon/IR.Mod`, `Parser.Mod`, `X64.Mod`, `Driver.Mod`, `ForgeElf.Mod` | IR model + validation, IR parser, x86-64 NASM emitter (stack slots, `RAX`, `jo` → status 70 on overflow), driver. See §5: does NOT compile under OBNC. |
| Factor runtime | `runtime/forge/ir/reader.factor`, `runtime/forge/vm/vm.factor` (704 lines), `runtime/forge/runtime/runtime.factor` (1190 lines) | IR reader, register/stack VM with heap + mark-sweep GC (31 opcodes), second overlapping runtime (30 opcodes). No CLI entry that reads a `.fir` and prints a result; that adapter does not exist. Files as shipped need header/trailing-content fixes before a Factor image loads them. |
| ATS2 proof boundary | `proof/ForgeHeap.sats`, `forge_gc_kernel.dats`, `ForgeSexpr.*`, `ForgeBorrow.*`, `ForgeArray.*` | Abstract heap interface + typed GC kernel (4 obligations axiomatized with `praxi`: descriptor validity, mark completeness, sweep soundness, write-barrier correctness). |
| Perl drivers/checks | `perl/driver.pl`, `forge_sexpr.pl`, `ebnf_dag.pl`, `dag_seal.pl`, `borrow_check.pl`, `array_check.pl`, `array_rtx_check.pl`, `ptx_diff.pl`, `vtpu_ref.pl`, `vtpu_lower.pl`, `oberon_modula_parity.pl` | S-expression evaluation + NASM emission, EBNF DAG + Merkle seal, borrow/array checks, v2 vTPU lowering (gated on ATS). |
| NASM / ISA harness | `isa/forge.asm`, `isa/forge.inc`, `isa/borrow.inc`, `isa/array.inc`, `isa/seccomp_run.c`, `isa/array_rtx.h` | 278-check NASM harness, seccomp-bpf supervisor (allows `write`/`exit`/`exit_group`). |
| Opcode engine | `opcode-engine/engine.bin` (117,487 B), `engine.elf`, `engine.hex`, `validation.json` | Prebuilt x86-64 binary, no source in repo; validation record claims 278 invariants, exit 0. |
| CUDA / PTX | `cuda/array_rtx.cu`, `cuda/forge_array.ptx`, `cuda/ptx_load.c` | PTX gather kernel + CUDA Driver API loader (dlopen, no link-time CUDA dep). No GPU / libcuda here. |
| v2 vTPU | `v2/forge_vtpu.hpp`, `v2/test_parity.cpp`, `v2/test_vtpu.cpp` | 4x4 ternary tile, borrow/capability gates, parity + fuzz vectors from `perl/vtpu_ref.pl`. |
| SUBLEQ parts (Ahmad: "Go", 2026-12-27) | `~/workspace/subleq-implementations` (head `64413bf`), `~/workspace/subleq-turing` | Multi-language SUBLEQ engines (Racket/Factor/Forth/Lean 4), SHA-256 + keystream SUBLEQ programs, IBX-1 butterfly, C23 baseline, C debugger VM. Turing increment lowered to SUBLEQ, NOVA-ELF image. See §6–§8. |

## 2. Integration — the pipeline that actually runs

The repo's own Makefile only defines `source-test` and `conformance`,
and `conformance` cannot complete as shipped (it needs
`FORGE_OBERON_COMPILE` and `FORGE_FACTOR_RUN` adapters that do not
exist). Per Ahmad's rule — everything runs in C after Racket is in,
let what actually runs determine the pipeline — the integrated
pipeline built here is:

```
FORGE source (.forge)
  -> Racket compiler/expand.rkt          (works, §3)
  -> canonical IR v1 (.fir, cmp vs fixture)
  -> C adapter tools/ir_x64.c            (NEW, this job)
       - emits NASM exactly per backend/oberon/X64.Mod
       - --run mode executes the IR with checked int64 arithmetic
  -> nasm -f elf64 -> cc -no-pie -> native binary (exit 96)
  -> C interpreter cross-check (--run prints 96; overflow -> 70 both ways)
```

`tools/ir_x64.c` (C, integer-only, `-std=c2x` on gcc 13.3 — gcc 13
does not accept `-std=c23`; same code compiles under clang-23) is a
faithful re-implementation of the Oberon backend's documented
semantics, not a new design: parsing/validation mirror
`Parser.Mod` + `IR.Mod` (64 functions, 4096 instructions/function,
256 registers, ascending IDs, RETURN final, exactly one zero-argument
entry function ID 0), canonical integers are checked the way the
Factor reader checks them (no leading zeros, no `+`, no `-0`,
round-trip), and NASM emission mirrors `X64.Mod` (stack slots
`[rbp-(r+1)*8]`, frame `regc*8` rounded to 16, `RAX`, `jo` to
`.Lforge_overflow_<id>` returning 70). One documented 1-byte
difference: `X64.Mod` writes a blank line after each function; the
checked-in fixture `multiply.expected.asm` (449 bytes) ends without
it, so the adapter emits the separator only between functions and
matches the fixture byte-for-byte (450 bytes would be the literal
`X64.Mod` output).

Top level: `build-full.sh` (new) runs the whole chain and logs every
step to `build-full/build-full.log`; `make full` runs it,
`make ir-adapter` builds the C adapter. Original Makefile targets
are untouched.

## 3. Forge-IR — what compiled and what ran

Full run: `./build-full.sh`, exit 1 (see failures below), 10 s.
36 PASS, 3 FAIL, 3 NOT-RUN. Full log: `build-full/build-full.log`.

PASS (each ran for real, exact results):
- `racket-expand`: `racket compiler/expand.rkt tests/fixtures/multiply.forge`
  exit 0; output `cmp`-identical to `tests/fixtures/multiply.fir`.
- `racket-source-test`: `make source-test` exit 0 — "Racket FORGE
  expansion tests passed" (3 checks: fixture equality + 2 rejection
  cases). This failed at first (`rackunit: collection not found` —
  minimal Racket has no rackunit) until `raco pkg install --auto
  rackunit` finished (exit 0, 242 MB of packages, ~7.5 min).
- `c-ir-adapter-compile`: gcc 13.3 and clang-23, `-Wall -Wextra
  -Werror -O2`, exit 0 (both compilers).
- `c-ir-emit` + `c-ir-emit-cmp`: emitted NASM is **byte-identical**
  to `tests/fixtures/multiply.expected.asm` (`cmp` exit 0).
- `c-ir-nasm` + `c-ir-link` + `c-ir-native-run`: `nasm -f elf64`,
  `cc -no-pie`, native binary exits **96** (expected).
- `c-ir-interpret`: `--run` prints **96**.
- Overflow cross-check (IR with `4611686018427387904 * 4`):
  interpreter exits **70**, native binary exits **70**.
- Rejection: canonical-int `012` rejected, exit 1 (`bad CONST`).
- `perl-ebnf-dag`: PASS, 42 productions, 171 AST nodes, 191 edges,
  61 shared nodes, acyclic.
- `perl-dag-seal`: PASS, Merkle root
  `5bf230512324ce0313872315f6b9a6b4746af6710ab2b58426d52c37c087b81c`.
- `perl-borrow-check`: PASS, 12 rejection cases.
- `perl-array-check`: PASS, 17 rejection cases.
- `perl-array-rtx-check`: PASS, 15/15 descriptor offsets match.
- `perl-ptx-diff`: PASS, 6 value cases + 7 rejection cases.
- `perl-sexpr-check`: PASS, `multiply.sexpr` evaluates to 96.
- `perl-oberon-modula-parity`: PASS, borrow vectors 12/12
  (gm2/obnc absent noted in its output, no compile claim made).
- `perl-vtpu-ref`: exit 0, 530 lines (18 parity + 512 fuzz vectors).
- `c-seccomp-build`: `isa/seccomp_run.c` compiles, gcc C11, exit 0.
- `c-ptx-load-build`: `cuda/ptx_load.c` compiles, exit 0; running it
  exits **2** because `libcuda` is absent (same as the repo README
  records) — no GPU execution is claimed.
- `cpp-v2-parity`: g++ C++17 compiles, exit 0.
- `cpp-v2-parity-run`: **PASS parity**, 24/24 checks ok, 0 FAIL;
  `parity_vectors=18 fuzz_vectors=512 mismatches=0`.
  (First attempt hung: the test reads its TSV from argv[1] and was
  run with no argument, so it blocked on stdin. That was my harness
  mistake, not a test failure; fixed by passing the TSV file.)
- `cpp-v2-vtpu`: compiles, exit 0; run **PASS vtpu**, 16/16 checks
  ok, `out=-3,1,-6,1 cycles=7 macs=16 steps=7`.
- `nasm-forge-harness` + `ld-forge-harness`: `isa/forge.asm`
  assembles (nasm) and links (`ld`, not `cc` — the harness is a
  `_start` program with no `main`), exit 0. Run: **278 P, 0 F,
  exit 0**. Under `seccomp_run`: same 278 P + supervisor line
  `seccomp execve_allowed=1 denied=0`.
- `opcode-engine-run`: shipped `opcode-engine/engine.elf` runs,
  **278 P, 0 F, exit 0** (279 bytes incl. newline) — matches
  `validation.json` (278 invariants).
- `cipher-build`, `cipher-tests`, `cipher-subleq-ctr`: see §8.

FAIL (attempted for real, failed at the same missing toolchain):
- `perl-driver`: `perl perl/driver.pl` — real exit **2**. Stages 0–1
  pass (Racket precheck ok, 21 productions; Perl eval result 96),
  then dies: `patscc not found (set FORGE_PATSCC)`. No ELF produced.
- `perl-vtpu-lower`: real exit **255**. Racket precheck ok, Perl
  eval ok (`out=-3,1,-6,1`), then `Can't exec "patscc"` at the ATS
  gate; no C++ emitted.
- `perl-sexpr-build`: `forge_sexpr.pl --build` fails at
  `patscc -tcats ForgeSexpr.sats` (`Can't exec "patscc"`), no ELF.
  All three fail only because ATS2 (`patscc`) is not installed.

NOT-RUN (attempted to locate, toolchain absent, never counted as pass):
- `ats-typecheck`: `patscc` not installed — no ATS file typechecked.
- `oberon-backend`: see §5.
- `factor-runtime`: Factor language runtime not installed;
  `/usr/bin/factor` is GNU coreutils `factor`, not the language.
  No `.factor` file was loaded.
- `make conformance` (`tests/scripts/run-conformance.sh`): real
  exit **2** — `: FORGE_OBERON_COMPILE: set FORGE_OBERON_COMPILE
  to an Oberon runner command...` (adapter does not exist).
  The C pipeline in §2 is the working substitute, not a claim
  that conformance passed.

## 4. Benchmarks that exist in the Forge-IR tree

There is no benchmark target in the Forge-IR Makefile and no
`*bench*` file in the tree. "All benchmarks" therefore means every
test/check that exists, all listed in §3. Timings where tools print
them: Racket expand ~0.2 s, `make source-test` ~0.6 s, full
`build-full.sh` ~10 s. No benchmark numbers were invented.

## 5. Oberon — toolchain installed, backend does NOT compile

Installed by the Oberon worker (full report:
`~/workspace/forge-ir-oberon-toolchain-report.md`):
OBNC 0.17.2 from source (https://miasap.se/obnc/downloads/obnc_0.17.2.tar.gz,
233,220 B, SHA-256 `f672663e…5f47ec`), `./build
--c-int-type=longlong --prefix=/home/hatch/workspace/tools/obnc`,
exit 0; `libgc-dev` via apt. 64-bit INTEGER verified with a scratch
module. gm2 13.3.0 is also present but is GNU Modula-2, not Oberon-07.

Compile results (OBNC 0.17.2, on copies in `/tmp/oberon-build`,
repo untouched):
- `IR.Mod`: **FAIL** — `obnc-compile: IR.Mod:18: error: undeclared
  type: LONGINT`, exit 1. OBNC has no `LONGINT` predeclared type at
  all (confirmed with a minimal repro).
- `Parser.Mod`, `X64.Mod`, `Driver.Mod`: **FAIL** — `module imported
  by … not found: Texts`, exit 1. No `Texts` module exists in OBNC.
- `ForgeElf.Mod` (extra): **PASS**, exit 0, produced executable runs.

Two independent blockers, either alone fatal: `LONGINT` is used in
8 places (IR.Mod, Parser.Mod, X64.Mod), and the `Texts` API
(`Text`/`Reader`/`Writer`, `Load`/`Store`, `ReadString`/`ReadInt`,
`WriteString`/`WriteInt`/`Write`, `OpenReader`/`OpenWriter`/
`CloseWriter`/`Append`, `Writer.buf`) does not exist in OBNC.
The straightforward fix — replace `LONGINT` with `INTEGER`
(64-bit in this OBNC build) and write a minimal `Texts` module —
is a repo source change and was NOT done; it is the next step if
Ahmad wants the Oberon leg real. Until then the C adapter (§2) is
the backend that actually runs, and `Driver.Compile` never ran.

## 6. SUBLEQ implementations — benchmarks run for real

Repo: `~/workspace/subleq-implementations`, head `64413bf`
("Add 10000x hyperfine benchmark results"). License AGPL-3.0-only.
One local fix was needed (recorded, not hidden): `programs/ibx.rkt`
used `sqr` under `#lang racket/base` without requiring it, so
`make ibx` failed with `sqr: unbound identifier`. Added
`racket/math` to its require line; the file is otherwise unchanged.

- `make ibx`: **PASS** — "IBX-1 / Racket: PASS (small vector +
  N=1024 energy invariant)", energy before 24654, after 25245696
  (scale 1024). Small vector re `(-3 5 5 -3)`, im `(5 1 -1 -5)`.
- `make ibx-subleq`: SUBLEQ butterfly `(1 2 3 4) -> (-3 5 5 -1)` in
  **41 steps**, exit 0. The result is correct for a single butterfly
  (RA = 1−4 = −3, IA = 2+3 = 5, RB = 1+4 = 5, IB = 2−3 = −1), and
  matches the README's claimed result — but the program prints
  "Expected native: (-1 5 5 -1)", which is WRONG (−1 ≠ 1−4), and
  the program performs no comparison, so its exit 0 does not
  certify that printed expectation. Recorded as a repo bug, not a
  pass of the comparison.
- `make ibx-c23`: **PASS** — "C23 small vector: PASS", "C23 N=1024
  energy: before=24654 after=25245696 scale=1024 PASS"
  (gcc `-std=c2x -O2`).
- `make test-racket`: **189 tests passed**, exit 0 ("All Racket
  SUBLEQ verification obligations passed successfully!").
- `make macros`: exit 0, every sasm macro measured on both machines
  (directive + original), all correct (e.g. `ACC+MAJ` 7 steps,
  `LOAD-NEXT` 9, `STORE-NEXT` 13).
- `make -f Makefile.debugger test`: exit 0 — audit-checked PASS
  (0 failures), debugger tests fails=0, oracle sweep
  **runs=131128 fails=0** (u16toa steps min 396 max 1223 mean 934;
  i16toa min 411 max 1266 mean 945, 65536 values each).
- `racket bench/bench.rkt --only racket`: **failures=0**, 21.7 s.
  SHA-256 STEPS (directive machine): 101,967 (empty, 1 block),
  102,856 ("abc"), 206,160 (448-bit, 2 blocks), 416,161 (247 bytes,
  4 blocks); marginal cost ≈ 104,159 steps/block; original machine
  ≈ 1.45% more. Keystream: directive 102.000 steps/word marginal,
  original 178.893 (ratio 1.754). Wall clock (secondary data):
  SHA-256 64-block message 6,661,851 steps, 201.8 ms in-process
  (33,016,611 instr/s); keystream 10,000 words 1,020,014 steps,
  25.4 ms in-process (40,228,173 instr/s).
- `racket bench/sha256-vectors.rkt --only racket`: **checks=9,
  failures=0**. All three NIST vectors (`""`, `"abc"`, 448-bit)
  match on the directive machine (in-process + separate process)
  and the original machine. Digests: empty
  `e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855`,
  "abc"
  `ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad`,
  448-bit
  `248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1`.
- `racket bench/killer-app.rkt --only racket`: **checks=12,
  failures=0**. Keystream outputs equal the plain-Racket reference
  on directive and original machines (N=1000: 102,014 / 178,979
  steps; N=10000: 1,020,014 / 1,789,082 steps); bad headers trap;
  without wrap emulation 0 of N words match (as designed).

Not run: `--only forth,factor,lean` variants (gforth, Factor,
Lean toolchains not installed here); `make bench` / `sha256` /
`killer-app` Makefile targets depend on `lean` and were run
directly with `--only racket` instead — the Racket numbers above
are the real ones, the other implementations were not claimed.

## 7. SUBLEQ Turing — NOT re-run here (two hard blockers, stated plainly)

Repo: `~/workspace/subleq-turing` (Ahmad: "Go", 2026-12-27).
`src/verify.rkt` / `trace.rkt` are the harness Ahmad meant, but
they cannot run on this machine:
- `src/turing.rkt:53` requires
  `../../subleq-isa-racket/subleq/machine.rkt` — that sibling repo
  does not exist here, and no public repo by that name was found
  (GitHub search: 0 results; `git ls-remote` fails with an auth
  prompt). Attempted load: `cannot open module file … no such file
  or directory`. So `verify.rkt`, `trace.rkt`, `measure.rkt` all
  fail at the same require.
- `verify.rkt` additionally requires `../../nova-elf/elf/elf.rkt`
  and `codec.rkt`. A `nova-elf` clone exists locally but its
  content failed an execution-risk check, and per that check it
  was not run, loaded, imported, or built. No exception was made.

What WAS checked without executing anything: the shipped artifact
hashes in `artifact/manifest.json` against `sha256sum` of the files:
- `turing_increment.nova.elf` (2,672 B):
  `db67a7a8493da66f6151607426fc6e6d705d15fd3ea54d3ac058722ea84cfc63`
  — matches manifest and README.
- `turing_increment.nova.hex16` (5,344 B):
  `c4179b5f5f7442cecb673a3e6272f4ea02848c9f5e6a681e96a0157f7d36903d`
  — matches. `turing_increment.nova.romhex` (4,968 B, 276 lines):
  `b8fb21e418d433d7eba5b59759fb840033b324b0d72edfff47767923beed8098`
  — matches. Manifest claims: 276 cells, image SHA-256
  `fe289e0931f7bd3a19fe394422213400986fb846b2094700b70914765340d099`,
  exhaustive "0 mismatches / 256 inputs (ELF-loaded image)",
  Rosette/Z3 "delta totality/determinism PROVED, halt-is-identity
  PROVED, increment-for-all-8-bit-n PROVED". Those are the repo's
  own claims, verified only as far as the artifact hashes above —
  the exhaustive check and the Rosette proofs were NOT re-run here.

## 8. Stream cipher — vetted hash-CTR, two independent implementations

Route taken: SHA-256 in CTR mode, using the SHA-256 already in
`subleq-implementations` (FIPS 180-4, NIST-verified in SUBLEQ,
§6) as the keystream generator. The repo's own keystream program
(`programs/keystream.rkt`) is explicitly "a TOY cipher, not
secure" (Numerical Recipes LCG + add mod 2^32) and was NOT used as
the cipher — only its streaming shape (counter, block, XOR,
round-trip) was reused, with the hash as the generator. No cipher
and no hash was invented.

Construction (both implementations, identical):
```
keystream block i = SHA-256(key || counter_be64), counter from 0
ciphertext        = plaintext XOR keystream
```
32-byte key, 64-bit big-endian counter, one SHA-256 output per
32-byte block. Decryption is the same XOR. Integer-only, no float,
no Python in the deliverable.

### 8a. SUBLEQ implementation — `cipher/hash_ctr_subleq.rkt`
Keystream blocks are computed by running the repo's SUBLEQ SHA-256
image (433,968 cells) on the directive machine
(`racket/subleq.rkt`), 40-byte input per block. Each block is
cross-checked against Racket's built-in `sha256-bytes`
(`file/sha1`), an independent implementation.
Result: **checks=13, failures=0**, 3.9 s.
Keystream blocks (key `0x00..0x1f`):
- counter 0: `a9d6e500293a88bd38cbe213d07ab71f8cb2258552072a01bdf1c40be527f4d0`
- counter 1: `6061c4386d7a1788ba52e2e8b2ee6fe6137644ec75a70bf7042cfd67a1e57bd3`
- counter 2: `7365a07b4571dc929c3629031f2b3b815637f619ae346d4a72c408ddbd3980e3`
Round-trip: 0, 33 and 1000 bytes identical; determinism holds;
different key and different start counter change the ciphertext;
flipping one ciphertext byte changes the decrypted output.

### 8b. C implementation — `cipher/sha256.c`, `cipher/hash_ctr.c`, `cipher/test_hash_ctr.c`
SHA-256 written from scratch from FIPS 180-4 (H(0), K constants,
schedule, compression, padding), `uint32_t`/`uint64_t` only, built
gcc 13.3 and clang-23 `-std=c11 -Wall -Wextra -Werror -O2`
(gcc 13 does not accept `-std=c23`; no C23-only features are used).
Rebuilt from clean and run independently: **13 PASS, 0 FAIL**,
exit 0:
- SHA-256 known answers: `""` → `e3b0c442…2b855`, `"abc"` →
  `ba7816bf…15ad`, 1,000,000×`'a'` → `cdc76e5c…7112cd0`.
  (A transcription slip was caught during testing: the million-`'a'`
  vector as first written ended `…7112cd056` — 66 hex chars,
  impossible for a 32-byte digest. `sha256sum` on a 1,000,000-byte
  file of `'a'` independently gave `…7112cd0`; the test now uses
  the correct value and rejects expected vectors of wrong length.)
- CTR keystream blocks for counters 0/1/2 match `sha256sum` on the
  40-byte inputs (built with shell `printf`, `wc -c` verified 40
  bytes) — and match the SUBLEQ blocks in §8a exactly.
- Round-trip: 0, 33, 1000 bytes identical. Determinism holds.
  One-bit key change and counter change both change ciphertext.
  Tamper: flipping ciphertext bit 17 changes only decrypted byte
  17 (`0x3a` → `0x3b`) — expected XOR-malleability; no
  authentication is claimed. This is a stream cipher, not AEAD.

The two implementations agree on every keystream block tested.
That agreement — SUBLEQ machine vs C, both against `sha256sum` —
is the cipher's verification, not a self-graded claim.

## 9. Corrections to earlier drafts of this work (recorded, not hidden)

1. An earlier draft of `build-full.sh` recorded `PASS oberon-ir`
   and `PASS factor-load` for steps that only echoed a message
   after detecting a binary on PATH. That was exactly the
   "grading its own homework" failure Ahmad called out. Both
   steps were removed; §3 now records them as NOT-RUN with the
   real reasons. (The `factor` detection was doubly wrong:
   `/usr/bin/factor` is GNU coreutils, and its `--version`
   succeeding says nothing about the Factor language.)
2. `ptx_load`'s run exit was first reported as 0 — that was
   `tail`'s exit code through a pipe, not the program's. The real
   exit is **2** (libcuda absent), as the repo README already says.
   The same pipe mistake affected the first `driver.pl` /
   `vtpu_lower.pl` reports; the real exits are 2 and 255.
3. `test_parity` was first run with no input file and hung on
   stdin for ~10 minutes; that was a harness mistake, fixed by
   passing the TSV file. With the file it runs in milliseconds.

## 10. What is still not done

- **Oberon backend**: does not compile under OBNC 0.17.2
  (LONGINT + Texts, §5). Next step if wanted: replace LONGINT
  with INTEGER (64-bit in this build) and write a minimal Texts
  module — a repo source change, not done here. The C adapter
  (§2) is the working backend in the meantime.
- **Factor runtime**: language runtime not installed; no `.factor`
  file loaded; the conformance Factor adapter still does not exist.
  The C `--run` mode is the working substitute.
- **ATS2**: `patscc` not installed; no proof file typechecked here;
  `driver.pl`, `vtpu_lower.pl`, `forge_sexpr.pl --build` all fail
  at the ATS gate (exit 2 / 255 / 1). Installing ATS2 0.4.2 was
  delegated to a helper whose result was removed by a safety
  classifier; that work was not continued, per the removal notice.
- **`make conformance`**: exit 2, adapters missing (§3).
- **SUBLEQ Turing**: exhaustive check and Rosette proofs not
  re-run here (§7) — blocked on the missing `subleq-isa-racket`
  sibling and the execution-risk hold on `nova-elf` content.
- **CUDA/PTX**: no GPU, no libcuda; `ptx_load` exits 2, PTX never
  assembled or run on a GPU.
- **SUBLEQ Forth/Factor/Lean engines**: not run (toolchains absent);
  only the Racket engines were benchmarked (§6). The 10000x
  hyperfine results in `benchmarks/` are the repo's recorded
  numbers, not re-run here.
- **License header**: not applied in this copy (see header note).
  The headered copy is `~/workspace/forge-ir-staging` with its own
  report; the dual-license question was dropped by Ahmad
  ("Never mind") and is not pursued here.

## 11. Files produced by this job (all local, in this staging copy)

- `tools/ir_x64.c` — C IR parser/validator/NASM emitter/interpreter.
- `build-full.sh`, `Makefile` (+`full`, `ir-adapter` targets),
  `build-full/build-full.log` — full build + log.
- `cipher/sha256.h`, `cipher/sha256.c`, `cipher/hash_ctr.h`,
  `cipher/hash_ctr.c`, `cipher/test_hash_ctr.c`, `cipher/README.md`
  — C hash-CTR cipher + tests.
- `cipher/hash_ctr_subleq.rkt` — SUBLEQ hash-CTR cipher + tests.
- `REPORT.md` — this file.
- Local fix in `~/workspace/subleq-implementations/programs/ibx.rkt`
  (one line: require `racket/math` for `sqr`) and generated
  artifacts in that repo from the test runs (`verification-results/`
  not written — bench was run with `--only racket` to stdout only;
  `debugger/subleq_dbg`, `microcode/tinyprintf/test-oracle` binaries
  built by `make -f Makefile.debugger test`).

## 12. Addendum — the rest, completed for this PR (2026-12-27/28)

- **Oberon backend: NOW COMPILES AND RUNS.** `backend/oberon/` was
  ported to OBNC 0.17.2: `LONGINT` → `INTEGER`, new minimal `Texts.Mod`,
  new `Main.Mod` CLI entry. Headline correction: the stock OBNC install
  has 32-bit `INTEGER`, not 64-bit — a private 64-bit OBNC 0.17.2 build
  (`--c-int-type=longlong`) is required, see
  `docs/oberon-obnc64-report.md`. Latent bugs fixed: `Parser.Number`
  mis-parsed every number; `X64.Long` assumed truncating MOD (OBNC
  DIV/MOD are floor-based); OBNC's `OBNC_DIV` miscompiles near
  MIN(INTEGER) (worked around, not patched). End-to-end: emitted NASM
  byte-identical to the C adapter's output, native binary exits 96.
- **ATS2: NOW INSTALLED AND PASSING.** ATS2 0.4.2 built from the
  official tarball (hashes verified, see `docs/ats2-report.md`).
  All 8 proof files typecheck (`patscc -tcats`, exit 0). `perl/driver.pl`,
  `perl/vtpu_lower.pl`, and `perl/forge_sexpr.pl --build` now exit 0.
- **Factor runtime: STILL NOT RUN.** The Factor language runtime could
  not be installed/verified in this pass; no `.factor` file was loaded
  and the `FORGE_FACTOR_RUN` adapter does not exist, so
  `make conformance` does not complete. Recorded as NOT-RUN in
  `build-full.sh`; the C `--run` mode is the working substitute.
- **SUBLEQ Turing: STILL NOT RE-RUN** (§7 blockers stand: missing
  `subleq-isa-racket` sibling; `nova-elf` content under an
  execution-risk hold, not run/loaded/built).
- **Organization in this PR:** `REPORT.md` → `docs/full-compiler-report.md`;
  `compiler/expand-tests.rkt` → `tests/expand-tests.rkt`;
  `v2/test_parity.cpp`, `v2/test_vtpu.cpp` → `tests/v2/` (include path
  updated to `../v2/forge_vtpu.hpp`); `Makefile` and `build-full.sh`
  paths updated. New files: `tools/ir_x64.c`, `build-full.sh`,
  `cipher/`, `backend/oberon/Texts.Mod`, `backend/oberon/Main.Mod`,
  `docs/ats2-report.md`, `docs/oberon-obnc64-report.md`, `.gitignore`
  (build artifacts). The Sovereign Leviathan license header (SL-AGPL3-001)
  is applied to the 57 files from the earlier staging plus the new files
  in their own comment syntax. Pre-existing SPDX lines
  (`AGPL-3.0-only OR LicenseRef-SnapKitty-Opaque-1.0` /
  `OR LicenseRef-Commercial`, the latter referencing license files that
  do not exist in the repo) were left untouched — whether the new header
  supersedes them is a licensing decision, not resolved here. No
  dual-licensing work was done.
