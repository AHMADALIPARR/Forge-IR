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
/* FORGE v2 vTPU parity + boundary sweep.
   Parity/fuzz vectors come from the Perl 5 exact oracle
   (perl/vtpu_ref.pl): 18 named parity vectors (tag P) and a
   512-vector seeded fuzz sweep (tag F), TSV on argv[1] or stdin.
   Every vector runs the 4x4 tile and is byte-diffed (memcmp)
   against the oracle output, with cycle/MAC counters checked.
   Negative/edge cases run in-process: invalid borrow transitions
   (RW over RO, RO over RW, double RW, release of OWNED/CONSUMED),
   CONSUMED reuse, stale generation, unproved capability, RW
   overlap, non-ternary weight, accumulator overflow, INT64_MIN
   negation, and unsigned-64 descriptor bounds (base+span wrap,
   len>capacity, span>capacity, rank>8, short len). Rejected runs
   must not commit output. */
#include "../../v2/forge_vtpu.hpp"
#include <cstdio>
#include <cstdlib>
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

int main(int argc, char **argv) {
  FILE *f = stdin;
  if (argc > 1) {
    f = std::fopen(argv[1], "r");
    if (!f) { std::printf("FAIL cannot open %s\n", argv[1]); return 1; }
  }
  int parity = 0, fuzz = 0, mismatches = 0;
  char line[4096];
  while (std::fgets(line, sizeof line, f)) {
    char tag = 0, name[64] = {};
    long long v[24];
    unsigned long long cycles = 0, macs = 0;
    int n = std::sscanf(
        line,
        "%c %63s %lld %lld %lld %lld"
        " %lld %lld %lld %lld %lld %lld %lld %lld"
        " %lld %lld %lld %lld %lld %lld %lld %lld"
        " %lld %lld %lld %lld %llu %llu",
        &tag, name, &v[0], &v[1], &v[2], &v[3], &v[4], &v[5], &v[6], &v[7],
        &v[8], &v[9], &v[10], &v[11], &v[12], &v[13], &v[14], &v[15], &v[16],
        &v[17], &v[18], &v[19], &v[20], &v[21], &v[22], &v[23], &cycles,
        &macs);
    if (n != 28) {
      std::printf("FAIL parse n=%d line=%s", n, line);
      ++fails;
      continue;
    }
    int64_t in_v[4], w_v[16], out_v[4] = {-777, -777, -777, -777}, ref[4];
    for (int i = 0; i < 4; ++i) in_v[i] = (int64_t)v[i];
    for (int i = 0; i < 16; ++i) w_v[i] = (int64_t)v[4 + i];
    for (int i = 0; i < 4; ++i) ref[i] = (int64_t)v[20 + i];
    Handle in = mk(in_v, 1, 0, 4, kCapProved);
    Handle w = mk(w_v, 2, 0, 16, kCapProved);
    Handle out = mk(out_v, 3, 0, 4, kCapProved);
    Vtpu<4, 4> tpu;
    int st = tpu.run(in, w, out, 7);
    bool ok = st == kOk && std::memcmp(out_v, ref, sizeof ref) == 0 &&
              tpu.cycles == cycles && tpu.macs == macs &&
              tpu.steps_run == cycles &&
              in.desc.borrow_state == kOwned &&
              w.desc.borrow_state == kOwned &&
              out.desc.borrow_state == kOwned &&
              out.desc.generation_id == 8;
    if (!ok) {
      std::printf("MISMATCH %s st=%d out=%lld,%lld,%lld,%lld "
                  "ref=%lld,%lld,%lld,%lld cycles=%llu macs=%llu\n",
                  name, st, (long long)out_v[0], (long long)out_v[1],
                  (long long)out_v[2], (long long)out_v[3],
                  (long long)ref[0], (long long)ref[1], (long long)ref[2],
                  (long long)ref[3], (unsigned long long)tpu.cycles,
                  (unsigned long long)tpu.macs);
      ++mismatches;
    }
    if (tag == 'P') ++parity; else if (tag == 'F') ++fuzz;
  }
  if (f != stdin) std::fclose(f);
  std::printf("parity_vectors=%d fuzz_vectors=%d mismatches=%d\n", parity,
              fuzz, mismatches);
  CHECK(parity == 18, "parity_count_18");
  CHECK(fuzz == 512, "fuzz_count_512");
  CHECK(mismatches == 0, "byte_diff_vs_perl");

  /* ---- Negative / boundary sweep ---- */
  int64_t in_v[4] = {3, -5, 8, 2};
  int64_t w_v[16] = {1, 0, -1, 1, 0, 1, 1, 0, -1, 1, 0, 0, 1, -1, 1, -1};
  int64_t keep[4] = {-9, -9, -9, -9};
  Vtpu<4, 4> tpu;
  Handle in = mk(in_v, 1, 0, 4, kCapProved);
  Handle w = mk(w_v, 2, 0, 16, kCapProved);
  Handle out = mk(keep, 3, 0, 4, kCapProved);

  /* Borrow transitions. */
  Handle h = mk(in_v, 1, 0, 4, kCapProved);
  CHECK(h.acquire_ro() == kOk && h.acquire_rw() == kBorrow,
        "reject_rw_over_ro");
  h.release();
  CHECK(h.acquire_rw() == kOk && h.acquire_ro() == kBorrow &&
            h.acquire_rw() == kBorrow,
        "reject_ro_and_rw_over_rw");
  h.release();
  CHECK(h.release() == kBorrow, "reject_release_owned");
  CHECK(h.consume(7) == kBorrow, "reject_consume_stale_after_rw_release");
  CHECK(h.consume(8) == kOk, "consume_current_token");
  CHECK(h.acquire_ro() == kBorrow && h.acquire_rw() == kBorrow &&
            h.release() == kBorrow && h.consume(9) == kBorrow,
        "reject_consumed_reuse_all_ops");

  /* Run-level gates. */
  Handle unproved = mk(in_v, 1, 0, 4, kCapUser);
  CHECK(tpu.run(unproved, w, out, 7) == kBorrow, "reject_unproved");
  CHECK(tpu.run(in, w, out, 6) == kBorrow, "reject_stale_gen");
  Handle in_alias = mk(in_v, 9, 0, 4, kCapProved);
  Handle out_alias = mk(keep, 9, 2, 4, kCapProved);
  CHECK(tpu.run(in_alias, w, out_alias, 7) == kBorrow, "reject_rw_overlap");
  Handle w_alias = mk(w_v, 9, 0, 16, kCapProved);
  Handle out_walias = mk(keep, 9, 8, 4, kCapProved);
  CHECK(tpu.run(in, w_alias, out_walias, 7) == kBorrow,
        "reject_rw_overlap_weights");
  Handle consumed_in = mk(in_v, 1, 0, 4, kCapProved);
  consumed_in.consume(7);
  CHECK(tpu.run(consumed_in, w, out, 8) == kBorrow, "reject_consumed_input");

  /* Unsigned-64 descriptor bounds. */
  Handle wrap = mk(in_v, 1, UINT64_MAX - 1, 4, kCapProved); /* base+span wraps */
  CHECK(tpu.run(wrap, w, out, 7) == kBounds, "reject_base_span_u64_wrap");
  Handle len_cap = mk(in_v, 1, 0, 4, kCapProved);
  len_cap.desc.capacity = 3;
  CHECK(tpu.run(len_cap, w, out, 7) == kBounds, "reject_len_over_capacity");
  Handle span_cap = mk(in_v, 1, 0, 4, kCapProved);
  span_cap.desc.span = 5;
  CHECK(tpu.run(span_cap, w, out, 7) == kBounds, "reject_span_over_capacity");
  Handle rank9 = mk(in_v, 1, 0, 4, kCapProved);
  rank9.desc.rank = 9;
  CHECK(tpu.run(rank9, w, out, 7) == kBounds, "reject_rank_9");
  Handle short_len = mk(in_v, 1, 0, 3, kCapProved);
  CHECK(tpu.run(short_len, w, out, 7) == kBounds, "reject_short_len");
  Handle null_data = mk(nullptr, 1, 0, 4, kCapProved);
  CHECK(tpu.run(null_data, w, out, 7) == kBounds, "reject_null_data");

  /* Arithmetic boundaries. */
  int64_t bad_w[16];
  std::memcpy(bad_w, w_v, sizeof bad_w);
  bad_w[5] = -2;
  Handle bw = mk(bad_w, 2, 0, 16, kCapProved);
  CHECK(tpu.run(in, bw, out, 7) == kBounds, "reject_non_ternary");
  int64_t big[4] = {INT64_MAX, INT64_MAX, 0, 0};
  int64_t ones[16] = {1,0,0,0, 1,0,0,0, 0,0,0,0, 0,0,0,0};
  Handle bin = mk(big, 1, 0, 4, kCapProved);
  Handle bon = mk(ones, 2, 0, 16, kCapProved);
  CHECK(tpu.run(bin, bon, out, 7) == kBounds, "reject_acc_overflow");
  int64_t minv[4] = {INT64_MIN, 0, 0, 0};
  int64_t neg1[16] = {-1,0,0,0, 0,0,0,0, 0,0,0,0, 0,0,0,0};
  Handle min_h = mk(minv, 1, 0, 4, kCapProved);
  Handle neg_h = mk(neg1, 2, 0, 16, kCapProved);
  CHECK(tpu.run(min_h, neg_h, out, 7) == kBounds, "reject_int64min_negation");
  CHECK(keep[0] == -9 && keep[1] == -9 && keep[2] == -9 && keep[3] == -9,
        "no_commit_on_any_reject");

  std::printf(fails ? "FAIL parity fails=%d\n" : "PASS parity\n", fails);
  return fails ? 1 : 0;
}
