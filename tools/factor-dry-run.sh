#!/bin/sh
# factor-dry-run.sh -- run all Factor dry-run / trap / bench modes in
# order, collecting receipts. Exit 0 if forge.vm multiply passes and
# no harness error; exit 2 if any inner trap was recorded (forge.runtime
# is expected to trap -- see build/factor-dry-run-receipt.txt).
set -u
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
FACTOR="$HOME/workspace/tools/factor-0.99/factor/factor"
RECEIPT="$ROOT/build/factor-dry-run-receipt.txt"
: > "$RECEIPT"
: > "$ROOT/build/factor-dry-run-errors.txt"
TRAPS=0
run() {
    echo "--- $* ---"
    "$FACTOR" -no-user-init "$ROOT/tools/factor-dry-run.factor" "$@" 2>> "$ROOT/build/factor-dry-run-errors.txt"
    code=$?
    echo "exit=$code for $*"
    [ "$code" -eq 2 ] && TRAPS=1
    [ "$code" -gt 2 ] && exit 1
    return 0
}
run vm multiply
run vm trap-div
run vm trap-unknown
run vm trap-overflow
run vm bench 1000
run runtime multiply
run runtime runtime-push
run runtime trap-div
run runtime trap-unknown
run runtime trap-overflow
run runtime bench 100
echo "--- receipts ---"
cat "$RECEIPT"
[ "$TRAPS" -eq 1 ] && exit 2 || exit 0
