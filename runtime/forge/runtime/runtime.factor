! ========================================================================
! SOVEREIGN LEVIATHAN NODE LICENSE
! License-ID: SL-AGPL3-001 | Covenant-Version: 1.0
! SPDX-License-Identifier: LicenseRef-Sovereign-Leviathan-SL-AGPL3-001
! Copyright (C) 2026 SnapKittyWest. Ahmad Ali Parr, Bel Esprit D'Accord Irrevocable Trust.
! ========================================================================
!
! This file is a covered work under the GNU Affero General Public License,
! version 3, together with the Sovereign Leviathan additional terms.
!
! Hark, though this node be but a spark,
! Its covenant endureth through the dark.
!
! Ignorantia juris non excusat.
! ========================================================================

! Copyright (C) 2026 ERRANT DIGITAL INSTITUTE OF TECHNOLOGY (SEIT NGO) % SNAPKITTY COLLECTIVE
! // SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Commercial
! // See LICENSE-AGPL and LICENSE-COMMERCIAL in this repository for license terms.

USING: kernel math math.order sequences vectors arrays
       hashtables assocs namespaces combinators accessors
       io io.encodings.utf8 io.files ;


IN: forge.runtime

! ============================================================
! FORGE VIRTUAL MACHINE
! ============================================================

CONSTANT: OP-CONST 0
CONSTANT: OP-ADD 1
CONSTANT: OP-SUB 2
CONSTANT: OP-MUL 3
CONSTANT: OP-DIV 4
CONSTANT: OP-MOD 5
CONSTANT: OP-MOVE 6
CONSTANT: OP-PUSH 7
CONSTANT: OP-POP 8
CONSTANT: OP-DUP 9
CONSTANT: OP-DROP 10
CONSTANT: OP-SWAP 11
CONSTANT: OP-OVER 12
CONSTANT: OP-COMPARE 13
CONSTANT: OP-JUMP 14
CONSTANT: OP-JUMP-ZERO 15
CONSTANT: OP-JUMP-NONZERO 16
CONSTANT: OP-ALLOC 17
CONSTANT: OP-FREE 18
CONSTANT: OP-LOAD 19
CONSTANT: OP-STORE 20
CONSTANT: OP-CALL 21
CONSTANT: OP-RETURN 22
CONSTANT: OP-HALT 23
CONSTANT: OP-AND 24
CONSTANT: OP-OR 25
CONSTANT: OP-XOR 26
CONSTANT: OP-NOT 27
CONSTANT: OP-SHL 28
CONSTANT: OP-SHR 29

CONSTANT: MAX-REGISTERS 256
CONSTANT: MAX-STACK 65536
CONSTANT: MAX-HEAP-OBJECTS 65536
CONSTANT: MAX-FUNCTIONS 4096

! ============================================================
! INSTRUCTION MODEL
! ============================================================

TUPLE: instruction
    opcode
    dst
    a
    b
    immediate
    source-line ;

: <instruction> ( opcode dst a b immediate line -- ins )
    instruction boa ;

! ============================================================
! FUNCTION MODEL
! ============================================================

TUPLE: forge-function
    name
    code
    argument-count
    register-count
    return-type ;

: <forge-function> ( name code args regs return -- fn )
    forge-function boa ;

! ============================================================
! EXECUTION FRAME
! ============================================================

TUPLE: call-frame
    function
    pc
    registers ;

: <call-frame> ( fn -- frame )
    call-frame new
        swap >>function
        0 >>pc
        H{ } clone >>registers ;

! ============================================================
! TYPED OBJECT MODEL
! ============================================================

TUPLE: type-descriptor
    type-id
    object-size
    alignment
    fields
    pointer-fields
    sealed ;

: <type-descriptor> ( id size alignment fields pointers -- td )
    type-descriptor new
        swap >>pointer-fields
        swap >>fields
        swap >>alignment
        swap >>object-size
        swap >>type-id
        t >>sealed ;

TUPLE: heap-object
    object-id
    type-id
    size
    payload
    generation
    marked
    pinned
    allocated ;

: <heap-object> ( id type size payload -- object )
    heap-object new
        swap >>payload
        swap >>size
        swap >>type-id
        swap >>object-id
        0 >>generation
        f >>marked
        f >>pinned
        t >>allocated ;

! ============================================================
! HEAP REGISTRY
! ============================================================

TUPLE: typed-heap
    descriptors
    objects
    roots
    next-object-id
    allocated-bytes
    collection-count ;

: <typed-heap> ( -- heap )
    typed-heap new
        H{ } clone >>descriptors
        H{ } clone >>objects
        V{ } clone >>roots
        1 >>next-object-id
        0 >>allocated-bytes
        0 >>collection-count ;

:: register-type ( descriptor heap -- )
    descriptor sealed>> [
        descriptor type-id>> heap descriptors>> at*
        [ "duplicate type identifier" throw ] [ drop ] if
        descriptor type-id>>
        heap descriptors>>
        set-at
    ] [
        "unsealed type descriptor" throw
    ] if ;

:: descriptor-valid? ( type-id heap -- ? )
    type-id heap descriptors>> at*
    [ drop f ]
    [ nip sealed>> ]
    if ;

:: register-object ( object heap -- )
    object object-id>> heap objects>> at*
    [ "duplicate object identifier" throw ]
    [ drop ] if

    object object-id>>
    heap objects>>
    set-at ;

:: heap-allocate ( type-id size payload heap -- object )
    type-id heap descriptor-valid?
    [ ] [ "invalid allocation type" throw ] if

    size 0 <=
    [ "invalid allocation size" throw ] when

    heap next-object-id>> :> id

    id type-id size payload <heap-object> :> object

    object heap register-object

    id 1 + heap >>next-object-id drop

    heap allocated-bytes>> size + heap >>allocated-bytes drop

    object ;

:: heap-object-at ( id heap -- object/f )
    id heap objects>> at ;

:: heap-free ( id heap -- )
    id heap heap-object-at :> object

    object [
        object allocated>> [
            object pinned>>
            [ "cannot free pinned object" throw ] when

            f object >>allocated drop
            object size>> heap allocated-bytes>>
            - heap >>allocated-bytes drop
        ] [
            "double reclamation" throw
        ] if
    ] [
        "unknown object handle" throw
    ] if ;

:: register-root ( id heap -- )
    id heap heap-object-at
    [ "invalid root handle" throw ] unless*
    id heap roots>> push ;

:: unregister-root ( id heap -- )
    id heap roots>>
    [ id = not ] filter
    heap >>roots drop ;

! ============================================================
! VIRTUAL MACHINE STATE
! ============================================================

TUPLE: forge-vm
    data
    return-stack
    frames
    functions
    heap
    halted
    error
    instruction-count
    maximum-instructions ;

: <forge-vm> ( -- vm )
    forge-vm new
        V{ } clone >>data
        V{ } clone >>return-stack
        V{ } clone >>frames
        H{ } clone >>functions
        <typed-heap> >>heap
        f >>halted
        f >>error
        0 >>instruction-count
        10000000 >>maximum-instructions ;

! ============================================================
! DATA STACK
! ============================================================

:: ds-push ( value vm -- )
    vm data>> length MAX-STACK >=
    [ "data stack overflow" throw ] when

    value vm data>> push ;

:: ds-pop ( vm -- value )
    vm data>> empty?
    [ "data stack underflow" throw ] when

    vm data>> pop ;

:: ds-peek ( vm -- value )
    vm data>> empty?
    [ "data stack underflow" throw ] when

    vm data>> last ;

:: ds-depth ( vm -- n )
    vm data>> length ;

:: ds-dup ( vm -- )
    vm ds-peek vm ds-push ;

:: ds-drop ( vm -- )
    vm ds-pop drop ;

:: ds-swap ( vm -- )
    vm ds-pop :> a
    vm ds-pop :> b
    a vm ds-push
    b vm ds-push ;

:: ds-over ( vm -- )
    vm ds-depth 2 <
    [ "over requires two values" throw ] when

    vm data>> second
    vm ds-push ;

! ============================================================
! REGISTER FILE
! ============================================================

:: register-get ( id frame -- value )
    id frame registers>> at*
    [ drop "undefined virtual register" throw ]
    [ nip ]
    if ;

:: register-set ( value id frame -- )
    value id frame registers>> set-at ;

:: register-valid? ( id fn -- ? )
    id integer?
    id 0 >= and
    id fn register-count>> < and ;

! ============================================================
! FRAME MANAGEMENT
! ============================================================

:: register-function ( fn vm -- )
    fn name>> vm functions>> at*
    [ "duplicate function name" throw ] [ drop ] if

    fn name>> vm functions>>
    set-at ;

:: function-get ( name vm -- fn )
    name vm functions>> at*
    [ drop "unknown function" throw ]
    [ nip ]
    if ;

:: frame-push ( fn vm -- )
    fn <call-frame> vm frames>> push ;

:: current-frame ( vm -- frame )
    vm frames>> empty?
    [ "no active execution frame" throw ] when

    vm frames>> last ;

:: frame-pop ( vm -- frame )
    vm frames>> empty?
    [ "call stack underflow" throw ] when

    vm frames>> pop ;

! ============================================================
! INSTRUCTION VALIDATION
! ============================================================

:: instruction-valid? ( ins fn -- ? )
    ins opcode>> :> op

    ins dst>> :> dst
    ins a>> :> a
    ins b>> :> b

    {
        OP-CONST
        OP-ADD
        OP-SUB
        OP-MUL
        OP-DIV
        OP-MOD
        OP-MOVE
        OP-COMPARE
        OP-ALLOC
        OP-LOAD
        OP-STORE
    } member? :> known-op

    op OP-PUSH =
    op OP-POP =
    op OP-DUP =
    op OP-DROP =
    op OP-SWAP =
    op OP-OVER =
    op OP-JUMP =
    op OP-JUMP-ZERO =
    op OP-JUMP-NONZERO =
    op OP-CALL =
    op OP-RETURN =
    op OP-HALT =
    op OP-FREE =
    op OP-AND =
    op OP-OR =
    op OP-XOR =
    op OP-NOT =
    op OP-SHL =
    op OP-SHR =

    or or or or or or or or or or or or or or or or or or
    or or or or or or or or :> supported

    known-op supported or [
        t
    ] [
        f
    ] if ;

! ============================================================
! ARITHMETIC
! ============================================================

:: arithmetic-binary ( op vm -- value )
    vm ds-pop :> rhs
    vm ds-pop :> lhs

    op OP-ADD = [ lhs rhs + ]
    [ op OP-SUB = [ lhs rhs - ]
      [ op OP-MUL = [ lhs rhs * ]
        [ op OP-DIV = [
            rhs 0 = [ "division by zero" throw ] when
            lhs rhs /i
          ] [
            op OP-MOD = [
                rhs 0 = [ "modulo by zero" throw ] when
                lhs rhs mod
            ] [ 0 ] if
          ] if
        ] if
      ] if
    ] if ;

:: bitwise-binary ( op vm -- value )
    vm ds-pop :> rhs
    vm ds-pop :> lhs

    op OP-AND = [ lhs rhs bitand ]
    [ op OP-OR = [ lhs rhs bitor ]
      [ op OP-XOR = [ lhs rhs bitxor ]
        [ op OP-SHL = [ lhs rhs shift ]
          [ op OP-SHR = [ lhs rhs neg shift ] [ 0 ] if ]
        if ]
      if ]
    if ] if ;

! ============================================================
! CONTROL FLOW
! ============================================================

:: set-pc ( target frame -- )
    target frame >>pc drop ;

:: jump-target-valid? ( target fn -- ? )
    target integer?
    target 0 >= and
    target fn code>> length < and ;

:: execute-jump ( target frame -- )
    target frame function>> jump-target-valid?
    [ target frame set-pc ]
    [ "invalid jump target" throw ] if ;

! ============================================================
! CORE INSTRUCTION EXECUTION
! ============================================================

:: execute-instruction ( ins vm -- )
    vm current-frame :> frame
    frame function>> :> fn

    ins fn instruction-valid?
    [ ] [ "invalid instruction" throw ] if

    ins opcode>> :> op

    op OP-CONST = [
        ins immediate>> ins dst>> frame register-set
    ] [
    op OP-MOVE = [
        ins a>> frame register-get
        ins dst>> frame register-set
    ] [
    op OP-PUSH = [
        ins a>> frame register-get vm ds-push
    ] [
    op OP-POP = [
        vm ds-pop ins dst>> frame register-set
    ] [
    op OP-DUP = [ vm ds-dup ] [
    op OP-DROP = [ vm ds-drop ] [
    op OP-SWAP = [ vm ds-swap ] [
    op OP-OVER = [ vm ds-over ] [
    op OP-ADD = [
        op vm arithmetic-binary
        ins dst>> frame register-set
    ] [
    op OP-SUB = [
        op vm arithmetic-binary
        ins dst>> frame register-set
    ] [
    op OP-MUL = [
        op vm arithmetic-binary
        ins dst>> frame register-set
    ] [
    op OP-DIV = [
        op vm arithmetic-binary
        ins dst>> frame register-set
    ] [
    op OP-MOD = [
        op vm arithmetic-binary
        ins dst>> frame register-set
    ] [
    op OP-AND = [
        op vm bitwise-binary
        vm ds-push
    ] [
    op OP-OR = [
        op vm bitwise-binary
        vm ds-push
    ] [
    op OP-XOR = [
        op vm bitwise-binary
        vm ds-push
    ] [
    op OP-SHL = [
        op vm bitwise-binary
        vm ds-push
    ] [
    op OP-SHR = [
        op vm bitwise-binary
        vm ds-push
    ] [
    op OP-NOT = [
        vm ds-pop
        bitnot
        vm ds-push
    ] [
    op OP-COMPARE = [
        ins a>> frame register-get :> lhs
        ins b>> frame register-get :> rhs
        lhs rhs =
        ins dst>> frame register-set
    ] [
    op OP-JUMP = [
        ins immediate>> frame execute-jump
    ] [
    op OP-JUMP-ZERO = [
        vm ds-pop zero?
        [ ins immediate>> frame execute-jump ]
        [ ] if
    ] [
    op OP-JUMP-NONZERO = [
        vm ds-pop zero?
        [ ] [ ins immediate>> frame execute-jump ] if
    ] [
    op OP-HALT = [
        t vm >>halted drop
    ] [
        "unsupported instruction" throw
    ] if ] ] ] ] ] ] ] ] ] ] ] ] ] ] ] ] ] ] ] ] ] ] ] ;

! ============================================================
! INSTRUCTION POINTER
! ============================================================

:: current-instruction ( frame -- ins )
    frame pc>> :> pc
    frame function>> code>> :> code

    pc 0 <
    pc code length >= or
    [ "program counter outside function" throw ] when

    code pc nth ;

:: advance-pc ( frame -- )
    frame pc>> 1 + frame >>pc drop ;

:: vm-step ( vm -- )
    vm halted>> [ "machine already halted" throw ] when

    vm instruction-count>> vm maximum-instructions>> >=
    [ "instruction budget exceeded" throw ] when

    vm current-frame :> frame
    frame current-instruction :> ins

    ins vm execute-instruction

    ins opcode>> OP-JUMP =
    [ ]
    [ frame advance-pc ] if

    1 vm instruction-count>> + vm >>instruction-count drop ;

! ============================================================
! PROGRAM EXECUTION
! ============================================================

:: vm-run ( vm -- vm )
    [ vm halted>> not ]
    [ vm vm-step ] while

    vm ;

:: vm-start ( name vm -- vm )
    name vm function-get :> fn

    vm frames>> empty?
    [ fn vm frame-push ]
    [ "machine already has an active frame" throw ] if

    vm vm-run ;

! ============================================================
! QUOTATION EXECUTION
! ============================================================

TUPLE: quotation
    instructions
    input-depth
    output-depth ;

: <quotation> ( instructions in out -- quotation )
    quotation boa ;

:: quotation-execute ( q vm -- )
    q input-depth>> vm ds-depth <
    [ "quotation input underflow" throw ] when

    q instructions>> [
        vm swap execute-instruction
    ] each

    q output-depth>> vm ds-depth = not
    [ "quotation stack effect violation" throw ] when ;

! ============================================================
! FACTOR-STYLE COMBINATORS
! ============================================================

:: combinator-apply ( q vm -- )
    q vm quotation-execute ;

:: combinator-times ( n q vm -- )
    n 0 < [ "negative repetition count" throw ] when

    n [
        q vm combinator-apply
    ] times ;

:: combinator-when ( condition q vm -- )
    condition [
        q vm combinator-apply
    ] when ;

:: combinator-unless ( condition q vm -- )
    condition [
        f
    ] unless
    q vm combinator-apply ;

! ============================================================
! FUNCTION RETURN
! ============================================================

:: vm-return ( vm -- )
    vm frame-pop drop

    vm frames>> empty?
    [ t vm >>halted drop ] when ;

! ============================================================
! DIAGNOSTICS
! ============================================================

:: vm-fail ( message vm -- )
    message vm >>error drop
    t vm >>halted drop ;

:: vm-valid? ( vm -- ? )
    vm data>> length MAX-STACK <=
    vm frames>> length MAX-FUNCTIONS <= and
    vm functions>> length MAX-FUNCTIONS <= and ;

! ============================================================
! RUNTIME ENTRY POINT
! ============================================================

: forge-runtime-version ( -- string )
    "FORGE FACTOR RUNTIME 0.1.0" ;

: forge-runtime-ready? ( -- ? )
    t ;

: forge-runtime-main ( -- )
    forge-runtime-version print ;

MAIN: forge-runtime-main
