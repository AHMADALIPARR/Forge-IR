! factor-dry-run.factor -- entry point for the Forge-IR Factor dry-run.
! Usage (from the repo root, Factor 0.99):
!   factor -no-user-init tools/factor-dry-run.factor <engine> <mode> [n]
! engine: vm | runtime
! mode: multiply | trap-div | trap-unknown | trap-overflow | bench | runtime-push
!   (runtime-push is runtime only; it PUSHes registers before MUL)
! n: bench iteration count (default 100)
! forge.vm and forge.runtime cannot be loaded in the same Factor
! process (shared word names are ambiguous), so each engine runs
! in its own process, via the impl file for that engine.
! Use tools/factor-dry-run.sh to run all modes in order and
! collect receipts into build/factor-dry-run-receipt.txt.
! Exit codes: 0 = OK, 2 = inner trap caught and recorded,
! 1 = harness error. Traps are caught in-Factor with recover
! (shell capture alone does not work: uncaught Factor errors print
! to stdout, not stderr, in 0.99) and written as RECEIPT lines to
! stdout, to the receipt file, and to /dev/stderr.

USING: command-line io io.files io.pathnames kernel locals namespaces sequences ;
IN: scratchpad

:: run-entry ( -- )
    script get parent-directory parent-directory :> repo-root
    repo-root "runtime" append-path :> runtime-root
    runtime-root add-vocab-root
    command-line get dup empty? [ drop "vm" ] [ first ] if :> engine
    engine "runtime" = [
        "forge.ir.reader" require "forge.runtime" require
        repo-root "tools/factor-dry-run-runtime.factor" append-path run-file
    ] [
        "forge.ir.reader" require "forge.vm" require
        repo-root "tools/factor-dry-run-vm.factor" append-path run-file
    ] if ;
run-entry
