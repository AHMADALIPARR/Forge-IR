; ========================================================================
; SOVEREIGN LEVIATHAN NODE LICENSE
; License-ID: SL-AGPL3-001 | Covenant-Version: 1.0
; SPDX-License-Identifier: LicenseRef-Sovereign-Leviathan-SL-AGPL3-001
; Copyright (C) 2026 SnapKittyWest. Ahmad Ali Parr, Bel Esprit D'Accord Irrevocable Trust.
; ========================================================================
;
; This file is a covered work under the GNU Affero General Public License,
; version 3, together with the Sovereign Leviathan additional terms.
;
; Hark, though this node be but a spark,
; Its covenant endureth through the dark.
;
; Ignorantia juris non excusat.
; ========================================================================

; SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-SnapKitty-Opaque-1.0
; FORGE borrow-state ABI -- canonical layout shared by NASM, Perl 5
; (perl/borrow_check.pl), ATS (proof/ForgeBorrow.sats/.dats), C11.
; Every DAG evaluation frame / static slot carries an explicit state;
; two branches can never mutate the same slot concurrently, a borrowed
; handle must be released or folded into the single returned result
; before @prove / exit, and only an OWNED slot with a current borrow
; receipt (generation token) and cleared @prove status may cross into
; Ring-0. Crossing consumes the token: re-entry with a stale or
; consumed token is rejected.
%ifndef FORGE_BORROW_INC
%define FORGE_BORROW_INC

; --- Borrow states (status word values, identical in all languages) ---
%define FORGE_BORROW_OWNED          0
%define FORGE_BORROW_SHARED         1   ; BORROWED_SHARED, count > 0
%define FORGE_BORROW_MUT            2   ; BORROWED_MUT, exclusive
%define FORGE_BORROW_CONSUMED       3   ; terminal, no outgoing edge

; --- Capability levels (monotonic narrowing toward Ring 0) ---
%define FORGE_CAP_USER              0
%define FORGE_CAP_PROVED            1   ; @prove obligations cleared
%define FORGE_CAP_RING0             2   ; privileged sink, consumes token

; --- Slot record layout (24 bytes, canonical offsets) ---
; +0  u64 value
; +8  u32 state          (FORGE_BORROW_*)
; +12 u32 shared_count   (>0 iff state == BORROWED_SHARED)
; +16 u64 generation     (borrow receipt token; ++ on consume/ring0,
;                         so any previously issued token goes stale)
%define FORGE_BSLOT_VALUE_OFF       0
%define FORGE_BSLOT_STATE_OFF       8
%define FORGE_BSLOT_SHARED_OFF      12
%define FORGE_BSLOT_GEN_OFF         16
%define FORGE_BSLOT_SIZE            24

; --- Legal transitions (enforced identically everywhere) ---
; OWNED           --borrow_shared--> BORROWED_SHARED (count=1)
; BORROWED_SHARED --borrow_shared--> BORROWED_SHARED (count++)
; BORROWED_SHARED --release------->  count--; OWNED when count==0
; OWNED           --borrow_mut---->  BORROWED_MUT
; BORROWED_MUT    --release------->  OWNED
; OWNED           --consume------->  CONSUMED (generation++)
; OWNED+PROVED    --ring0--------->  CONSUMED (generation++, cap=RING0)
; read   : OWNED | BORROWED_SHARED | BORROWED_MUT
; write  : BORROWED_MUT only
; Rejected: borrow_mut from BORROWED_MUT (double-mut) or BORROWED_SHARED,
; borrow_shared from BORROWED_MUT, consume/ring0 while borrowed
; (return-before-exit), any op from CONSUMED (re-entry), stale token,
; ring0 without PROVED, borrowed slot live at scope exit (leak).

; Macro convention: rdi = slot record pointer. Macros clobber eax
; (and ecx where noted) and jump to forge_borrow_fail on violation;
; the including unit must define forge_borrow_fail (exit path, e.g.
; write "F\n" + exit 71). No macro allocates or touches the heap.

; FORGE_BSLOT_INIT value_reg64 : state=OWNED count=0 generation=1
%macro FORGE_BSLOT_INIT 1
    mov [rdi + FORGE_BSLOT_VALUE_OFF], %1
    mov dword [rdi + FORGE_BSLOT_STATE_OFF], FORGE_BORROW_OWNED
    mov dword [rdi + FORGE_BSLOT_SHARED_OFF], 0
    mov qword [rdi + FORGE_BSLOT_GEN_OFF], 1
%endmacro

; FORGE_ACQUIRE_SHARED : OWNED|SHARED -> SHARED, count++
%macro FORGE_ACQUIRE_SHARED 0
    mov eax, [rdi + FORGE_BSLOT_STATE_OFF]
    cmp eax, FORGE_BORROW_OWNED
    je %%ok
    cmp eax, FORGE_BORROW_SHARED
    jne forge_borrow_fail
%%ok:
    inc dword [rdi + FORGE_BSLOT_SHARED_OFF]
    mov dword [rdi + FORGE_BSLOT_STATE_OFF], FORGE_BORROW_SHARED
%endmacro

; FORGE_ACQUIRE_MUT : OWNED -> MUT only (double-mut / shared+mut reject)
%macro FORGE_ACQUIRE_MUT 0
    cmp dword [rdi + FORGE_BSLOT_STATE_OFF], FORGE_BORROW_OWNED
    jne forge_borrow_fail
    mov dword [rdi + FORGE_BSLOT_STATE_OFF], FORGE_BORROW_MUT
%endmacro

; FORGE_BORROW_RELEASE : SHARED count-- (->OWNED at 0) | MUT -> OWNED
%macro FORGE_BORROW_RELEASE 0
    mov eax, [rdi + FORGE_BSLOT_STATE_OFF]
    cmp eax, FORGE_BORROW_MUT
    je %%owned
    cmp eax, FORGE_BORROW_SHARED
    jne forge_borrow_fail
    dec dword [rdi + FORGE_BSLOT_SHARED_OFF]
    jnz %%done
%%owned:
    mov dword [rdi + FORGE_BSLOT_STATE_OFF], FORGE_BORROW_OWNED
%%done:
%endmacro

; FORGE_BORROW_READ_OK : read allowed unless CONSUMED
%macro FORGE_BORROW_READ_OK 0
    cmp dword [rdi + FORGE_BSLOT_STATE_OFF], FORGE_BORROW_CONSUMED
    je forge_borrow_fail
%endmacro

; FORGE_BORROW_WRITE_OK : write requires exclusive BORROWED_MUT
%macro FORGE_BORROW_WRITE_OK 0
    cmp dword [rdi + FORGE_BSLOT_STATE_OFF], FORGE_BORROW_MUT
    jne forge_borrow_fail
%endmacro

; FORGE_BORROW_CONSUME token_reg64 : OWNED + current token -> CONSUMED,
; generation++ invalidates the receipt. Borrowed/consumed/stale reject.
%macro FORGE_BORROW_CONSUME 1
    cmp dword [rdi + FORGE_BSLOT_STATE_OFF], FORGE_BORROW_OWNED
    jne forge_borrow_fail
    cmp %1, [rdi + FORGE_BSLOT_GEN_OFF]
    jne forge_borrow_fail
    mov dword [rdi + FORGE_BSLOT_STATE_OFF], FORGE_BORROW_CONSUMED
    inc qword [rdi + FORGE_BSLOT_GEN_OFF]
%endmacro

; FORGE_BORROW_RING0 token_reg64, cap_reg32 : OWNED + current token +
; cap>=PROVED -> CONSUMED at CAP_RING0. Caller cannot re-enter: the
; generation bump makes the presented token stale immediately.
%macro FORGE_BORROW_RING0 2
    cmp %2, FORGE_CAP_PROVED
    jb forge_borrow_fail
    FORGE_BORROW_CONSUME %1
%endmacro

; FORGE_BORROW_EXIT_OK : scope-exit check, no borrowed slot may leak
; across @prove / exit; OWNED (folded result) or CONSUMED only.
%macro FORGE_BORROW_EXIT_OK 0
    mov eax, [rdi + FORGE_BSLOT_STATE_OFF]
    cmp eax, FORGE_BORROW_SHARED
    je forge_borrow_fail
    cmp eax, FORGE_BORROW_MUT
    je forge_borrow_fail
%endmacro

%endif
