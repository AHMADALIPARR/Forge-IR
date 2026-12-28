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
/*
 * hash_ctr.c - Hash-CTR stream cipher built on SHA-256.
 *
 * keystream block i = SHA-256(key || counter_be64), counter starting at 0.
 */

#include "hash_ctr.h"
#include "sha256.h"

void hash_ctr_keystream_block(const uint8_t key[HASH_CTR_KEY_SIZE],
                              uint64_t counter,
                              uint8_t out[HASH_CTR_BLOCK_SIZE])
{
    uint8_t input[HASH_CTR_KEY_SIZE + 8u];
    size_t i;
    for (i = 0; i < HASH_CTR_KEY_SIZE; i++) {
        input[i] = key[i];
    }
    /* 64-bit big-endian counter. */
    input[32] = (uint8_t)(counter >> 56u);
    input[33] = (uint8_t)(counter >> 48u);
    input[34] = (uint8_t)(counter >> 40u);
    input[35] = (uint8_t)(counter >> 32u);
    input[36] = (uint8_t)(counter >> 24u);
    input[37] = (uint8_t)(counter >> 16u);
    input[38] = (uint8_t)(counter >> 8u);
    input[39] = (uint8_t)(counter);
    sha256(input, sizeof input, out);
}

void hash_ctr_xor(const uint8_t key[HASH_CTR_KEY_SIZE],
                  uint64_t counter0,
                  const uint8_t *in, uint8_t *out, size_t len)
{
    size_t pos = 0;
    uint64_t counter = counter0;
    while (pos < len) {
        uint8_t block[HASH_CTR_BLOCK_SIZE];
        size_t chunk = len - pos;
        size_t j;
        if (chunk > HASH_CTR_BLOCK_SIZE) {
            chunk = HASH_CTR_BLOCK_SIZE;
        }
        hash_ctr_keystream_block(key, counter, block);
        for (j = 0; j < chunk; j++) {
            out[pos + j] = (uint8_t)(in[pos + j] ^ block[j]);
        }
        pos += chunk;
        counter++;
    }
}
