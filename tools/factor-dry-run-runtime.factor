! factor-dry-run-runtime.factor -- forge.runtime dry-run impl.
! Run only via tools/factor-dry-run.factor, which adds the vocab
! root and requires forge.ir.reader + forge.runtime first. Do NOT
! load forge.vm in the same process: the two vocabs share word
! names ( <forge-vm>, OP-CONST, register-function, vm-start, ... )
! and Factor 0.99 reports them ambiguous.
! Modes, from command-line get: runtime | runtime-push | trap-div
! | trap-unknown | trap-overflow | bench. Optional 2nd arg for bench: count.
! Receipts go to stdout (RECEIPT lines only) and to
! build/factor-dry-run-receipt.txt (appended).
! Exit codes: 0 = OK, 2 = inner trap caught and recorded,
! 1 = harness error.
! forge.runtime, verified by reading runtime.factor:
! - <forge-vm> has NO result>> slot; fields are data,
!   return-stack, frames, functions, heap, halted, error,
!   instruction-count, maximum-instructions (10000000).
! - ALU ops (ADD/SUB/MUL/DIV/MOD, AND/OR/XOR/SHL/SHR, NOT) are
!   register-register (a>>/b>> -> dst>>), matching forge.vm; the
!   data stack is only for PUSH/POP/DUP/DROP/SWAP/OVER.
! - execute-instruction dispatches OP-ALLOC, OP-FREE, OP-LOAD,
!   OP-STORE, OP-CALL, OP-RETURN (CALL: immediate>> = callee key;
!   RETURN: a>> register value is pushed on the data stack).
! - vm-step records faults via vm-fail (error>> = trap message,
!   halted>> = t) and rethrows, so the trap still propagates to
!   the harness recover below (exit 2). <forge-vm> has NO result>>
!   slot; the RETURN value is read from the data stack.

USING: accessors arrays assocs command-line combinators
    continuations environment formatting io io.encodings.ascii
    io.encodings.utf8 io.files io.pathnames kernel locals math
    namespaces prettyprint sequences splitting strings system
    forge.ir.reader forge.runtime ;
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

:: runtime-insn-from-reader ( ins -- insn )
    ins opcode>> :> op
    ins operands>> :> ops
    op "CONST" = [
        OP-CONST ops first 0 0 ops second 0 <instruction>
    ] [
    op "MUL" = [
        OP-MUL ops first ops second ops third 0 0 <instruction>
    ] [
    op "ADD" = [
        OP-ADD ops first ops second ops third 0 0 <instruction>
    ] [
    op "SUB" = [
        OP-SUB ops first ops second ops third 0 0 <instruction>
    ] [
    op "DIV" = [
        OP-DIV ops first ops second ops third 0 0 <instruction>
    ] [
    op "RETURN" = [
        OP-RETURN 0 ops first 0 0 0 <instruction>
    ] [
        "unknown IR opcode in runtime mapping: " op append throw
    ] if ] if ] if ] if ] if ] if ;

:: reader-insns ( lines -- seq )
    lines [ 3 parse-ir-instruction runtime-insn-from-reader ] map >vector ;

:: runtime-multiply-insns ( -- seq )
    { "CONST 0 12" "CONST 1 8" "MUL 2 0 1" "RETURN 2" } reader-insns ;

:: runtime-push-insns ( -- seq )
    { "CONST 0 12" "CONST 1 8" } reader-insns :> base
    OP-PUSH 0 0 0 0 0 <instruction> base push
    OP-PUSH 0 1 0 0 0 <instruction> base push
    "MUL 2 0 1" 3 parse-ir-instruction runtime-insn-from-reader base push
    "RETURN 2" 3 parse-ir-instruction runtime-insn-from-reader base push
    base ;

:: runtime-div-insns ( -- seq )
    { "CONST 0 12" "CONST 1 0" } reader-insns :> base
    OP-PUSH 0 0 0 0 0 <instruction> base push
    OP-PUSH 0 1 0 0 0 <instruction> base push
    ! DIV is not an IR v1 opcode, so the reader rejects it; build it by hand.
    OP-DIV 2 0 1 0 0 <instruction> base push
    "RETURN 2" 3 parse-ir-instruction runtime-insn-from-reader base push
    base ;

:: runtime-overflow-insns ( -- seq )
    ! ADD overflow: MAX-I64 + 1, via the reader (which must parse
    ! the MAX-I64 CONST) and a hand-built ADD. The ADD must trap
    ! "integer overflow".
    { "CONST 0 9223372036854775807" "CONST 1 1" } reader-insns :> base
    OP-ADD 2 0 1 0 0 <instruction> base push
    "RETURN 2" 3 parse-ir-instruction runtime-insn-from-reader base push
    base ;

:: runtime-unknown-insns ( -- seq )
    V{ } clone :> code
    OP-CONST 0 0 0 12 0 <instruction> code push
    99 0 0 0 0 0 <instruction> code push
    code ;

:: run-runtime-once ( insns -- )
    <forge-vm> :> vm
    vm last-vm set
    "multiply" insns 0 3 f <forge-function> :> fn
    fn vm register-function
    "multiply" vm vm-start drop ;

: runtime-heap-objects ( vm -- n )
    heap>> objects>> assoc-size ;

:: receipt-for ( mode status -- string )
    "forge.runtime" mode status
    last-vm get :> vm
    vm f = [ "none" ] [
        vm data>> empty? [ "none" ] [ vm data>> last unparse ] if
    ] if
    vm f = [
        0 0 0 0 0 0 "f"
    ] [
        vm instruction-count>>
        vm runtime-heap-objects
        vm heap>> allocated-bytes>>
        vm heap>> collection-count>>
        vm data>> length
        vm frames>> length
        vm halted>> unparse
    ] if
    last-trap get dup f = [ drop "none" ] [ ] if
    "RECEIPT engine=%s mode=%s status=%s result=%s steps=%d heap_objects=%d heap_bytes=%d collections=%d data_depth=%d frames=%d halted=%s trap=%s"
    sprintf ;

:: emit ( mode -- )
    last-trap get f = [
        mode "OK" receipt-for append-receipt
    ] [
        mode "TRAP" receipt-for append-receipt
        last-trap get :> trap
        "TRAP forge.runtime " mode append ": " append trap append write-stderr
    ] if ;

:: do-mode ( mode -- )
    mode "runtime-push" = [
        f last-trap set
        [ runtime-push-insns run-runtime-once ] [ set-trap ] recover
        "runtime-push" emit
    ] [
    mode "trap-div" = [
        f last-trap set
        [ runtime-div-insns run-runtime-once ] [ set-trap ] recover
        "trap-div" emit
    ] [
    mode "trap-unknown" = [
        f last-trap set
        [ runtime-unknown-insns run-runtime-once ] [ set-trap ] recover
        "trap-unknown" emit
    ] [
    mode "trap-overflow" = [
        f last-trap set
        [ runtime-overflow-insns run-runtime-once ] [ set-trap ] recover
        "trap-overflow" emit
    ] [
    mode "bench" = [
        f last-trap set
        command-line get dup length 2 > [ third string>number ] [ drop 100 ] if :> n
        nano-count :> t0
        [ n [ runtime-multiply-insns run-runtime-once ] times ] [ set-trap ] recover
        nano-count :> t1
        last-trap get f = [
            t1 t0 - :> total-ns
            total-ns n / :> per-ns
            "bench" emit
            n total-ns per-ns "BENCH engine=forge.runtime mode=bench iterations=%d total_ns=%d ns_per_iter=%d" sprintf append-receipt
        ] [
            "bench" emit
        ] if
    ] [
        f last-trap set
        [ runtime-multiply-insns run-runtime-once ] [ set-trap ] recover
        "runtime" emit
    ] if ] if ] if ] if ] if ;

! --- top level ---
0 trap-count set
f last-trap set
script get parent-directory parent-directory repo-root set
repo-root get "build/factor-dry-run-receipt.txt" append-path receipt-path set
repo-root get "build/factor-dry-run-errors.txt" append-path error-path set
command-line get dup length 1 > [ second ] [ drop "runtime" ] if do-mode
flush
trap-count get 0 > [ 2 exit ] [ 0 exit ] if
