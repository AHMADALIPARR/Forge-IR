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

# Oberon-07 backend

Target: x86-64 Linux, ELF64, NASM syntax, System V AMD64 ABI.

Modules:

- `IR.Mod`: bounded canonical IR representation and structural validation.
- `Parser.Mod`: token reader for canonical IR v1.
- `X64.Mod`: stack-slot lowering, checked arithmetic, function prologue/epilogue,
  System V entry wrapper, and NASM emission.
- `Driver.Mod`: loads an IR text, parses it, validates it, and stores assembly.

The initial v1 backend accepts exactly one zero-argument function with ID 0.
Registers are 64-bit stack slots. `RAX` is the return register. The generated
`main` wrapper calls `forge_fn_0`, preserving the System V stack alignment.
Overflow returns status 70.

Build and invocation are toolchain-specific because Oberon-07 implementations
have different module loaders and Texts implementations. Compile the modules
in dependency order (`IR`, `Parser`, `X64`, `Driver`), then invoke
`Driver.Compile("multiply.fir", "multiply.asm")` in the Oberon environment.
Assemble with `nasm -f elf64 multiply.asm -o multiply.o`, then link with
`cc -no-pie multiply.o -o multiply-native`.

## Building with OBNC (verified 2026-12-27)

The backend now compiles under OBNC 0.17.2, but only with a **64-bit**
OBNC build: the stock OBNC install has 32-bit `INTEGER`, and this
backend needs 64-bit integers (`LONGINT` in the original source was
replaced with `INTEGER`, which is semantics-preserving only when
`INTEGER` is 64-bit). A 64-bit OBNC 0.17.2 can be built from the OBNC
source with `--c-int-type=longlong` (see `docs/oberon-obnc64-report.md`
for the exact build and its verification). `Main.Mod` is the CLI entry:
`Main <source.fir> <out.asm>`. `Texts.Mod` is a minimal `Texts`
implementation (256 KiB text limit) providing exactly the API this
backend uses. Two latent bugs in the never-compiled original were
fixed in this port: `Parser.Number` mis-parsed every number, and
`X64.Long` assumed truncating MOD while OBNC DIV/MOD are floor-based.
OBNC's `OBNC_DIV` also miscompiles for large negative dividends near
MIN(INTEGER); the backend works around it by extracting digits from
the positive magnitude (see the report). The emitted NASM for
`tests/fixtures/multiply.fir` is byte-identical to the C adapter's
output, and the native binary exits 96.
