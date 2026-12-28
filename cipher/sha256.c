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
 * sha256.c - SHA-256 as specified by FIPS 180-4, Section 6.2.
 *
 * Integer-only: uint32_t / uint64_t arithmetic only, no float/double.
 * Initial hash values H(0) and round constants K are taken verbatim
 * from FIPS 180-4 Sections 5.3.3 and 4.2.2.
 */

#include "sha256.h"

#include <string.h>

/* FIPS 180-4, Section 5.3.3: initial hash value H(0). */
static const uint32_t H0[8] = {
    0x6a09e667u, 0xbb67ae85u, 0x3c6ef372u, 0xa54ff53au,
    0x510e527fu, 0x9b05688cu, 0x1f83d9abu, 0x5be0cd19u
};

/* FIPS 180-4, Section 4.2.2: round constants K. */
static const uint32_t K[64] = {
    0x428a2f98u, 0x71374491u, 0xb5c0fbcfu, 0xe9b5dba5u,
    0x3956c25bu, 0x59f111f1u, 0x923f82a4u, 0xab1c5ed5u,
    0xd807aa98u, 0x12835b01u, 0x243185beu, 0x550c7dc3u,
    0x72be5d74u, 0x80deb1feu, 0x9bdc06a7u, 0xc19bf174u,
    0xe49b69c1u, 0xefbe4786u, 0x0fc19dc6u, 0x240ca1ccu,
    0x2de92c6fu, 0x4a7484aau, 0x5cb0a9dcu, 0x76f988dau,
    0x983e5152u, 0xa831c66du, 0xb00327c8u, 0xbf597fc7u,
    0xc6e00bf3u, 0xd5a79147u, 0x06ca6351u, 0x14292967u,
    0x27b70a85u, 0x2e1b2138u, 0x4d2c6dfcu, 0x53380d13u,
    0x650a7354u, 0x766a0abbu, 0x81c2c92eu, 0x92722c85u,
    0xa2bfe8a1u, 0xa81a664bu, 0xc24b8b70u, 0xc76c51a3u,
    0xd192e819u, 0xd6990624u, 0xf40e3585u, 0x106aa070u,
    0x19a4c116u, 0x1e376c08u, 0x2748774cu, 0x34b0bcb5u,
    0x391c0cb3u, 0x4ed8aa4au, 0x5b9cca4fu, 0x682e6ff3u,
    0x748f82eeu, 0x78a5636fu, 0x84c87814u, 0x8cc70208u,
    0x90befffau, 0xa4506cebu, 0xbef9a3f7u, 0xc67178f2u
};

#define ROTR(x, n) (((x) >> (n)) | ((x) << (32u - (n))))

static void sha256_transform(sha256_ctx *ctx, const uint8_t *block)
{
    uint32_t w[64];
    uint32_t a, b, c, d, e, f, g, h;
    size_t i;

    /* Message schedule, FIPS 180-4 Section 6.2.2, steps 1-2. */
    for (i = 0; i < 16; i++) {
        w[i] = ((uint32_t)block[i * 4u] << 24u) |
               ((uint32_t)block[i * 4u + 1u] << 16u) |
               ((uint32_t)block[i * 4u + 2u] << 8u) |
               ((uint32_t)block[i * 4u + 3u]);
    }
    for (i = 16; i < 64; i++) {
        uint32_t s0 = ROTR(w[i - 15u], 7u) ^ ROTR(w[i - 15u], 18u) ^ (w[i - 15u] >> 3u);
        uint32_t s1 = ROTR(w[i - 2u], 17u) ^ ROTR(w[i - 2u], 19u) ^ (w[i - 2u] >> 10u);
        w[i] = w[i - 16u] + s0 + w[i - 7u] + s1;
    }

    a = ctx->state[0];
    b = ctx->state[1];
    c = ctx->state[2];
    d = ctx->state[3];
    e = ctx->state[4];
    f = ctx->state[5];
    g = ctx->state[6];
    h = ctx->state[7];

    /* Compression function, FIPS 180-4 Section 6.2.2, step 3. */
    for (i = 0; i < 64; i++) {
        uint32_t S1 = ROTR(e, 6u) ^ ROTR(e, 11u) ^ ROTR(e, 25u);
        uint32_t ch = (e & f) ^ ((~e) & g);
        uint32_t temp1 = h + S1 + ch + K[i] + w[i];
        uint32_t S0 = ROTR(a, 2u) ^ ROTR(a, 13u) ^ ROTR(a, 22u);
        uint32_t maj = (a & b) ^ (a & c) ^ (b & c);
        uint32_t temp2 = S0 + maj;

        h = g;
        g = f;
        f = e;
        e = d + temp1;
        d = c;
        c = b;
        b = a;
        a = temp1 + temp2;
    }

    /* FIPS 180-4 Section 6.2.2, step 4: add compressed chunk to H. */
    ctx->state[0] += a;
    ctx->state[1] += b;
    ctx->state[2] += c;
    ctx->state[3] += d;
    ctx->state[4] += e;
    ctx->state[5] += f;
    ctx->state[6] += g;
    ctx->state[7] += h;
}

void sha256_init(sha256_ctx *ctx)
{
    size_t i;
    for (i = 0; i < 8; i++) {
        ctx->state[i] = H0[i];
    }
    ctx->bitlen = 0;
    ctx->datalen = 0;
}

void sha256_update(sha256_ctx *ctx, const uint8_t *data, size_t len)
{
    size_t i;
    for (i = 0; i < len; i++) {
        ctx->data[ctx->datalen] = data[i];
        ctx->datalen++;
        if (ctx->datalen == SHA256_BLOCK_SIZE) {
            sha256_transform(ctx, ctx->data);
            ctx->bitlen += SHA256_BLOCK_SIZE * 8u;
            ctx->datalen = 0;
        }
    }
}

void sha256_final(sha256_ctx *ctx, uint8_t hash[SHA256_DIGEST_SIZE])
{
    size_t i;
    uint64_t total_bits = ctx->bitlen + (uint64_t)ctx->datalen * 8u;

    /* Padding, FIPS 180-4 Section 5.1.1: append 0x80, then zeros,
     * then the 64-bit big-endian message length, to a multiple of 512 bits. */
    ctx->data[ctx->datalen++] = 0x80u;
    if (ctx->datalen > 56u) {
        while (ctx->datalen < SHA256_BLOCK_SIZE) {
            ctx->data[ctx->datalen++] = 0x00u;
        }
        sha256_transform(ctx, ctx->data);
        ctx->datalen = 0;
    }
    while (ctx->datalen < 56u) {
        ctx->data[ctx->datalen++] = 0x00u;
    }
    ctx->data[56] = (uint8_t)(total_bits >> 56u);
    ctx->data[57] = (uint8_t)(total_bits >> 48u);
    ctx->data[58] = (uint8_t)(total_bits >> 40u);
    ctx->data[59] = (uint8_t)(total_bits >> 32u);
    ctx->data[60] = (uint8_t)(total_bits >> 24u);
    ctx->data[61] = (uint8_t)(total_bits >> 16u);
    ctx->data[62] = (uint8_t)(total_bits >> 8u);
    ctx->data[63] = (uint8_t)(total_bits);
    sha256_transform(ctx, ctx->data);

    for (i = 0; i < 8; i++) {
        hash[i * 4u]     = (uint8_t)(ctx->state[i] >> 24u);
        hash[i * 4u + 1] = (uint8_t)(ctx->state[i] >> 16u);
        hash[i * 4u + 2] = (uint8_t)(ctx->state[i] >> 8u);
        hash[i * 4u + 3] = (uint8_t)(ctx->state[i]);
    }
}

void sha256(const uint8_t *data, size_t len, uint8_t out[SHA256_DIGEST_SIZE])
{
    sha256_ctx ctx;
    sha256_init(&ctx);
    sha256_update(&ctx, data, len);
    sha256_final(&ctx, out);
}
