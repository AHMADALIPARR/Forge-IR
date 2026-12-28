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

<!-- SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-SnapKitty-Opaque-1.0 -->
# FORGE v2 vTPU ABI lock

Frozen layout for downstream callers (ATS proofs, Perl 5 lowering,
forge.inc NASM, PTX/CUDA, V3 backends). Any change to an offset,
enum value, status code, or invariant below is a new ABI version,
not an edit to this one.

Header: `v2/forge_vtpu.hpp`
SHA-256: `e00a562cbe7b470e06ab25c920d60d80d8a7588ddd25d15f47de35ef784a9040`

## Array descriptor (96 bytes, byte-identical to isa/array.inc / isa/array_rtx.h)

| offset | field         | type   |
|-------:|---------------|--------|
|      0 | region_id     | u64    |
|      8 | base_slot     | u64    |
|     16 | offset        | i64    |
|     24 | shape_ptr     | u64    |
|     32 | stride_ptr    | u64    |
|     40 | len           | u64    |
|     48 | capacity      | u64    |
|     56 | span          | u64    |
|     64 | borrow_state  | u32    |
|     68 | mode          | u32    |
|     72 | rank          | u32    |
|     76 | shared_count  | u32    |
|     80 | generation_id | u64    |
|     88 | memo_tag      | u64    |

All 14 offsets and the 96-byte size are `static_assert`ed in the
header. Rank bound: `rank <= 8`.

## Enums and status codes

- Borrow state: `OWNED=0`, `BORROW_RO=1` (shared), `BORROW_RW=2`
  (mut), `CONSUMED=3` (terminal).
- Capability: `USER=0`, `PROVED=1`, `RING0=2`. Tile execution and
  consume require capability >= PROVED on every handle.
- Status: `0` ok, `70` bounds/overflow, `71` borrow/proof violation.

## Borrow invariants

- `acquire_ro`: OWNED -> BORROW_RO (shared_count=1), BORROW_RO ->
  BORROW_RO (shared_count++). Rejected from BORROW_RW and CONSUMED.
- `acquire_rw`: OWNED -> BORROW_RW only. Rejected over an active
  BORROW_RO, over BORROW_RW, and from CONSUMED.
- `release`: BORROW_RO decrements shared_count, reaching OWNED at
  0; BORROW_RW -> OWNED and increments generation_id (prior tokens
  go stale). Rejected from OWNED and CONSUMED.
- `consume(token)`: OWNED only, token == generation_id, capability
  >= PROVED; transitions to CONSUMED and increments generation_id.
  No operation is legal from CONSUMED (no re-entry, no re-consume).
- Overlapping ranges in one region are legal only if neither side
  is BORROW_RW. Tile output (RW) must not overlap input or weights.

## Tile invariants

- Weight-stationary systolic matvec: `out[j] = sum_i in[i]*w[i*Cols+j]`,
  weights ternary (-1/0/+1, anything else rejected 70), int64
  checked accumulation (overflow and INT64_MIN negation rejected
  70), exact integer arithmetic, no floating point, no allocation.
- Deterministic accounting: wavefront step s fires every (i,j) with
  i+j == s; a Rows x Cols tile takes exactly Rows+Cols-1 cycles /
  steps and Rows*Cols MACs.
- Gate before any tile step: capability, input generation token,
  descriptor bounds (len, span <= capacity; base_slot+span must not
  wrap u64; rank <= 8; non-null data), borrow acquisition, overlap.
- Output slots are committed only on full success; a rejected run
  leaves output bytes untouched. On success input/weights return to
  OWNED and output returns to OWNED with generation incremented.

## Command queue

`Command{op u32, tile_id u32, cycles u64}`; bounded fixed ring,
push on full and pop on empty rejected 70, FIFO order.

## Parity evidence

- Oracle: `perl/vtpu_ref.pl` (exact BigInt, fixed LCG seed) emits
  18 named parity vectors (6 boundary + 12 seeded) and a 512-vector
  fuzz sweep; stream SHA-256
  `59ce17f062b4afd97e4fd385afb33c6069a47235aaf11f2a4cbcf1900f40ef59`,
  identical across runs.
- `v2/test_parity.cpp` byte-diffs (memcmp) every vector against the
  oracle and checks cycles/MACs/borrow return, then runs the
  negative/boundary sweep. Result: parity_vectors=18,
  fuzz_vectors=512, mismatches=0, PASS parity, exit 0.
