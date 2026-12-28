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
# Hash-CTR Stream Cipher

A vetted hash-CTR stream cipher primitive in C, built on SHA-256.
Integer-only, no float/double, no Python anywhere in the deliverable.

## Construction

No invented cipher, no custom hash. The construction is:

```
keystream block i = SHA-256(key || counter_be64)
ciphertext        = plaintext XOR keystream
```

- Key: 32 bytes.
- Counter: 64-bit big-endian, starting at 0, incremented per 32-byte
  block (one SHA-256 output per block).
- Decryption is the identical operation (XOR again).
- SHA-256 is implemented from scratch in `sha256.c` from the
  FIPS 180-4 specification: initial hash values H(0) (Section 5.3.3),
  round constants K (Section 4.2.2), message schedule and compression
  function (Section 6.2.2), padding (Section 5.1.1). Only
  `uint32_t` / `uint64_t` integer arithmetic is used.

## Files

| File | Contents |
| --- | --- |
| `sha256.h` / `sha256.c` | SHA-256 (FIPS 180-4), streaming + one-shot API |
| `hash_ctr.h` / `hash_ctr.c` | Hash-CTR: `hash_ctr_keystream_block()`, `hash_ctr_xor()` |
| `test_hash_ctr.c` | Test program (see below); exits non-zero on any failure |
| `README.md` | This file |

## Build and run

```sh
cd cipher
gcc -std=c11 -Wall -Wextra -Werror -O2 -o test_hash_ctr sha256.c hash_ctr.c test_hash_ctr.c
./test_hash_ctr
```

Compiler: `gcc (Ubuntu 13.3.0-6ubuntu2~24.04.2) 13.3.0`.

Note on the C standard: the task allowed "C23 or C11". GCC 13.3 does
not accept `-std=c23` (that flag arrived in GCC 14; `-std=c2x` is its
name for the draft). The code uses no C23-only features, so it is
built as C11. With GCC 14+ the same sources compile under `-std=c23`.

## Tests (all run for real, no mock / dry-run)

The test program computes every value with the code under test and
compares byte-for-byte against fixed expected values; any mismatch
prints `FAIL` with got/expected and exits 1.

### 1. SHA-256 FIPS 180-4 known-answer tests — PASS

| Message | SHA-256 |
| --- | --- |
| `""` (empty) | `e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855` |
| `"abc"` | `ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad` |
| 1,000,000 x `'a'` | `cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0` |

The empty and `"abc"` vectors were also confirmed independently with
the system `sha256sum` tool (`printf '' | sha256sum`,
`printf 'abc' | sha256sum`).

**Vector correction found during testing:** the 1,000,000-`'a'`
vector as originally transcribed ended `...7112cd056` (66 hex
characters — impossible for a 32-byte digest). The implementation's
output was `...7112cd0`, and the system `sha256sum` on a 1,000,000-byte
file of `'a'` independently produced exactly `...7112cd0`, confirming
the implementation was right and the transcribed vector had a stray
trailing `56`. The test now uses the correct 64-character value, and
`hex_decode()` in the test program now rejects any expected vector
whose length is not exactly `2 * digest_len`, so a transcription slip
like that can no longer pass silently.

### 2. CTR keystream cross-check vs system `sha256sum` — PASS

Fixed test key: 32 bytes `0x00..0x1f`. For each counter, the 40-byte
input `key || counter_be64` was hashed with the system `sha256sum`
tool by hand (inputs built with shell `printf`, sizes verified 40
bytes), and the resulting digests are embedded as constants in the
test program, which re-checks them against the code under test:

| Counter | SHA-256(key \|\| counter_be64) = keystream block |
| --- | --- |
| 0 | `a9d6e500293a88bd38cbe213d07ab71f8cb2258552072a01bdf1c40be527f4d0` |
| 1 | `6061c4386d7a1788ba52e2e8b2ee6fe6137644ec75a70bf7042cfd67a1e57bd3` |
| 2 | `7365a07b4571dc929c3629031f2b3b815637f619ae346d4a72c408ddbd3980e3` |

(All three blocks match `sha256sum` output exactly. Note: an early
attempt at building the counter-0 input dropped a NUL byte through
shell command substitution, producing a 39-byte input and a wrong
digest; the inputs were rebuilt and `wc -c` verified at 40 bytes
before recording the values above.)

### 3. Round-trip encrypt/decrypt — PASS

- 0-byte message: identical after decrypt(encrypt(x)).
- 1000-byte message (31 full 32-byte blocks + 8): identical.
- 33-byte message (1 full block + 1 byte): identical.

### 4. Determinism and sensitivity — PASS

- Same key / starting counter / plaintext encrypts to the same
  ciphertext twice.
- A key differing in one bit produces different ciphertext.
- A different starting counter (0 vs 1) produces different ciphertext.

### 5. Tamper — PASS

Flipping one bit of the ciphertext (byte 17, bit 0) changes exactly
that byte of the decrypted output (`plain[17]` `0x3a` -> `0x3b`) and
nothing else — the expected XOR-malleability behaviour of a stream
cipher (no authentication is claimed; this is a stream cipher, not an
AEAD scheme).

## Full test output (2026-12-27)

```
PASS: SHA-256("") -> e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855
PASS: SHA-256("abc") -> ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad
PASS: SHA-256(1,000,000 x 'a') -> cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0
PASS: keystream counter 0 -> a9d6e500293a88bd38cbe213d07ab71f8cb2258552072a01bdf1c40be527f4d0
PASS: keystream counter 1 -> 6061c4386d7a1788ba52e2e8b2ee6fe6137644ec75a70bf7042cfd67a1e57bd3
PASS: keystream counter 2 -> 7365a07b4571dc929c3629031f2b3b815637f619ae346d4a72c408ddbd3980e3
PASS: round-trip empty message (0 bytes)
PASS: round-trip 1000-byte message (31 full blocks + 8) (1000 bytes)
PASS: round-trip 33-byte message (1 full block + 1) (33 bytes)
PASS: determinism: identical ciphertext on repeat encryption
PASS: different key changes ciphertext
PASS: different starting counter changes ciphertext
PASS: tamper: flipping ciphertext bit 17 changes decrypted byte 17 only (plain[17] 0x3a -> 0x3b)
RESULT: all checks PASSED
```

Exit code 0. 13/13 checks passed; nothing failed.

## Scope notes

- This is a stream cipher primitive only: it provides
  confidentiality under a unique (key, counter) pair and **no
  authentication**. It must not be used with a reused key/counter
  pair, and any use that needs tamper detection must add a MAC/AEAD
  layer on top — out of scope here.
- Work was confined to `cipher/`; nothing else in the repo was
  modified, and nothing was pushed or committed.
