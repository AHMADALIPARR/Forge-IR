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

/* SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-SnapKitty-Opaque-1.0 */
/* FORGE Array RTX descriptor: byte-identical parity with isa/array.inc
   (96 bytes). Host NASM/Perl/ATS gate validates borrow state,
   generation, shape/stride bounds before any kernel launch.
   Kernel reads descriptor only; no dynamic allocation. */
#ifndef FORGE_ARRAY_RTX_H
#define FORGE_ARRAY_RTX_H
#include <stdint.h>
#include <stddef.h>

#define FORGE_BORROW_OWNED    0u
#define FORGE_BORROW_SHARED   1u
#define FORGE_BORROW_MUT      2u
#define FORGE_BORROW_CONSUMED 3u
#define FORGE_CAP_USER        0u
#define FORGE_CAP_PROVED      1u
#define FORGE_CAP_RING0       2u
#define FORGE_MODE_TRANSPOSE  1u
#define FORGE_MODE_REVERSE    2u
#define FORGE_MODE_PURE       4u
#define FORGE_MODE_MEMO       8u
#define FORGE_ARRAY_MAX_RANK  8u

#define FORGE_ARR_REGION_OFF  0
#define FORGE_ARR_BASE_OFF    8
#define FORGE_ARR_OFFSET_OFF  16
#define FORGE_ARR_SHAPE_OFF   24
#define FORGE_ARR_STRIDE_OFF  32
#define FORGE_ARR_LEN_OFF     40
#define FORGE_ARR_CAP_OFF     48
#define FORGE_ARR_SPAN_OFF    56
#define FORGE_ARR_STATE_OFF   64
#define FORGE_ARR_MODE_OFF    68
#define FORGE_ARR_RANK_OFF    72
#define FORGE_ARR_SHARED_OFF  76
#define FORGE_ARR_GEN_OFF     80
#define FORGE_ARR_MEMO_OFF    88
#define FORGE_ARR_SIZE        96

typedef struct {
    uint64_t region_id;     /* +0  */
    uint64_t base_slot;     /* +8  */
    int64_t  offset;        /* +16 */
    uint64_t shape_ptr;     /* +24 device/host ptr as u64 */
    uint64_t stride_ptr;    /* +32 */
    uint64_t len;           /* +40 */
    uint64_t capacity;      /* +48 */
    uint64_t span;          /* +56 */
    uint32_t borrow_state;  /* +64 */
    uint32_t mode;          /* +68 */
    uint32_t rank;          /* +72 */
    uint32_t shared_count;  /* +76 */
    uint64_t generation_id; /* +80 */
    uint64_t memo_tag;      /* +88 */
} ForgeArrayDesc;

_Static_assert(sizeof(ForgeArrayDesc) == FORGE_ARR_SIZE, "size");
_Static_assert(offsetof(ForgeArrayDesc, region_id) == FORGE_ARR_REGION_OFF, "region");
_Static_assert(offsetof(ForgeArrayDesc, base_slot) == FORGE_ARR_BASE_OFF, "base");
_Static_assert(offsetof(ForgeArrayDesc, offset) == FORGE_ARR_OFFSET_OFF, "offset");
_Static_assert(offsetof(ForgeArrayDesc, shape_ptr) == FORGE_ARR_SHAPE_OFF, "shape");
_Static_assert(offsetof(ForgeArrayDesc, stride_ptr) == FORGE_ARR_STRIDE_OFF, "stride");
_Static_assert(offsetof(ForgeArrayDesc, len) == FORGE_ARR_LEN_OFF, "len");
_Static_assert(offsetof(ForgeArrayDesc, capacity) == FORGE_ARR_CAP_OFF, "cap");
_Static_assert(offsetof(ForgeArrayDesc, span) == FORGE_ARR_SPAN_OFF, "span");
_Static_assert(offsetof(ForgeArrayDesc, borrow_state) == FORGE_ARR_STATE_OFF, "state");
_Static_assert(offsetof(ForgeArrayDesc, mode) == FORGE_ARR_MODE_OFF, "mode");
_Static_assert(offsetof(ForgeArrayDesc, rank) == FORGE_ARR_RANK_OFF, "rank");
_Static_assert(offsetof(ForgeArrayDesc, shared_count) == FORGE_ARR_SHARED_OFF, "shared");
_Static_assert(offsetof(ForgeArrayDesc, generation_id) == FORGE_ARR_GEN_OFF, "gen");
_Static_assert(offsetof(ForgeArrayDesc, memo_tag) == FORGE_ARR_MEMO_OFF, "memo");
#endif
