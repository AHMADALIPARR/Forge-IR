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
/* Exact diff: systolic tile vs naive reference, borrow-gate rejects. */
#include "../../v2/forge_vtpu.hpp"
#include <cstdio>
#include <cstring>

using namespace forge;
static int fails = 0;
#define CHECK(cond, name)                                                      \
  do {                                                                         \
    if (cond) std::printf("%s=ok\n", name);                                    \
    else { std::printf("%s=FAIL\n", name); ++fails; }                          \
  } while (0)

static Handle mk(int64_t *data, uint64_t region, uint64_t base, uint64_t len,
                 uint32_t cap) {
  Handle h{};
  h.desc.region_id = region;
  h.desc.base_slot = base;
  h.desc.len = len;
  h.desc.capacity = len;
  h.desc.span = len;
  h.desc.rank = 1;
  h.desc.borrow_state = kOwned;
  h.desc.generation_id = 7;
  h.data = data;
  h.capability = cap;
  return h;
}

int main() {
  /* 4x4 tile, ternary weights, exact reference. */
  int64_t in_v[4] = {3, -5, 8, 2};
  int64_t w_v[16] = {1, 0, -1, 1, 0, 1, 1, 0, -1, 1, 0, 0, 1, -1, 1, -1};
  int64_t out_v[4] = {0, 0, 0, 0}, ref[4] = {0, 0, 0, 0};
  for (int j = 0; j < 4; ++j)
    for (int i = 0; i < 4; ++i) ref[j] += in_v[i] * w_v[i * 4 + j];

  Handle in = mk(in_v, 1, 0, 4, kCapProved);
  Handle w = mk(w_v, 2, 0, 16, kCapProved);
  Handle out = mk(out_v, 3, 0, 4, kCapProved);
  Vtpu<4, 4> tpu;
  int st = tpu.run(in, w, out, 7);
  CHECK(st == kOk, "run_status");
  CHECK(std::memcmp(out_v, ref, sizeof ref) == 0, "exact_diff");
  std::printf("out=%lld,%lld,%lld,%lld cycles=%llu macs=%llu steps=%llu\n",
              (long long)out_v[0], (long long)out_v[1], (long long)out_v[2],
              (long long)out_v[3], (unsigned long long)tpu.cycles,
              (unsigned long long)tpu.macs, (unsigned long long)tpu.steps_run);
  CHECK(tpu.cycles == 7 && tpu.macs == 16 && tpu.steps_run == 7,
        "deterministic_cycles");
  CHECK(in.desc.borrow_state == kOwned && out.desc.borrow_state == kOwned &&
            out.desc.generation_id == 8,
        "borrow_returned_gen_bumped");

  /* Rejects: each must fail before/without committing output. */
  int64_t keep[4] = {-9, -9, -9, -9};
  Handle o2 = mk(keep, 3, 0, 4, kCapProved);
  Handle unproved = mk(in_v, 1, 0, 4, kCapUser);
  CHECK(tpu.run(unproved, w, o2, 7) == kBorrow, "reject_unproved");
  CHECK(tpu.run(in, w, o2, 6) == kBorrow, "reject_stale_gen");

  Handle in_alias = mk(in_v, 9, 0, 4, kCapProved);
  Handle out_alias = mk(keep, 9, 2, 4, kCapProved); /* overlaps in_alias */
  CHECK(tpu.run(in_alias, w, out_alias, 7) == kBorrow, "reject_rw_overlap");

  Handle consumed = mk(in_v, 1, 0, 4, kCapProved);
  CHECK(consumed.consume(7) == kOk, "consume_ok");
  CHECK(consumed.acquire_ro() == kBorrow, "reject_consumed_reentry");
  CHECK(consumed.consume(8) == kBorrow, "reject_consumed_reconsume");

  Handle mut = mk(in_v, 1, 0, 4, kCapProved);
  CHECK(mut.acquire_rw() == kOk && mut.acquire_rw() == kBorrow &&
            mut.acquire_ro() == kBorrow,
        "reject_double_mut");
  mut.release();
  Handle sh = mk(in_v, 1, 0, 4, kCapProved);
  CHECK(sh.acquire_ro() == kOk && sh.acquire_ro() == kOk &&
            sh.acquire_rw() == kBorrow && sh.release() == kOk &&
            sh.desc.borrow_state == kBorrowRo && sh.release() == kOk &&
            sh.desc.borrow_state == kOwned,
        "shared_counted_release");

  int64_t bad_w[16];
  std::memcpy(bad_w, w_v, sizeof bad_w);
  bad_w[0] = 2; /* non-ternary */
  Handle bw = mk(bad_w, 2, 0, 16, kCapProved);
  CHECK(tpu.run(in, bw, o2, 7) == kBounds, "reject_non_ternary");

  int64_t big[4] = {INT64_MAX, INT64_MAX, 0, 0};
  int64_t ones[16] = {1, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0};
  Handle bin = mk(big, 1, 0, 4, kCapProved);
  Handle bon = mk(ones, 2, 0, 16, kCapProved);
  CHECK(tpu.run(bin, bon, o2, 7) == kBounds, "reject_overflow");
  CHECK(keep[0] == -9 && keep[3] == -9, "no_commit_on_reject");

  Queue<2> q;
  Command c{};
  CHECK(q.push({1, 0, 0}) == kOk && q.push({1, 1, 0}) == kOk &&
            q.push({1, 2, 0}) == kBounds && q.pop(c) == kOk &&
            c.tile_id == 0 && q.pop(c) == kOk && c.tile_id == 1 &&
            q.pop(c) == kBounds,
        "bounded_queue_fifo");

  std::printf(fails ? "FAIL vtpu fails=%d\n" : "PASS vtpu\n", fails);
  return fails ? 1 : 0;
}
