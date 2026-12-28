#!/bin/sh
# check-pinned-baseline.sh -- recompute the pinned SHA-256s and sizes
# in opcode-engine/pinned-baseline.txt and fail on any mismatch, so a
# silent rebuild of the 25,377 instructions cannot masquerade as the
# same baseline. Exit 0 = match, exit 1 = mismatch.
set -u
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
fail=0
check() {
    file=$1; want=$2
    got=$(sha256sum "$ROOT/opcode-engine/$file" | cut -d' ' -f1)
    if [ "$got" = "$want" ]; then
        echo "OK $file $got"
    else
        echo "MISMATCH $file got=$got want=$want" >&2
        fail=1
    fi
}
check engine.elf 1ff5d1779f06e588c6443cc8c8c18960d6ea02b41913ccededb5fb55f23b3633
check engine.bin d51909a0305fb66f196905d8b78ee2b1eb9d201e3d020234a1a0caae298df7ea
check validation.json 7fb57c4c40050f308ab67f10c0890e3d651db9ff718476f32752635c2068810a
check engine.hex dadafddddef0e74f4131eef80414e1727fc6de4aa2d0d7cdb7a4ed428c5aca6c
bytes=$(wc -c < "$ROOT/opcode-engine/engine.bin")
lines=$(wc -l < "$ROOT/opcode-engine/engine.hex")
[ "$bytes" = 117487 ] && echo "OK engine.bin bytes 117487" || { echo "MISMATCH engine.bin bytes $bytes" >&2; fail=1; }
[ "$lines" = 25377 ] && echo "OK engine.hex lines 25377" || { echo "MISMATCH engine.hex lines $lines" >&2; fail=1; }
exit "$fail"
