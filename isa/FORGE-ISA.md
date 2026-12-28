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

# FORGE ISA — derived from opcode-engine/engine.bin

Status: reverse-engineered specification. Every count, offset, and
encoding below was measured from the bytes of
`opcode-engine/engine.bin` on this host. The ELF was not executed for
this document. `validation.json` claims were not used as evidence;
where they agree with measurement, measurement is cited.

## 1. Image identity (measured)

| Property | Value |
|---|---|
| File | `opcode-engine/engine.bin` |
| Size | 117,487 bytes (`0x1CAEF`) |
| SHA-256 | `d51909a0305fb66f196905d8b78ee2b1eb9d201e3d020234a1a0caae298df7ea` |
| `engine.hex` | 25,377 lines; concatenation of hex lines `cmp`-equals `engine.bin` |
| Disassembler | GNU objdump 2.42 (Ubuntu), `-D -b binary -m i386:x86-64 --insn-width=16` |
| Decoded instructions | 25,377 |
| Bad decodes | 0 |
| Distinct mnemonics | 65 |
| Instruction lengths | 1B:210, 2B:1,124, 3B:11,009, 4B:4,707, 5B:2,518, 6B:375, 7B:1,872, 8B:194, 9B:2, 10B:3,366 |
| Mean instruction length | 4.63 bytes |
| Indirect call/jump | 0 (every control transfer has a direct target) |
| Privileged/trap instructions | 0 observed (`hlt/int3/int/rdmsr/wrmsr/cli/sti/in/out/cpuid/rdtsc` all absent) |
| Syscall sites | 2 (offsets `0x1CA5B`, `0x1CA71`) |
| `ret` sites | 4 (`0x1CA8C`, `0x1CAC6`, `0x1CAD0`, `0x1CAEE`) |

The image is position-dependent only through RIP-relative operands.
All offsets in this document are image offsets (entry = offset 0).
The companion ELF (read with `readelf`, not run) maps `.text` at
`0x401000` with entry `0x401000`, file size `0x1CAEF`, and a RW
`.bss` of `0x12928` bytes at `0x41E000`; i.e. image offset `X`
corresponds to virtual address `0x401000 + X`, and the data region
below starts at image-relative `0x1D000` = `0x41E000`.

## 2. Instruction mix (measured)

Top mnemonics by count (of 25,377):

| Mnemonic | Count | Share |
|---|---:|---:|
| `add` | 4,122 | 16.24% |
| `movabs` | 3,366 | 13.26% |
| `xor` | 3,215 | 12.67% |
| `rol` | 2,804 | 11.05% |
| `mov` | 2,022 | 7.97% |
| `movq` | 1,092 | 4.30% |
| `cmp` | 778 | 3.07% |
| `imul` | 533 | 2.10% |
| `push` / `pop` | 401 / 401 | 1.58% each |
| `sub` | 394 | 1.55% |
| `call` | 282 | 1.11% |
| `mul` | 225 | 0.89% |
| `adc` | 224 | 0.88% |
| `inc` | 215 | 0.85% |
| `ror`, `shl` | 212 each | 0.84% |
| `lea` | 210 | 0.83% |
| `tzcnt`, `sar` | 205 each | 0.81% |
| `shr` | 204 | 0.80% |
| `xchg`, `lzcnt` | 203 each | 0.80% |
| `div`, `bswap` | 201 each | 0.79% |
| `or` | 199 | 0.78% |
| `popcnt` | 195 | 0.77% |
| `dec` | 193 | 0.76% |
| `jge` | 192 | 0.76% |
| `crc32` | 191 | 0.75% |
| `not` | 190 | 0.75% |
| `and` | 189 | 0.74% |
| `sbb` | 187 | 0.74% |
| `movzbl`, `cmovb` | 186 each | 0.73% |
| `setg` | 182 | 0.72% |
| `pshufd` | 181 | 0.71% |
| `movslq` | 177 | 0.70% |
| `rorx` | 174 | 0.69% |
| `neg` | 172 | 0.68% |

Remaining mnemonics (complete inventory, 65 total):
`adc add and bswap call cmovb cmp cmpb crc32 crc32q dec div imul inc
jae jb jbe je jge jmp jne lea lzcnt mov movabs movb movd movdqu movq
movslq movzbl mul neg not or paddd paddq pand pmaddwd pmulld pmuludq
pop popcnt por pshufd psubd psubq push pxor ret rol ror rorx sar sbb
sete setg shl shr sub syscall test tzcnt xchg xor`.

Control flow totals: `call` 282, conditional/unconditional jumps 240
(`jge` 192, `jb` 20, `jmp` 9, `jbe` 6, `je` 5, `jne` 5, `jae` 3),
`ret` 4, `syscall` 2. Branches: 208 forward, 32 backward.
Longest straight-line run without a control transfer: 121
instructions. Memory-operand instructions: 1,102.

Register operand mentions (top): `rax` 6,673, `rcx` 3,567,
`r14` 2,169, `r9` 2,148, `r13` 2,137, `rsi` 2,135, `rdi` 2,122,
`rbx` 2,121, `r8` 2,114, `r10` 2,094, `r15` 2,090, `r12` 2,055,
`r11` 2,030, `xmm0` 1,451, `rip` 877, `rdx` 736, `xmm1` 735.
XMM usage: `xmm0` 1,451, `xmm1` 735, `xmm7` 14, `xmm3` 9,
`xmm2` 4, `xmm4`/`xmm5`/`xmm6` 2 each.

`movabs` immediates: 3,366 sites, 3,362 distinct 64-bit constants.
`push`/`pop` are exactly balanced per register (401 each;
e.g. `r12` 52/52, `r15` 45/45, `r13` 44/44).

## 3. Program structure (measured)

The image is one straight-line main body plus three subroutines at
the tail. There is no dispatch table, no indirect branch, and no
data embedded in the instruction stream that disassembles as bad
bytes: linear sweep from offset 0 decodes all 117,487 bytes.

| Region | Offsets | Size | Role (from code) |
|---|---|---:|---|
| Entry / main | `0x00000`–`0x1CA73` | 117,363 B | init, 278 check blocks, report, exit |
| `check` | `0x1CA73`–`0x1CA8D` | 26 B | compare-and-record helper, 278 call sites |
| `isqrt` | `0x1CA8D`–`0x1CAC7` | 58 B | integer square root, 1 call site |
| `fib` | `0x1CAC7`–`0x1CAEF` | 40 B | recursive Fibonacci, 3 call sites (2 self-recursive) |

### 3.1 Entry sequence (offsets 0x00–0x91)

1. Zero all 15 general registers (`xor r64,r64`, offsets
   `0x00`–`0x2D`) and `xmm0`–`xmm7` (`pxor`, `0x2D`–`0x4D`).
   `rsp` is not touched; the image assumes a valid stack.
2. `lea 0x1D000(%rip),%rdi` — data buffer base.
3. LCG fill of 4,096 bytes at `0x1D000`: state seeded
   `0x0123456789ABCDEF`, multiplier `0x5851F42D4C957F2D`,
   increment `0x14057B7EF767814F`; each step stores
   `(state >> 56)` as one byte (`0x74`–`0x8F` loop, `jb` back-edge).
   These are the PCG64 multiplier/increment constants as immediates.

### 3.2 Check blocks and the `check` helper

Main contains 278 check blocks in sequence. Each block computes a
64-bit value in `rax`, loads an expected constant into `rdx` with
`movabs`, loads a sequential index into `ecx`, and calls `check`.
Measured: the 278 indices are exactly `0,1,2,…,277` in order.

`check` at `0x1CA73` (complete listing):

```asm
1ca73: cmp    %rdx,%rax        ; actual (rax) vs expected (rdx)
1ca76: sete   %al
1ca79: movzbl %al,%eax         ; 1 if equal, 0 otherwise
1ca7c: imul   $0xa,%eax,%eax
1ca7f: add    $0x46,%eax       ; 'F'=0x46, 'P'=0x46+10=0x50
1ca82: lea    0x2f800(%rip),%rdx
1ca89: mov    %al,(%rdx,%rcx,1) ; result[index] = 'P'/'F'
1ca8c: ret
```

Contract: `rax` = actual, `rdx` = expected, `rcx` = index;
clobbers `rax`, `rdx`; writes one byte at `0x2F800 + index`.

Early blocks are recognizable algorithms over the 4 KiB buffer
(from constants and loop shape, e.g. CRC-32 polynomial
`0xEDB88320` at `0xC8`, FNV-1a offset `0xCBF29CE484222325` and
prime `0x100000001B3` at `0x15D`/`0x167`, Adler modulus `0xFFF1`
at `0x109`). The bulk of the image is generated straight-line
mixing blocks: load 11–12 `movabs` constants into
`rbx,rsi,rdi,r8–r15`, then apply long `add/xor/rol` chains
folding each register into `rax` with a rotate between folds,
plus `adc/sbb/imul/mul/div/crc32/popcnt/lzcnt/tzcnt/bswap/
xchg/cmovb/setg/jge`-skip and SSE2 (`movq/paddq/psubq/pand/por/
pxor/paddd/psubd/pmulld/pmuludq/pshufd`) operations. The `jge`
192 sites are short forward skips (conditional single-instruction
perturbation), not loops; only 32 branches go backward (the real
loops).

### 3.3 Report and exit (offsets 0x1CA25–0x1CA73)

After the last check (index `0x115` = 277):

1. Count bytes at `0x2F800[0..0x116)` not equal to `0x50` ('P')
   into `rbx` (`cmpb $0x50`, `je` skip increment).
2. Store `'\n'` (0x0A) at `0x2F800 + 0x116`.
3. Syscall 1 at `0x1CA5B`: `rax=1` (write), `rdi=1` (stdout),
   `rsi=0x2F800`, `rdx=0x117` (278 result chars + newline).
   Note: `rsi` is set by `lea` at `0x1CA25` before the count loop
   and preserved through it.
4. `rdi = min(fail_count, 0xFF)` (`mov $0xff,%edi; cmp; cmovb`).
5. Syscall 2 at `0x1CA71`: `rax=0x3C` (60, exit), `rdi` as above.

These are the only two syscall sites in the image, and the
immediate `rax` values at both sites fix the numbers: write(1)
and exit(60). No other kernel interface exists in the bytes.

### 3.4 Subroutines

`isqrt` at `0x1CA8D`: classic bit-by-bit integer square root.
Input `rdi`, result `rax`; starts with bit `0x4000000000000000`,
shifts right by 2 until `bit <= n`, then the standard
subtract-and-shift loop. One call site in main.

`fib` at `0x1CAC7`: recursive Fibonacci. `n < 2` returns `n`;
otherwise pushes `rbx`/`rdi`, recurses on `n-1` and `n-2`, sums.
Three call sites: one in main, two self-recursive. Stack depth is
therefore data-dependent; no other recursion exists in the image.

### 3.5 Memory map (image-relative, from RIP-relative targets)

69 distinct RIP-relative targets, all at or above `0x1D000`
(past the end of the image), i.e. a zero-initialized data region:

| Region | Offsets | Observed use |
|---|---|---|
| Buffer A | `0x1D000`, 4,096 B written by LCG loop | input data for early algorithm blocks (8 RIP refs) |
| Buffer B | `0x1E000` | 1 RIP ref |
| Region C | `0x2E000`, `0x2E600` | 1 RIP ref each |
| Slot array | `0x2F600`–`0x2F800`, 64 slots × 8 B (`0x2F600,0x2F608,…,0x2F7F8`) | 64-bit spill/state slots; 877 RIP-relative mentions total, ~5–21 refs per slot |
| Result array | `0x2F800`, 278 B + newline | 'P'/'F' per check index |

No RIP-relative target points inside the image; code and data are
fully separated. All other memory operands are register-indexed
(`(%rsi,%rcx,1)` style) or stack push/pop.

## 4. FORGE ISA (abstraction over the measured image)

The image is x86-64 machine code, not a custom encoding. The
FORGE ISA defined here is the semantic instruction set the image
actually exercises — the contract a FORGE compiler backend must
emit and a FORGE runtime must provide to reproduce this image
class. It is derived from §2–§3, not invented: every operation
below occurs in the bytes, with the measured count.

### 4.1 Machine model

- 15 × 64-bit general registers (`rax rbx rcx rdx rsi rdi rbp
  r8–r15`), stack pointer assumed valid at entry, flags for
  compare/conditional select.
- 8 × 128-bit SSE registers (`xmm0–xmm7`), of which `xmm0`/`xmm1`
  carry the vector work (2,186 of 2,219 XMM mentions).
- Byte-addressed data region separate from code; code is
  execute-only in effect (no self-reference, no embedded data).
- Entry state: all registers zeroed by the image itself; the
  only environmental assumptions are a valid stack and the two
  syscalls in §4.5.
- Word size 64-bit; 32/16/8-bit sub-register forms occur
  (`ecx`, `edx`, `cl`, `al` mentions) and zero-extend on 32-bit
  writes per x86-64 rules.

### 4.2 Instruction classes

| Class | Operations (measured count) | Semantics required |
|---|---|---|
| Constant load | `movabs` imm64→r64 (3,366; 3,362 distinct), `mov` imm32 (part of 2,022) | full 64-bit immediate materialization is the dominant constant mechanism |
| Move | `mov` (2,022), `movq` GPR↔XMM (1,092), `movzbl` (186), `movslq` (177), `movd/movdqu/movb` (13), `xchg` (203), `lea` (210) | register, memory, zero/sign-extending, and address-computation forms |
| Integer ALU | `add` (4,122), `xor` (3,215), `sub` (394), `adc` (224), `sbb` (187), `or` (199), `and` (189), `not` (190), `neg` (172), `inc` (215), `dec` (193) | wrapping 64-bit arithmetic with carry flag for `adc/sbb` chains |
| Rotate/shift | `rol` (2,804), `ror` (212), `rorx` (174), `shl` (212), `shr` (204), `sar` (205) | rotate-by-immediate is the core mixing primitive |
| Multiply/divide | `imul` (533), `mul` (225), `div` (201) | 64×64→128 unsigned `mul/div` via `rdx:rax`; signed `imul` two/three-operand |
| Bit operations | `popcnt` (195), `lzcnt` (203), `tzcnt` (205), `bswap` (201), `crc32` (191) + `crc32q` (1) | BMI1/SSE4.2 class; `crc32` is a hardware primitive here, not a loop |
| Compare/select | `cmp` (778), `cmpb` (3), `test` (4), `cmovb` (186), `setg` (182), `sete` (1) | flag-setting compare, conditional move, set-on-condition |
| SIMD (SSE2) | `pshufd` (181), `paddd` (64), `pmulld` (63), `psubd` (50), `pxor` (50), `pmuludq` (41), `por` (34), `psubq` (28), `paddq` (24), `pand` (22), `pmaddwd` (1) | packed 32/64-bit integer lanes on `xmm0/xmm1` |
| Control | `call` direct (282), `ret` (4), `jmp` (9), `jge` (192), `jb` (20), `jbe` (6), `je` (5), `jne` (5), `jae` (3) | direct branches only; no indirect control flow anywhere |
| Stack | `push` (401), `pop` (401), exactly balanced per register | spill/restore of the 11 working registers |
| System | `syscall` (2) | write(1) and exit(60) only, §4.5 |

### 4.3 Calling convention (as exercised)

- `check(actual=rax, expected=rdx, index=rcx)`: clobbers
  `rax, rdx`; writes result byte; returns via stack `ret`.
- `isqrt(n=rdi) -> rax`; `fib(n=rdi) -> rax`, `fib` preserves
  `rbx` and `rdi` across recursion via push/pop.
- Working set across check blocks: `rbx, rsi, rdi, r8–r15` hold
  block constants; `rax` is the accumulator; `rcx` is the loop
  counter / check index; `rdx` is expected-value / high-half.
- No frame pointer discipline (`rbp` zeroed at entry, used as a
  general register); no red-zone reliance observable; stack use
  is push/pop and `call` return addresses only.

### 4.4 Program contract (the "full image" semantics)

A conforming FORGE image of this class:

1. Zeroes all registers, fills a 4 KiB deterministic buffer
   (LCG, §3.1), then executes N independent check blocks.
2. Each block reduces its computation to one 64-bit value in
   `rax` and records pass/fail against an embedded expected
   constant via `check` — expected values are immediates in the
   instruction stream (`movabs rdx`), not data tables.
3. Emits exactly N result characters plus newline on stdout in
   one write, and exits with `min(failures, 255)`.
4. Touches no file, no network, no clock, no randomness source:
   the only inputs are the embedded constants. Output is a pure
   function of the image bytes.
5. For this image N = 278. Whether each check passes is a
   property of execution and is not asserted here; this document
   did not run the image.

### 4.5 System interface

Exactly two syscalls, both at fixed sites with immediate numbers:

| Site | Number | Args | Meaning |
|---|---|---|---|
| `0x1CA5B` | 1 (write) | fd=1, buf=`0x2F800`, len=279 | result line |
| `0x1CA71` | 60 (exit) | code=`min(fail,255)` | process exit |

A FORGE runtime hosting this ISA needs no other kernel surface.

### 4.6 Encoding notes for a FORGE backend

- Dominant encodings are 3-byte REX-prefixed register ops
  (11,009) and 10-byte `movabs` (3,366). A backend emitting this
  class should expect ~4.6 bytes/instruction and ~13% of the
  instruction stream spent on 64-bit constants; constant pooling
  would change the image class and break the
  expected-value-as-immediate contract in §4.4.
- The fold pattern `rol $k,%rax; xor/add %rX,%rax` repeated over
  the 11 working registers is the canonical mixing block; the
  rotate amounts are immediates in the stream.
- Conditional perturbation is `cmp; jge +skip` over one
  instruction (192 sites), and selection is `cmovb`/`setg`;
  there are no branch tables and no data-dependent control flow
  beyond loops (32 backward branches) and `fib` recursion.

## 5. Reproduction

```sh
cd opcode-engine
sha256sum engine.bin
objdump -D -b binary -m i386:x86-64 --insn-width=16 engine.bin
perl -ne 'chomp; print pack("H*",$_)' engine.hex | cmp - engine.bin
readelf -lW engine.elf   # headers only; do not need to run it
```

Counts in §1–§3 come from parsing that objdump output
(mnemonic, length, call/jump target, RIP-relative comment target,
syscall/ret site extraction) with a Perl script; no Python, no
execution of the image.
