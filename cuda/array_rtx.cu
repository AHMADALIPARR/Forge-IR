// ========================================================================
// SOVEREIGN LEVIATHAN NODE LICENSE
// License-ID: SL-AGPL3-001 | Covenant-Version: 1.0
// SPDX-License-Identifier: LicenseRef-Sovereign-Leviathan-SL-AGPL3-001
// Copyright (C) 2026 SnapKittyWest. Ahmad Ali Parr, Bel Esprit D'Accord Irrevocable Trust.
// ========================================================================
//
// This file is a covered work under the GNU Affero General Public License,
// version 3, together with the Sovereign Leviathan additional terms.
//
// Hark, though this node be but a spark,
// Its covenant endureth through the dark.
//
// Ignorantia juris non excusat.
// ========================================================================

// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-SnapKitty-Opaque-1.0
// Array RTX kernel source. NOT compiled here: nvcc absent on host.
// Host gate (Racket pre-check -> Perl -> ATS -> borrow/array check)
// must pass before launch; kernel re-checks state/generation/bounds
// and writes status, never allocates.
#include "../isa/array_rtx.h"
#include <cuda_runtime.h>

// Deterministic left-to-right sum over logical row-major order is
// host-order; this kernel computes per-element validated gather:
// out[i] = data[offset + linear_index_strided(i)] for rank<=2.
// status: 0 ok, 71 borrow/bounds violation.
__global__ void forge_array_gather(const ForgeArrayDesc* d,
                                   const int64_t* data,
                                   const uint64_t* shape,
                                   const int64_t* strides,
                                   uint64_t expect_gen,
                                   int64_t* out,
                                   int* status) {
    if (d->borrow_state != FORGE_BORROW_SHARED &&
        d->borrow_state != FORGE_BORROW_OWNED) { *status = 71; return; }
    if (d->generation_id != expect_gen) { *status = 71; return; }
    if (d->rank > FORGE_ARRAY_MAX_RANK || d->len > d->capacity ||
        d->span > d->capacity) { *status = 71; return; }
    uint64_t i = blockIdx.x * (uint64_t)blockDim.x + threadIdx.x;
    if (i >= d->len) return;
    int64_t idx = d->offset;
    uint64_t rem = i;
    for (int a = (int)d->rank - 1; a >= 0; --a) {
        uint64_t coord = (shape[a] == 0) ? 0 : rem % shape[a];
        rem = (shape[a] == 0) ? 0 : rem / shape[a];
        idx += (int64_t)coord * strides[a];
    }
    if (idx < 0 || (uint64_t)idx >= d->capacity) { *status = 71; return; }
    out[i] = data[idx];
    if (i == 0) *status = 0;
}
