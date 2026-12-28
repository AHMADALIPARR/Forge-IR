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
# Oberon-07 backend under OBNC 0.17.2 — report

Work dir: `~/workspace/forge-ir-rest/oberon` (copy of `~/workspace/forge-ir-full-compiler`;
the full-compiler copy and `~/workspace/forge-ir-staging` were not touched).
No push, no commit, no PR.

## Toolchain (the headline finding)

The task premise — "INTEGER is 64-bit in this OBNC build" — is FALSE for the
installed OBNC at `~/workspace/tools/obnc` (INTEGER is 32-bit there; a test
program assigning 9223372036854775807 warns `> 2147483647`).
The OBNC *source* tree at `~/workspace/tools/obnc-src/obnc-0.17.2` is configured
`cIntType=longlong` in its CONFIG, but the installed build does not reflect it
(its `OBNCConfig.h` has the default `OBNC_CONFIG_INT`).

So I built a private 64-bit OBNC 0.17.2 from that source into
`tools/obnc64` (prefix `~/workspace/forge-ir-rest/oberon/tools/obnc64`,
source copy `tools/obnc-src-64`), `--c-int-type=longlong`, leaving the shared
install untouched. Verified with a test program under the new build:

```
9223372036854775807
-9223372036854775808
2147483648
```

i.e. INTEGER is 64-bit there, so LONGINT -> INTEGER is semantics-preserving.
Build needed `libgc-dev` (installed from the apt cache deb) and `nasm`
(installed from `~/workspace/tools/src/nasm.deb`, 2.16.01); flex/bison are
absent but unneeded because the generated lex/yacc C files are already in
the source tree (copy with `cp -rp` to preserve their timestamps).

Second toolchain finding — OBNC bug, worked around in the backend, NOT fixed
in the toolchain: `OBNC_DIV` in `lib/obnc/OBNC.h` computes
`(x - OBNC_MOD(x,y))/y` for x < 0, and `x - MOD` underflows (signed overflow)
when x is within MOD of MIN(INTEGER), e.g. `(-9223372036854775807) DIV 10`
returns +922337203685477580 instead of -922337203685477581 (verified in C).
`X64.Long` and `Texts.WriteInt` therefore never apply DIV/MOD to a large
negative value: digits are extracted from the positive magnitude and
MIN(INTEGER) is emitted as the literal "-9223372036854775808". Stock OBNC
0.17.2 miscompiles DIV for large negative dividends; any other OBNC user of
DIV near MIN is affected.

## Files changed (all under backend/oberon/ in this copy)

- `Texts.Mod` (NEW, 4803 B): minimal Texts module, exactly the API the backend
  uses — Text/Reader/Writer, Load/Store, ReadString/ReadInt,
  WriteString/WriteInt/Write, OpenReader/OpenWriter/CloseWriter/Append,
  Writer.buf. Built on OBNC's Files module. Documented limits: 256 KiB max
  text (Load truncates, Writer drops past the limit); ReadInt clamps
  out-of-range literals to MAX/MIN(INTEGER).
- `IR.Mod`: LONGINT -> INTEGER (imm field, AddInstruction param); `COPY` ->
  hand-rolled bounded copy loop (OBNC has no predeclared COPY; its
  SYSTEM.COPY(src, dst, n) is a 3-arg raw copy, not a string copy);
  trailing `;` before END removed from RECORD field lists (OBNC grammar
  rejects them); early RETURNs restructured as IF/ELSIF (OBNC allows RETURN
  only as a procedure's last statement); CASE...ELSE in ValidateFunction ->
  IF/ELSIF chain (OBNC's grammar has no CASE ELSE).
- `Parser.Mod`: LONGINT -> INTEGER (number var, Number param, SmallNumber
  local, imm local); SmallNumber keeps the exact original 32-bit index range
  via literal bounds -2147483648..2147483647 (OBNC has no MIN/MAX/SHORT);
  **Number rewritten to parse the token string in place** — the original
  called `Texts.ReadInt(R, n)`, but the reader is already positioned past the
  token, so every number mis-parsed (module id read as 0 from "FUNC"). This
  was a latent bug in the never-compiled original, not an OBNC difference.
  `Texts.ReadInt` stays in Texts.Mod as specified API (now unused by Parser).
- `X64.Mod`: LONGINT -> INTEGER; `Long` rewritten twice: first to floor-DIV
  digit extraction (OBNC DIV/MOD are floor-based, so the original
  `-(x MOD 10)` form emits wrong digits and loops forever), then to
  positive-magnitude extraction + MIN literal (see OBNC_DIV bug above);
  CASE...ELSE in EmitInstruction -> IF/ELSIF chain; every `"\n"` replaced
  by an `NL` procedure writing 0AX (Oberon literals have no escapes;
  the original emitted literal backslash-n); inter-function blank line now
  only between functions, matching the C adapter (`ir_x64.c` line 296).
- `Driver.Mod`: the ~10 MB `IR.Module` moved from a local of Compile to
  module scope (would overflow the default 8 MB stack as a local);
  behaviour-identical, Parser re-initialises it per call.
- `Main.Mod` (NEW): entry point `Main <source.fir> <out.asm>` via extArgs
  (count excludes argv[0]; OBNC has no HALT, so failures print a message
  and trap via ASSERT, exit 1). Exit 0 on success.

## Compile results (64-bit OBNC, `obnc-compile`, clean rebuild)

```
Texts.Mod  exit 0
IR.Mod     exit 0
Parser.Mod exit 0  (note: unused variable: number — pre-existing, original code)
X64.Mod    exit 0
Driver.Mod exit 0
Main.Mod   exit 0
obnc -o Main Main.Mod  exit 0
ForgeElf.Mod also compiles: exit 0 (not part of the required set)
```

## End-to-end (real builds, no mocks)

```
Main tests/fixtures/multiply.fir /tmp/oberon-e2e/multiply.asm   exit 0
diff build-full/multiply.asm multiply.asm                        BYTE-IDENTICAL
nasm -f elf64 multiply.asm -o multiply.o                        exit 0
cc -no-pie multiply.o -o multiply-native                        exit 0
./multiply-native                                               exit 96
```
(ld warns `missing .note.GNU-stack section implies executable stack`;
warning only, binary runs.)

Extra checks, all real: negative immediates (`-5 + 7` -> exit 2);
`9223372036854775807`, `-9223372036854775808`, `-123456789012345678`
rendered exactly in the emitted ASM, `96*96` -> exit 0 (9216 mod 256);
overflow `MAX + 1` -> exit 70. Error paths: unknown instruction and
missing input file both exit 1 with a message; no-args exits 1 with usage.

## Racket source-test (unaffected by these changes; run as instructed)

```
PATH=$HOME/workspace/tools/racket/bin:$PATH make source-test   exit 0
"Racket FORGE expansion tests passed"
```

## Not done / caveats

- Nothing was done about the two pre-existing non-issues left in place:
  `number` in Parser.Mod is unused (was unused in the original too);
  `Texts.ReadInt` is now unused by Parser (kept as specified API).
- The backend now depends on the private 64-bit OBNC in `tools/obnc64`.
  Under the shared 32-bit OBNC install it would compile but immediates
  would be 32-bit (a semantic change) — do not use that install for it.
- The OBNC_DIV overflow bug is worked around in the backend only; stock
  OBNC 0.17.2 still miscompiles DIV for large negative dividends anywhere
  else. A one-line header fix (floor DIV via C truncating `/`/`%` with a
  -1 adjustment) would fix it at the toolchain level; not attempted here
  to keep the change surface local to the backend.
- Error messages on malformed input report the last failure, not the first
  (original Fail/Validate design, preserved as-is).
