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
 * hash_ctr.h - Hash-CTR stream cipher built on SHA-256.
 *
 * Construction (vetted, no invented primitives):
 *   keystream block i = SHA-256(key || counter_be64),
 *   counter starting at 0, 64-bit big-endian, incremented per 32-byte
 *   block. Ciphertext = plaintext XOR keystream. Decryption is the
 *   identical operation (XOR again). Key is 32 bytes.
 *
 * Integer-only: uint8_t / uint64_t arithmetic only, no float/double.
 */
#ifndef HASH_CTR_H
#define HASH_CTR_H

#include <stddef.h>
#include <stdint.h>

#define HASH_CTR_KEY_SIZE   32u
#define HASH_CTR_BLOCK_SIZE 32u /* one SHA-256 output block */

/* Produce the keystream block for counter value `counter` under `key`.
 * `key` is 32 bytes; `out` receives 32 keystream bytes. */
void hash_ctr_keystream_block(const uint8_t key[HASH_CTR_KEY_SIZE],
                              uint64_t counter,
                              uint8_t out[HASH_CTR_BLOCK_SIZE]);

/* XOR `len` bytes of `in` with the keystream starting at `counter0`
 * into `out` (in and out may be the same buffer). Encryption and
 * decryption are the same call. */
void hash_ctr_xor(const uint8_t key[HASH_CTR_KEY_SIZE],
                  uint64_t counter0,
                  const uint8_t *in, uint8_t *out, size_t len);

#endif /* HASH_CTR_H */
