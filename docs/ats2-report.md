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
# ATS2 worker report — Forge-IR (head 9e298aa)

Work copy: `~/workspace/forge-ir-rest/ats2` (copy of `~/workspace/forge-ir-full-compiler`).
Nothing was pushed, committed, or opened as a PR. The originals
`~/workspace/forge-ir-full-compiler` and `~/workspace/forge-ir-staging` were not touched.

## ATS2 install

- Source: official GitHub backup of the 0.4.2 release tarball,
  `https://raw.githubusercontent.com/ats-lang/ats-lang.github.io/master/FROZEN000/ATS-Postiats/ATS2-Postiats-int-0.4.2.tgz`
  (the `int` variant: no libgmp dependency; per the 0.4.2 release notes it is
  byte-identical in content to the plain `ATS2-Postiats-0.4.2.tgz`).
- Verified hashes (match the published 0.4.2 release notes / NetBSD pkgsrc):
  MD5 `900c43b69f544ddff738ebf864f98b06`, SHA1 `76b7c817c3439858e42c4ff74edc226578e0ea1b`,
  size 4,534,361 bytes.
- Note: the first download attempt from SourceForge
  (`https://downloads.sourceforge.net/project/ats2-lang/ats2-lang/ats2-postiats-0.4.2/ATS2-Postiats-0.4.2.tgz`)
  returned HTTP 200 but 4,530,964 bytes with SHA1 `f2ebc01d9e2638eeb39a4dfb17fe8bc16d158e1e`,
  which does NOT match the published hashes — that file was discarded, not used.
- Built from source in place (no `make install`, no system paths):
  `./configure` exit 0, `make all` exit 0, gcc 13.3.0.
- Location: `~/workspace/tools/ATS2-Postiats-int-0.4.2`, `patscc`/`patsopt` in its `bin/`.
  Use with `PATSHOME=$HOME/workspace/tools/ATS2-Postiats-int-0.4.2`
  and that `bin/` on PATH.
- Version quirk: `patsopt --version` prints `ATS/Postiats version 0.4.1`
  (the banner is hardcoded as 0.4.1 in `src/pats_main.dats:576` and in the
  pre-generated `src/CBOOT/pats_main_dats.c`); the tarball's `VERSION` file
  says `0.4.2` and the tarball hashes match the published 0.4.2 release
  exactly, so this is the genuine 0.4.2 release with a stale banner, not a
  0.4.1 install. `patscc --version` forwards to gcc and prints the gcc banner.

## Proof-file typechecks (real patscc, `patscc -tcats`, run in proof/)

All 8 files exit 0, with empty (silent) output — no errors, no warnings:

| file | exit |
|---|---|
| ForgeHeap.sats | 0 |
| ForgeSexpr.sats | 0 |
| ForgeSexpr.dats | 0 |
| ForgeBorrow.sats | 0 |
| ForgeBorrow.dats | 0 |
| ForgeArray.sats | 0 |
| ForgeArray.dats | 0 |
| forge_gc_kernel.dats | 0 |

Caveat (from proof/README.md, unchanged): ForgeHeap.sats is an interface only;
there is intentionally no `.dats` implementation yet, and the `.sats`
declarations are not completed proofs. Typechecking passing means the
declarations and the existing `.dats` files are well-typed, nothing more.

## Perl drivers (real runs, PATSHOME set, Racket on PATH)

1. `perl perl/driver.pl` — **exit 0**. All 4 stages pass:
   stage 0 racket-precheck ok (21 productions); stage 1 perl-eval result=96;
   stage 2 patscc -tcats ForgeSexpr.sats / ForgeSexpr.dats (both run, no output);
   stage 3 NASM + ld, ELF 8544 bytes, sha256
   `31316306c698f43c2801da2f06b5a92653fac5ed6fecddd3ca1490731356638a`;
   stage 4 elf_exit=96, expected_exit=96. `PASS driver`.
   Full log: `ats2-logs/driver.log`.
2. `perl perl/vtpu_lower.pl` — **exit 0**. Main 4x4 tile plus self-test:
   18/18 parity vectors pass (`parity_vectors=18 parity_pass=18`),
   19 `ats_gate=exit0` lines (1 main + 18 vectors), `PASS vtpu_lower self-test`.
   Full log: `ats2-logs/vtpu_lower.log`.
3. `perl perl/forge_sexpr.pl --build tests/fixtures/multiply.sexpr build/multiply-sexpr.elf build/multiply-sexpr.receipt` — **exit 0**.
   patscc gate ran (`+ patscc -tcats ForgeSexpr.sats`, `+ patscc -tcats ForgeSexpr.dats`),
   NASM + ld produced an 8544-byte ELF (same sha256 as driver.pl's:
   `31316306...`), receipt written, `expected_result=96`, and running the ELF
   exits 96. Full log: `ats2-logs/forge_sexpr_build.log`.

## make source-test

`make source-test` (with `PATH=$HOME/workspace/tools/racket/bin:$PATH`) —
**exit 0**: `racket compiler/expand-tests.rkt` → `Racket FORGE expansion tests passed`.
Full log: `ats2-logs/make_source_test.log`.
(Note: in this copy the Makefile's `source-test` target is only the Racket
expansion test; there is no separate ATS step in it.)

## Still not done

- Nothing in this task is outstanding: ATS2 is installed and real, all 8 proof
  files typecheck, and all three previously-failing Perl drivers now pass for real.
- Out of scope / not attempted here: the ATS `conformance` target (needs an
  Oberon-07 toolchain, Factor runtime, and a FORGE_FACTOR_RUN adapter), the
  Oberon LONGINT/Texts fix, Factor runtime, and any PR — all belong to the
  coordinator, not this worker.
