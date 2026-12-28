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

.PHONY: source-test conformance clean

source-test:
	racket tests/expand-tests.rkt

# Requires a configured Oberon-07 toolchain, Factor language runtime, NASM,
# and a FORGE_FACTOR_RUN adapter that executes a supplied canonical IR file.
conformance:
	./tests/scripts/run-conformance.sh

clean:
	rm -f module.fir module.asm module.o module-native

# Full-compiler integration (added 2026-12-27): C IR adapter + end-to-end build.
# RACKET must point at a Racket with rackunit installed for source-test.
ir-adapter:
	mkdir -p build-full
	cc -std=c2x -Wall -Wextra -Werror -O2 tools/ir_x64.c -o build-full/ir_x64

full:
	./build-full.sh
