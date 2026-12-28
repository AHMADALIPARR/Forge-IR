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
/* FORGE v2 vTPU: fixed-tile systolic array engine over the canonical
   96-byte array descriptor (isa/array.inc / isa/array_rtx.h layout,
   offsets static-asserted below). Ternary weights (-1/0/+1), int64
   accumulators, exact integer arithmetic, no floating point, no heap
   allocation, no external dependencies (standard integer headers only).
   Borrow gate: OWNED=0 BORROW_RO(SHARED)=1 BORROW_RW(MUT)=2 CONSUMED=3,
   capability USER=0 PROVED=1 RING0=2, matching isa/borrow.inc.
   Status: 0 ok, 70 bounds/overflow, 71 borrow/proof violation. */
#ifndef FORGE_VTPU_HPP
#define FORGE_VTPU_HPP

#include <cstddef>
#include <cstdint>

namespace forge {

inline constexpr uint32_t kOwned = 0, kBorrowRo = 1, kBorrowRw = 2,
                          kConsumed = 3;
inline constexpr uint32_t kCapUser = 0, kCapProved = 1, kCapRing0 = 2;
inline constexpr int kOk = 0, kBounds = 70, kBorrow = 71;
inline constexpr uint32_t kMaxRank = 8;

/* Byte-identical layout to ForgeArrayDesc in isa/array_rtx.h. */
struct ArrayDesc {
  uint64_t region_id;     /* +0  */
  uint64_t base_slot;     /* +8  */
  int64_t offset;         /* +16 */
  uint64_t shape_ptr;     /* +24 */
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
};
static_assert(sizeof(ArrayDesc) == 96, "desc size");
static_assert(offsetof(ArrayDesc, region_id) == 0, "region");
static_assert(offsetof(ArrayDesc, base_slot) == 8, "base");
static_assert(offsetof(ArrayDesc, offset) == 16, "offset");
static_assert(offsetof(ArrayDesc, shape_ptr) == 24, "shape");
static_assert(offsetof(ArrayDesc, stride_ptr) == 32, "stride");
static_assert(offsetof(ArrayDesc, len) == 40, "len");
static_assert(offsetof(ArrayDesc, capacity) == 48, "cap");
static_assert(offsetof(ArrayDesc, span) == 56, "span");
static_assert(offsetof(ArrayDesc, borrow_state) == 64, "state");
static_assert(offsetof(ArrayDesc, mode) == 68, "mode");
static_assert(offsetof(ArrayDesc, rank) == 72, "rank");
static_assert(offsetof(ArrayDesc, shared_count) == 76, "shared");
static_assert(offsetof(ArrayDesc, generation_id) == 80, "gen");
static_assert(offsetof(ArrayDesc, memo_tag) == 88, "memo");

/* Descriptor + backing slots + capability. data points at base_slot
   within the caller's pre-allocated arena; never allocated here. */
struct Handle {
  ArrayDesc desc;
  int64_t *data;
  uint32_t capability;

  int validate(uint64_t need_len) const {
    if (data == nullptr) return kBounds;
    if (desc.rank > kMaxRank) return kBounds;
    if (desc.len < need_len || desc.len > desc.capacity) return kBounds;
    if (desc.span > desc.capacity) return kBounds;
    if (desc.base_slot > UINT64_MAX - desc.span) return kBounds;
    return kOk;
  }
  int acquire_ro() {
    if (desc.borrow_state == kOwned) {
      desc.borrow_state = kBorrowRo;
      desc.shared_count = 1;
      return kOk;
    }
    if (desc.borrow_state == kBorrowRo) {
      ++desc.shared_count;
      return kOk;
    }
    return kBorrow; /* RW exclusive, CONSUMED terminal */
  }
  int acquire_rw() {
    if (desc.borrow_state != kOwned) return kBorrow;
    desc.borrow_state = kBorrowRw;
    return kOk;
  }
  int release() {
    if (desc.borrow_state == kBorrowRo) {
      if (--desc.shared_count == 0) desc.borrow_state = kOwned;
      return kOk;
    }
    if (desc.borrow_state == kBorrowRw) {
      desc.borrow_state = kOwned;
      ++desc.generation_id; /* writes invalidate prior tokens */
      return kOk;
    }
    return kBorrow;
  }
  /* Linear handoff: OWNED only, current token only, capability proved. */
  int consume(uint64_t token) {
    if (desc.borrow_state != kOwned) return kBorrow;
    if (token != desc.generation_id) return kBorrow; /* stale */
    if (capability < kCapProved) return kBorrow;     /* unproved */
    desc.borrow_state = kConsumed;
    ++desc.generation_id;
    return kOk;
  }
};

/* Overlapping ranges in one region: legal only if neither side is RW. */
inline bool ranges_overlap(const ArrayDesc &a, const ArrayDesc &b) {
  if (a.region_id != b.region_id) return false;
  return a.base_slot < b.base_slot + b.span &&
         b.base_slot < a.base_slot + a.span;
}
inline int check_pair(const Handle &a, const Handle &b) {
  if (!ranges_overlap(a.desc, b.desc)) return kOk;
  if (a.desc.borrow_state == kBorrowRw ||
      b.desc.borrow_state == kBorrowRw)
    return kBorrow;
  return kOk;
}

/* Bounded deterministic command queue: fixed ring, full = reject. */
struct Command {
  uint32_t op;      /* 1 = tile matvec */
  uint32_t tile_id;
  uint64_t cycles;  /* filled on completion */
};
template <uint32_t Cap> struct Queue {
  Command buf[Cap];
  uint32_t head = 0, tail = 0, count = 0;
  int push(Command c) {
    if (count == Cap) return kBounds;
    buf[tail] = c;
    tail = (tail + 1) % Cap;
    ++count;
    return kOk;
  }
  int pop(Command &c) {
    if (count == 0) return kBounds;
    c = buf[head];
    head = (head + 1) % Cap;
    --count;
    return kOk;
  }
};

/* Weight-stationary systolic tile: out[j] = sum_i in[i] * w[i*Cols+j],
   w ternary. Wavefront step s fires every (i,j) with i+j == s, so a
   Rows x Cols tile takes Rows+Cols-1 deterministic steps and exactly
   Rows*Cols MACs. Accumulation is checked int64; on overflow nothing
   is committed to the output slots. */
template <uint32_t Rows, uint32_t Cols> struct Vtpu {
  static_assert(Rows > 0 && Cols > 0, "tile dims");
  uint64_t cycles = 0;
  uint64_t macs = 0;
  uint64_t steps_run = 0;

  int run(Handle &in, Handle &weights, Handle &out, uint64_t expect_gen) {
    /* Proof/borrow gate before any tile step. */
    if (in.capability < kCapProved || weights.capability < kCapProved ||
        out.capability < kCapProved)
      return kBorrow;
    if (in.desc.generation_id != expect_gen) return kBorrow; /* stale */
    int st;
    if ((st = in.validate(Rows)) != kOk) return st;
    if ((st = weights.validate(uint64_t(Rows) * Cols)) != kOk) return st;
    if ((st = out.validate(Cols)) != kOk) return st;
    if ((st = in.acquire_ro()) != kOk) return st;
    if ((st = weights.acquire_ro()) != kOk) {
      in.release();
      return st;
    }
    if ((st = out.acquire_rw()) != kOk) {
      weights.release();
      in.release();
      return st;
    }
    st = check_pair(in, out);
    if (st == kOk) st = check_pair(weights, out);
    if (st == kOk) {
      int64_t acc[Cols] = {};
      for (uint32_t s = 0; s < Rows + Cols - 1 && st == kOk; ++s) {
        for (uint32_t i = 0; i < Rows; ++i) {
          if (s < i || s - i >= Cols) continue;
          uint32_t j = s - i;
          int64_t w = weights.data[uint64_t(i) * Cols + j];
          if (w < -1 || w > 1) { st = kBounds; break; } /* ternary */
          int64_t term = (w == 0) ? 0 : (w > 0 ? in.data[i] : -in.data[i]);
          if (w < 0 && in.data[i] == INT64_MIN) { st = kBounds; break; }
          if (__builtin_add_overflow(acc[j], term, &acc[j])) {
            st = kBounds;
            break;
          }
          ++macs;
        }
        ++cycles; /* one wavefront step = one cycle, always */
        ++steps_run;
      }
      if (st == kOk)
        for (uint32_t j = 0; j < Cols; ++j) out.data[j] = acc[j];
    }
    out.release(); /* bumps out generation */
    weights.release();
    in.release();
    return st;
  }
};

} // namespace forge
#endif
