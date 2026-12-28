#!/bin/sh
# ========================================================================
# SOVEREIGN LEVIATHAN NODE LICENSE
# License-ID: SL-AGPL3-001 | Covenant-Version: 1.0
# SPDX-License-Identifier: LicenseRef-Sovereign-Leviathan-SL-AGPL3-001
# Copyright (C) 2026 SnapKittyWest. Ahmad Ali Parr, Bel Esprit D'Accord Irrevocable Trust.
# ========================================================================
#
# This file is a covered work under the GNU Affero General Public License,
# version 3, together with the Sovereign Leviathan additional terms.
#
# Hark, though this node be but a spark,
# Its covenant endureth through the dark.
#
# Ignorantia juris non excusat.
# ========================================================================
# build-full.sh -- Forge-IR full-compiler build, run from the repo root.
# Runs every compilable part and every test that exists in the tree,
# for real. No dry-run, no mock, no syntax-only stand-ins.
# Each step prints PASS/FAIL (or NOT-RUN with the reason) and the script
# exits non-zero if any REQUIRED step fails. Steps for toolchains that
# are not installed (ATS2 patscc, Factor, Oberon) are attempted and
# recorded as NOT-RUN / FAIL with the exact reason, never skipped
# silently and never counted as passes.
#
# Environment:
#   RACKET  -- racket binary (default: racket on PATH)
#   CC      -- C compiler (default: cc)
#   PATSHOME -- ATS2 install (default: $HOME/workspace/tools/ATS2-Postiats-int-0.4.2)
#   OBNC64 -- 64-bit OBNC binary dir (default: $HOME/workspace/tools/obnc64/bin)
# Requires: racket, gcc/cc, nasm, perl, ld, cmp, sha256sum.
set -u
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
BUILD="$ROOT/build-full"
# Pick up the toolchains installed on this VM when they are present.
for d in "$HOME/workspace/tools/racket/bin" "$HOME/workspace/tools/ATS2-Postiats-int-0.4.2/bin" "$HOME/workspace/tools/obnc64/bin" "$HOME/workspace/tools/obnc/bin"; do
  [ -d "$d" ] && PATH="$d:$PATH"
done
export PATH
[ -z "${PATSHOME:-}" ] && [ -d "$HOME/workspace/tools/ATS2-Postiats-int-0.4.2" ] \
  && PATSHOME="$HOME/workspace/tools/ATS2-Postiats-int-0.4.2"
export PATSHOME
RACKET=${RACKET:-racket}
CC=${CC:-cc}
LOG="$BUILD/build-full.log"
FAIL=0
NOTRUN=0

mkdir -p "$BUILD"
: > "$LOG"
say() { printf '%s\n' "$*" | tee -a "$LOG"; }
step() { # step <name> <command...>
  name=$1; shift
  if "$@" >>"$LOG" 2>&1; then say "PASS  $name"; else
    say "FAIL  $name (see $LOG)"; FAIL=1
  fi
}
notrun() { say "NOT-RUN  $1 -- $2"; NOTRUN=1; }

say "Forge-IR full build -- $(date -u +%FT%TZ) -- root $ROOT"
say "racket: $($RACKET --version 2>&1 | head -1)"
say "cc: $($CC --version 2>&1 | head -1)"
say "nasm: $(nasm -v 2>&1)"
say "perl: $(perl -e 'print $^V' 2>&1)"

# 1. Racket front end: expand fixture, byte-compare, run expander tests.
step "racket-expand" "$RACKET" compiler/expand.rkt tests/fixtures/multiply.forge "$BUILD/multiply.fir"
step "racket-expand-cmp" cmp "$BUILD/multiply.fir" tests/fixtures/multiply.fir
step "racket-source-test" "$RACKET" tests/expand-tests.rkt

# 2. C IR adapter (tools/ir_x64.c): compile, emit NASM, byte-compare
#    against the expected fixture, assemble+link+run, interpreter run.
step "c-ir-adapter-compile" "$CC" -std=c2x -Wall -Wextra -Werror -O2 \
  tools/ir_x64.c -o "$BUILD/ir_x64"
step "c-ir-emit" "$BUILD/ir_x64" "$BUILD/multiply.fir" "$BUILD/multiply.asm"
step "c-ir-emit-cmp" cmp "$BUILD/multiply.asm" tests/fixtures/multiply.expected.asm
step "c-ir-nasm" nasm -f elf64 "$BUILD/multiply.asm" -o "$BUILD/multiply.o"
step "c-ir-link" "$CC" -no-pie "$BUILD/multiply.o" -o "$BUILD/multiply-native"
"$BUILD/multiply-native" >>"$LOG" 2>&1
[ $? -eq 96 ] && say "PASS  c-ir-native-run (exit 96)" || { say "FAIL  c-ir-native-run (expected exit 96)"; FAIL=1; }
step "c-ir-interpret" sh -c "\"$BUILD/ir_x64\" --run \"$BUILD/multiply.fir\" | grep -qx 96"
# Overflow cross-check: interpreter and native must both return 70.
printf 'FORGE-IR 1\nMODULE 1\nFUNC 0 0 3\nCONST 0 4611686018427387904\nCONST 1 4\nMUL 2 0 1\nRETURN 2\nENDFUNC\nENDMODULE\n' > "$BUILD/overflow.fir"
"$BUILD/ir_x64" --run "$BUILD/overflow.fir" >>"$LOG" 2>&1
[ $? -eq 70 ] && say "PASS  c-ir-overflow-interpret (exit 70)" || { say "FAIL  c-ir-overflow-interpret"; FAIL=1; }
"$BUILD/ir_x64" "$BUILD/overflow.fir" "$BUILD/overflow.asm" >>"$LOG" 2>&1 \
  && nasm -f elf64 "$BUILD/overflow.asm" -o "$BUILD/overflow.o" >>"$LOG" 2>&1 \
  && "$CC" -no-pie "$BUILD/overflow.o" -o "$BUILD/overflow-native" >>"$LOG" 2>&1
"$BUILD/overflow-native" >>"$LOG" 2>&1
[ $? -eq 70 ] && say "PASS  c-ir-overflow-native (exit 70)" || { say "FAIL  c-ir-overflow-native"; FAIL=1; }

# 3. Perl checks (each runs for real and prints PASS).
step "perl-ebnf-dag" perl perl/ebnf_dag.pl
step "perl-dag-seal" perl perl/dag_seal.pl
step "perl-borrow-check" perl perl/borrow_check.pl
step "perl-array-check" perl perl/array_check.pl
step "perl-array-rtx-check" perl perl/array_rtx_check.pl
step "perl-ptx-diff" perl perl/ptx_diff.pl
step "perl-sexpr-check" perl perl/forge_sexpr.pl --check tests/fixtures/multiply.sexpr
step "perl-oberon-modula-parity" perl perl/oberon_modula_parity.pl

# 4. C/C++ parts.
step "c-seccomp-build" "$CC" -std=c11 -Wall -Wextra -Werror -O2 isa/seccomp_run.c -o "$BUILD/seccomp_run"
step "c-ptx-load-build" "$CC" -std=c11 -Wall -Wextra -Werror -O2 cuda/ptx_load.c -ldl -o "$BUILD/ptx_load"
"$BUILD/ptx_load" >>"$LOG" 2>&1
say "INFO  ptx_load run exit $? (0 = driver absent, no GPU claim; see log)"
step "cpp-v2-parity" g++ -std=c++17 -Wall -Wextra -O2 tests/v2/test_parity.cpp -o "$BUILD/test_parity"
# test_parity reads its 530-vector TSV from argv[1] (or stdin -- never
# run it without the file: it blocks on stdin).
step "perl-vtpu-ref" sh -c "perl perl/vtpu_ref.pl > \"$BUILD/vtpu_ref.tsv\""
step "cpp-v2-parity-run" "$BUILD/test_parity" "$BUILD/vtpu_ref.tsv"
step "cpp-v2-vtpu" g++ -std=c++17 -Wall -Wextra -O2 tests/v2/test_vtpu.cpp -o "$BUILD/test_vtpu"
step "cpp-v2-vtpu-run" "$BUILD/test_vtpu"

# 5. NASM harness + opcode engine (real runs).
step "nasm-forge-harness" nasm -f elf64 -i isa/ isa/forge.asm -o "$BUILD/forge.o"
step "ld-forge-harness" ld "$BUILD/forge.o" -o "$BUILD/forge-harness"
"$BUILD/forge-harness" > "$BUILD/forge-harness.out" 2>>"$LOG"
[ $? -eq 0 ] && [ "$(tr -cd P < "$BUILD/forge-harness.out" | wc -c)" -eq 278 ] \
  && say "PASS  forge-harness-run (278 P, 0 F, exit 0)" \
  || { say "FAIL  forge-harness-run"; FAIL=1; }
./opcode-engine/engine.elf > "$BUILD/engine.out" 2>>"$LOG"
[ $? -eq 0 ] && [ "$(tr -cd P < "$BUILD/engine.out" | wc -c)" -eq 278 ] \
  && say "PASS  opcode-engine-run (278 P, 0 F, exit 0)" \
  || { say "FAIL  opcode-engine-run"; FAIL=1; }

# 6. Stream cipher: C SHA-256 CTR (cipher/) rebuilt from clean, plus the
#    SUBLEQ SHA-256 CTR driver (cipher/hash_ctr_subleq.rkt) which must
#    produce identical keystream blocks to the C version.
if [ -f cipher/test_hash_ctr.c ]; then
  step "cipher-build" "$CC" -std=c11 -Wall -Wextra -Werror -O2 \
    cipher/sha256.c cipher/hash_ctr.c cipher/test_hash_ctr.c -o "$BUILD/test_hash_ctr"
  step "cipher-tests" "$BUILD/test_hash_ctr"
  step "cipher-subleq-ctr" "$RACKET" cipher/hash_ctr_subleq.rkt
else
  notrun "cipher-tests" "cipher/test_hash_ctr.c not present"
fi

# 6b. Repo drivers gated on ATS2 (patscc): attempted for real; they fail
#     at the ATS gate because patscc is not installed. Recorded as FAIL,
#     not skipped.
step "perl-driver" perl perl/driver.pl
step "perl-vtpu-lower" perl perl/vtpu_lower.pl
step "perl-sexpr-build" perl perl/forge_sexpr.pl --build tests/fixtures/multiply.sexpr "$BUILD/multiply-sexpr.elf" "$BUILD/multiply-sexpr.receipt"

# 7. ATS2 proof files: typecheck for real when patscc is present,
#    otherwise NOT-RUN with the exact reason (never a PASS).
if command -v patscc >/dev/null 2>&1; then
  for f in proof/ForgeHeap.sats proof/ForgeSexpr.sats proof/ForgeSexpr.dats \
           proof/ForgeBorrow.sats proof/ForgeBorrow.dats proof/ForgeArray.sats \
           proof/ForgeArray.dats proof/forge_gc_kernel.dats; do
    step "ats-typecheck-$f" sh -c "cd proof && patscc -tcats \"$(basename "$f")\""
  done
else
  notrun "ats-typecheck" "patscc not installed (ATS2 toolchain unavailable)"
fi

# 8. Oberon backend: compile for real with a 64-bit OBNC when one is
#    present (the stock OBNC install has 32-bit INTEGER; the backend
#    needs 64-bit INTEGER, see backend/oberon/README.md and
#    docs/oberon-obnc64-report.md). Otherwise NOT-RUN, never a PASS.
if command -v obnc-compile >/dev/null 2>&1 && [ -x "$HOME/workspace/tools/obnc64/bin/obnc" ]; then
  OBNC64="$HOME/workspace/tools/obnc64/bin"
  mkdir -p "$BUILD/oberon"
  # obnc-compile takes one module per invocation; compile in
  # dependency order (Texts, IR, Parser, X64, Driver, Main).
  (cd backend/oberon && for m in Texts IR Parser X64 Driver Main; do \
     "$OBNC64/obnc-compile" "$m.Mod" || exit 1; done) >>"$LOG" 2>&1 \
    && say "PASS  oberon-compile" || { say "FAIL  oberon-compile (see $LOG)"; FAIL=1; }
  (cd backend/oberon && "$OBNC64/obnc" -o "$BUILD/oberon/Main" Main.Mod) >>"$LOG" 2>&1 \
    && say "PASS  oberon-link" || { say "FAIL  oberon-link (see $LOG)"; FAIL=1; }
  "$BUILD/oberon/Main" tests/fixtures/multiply.fir "$BUILD/oberon/multiply.asm" >>"$LOG" 2>&1 \
    && say "PASS  oberon-emit" || { say "FAIL  oberon-emit (see $LOG)"; FAIL=1; }
  step "oberon-emit-cmp" cmp "$BUILD/oberon/multiply.asm" "$BUILD/multiply.asm"
  nasm -f elf64 "$BUILD/oberon/multiply.asm" -o "$BUILD/oberon/multiply.o" >>"$LOG" 2>&1 \
    && "$CC" -no-pie "$BUILD/oberon/multiply.o" -o "$BUILD/oberon/multiply-native" >>"$LOG" 2>&1 \
    && say "PASS  oberon-nasm-link" || { say "FAIL  oberon-nasm-link (see $LOG)"; FAIL=1; }
  "$BUILD/oberon/multiply-native" >>"$LOG" 2>&1
  [ $? -eq 96 ] && say "PASS  oberon-native-run (exit 96)" || { say "FAIL  oberon-native-run (expected exit 96)"; FAIL=1; }
  # obnc-compile writes C/object/symbol intermediates next to the .Mod
  # sources; remove them so the source tree stays clean.
  rm -f backend/oberon/*.c backend/oberon/*.h backend/oberon/*.o \
    backend/oberon/*.sym backend/oberon/*.imp backend/oberon/*.dir \
    backend/oberon/*.sym.bak
  rm -rf backend/oberon/.obnc
else
  notrun "oberon-backend" "no 64-bit OBNC on PATH (stock OBNC has 32-bit INTEGER; backend needs 64-bit, see docs/oberon-obnc64-report.md)"
fi

# 9. Factor runtime: NOT-RUN. /usr/bin/factor is GNU coreutils, not the
#    Factor language; the Factor language runtime is not installed here
#    and no .factor file was loaded. The C --run mode (step c-ir-interpret
#    above) is the working substitute, not a claim that Factor ran.
notrun "factor-runtime" "Factor language runtime not installed (/usr/bin/factor is GNU coreutils factor)"

say "---"
say "required failures: $FAIL | not-run (missing toolchain): $NOTRUN"
[ "$FAIL" -eq 0 ] && say "RESULT: all required steps passed" || say "RESULT: FAILURES PRESENT -- see $LOG"
exit "$FAIL"
