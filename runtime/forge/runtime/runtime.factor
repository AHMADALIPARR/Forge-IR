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
        descriptor descriptor type-id>>
        heap descriptors>>
        set-at
    ] [
        "unsealed type descriptor" throw
    ] if ;

:: descriptor-valid? ( type-id heap -- ? )
    type-id heap descriptors>> at*
    [ sealed>> ]
    [ drop f ]
    if ;

:: register-object ( object heap -- )
    object object-id>> heap objects>> at*
    [ "duplicate object identifier" throw ]
    [ drop ] if

    object object object-id>>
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

    heap id 1 + >>next-object-id drop

    heap heap allocated-bytes>> size + >>allocated-bytes drop

    object ;

:: heap-object-at ( id heap -- object/f )
    id heap objects>> at ;

:: heap-free ( id heap -- )
    id heap heap-object-at :> object

    object [
        object allocated>> [
            object pinned>>
            [ "cannot free pinned object" throw ] when

            object f >>allocated drop
            heap heap allocated-bytes>> object size>> - >>allocated-bytes drop
        ] [
            "double reclamation" throw
        ] if
    ] [
        "unknown object handle" throw
    ] if ;

:: heap-load ( object-id field heap -- value )
    ! LOAD address model, modelled on forge.vm heap-load: a register
    ! holds the object handle (object-id), immediate>> is the field
    ! index into the object's payload, which must be a sequence.
    object-id heap heap-object-at :> object
    object [
        object payload>> :> payload
        payload sequence?
        [ ] [ "object payload is not a field sequence" throw ] if
        field 0 < field payload length >= or
        [ "field index outside object" throw ] when
        field payload nth
    ] [ "unknown object handle" throw ] if ;

:: heap-store ( value object-id field heap -- )
    ! STORE address model, modelled on forge.vm heap-store: a register
    ! holds the object handle, b register holds the value, immediate>>
    ! is the field index into the object's payload sequence.
    object-id heap heap-object-at :> object
    object [
        object payload>> :> payload
        payload sequence?
        [ ] [ "object payload is not a field sequence" throw ] if
        field 0 < field payload length >= or
        [ "field index outside object" throw ] when
        value field payload set-nth
    ] [ "unknown object handle" throw ] if ;

:: register-root ( id heap -- )
    id heap heap-object-at
    [ "invalid root handle" throw ] unless*
    id heap roots>> push ;

:: unregister-root ( id heap -- )
    id heap roots>>
    [ id = not ] filter
    heap swap >>roots drop ;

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
    [ ]
    [ drop "undefined virtual register" throw ]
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

    fn fn name>> vm functions>> set-at ;

:: function-get ( name vm -- fn )
    name vm functions>> at*
    [ ]
    [ drop "unknown function" throw ]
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

! Moved here (before execute-instruction) so the dispatch below
! can call it; Factor requires words to be defined before use.
:: vm-return ( vm -- )
    vm frame-pop drop

    vm frames>> empty?
    [ vm t >>halted drop ] when ;

:: call-function ( ins vm -- )
    ! CALL, modelled on forge.vm call-function: immediate>> is the
    ! callee's function key in forge.runtime's name-keyed function
    ! table (a string name, or an integer id as registered -- the
    ! table is key-agnostic, like forge.vm's integer ids).
    ! Arguments come from the data stack, argument-count>> of them,
    ! in order, into registers 0..n-1 of the new frame.
    ins immediate>> vm function-get :> fn
    fn vm frame-push
    vm current-frame :> frame
    fn argument-count>> :> argc
    argc fn register-count>> > [
        "function arguments exceed register file" throw
    ] when
    argc [ vm ds-pop ] replicate reverse :> arguments
    argc [
        :> i
        i arguments nth
        i frame register-set
    ] each-integer ;

:: return-op ( ins vm -- )
    ! RETURN: a>> is the register holding the return value in the
    ! current frame (-1 = no value). Pop the frame; the value, if
    ! any, is pushed onto the data stack, where the caller (or the
    ! harness, for the outermost frame) reads it. vm-return halts
    ! the machine when no frames remain.
    ins a>> -1 > [
        ins a>> vm current-frame register-get :> value
        vm vm-return
        value vm ds-push
    ] [
        vm vm-return
    ] if ;

! ============================================================
! INSTRUCTION VALIDATION
! ============================================================

:: instruction-valid? ( ins fn -- ? )
    ! Rewritten: the shipped or-chain had 26 ors for 20 booleans
    ! and could never compile, and a { OP-... } literal array holds
    ! the constant WORDS, not their integer values, so member? on
    ! it never matches. Build the set with explicit pushes so the
    ! constants are evaluated. The valid set is unchanged -- ALLOC,
    ! LOAD, STORE, CALL, RETURN and FREE stay valid, as before.
    ins opcode>> :> op
    V{ } clone :> valid
    OP-CONST valid push
    OP-ADD valid push
    OP-SUB valid push
    OP-MUL valid push
    OP-DIV valid push
    OP-MOD valid push
    OP-MOVE valid push
    OP-PUSH valid push
    OP-POP valid push
    OP-DUP valid push
    OP-DROP valid push
    OP-SWAP valid push
    OP-OVER valid push
    OP-COMPARE valid push
    OP-JUMP valid push
    OP-JUMP-ZERO valid push
    OP-JUMP-NONZERO valid push
    OP-ALLOC valid push
    OP-FREE valid push
    OP-LOAD valid push
    OP-STORE valid push
    OP-CALL valid push
    OP-RETURN valid push
    OP-HALT valid push
    OP-AND valid push
    OP-OR valid push
    OP-XOR valid push
    OP-NOT valid push
    OP-SHL valid push
    OP-SHR valid push
    op valid member? ;
! ------------------------------------------------------------
! CHECKED SIGNED-64 ARITHMETIC
! ------------------------------------------------------------
! spec/forge-core-v1.txt: V1 arithmetic values are signed 64-bit
! two's-complement; operations use checked overflow and fail on
! overflow. Factor integers are exact (bignums past the fixnum
! range, +/-2^61), so +/* never wrap -- an out-of-range result
! must be trapped explicitly instead of silently stored.
! MOD is unchecked (its result is bounded by the divisor's
! magnitude); the check below is harmless for it.

CONSTANT: MAX-I64 9223372036854775807
CONSTANT: MIN-I64 -9223372036854775808

: i64? ( n -- ? )
    dup MIN-I64 >= swap MAX-I64 <= and ;

: check-i64 ( n -- n )
    dup i64? [ ] [ drop "integer overflow" throw ] if ;

:: arithmetic-binary ( op ins frame -- value )
    ins a>> frame register-get :> lhs
    ins b>> frame register-get :> rhs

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
    ] if check-i64 ;

:: bitwise-binary ( op ins frame -- value )
    ins a>> frame register-get :> lhs
    ins b>> frame register-get :> rhs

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
    frame target >>pc drop ;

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
    ! Dispatch rewritten with case (like forge.vm): the shipped
    ! nested-if chain was missing most of its ifs (22 levels, 4 ifs)
    ! and could never compile in Factor 0.99.
    vm current-frame :> frame
    frame function>> :> fn

    ins fn instruction-valid?
    [ ] [ "invalid instruction" throw ] if

    ins opcode>> :> op

    op {
        { OP-CONST [ ins immediate>> check-i64 ins dst>> frame register-set ] }
        { OP-MOVE [ ins a>> frame register-get ins dst>> frame register-set ] }
        { OP-PUSH [ ins a>> frame register-get vm ds-push ] }
        { OP-POP [ vm ds-pop ins dst>> frame register-set ] }
        { OP-DUP [ vm ds-dup ] }
        { OP-DROP [ vm ds-drop ] }
        { OP-SWAP [ vm ds-swap ] }
        { OP-OVER [ vm ds-over ] }
        { OP-ADD [ op ins frame arithmetic-binary ins dst>> frame register-set ] }
        { OP-SUB [ op ins frame arithmetic-binary ins dst>> frame register-set ] }
        { OP-MUL [ op ins frame arithmetic-binary ins dst>> frame register-set ] }
        { OP-DIV [ op ins frame arithmetic-binary ins dst>> frame register-set ] }
        { OP-MOD [ op ins frame arithmetic-binary ins dst>> frame register-set ] }
        { OP-AND [ op ins frame bitwise-binary ins dst>> frame register-set ] }
        { OP-OR [ op ins frame bitwise-binary ins dst>> frame register-set ] }
        { OP-XOR [ op ins frame bitwise-binary ins dst>> frame register-set ] }
        { OP-SHL [ op ins frame bitwise-binary ins dst>> frame register-set ] }
        { OP-SHR [ op ins frame bitwise-binary ins dst>> frame register-set ] }
        { OP-NOT [ ins a>> frame register-get bitnot ins dst>> frame register-set ] }
        { OP-COMPARE [
            ins a>> frame register-get :> lhs
            ins b>> frame register-get :> rhs
            lhs rhs =
            ins dst>> frame register-set
        ] }
        { OP-JUMP [ ins immediate>> frame execute-jump ] }
        { OP-JUMP-ZERO [
            ins a>> frame register-get zero?
            [ ins immediate>> frame execute-jump ] [ ] if
        ] }
        { OP-JUMP-NONZERO [
            ins a>> frame register-get zero?
            [ ] [ ins immediate>> frame execute-jump ] if
        ] }
        { OP-ALLOC [
            ins immediate>>
            ins a>> frame register-get
            ins b>> frame register-get
            vm heap>> heap-allocate
            object-id>>
            ins dst>> frame register-set
        ] }
        { OP-FREE [ ins a>> frame register-get vm heap>> heap-free ] }
        { OP-LOAD [
            ins a>> frame register-get
            ins immediate>> vm heap>> heap-load
            ins dst>> frame register-set
        ] }
        { OP-STORE [
            ins b>> frame register-get
            ins a>> frame register-get
            ins immediate>> vm heap>> heap-store
        ] }
        { OP-CALL [ ins vm call-function ] }
        { OP-RETURN [ ins vm return-op ] }
        { OP-HALT [ vm t >>halted drop ] }
    } case ;
:: current-instruction ( frame -- ins )
    frame pc>> :> pc
    frame function>> code>> :> code

    pc 0 <
    pc code length >= or
    [ "program counter outside function" throw ] when

    pc code nth ;

:: advance-pc ( frame -- )
    frame dup pc>> 1 + >>pc drop ;

! Convert a thrown error object to a string message for vm-fail.
! A string throw is the string itself; any other error object is
! unparsed (e.g. a tuple such as T{ division-by-zero ... }).
: trap-message ( error -- string )
    dup string? [ ] [ unparse ] if ;

! Moved here (before vm-step) so vm-step can call it; Factor
! requires words to be defined before use. Contract: on a fault,
! vm-step records the trap message in vm error>> and sets
! halted>> to t, then rethrows the original error.
:: vm-fail ( message vm -- )
    vm message >>error drop
    vm t >>halted drop ;

:: vm-step ( vm -- )
    [
        vm halted>> [ "machine already halted" throw ] when

        vm instruction-count>> vm maximum-instructions>> >=
        [ "instruction budget exceeded" throw ] when

        vm current-frame :> frame
        frame current-instruction :> ins

        ! Advance pc BEFORE execute, like forge.vm: jumps (including
        ! conditional jumps) then set pc to their target, and CALL /
        ! RETURN advance the caller frame before the callee runs.
        ! Advancing after execute would land a taken conditional
        ! jump at target+1, because only OP-JUMP skipped the advance.
        frame advance-pc

        ins vm execute-instruction

        vm dup instruction-count>> 1 + >>instruction-count drop
    ] [
        ! WIRING (not removal): record the fault in the vm, then
        ! rethrow the original error so the outer caller still sees
        ! the trap. Contract: after a trap, vm error>> is the trap
        ! message string, vm halted>> is t, and the trap propagates
        ! to the outer caller (harness exit 2).
        dup trap-message vm vm-fail
        throw
    ] recover ;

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
! FUNCTION RETURN -- vm-return lives in FRAME MANAGEMENT above,
! moved there so execute-instruction can call it.

! ============================================================
! DIAGNOSTICS -- vm-fail lives before vm-step (see above), moved
! there so vm-step can call it.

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
