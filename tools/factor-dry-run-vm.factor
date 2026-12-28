! factor-dry-run-vm.factor -- forge.vm dry-run / benchmark impl.
! Run only via tools/factor-dry-run.factor, which adds the vocab root
! and requires forge.ir.reader + forge.vm first. Loading forge.vm
! and forge.runtime in the same Factor process makes their shared
! word names ( <forge-vm>, OP-CONST, register-function, vm-start,
! ...) ambiguous, so each engine runs in its own Factor process.
! Modes, from command-line get: vm | trap-div | trap-unknown | trap-overflow | bench
! Optional 2nd arg for bench: iteration count (default 100).
! Receipts go to stdout (RECEIPT lines only) and to
! build/factor-dry-run-receipt.txt (appended).
! Exit codes, via command-line exit after flush: 0 = OK, 2 = inner
! trap caught and recorded, 1 = harness error.
! Ceilings: outer Factor defaults datastack 256 KiB, retainstack
! 256 KiB, callstack 1024 KiB, young 2 MiB, aging 4 MiB, tenured
! 192 MiB, codeheap 96 MiB. Inner forge.vm limits: MAX-STACK 65536,
! MAX-REGISTERS 256, MAX-FRAMES 4096, MAX-INSTRUCTIONS 10000000.

USING: accessors arrays assocs command-line combinators
    continuations environment formatting io io.encodings.ascii
    io.encodings.utf8 io.files io.pathnames kernel locals math
    namespaces prettyprint sequences splitting strings system
    forge.ir.reader forge.vm ;
IN: scratchpad

SYMBOL: last-vm
SYMBOL: last-trap
SYMBOL: trap-count
SYMBOL: receipt-path
SYMBOL: error-path
SYMBOL: repo-root

: trap-message ( error -- string )
    dup string? [ ] [ unparse ] if ;

: write-stderr ( string -- )
    "/dev/stderr" ascii [ write nl ] with-file-writer ;

: set-trap ( error -- )
    trap-message last-trap set
    1 trap-count get + trap-count set ;

: append-receipt ( string -- )
    dup print flush
    receipt-path get utf8 [ write nl ] with-file-appender ;

! Map one reader instruction to a forge.vm insn.
:: vm-insn-from-reader ( ins -- vm-insn )
    ins opcode>> :> op
    ins operands>> :> ops
    op "CONST" = [
        OP-CONST ops first 0 0 ops second 0 <forge-insn>
    ] [
    op "MUL" = [
        OP-MUL ops first ops second ops third 0 0 <forge-insn>
    ] [
    op "ADD" = [
        OP-ADD ops first ops second ops third 0 0 <forge-insn>
    ] [
    op "SUB" = [
        OP-SUB ops first ops second ops third 0 0 <forge-insn>
    ] [
    op "DIV" = [
        OP-DIV ops first ops second ops third 0 0 <forge-insn>
    ] [
    op "RETURN" = [
        OP-RETURN 0 ops first 0 0 0 <forge-insn>
    ] [
        "unknown IR opcode in vm mapping: " op append throw
    ] if ] if ] if ] if ] if ] if ;

:: reader-insns ( lines -- seq )
    lines [ 3 parse-ir-instruction vm-insn-from-reader ] map ;

:: vm-multiply-insns ( -- seq )
    { "CONST 0 12" "CONST 1 8" "MUL 2 0 1" "RETURN 2" } reader-insns ;

:: vm-div-insns ( -- seq )
    ! DIV is not an IR v1 opcode, so the reader rejects it; build it by hand.
    V{ } clone :> code
    OP-CONST 0 0 0 12 0 <forge-insn> code push
    OP-CONST 1 0 0 0 0 <forge-insn> code push
    OP-DIV 2 0 1 0 0 <forge-insn> code push
    OP-RETURN 0 2 0 0 0 <forge-insn> code push
    code ;

:: vm-overflow-insns ( -- seq )
    ! ADD overflow: MAX-I64 + 1. CONST of MAX-I64 itself is in
    ! range; the ADD must trap "integer overflow".
    V{ } clone :> code
    OP-CONST 0 0 0 9223372036854775807 0 <forge-insn> code push
    OP-CONST 1 0 0 1 0 <forge-insn> code push
    OP-ADD 2 0 1 0 0 <forge-insn> code push
    OP-RETURN 0 2 0 0 0 <forge-insn> code push
    code ;

:: vm-unknown-insns ( -- seq )
    V{ } clone :> code
    OP-CONST 0 0 0 12 0 <forge-insn> code push
    99 0 0 0 0 0 <forge-insn> code push
    code ;

:: run-vm-once ( insns -- )
    <forge-vm> :> vm
    vm last-vm set
    0 "multiply" insns 0 3 <forge-function> :> fn
    fn vm register-function
    0 vm vm-start drop ;

: vm-heap-objects ( vm -- n )
    heap>> objects>> assoc-size ;

:: receipt-for ( mode status -- string )
    "forge.vm" mode status
    last-vm get :> vm
    vm f = [
        "none" 0 0 0 0 0 0 "f"
    ] [
        vm result>> dup f = [ drop "none" ] [ number>string ] if
        vm steps>>
        vm vm-heap-objects
        vm heap>> allocated-bytes>>
        vm heap>> collection-count>>
        vm data>> length
        vm frames>> length
        vm halted>> unparse
    ] if
    last-trap get dup f = [ drop "none" ] [ ] if
    "RECEIPT engine=%s mode=%s status=%s result=%s steps=%d heap_objects=%d heap_bytes=%d collections=%d data_depth=%d frames=%d halted=%s trap=%s"
    sprintf ;

:: do-mode ( mode -- )
    mode "trap-div" = [
        f last-trap set
        [ vm-div-insns run-vm-once ] [ set-trap ] recover
        last-trap get f =
        [ "trap-div" "OK" receipt-for append-receipt ]
        [ "trap-div" "TRAP" receipt-for append-receipt
          last-trap get "TRAP forge.vm trap-div: " swap append write-stderr ]
        if
    ] [
    mode "trap-unknown" = [
        f last-trap set
        [ vm-unknown-insns run-vm-once ] [ set-trap ] recover
        last-trap get f =
        [ "trap-unknown" "OK" receipt-for append-receipt ]
        [ "trap-unknown" "TRAP" receipt-for append-receipt
          last-trap get "TRAP forge.vm trap-unknown: " swap append write-stderr ]
        if
    ] [
    mode "trap-overflow" = [
        f last-trap set
        [ vm-overflow-insns run-vm-once ] [ set-trap ] recover
        last-trap get f =
        [ "trap-overflow" "OK" receipt-for append-receipt ]
        [ "trap-overflow" "TRAP" receipt-for append-receipt
          last-trap get "TRAP forge.vm trap-overflow: " swap append write-stderr ]
        if
    ] [
    mode "bench" = [
        f last-trap set
        command-line get dup length 2 > [ third string>number ] [ drop 100 ] if :> n
        nano-count :> t0
        [ n [ vm-multiply-insns run-vm-once ] times ] [ set-trap ] recover
        nano-count :> t1
        last-trap get f = [
            t1 t0 - :> total-ns
            total-ns n / :> per-ns
            "bench" "OK" receipt-for append-receipt
            n total-ns per-ns "BENCH engine=forge.vm mode=bench iterations=%d total_ns=%d ns_per_iter=%d" sprintf append-receipt
        ] [
            "bench" "TRAP" receipt-for append-receipt
            last-trap get "TRAP forge.vm bench: " swap append write-stderr
        ] if
    ] [
        f last-trap set
        [ vm-multiply-insns run-vm-once ] [ set-trap ] recover
        last-trap get f =
        [ "vm" "OK" receipt-for append-receipt ]
        [ "vm" "TRAP" receipt-for append-receipt
          last-trap get "TRAP forge.vm vm: " swap append write-stderr ]
        if
    ] if ] if ] if ] if ;

! --- top level ---
0 trap-count set
f last-trap set
script get parent-directory parent-directory repo-root set
repo-root get "build/factor-dry-run-receipt.txt" append-path receipt-path set
repo-root get "build/factor-dry-run-errors.txt" append-path error-path set
command-line get dup length 1 > [ second ] [ drop "vm" ] if do-mode
flush
trap-count get 0 > [ 2 exit ] [ 0 exit ] if
