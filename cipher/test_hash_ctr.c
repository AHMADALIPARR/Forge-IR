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
 * test_hash_ctr.c - Test program for SHA-256 (FIPS 180-4) and the
 * hash-CTR stream cipher. Every check compares against a fixed
 * expected value and fails loudly (non-zero exit, message on stderr)
 * on any mismatch. No mock, no dry-run: all vectors are computed
 * for real by the code under test.
 *
 * Checks:
 *   1. SHA-256 FIPS 180-4 known-answer tests: "", "abc", 1,000,000 x 'a'.
 *   2. CTR keystream cross-check: blocks for key 0x00..0x1f, counters
 *      0,1,2, against values computed independently by the system
 *      `sha256sum` tool on the same 40-byte (key || counter_be64)
 *      inputs (recorded in README.md).
 *   3. Round-trip encrypt/decrypt for 0-byte, 1000-byte, 33-byte messages.
 *   4. Determinism (same key/counter/plaintext -> same ciphertext) and
 *      sensitivity (different key / different starting counter -> different
 *      ciphertext).
 *   5. Tamper: flipping one bit of the ciphertext changes the decrypted
 *      output.
 */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "hash_ctr.h"
#include "sha256.h"

static int failures = 0;

static void hex_encode(const uint8_t *in, size_t len, char *out)
{
    static const char digits[] = "0123456789abcdef";
    size_t i;
    for (i = 0; i < len; i++) {
        out[2 * i]     = digits[(in[i] >> 4u) & 0xfu];
        out[2 * i + 1] = digits[in[i] & 0xfu];
    }
    out[2 * len] = '\0';
}

static int hex_decode(const char *hex, uint8_t *out, size_t outlen)
{
    size_t i;
    /* Reject over-long / under-long vectors: a digest must be exactly
     * 2*outlen hex characters. (Silently truncating once hid a stray
     * trailing "56" in the 1,000,000-'a' vector as originally transcribed.) */
    if (strlen(hex) != 2 * outlen) {
        return -1;
    }
    for (i = 0; i < outlen; i++) {
        unsigned int v;
        if (sscanf(hex + 2 * i, "%2x", &v) != 1) {
            return -1;
        }
        out[i] = (uint8_t)v;
    }
    return 0;
}

static void check_sha256(const char *name, const uint8_t *msg, size_t msglen,
                         const char *expected_hex)
{
    uint8_t got[SHA256_DIGEST_SIZE];
    uint8_t expected[SHA256_DIGEST_SIZE];
    char got_hex[2 * SHA256_DIGEST_SIZE + 1];
    sha256(msg, msglen, got);
    if (hex_decode(expected_hex, expected, sizeof expected) != 0) {
        fprintf(stderr, "FAIL: %s: bad expected vector in test source\n", name);
        failures++;
        return;
    }
    hex_encode(got, sizeof got, got_hex);
    if (memcmp(got, expected, sizeof got) != 0) {
        fprintf(stderr, "FAIL: %s\n  got      %s\n  expected %s\n",
                name, got_hex, expected_hex);
        failures++;
    } else {
        printf("PASS: %s -> %s\n", name, got_hex);
    }
}

static void check_keystream_block(uint64_t counter, const char *expected_hex)
{
    uint8_t key[HASH_CTR_KEY_SIZE];
    uint8_t got[HASH_CTR_BLOCK_SIZE];
    uint8_t expected[HASH_CTR_BLOCK_SIZE];
    char got_hex[2 * HASH_CTR_BLOCK_SIZE + 1];
    size_t i;
    for (i = 0; i < HASH_CTR_KEY_SIZE; i++) {
        key[i] = (uint8_t)i;
    }
    hash_ctr_keystream_block(key, counter, got);
    if (hex_decode(expected_hex, expected, sizeof expected) != 0) {
        fprintf(stderr, "FAIL: keystream counter %llu: bad expected vector\n",
                (unsigned long long)counter);
        failures++;
        return;
    }
    hex_encode(got, sizeof got, got_hex);
    if (memcmp(got, expected, sizeof got) != 0) {
        fprintf(stderr, "FAIL: keystream counter %llu\n  got      %s\n  expected %s\n",
                (unsigned long long)counter, got_hex, expected_hex);
        failures++;
    } else {
        printf("PASS: keystream counter %llu -> %s\n",
               (unsigned long long)counter, got_hex);
    }
}

static int check_roundtrip(const char *name, const uint8_t *plain, size_t len)
{
    uint8_t key[HASH_CTR_KEY_SIZE];
    uint8_t *cipher = NULL;
    uint8_t *back = NULL;
    int ok = 1;
    size_t i;
    for (i = 0; i < HASH_CTR_KEY_SIZE; i++) {
        key[i] = (uint8_t)i;
    }
    cipher = malloc(len == 0 ? 1 : len);
    back = malloc(len == 0 ? 1 : len);
    if (cipher == NULL || back == NULL) {
        fprintf(stderr, "FAIL: %s: malloc failed\n", name);
        failures++;
        free(cipher);
        free(back);
        return 0;
    }
    hash_ctr_xor(key, 0, plain, cipher, len);
    hash_ctr_xor(key, 0, cipher, back, len);
    if (len > 0 && memcmp(back, plain, len) != 0) {
        fprintf(stderr, "FAIL: %s: decrypt(encrypt(x)) != x\n", name);
        failures++;
        ok = 0;
    } else {
        printf("PASS: round-trip %s (%zu bytes)\n", name, len);
    }
    free(cipher);
    free(back);
    return ok;
}

int main(void)
{
    /* ---- 1. FIPS 180-4 known-answer tests ---- */
    static const uint8_t abc[] = { 'a', 'b', 'c' };
    uint8_t *million_a = NULL;
    size_t i;

    check_sha256("SHA-256(\"\")",
                 NULL, 0,
                 "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855");
    check_sha256("SHA-256(\"abc\")",
                 abc, sizeof abc,
                 "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");

    million_a = malloc(1000000);
    if (million_a == NULL) {
        fprintf(stderr, "FAIL: malloc for 1,000,000-byte message failed\n");
        failures++;
    } else {
        memset(million_a, 'a', 1000000);
        check_sha256("SHA-256(1,000,000 x 'a')",
                     million_a, 1000000,
                     "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0");
        free(million_a);
    }

    /* ---- 2. CTR keystream cross-check vs system sha256sum ----
     * Expected values were computed by `sha256sum` on the 40-byte
     * inputs (key 0x00..0x1f || counter_be64). See README.md. */
    check_keystream_block(0,
        "a9d6e500293a88bd38cbe213d07ab71f8cb2258552072a01bdf1c40be527f4d0");
    check_keystream_block(1,
        "6061c4386d7a1788ba52e2e8b2ee6fe6137644ec75a70bf7042cfd67a1e57bd3");
    check_keystream_block(2,
        "7365a07b4571dc929c3629031f2b3b815637f619ae346d4a72c408ddbd3980e3");

    /* ---- 3. Round-trip, block-boundary lengths ---- */
    {
        static const uint8_t empty_msg[1] = { 0 };
        uint8_t msg1000[1000];
        uint8_t msg33[33];
        for (i = 0; i < 1000; i++) {
            msg1000[i] = (uint8_t)((i * 37u + 11u) & 0xffu);
        }
        for (i = 0; i < 33; i++) {
            msg33[i] = (uint8_t)(0xa5u ^ (i * 7u));
        }
        check_roundtrip("empty message", empty_msg, 0);
        check_roundtrip("1000-byte message (31 full blocks + 8)", msg1000, 1000);
        check_roundtrip("33-byte message (1 full block + 1)", msg33, 33);
    }

    /* ---- 4. Determinism and sensitivity ---- */
    {
        uint8_t key[HASH_CTR_KEY_SIZE];
        uint8_t key2[HASH_CTR_KEY_SIZE];
        static const uint8_t plain[64] = "Determinism check: same input must give same output, always.";
        uint8_t c1[64], c2[64], c3[64], c4[64];
        for (i = 0; i < HASH_CTR_KEY_SIZE; i++) {
            key[i] = (uint8_t)i;
            key2[i] = (uint8_t)i;
        }
        key2[0] ^= 0x01u; /* one bit different */

        hash_ctr_xor(key, 0, plain, c1, sizeof plain);
        hash_ctr_xor(key, 0, plain, c2, sizeof plain);
        if (memcmp(c1, c2, sizeof c1) != 0) {
            fprintf(stderr, "FAIL: determinism: same key/counter/plaintext gave different ciphertext\n");
            failures++;
        } else {
            printf("PASS: determinism: identical ciphertext on repeat encryption\n");
        }

        hash_ctr_xor(key2, 0, plain, c3, sizeof plain);
        if (memcmp(c1, c3, sizeof c1) == 0) {
            fprintf(stderr, "FAIL: different key must change the ciphertext\n");
            failures++;
        } else {
            printf("PASS: different key changes ciphertext\n");
        }

        hash_ctr_xor(key, 1, plain, c4, sizeof plain);
        if (memcmp(c1, c4, sizeof c1) == 0) {
            fprintf(stderr, "FAIL: different starting counter must change the ciphertext\n");
            failures++;
        } else {
            printf("PASS: different starting counter changes ciphertext\n");
        }

        /* ---- 5. Tamper: flip one bit of the ciphertext ---- */
        {
            uint8_t tampered[64];
            uint8_t dec[64];
            memcpy(tampered, c1, sizeof tampered);
            tampered[17] ^= 0x01u; /* flip one bit, byte 17 */
            hash_ctr_xor(key, 0, tampered, dec, sizeof dec);
            if (memcmp(dec, plain, sizeof dec) == 0) {
                fprintf(stderr, "FAIL: tamper: flipping a ciphertext bit left the plaintext unchanged\n");
                failures++;
            } else if (dec[17] != (uint8_t)(plain[17] ^ 0x01u)) {
                fprintf(stderr, "FAIL: tamper: flipped bit did not land exactly at byte 17 (XOR malleability check)\n");
                failures++;
            } else {
                printf("PASS: tamper: flipping ciphertext bit 17 changes decrypted byte 17 only (plain[17] 0x%02x -> 0x%02x)\n",
                       plain[17], dec[17]);
            }
        }
    }

    if (failures != 0) {
        fprintf(stderr, "RESULT: %d check(s) FAILED\n", failures);
        return 1;
    }
    printf("RESULT: all checks PASSED\n");
    return 0;
}
