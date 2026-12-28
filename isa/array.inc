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
; FORGE array descriptor ABI -- canonical layout shared by NASM,
; Perl 5 (perl/array_check.pl), ATS (proof/ForgeArray.sats/.dats), C11.
; An array value is never a raw pointer: it is a fixed-layout
; descriptor (region, base_slot, offset, shape_ptr, stride_ptr, len,
; capacity, span, borrow_state, mode, rank, shared_count,
; generation_id, memo_tag), integer/bit-exact, no floating point.
; Borrow states and capability levels are isa/borrow.inc values:
; OWNED=0 BORROWED_SHARED=1 BORROWED_MUT=2 CONSUMED=3,
; CAP_USER=0 CAP_PROVED=1 CAP_RING0=2. Include borrow.inc first.
;
; Views: transpose swaps shape/stride entries (rank 2) and toggles
; MODE_TRANSPOSE; reverse(axis) sets offset += (shape[axis]-1) *
; stride[axis], stride[axis] = -stride[axis], toggles MODE_REVERSE.
; Both are involutions on (shape, stride, offset, mode). A view is a
; new descriptor over the same region; it does not copy elements.
; Reductions/projections (+/, AND/, axis fold) take a BORROWED_SHARED
; borrow over the touched slot range [lo,hi] for their duration;
; in-place writes take BORROWED_MUT on an owned destination.
; Overlapping borrows on one region: shared+shared legal, any pair
; involving MUT over intersecting ranges rejected.
; @prove / Ring-0 handoff consumes linearly: OWNED -> CONSUMED,
; generation_id++ so every prior borrow/memo token goes stale.
; Fold is deterministic: logical row-major index order over shape,
; regardless of strides/view, exact integer arithmetic.
; Memoization is purity-gated: only MODE_PURE nodes may be memoized,
; keyed by (region, offset, shape, stride, mode, generation_id, op);
; a generation bump (consume/write) makes the key miss, never stale-hit.
%ifndef FORGE_ARRAY_INC
%define FORGE_ARRAY_INC

; --- Mode bits (descriptor +68 u32) ---
%define FORGE_MODE_NORMAL           0
%define FORGE_MODE_TRANSPOSE        1   ; view: axes swapped
%define FORGE_MODE_REVERSE          2   ; view: an axis reversed
%define FORGE_MODE_PURE             4   ; no effects: memoizable
%define FORGE_MODE_MEMO             8   ; result held in memo cache

%define FORGE_ARRAY_MAX_RANK        8

; --- Descriptor layout (96 bytes, canonical offsets) ---
; +0  u64 region_id      underlying buffer identity
; +8  u64 base_slot      low slot of touched range [base, base+span)
; +16 i64 offset         element offset of logical index (0,...,0)
; +24 u64 shape_ptr      rank x u64 dimensions
; +32 u64 stride_ptr     rank x i64 strides (elements, may be < 0)
; +40 u64 len            prod(shape), checked, <= capacity
; +48 u64 capacity       slots in region
; +56 u64 span           hi-lo+1 touched slots (overlap range size)
; +64 u32 borrow_state   FORGE_BORROW_*
; +68 u32 mode           FORGE_MODE_* bits
; +72 u32 rank           0..FORGE_ARRAY_MAX_RANK
; +76 u32 shared_count   >0 iff state == BORROWED_SHARED
; +80 u64 generation_id  borrow/memo receipt; ++ on consume/write
; +88 u64 memo_tag       memo key hash for MODE_PURE|MODE_MEMO, else 0
%define FORGE_ARR_REGION_OFF        0
%define FORGE_ARR_BASE_OFF          8
%define FORGE_ARR_OFFSET_OFF        16
%define FORGE_ARR_SHAPE_OFF         24
%define FORGE_ARR_STRIDE_OFF        32
%define FORGE_ARR_LEN_OFF           40
%define FORGE_ARR_CAP_OFF           48
%define FORGE_ARR_SPAN_OFF          56
%define FORGE_ARR_STATE_OFF         64
%define FORGE_ARR_MODE_OFF          68
%define FORGE_ARR_RANK_OFF          72
%define FORGE_ARR_SHARED_OFF        76
%define FORGE_ARR_GEN_OFF           80
%define FORGE_ARR_MEMO_OFF          88
%define FORGE_ARR_SIZE              96

; Macro convention: rdi = descriptor pointer (rsi = second descriptor
; where noted). Macros clobber eax/ecx/rdx as noted and jump to
; forge_array_fail on violation; the including unit defines
; forge_array_fail (e.g. write "F\n" + exit 71). No macro allocates.
; Shape/stride tables are rank-entry arrays of u64/i64 respectively.

; FORGE_ARRAY_VALIDATE : rank<=8, len<=capacity, span<=capacity,
; state<=CONSUMED. (prod(shape)==len and stride bounds are checked
; by the Perl/ATS gate before emission; see array_check.pl.)
%macro FORGE_ARRAY_VALIDATE 0
    cmp dword [rdi + FORGE_ARR_RANK_OFF], FORGE_ARRAY_MAX_RANK
    ja forge_array_fail
    mov rax, [rdi + FORGE_ARR_LEN_OFF]
    cmp rax, [rdi + FORGE_ARR_CAP_OFF]
    ja forge_array_fail
    mov rax, [rdi + FORGE_ARR_SPAN_OFF]
    cmp rax, [rdi + FORGE_ARR_CAP_OFF]
    ja forge_array_fail
    cmp dword [rdi + FORGE_ARR_STATE_OFF], FORGE_BORROW_CONSUMED
    ja forge_array_fail
%endmacro

; FORGE_ARRAY_BORROW_SHARED : OWNED|SHARED -> SHARED, count++
; (reduction/projection borrow; release with FORGE_ARRAY_RELEASE)
%macro FORGE_ARRAY_BORROW_SHARED 0
    mov eax, [rdi + FORGE_ARR_STATE_OFF]
    cmp eax, FORGE_BORROW_OWNED
    je %%ok
    cmp eax, FORGE_BORROW_SHARED
    jne forge_array_fail
%%ok:
    inc dword [rdi + FORGE_ARR_SHARED_OFF]
    mov dword [rdi + FORGE_ARR_STATE_OFF], FORGE_BORROW_SHARED
%endmacro

; FORGE_ARRAY_BORROW_MUT : OWNED -> MUT only. Caller must first run
; FORGE_ARRAY_NO_MUT_OVERLAP against every other live descriptor on
; the same region.
%macro FORGE_ARRAY_BORROW_MUT 0
    cmp dword [rdi + FORGE_ARR_STATE_OFF], FORGE_BORROW_OWNED
    jne forge_array_fail
    mov dword [rdi + FORGE_ARR_STATE_OFF], FORGE_BORROW_MUT
%endmacro

; FORGE_ARRAY_RELEASE : SHARED count-- (->OWNED at 0) | MUT -> OWNED.
; A mut release bumps generation_id: memoized pure results over the
; old generation can no longer hit.
%macro FORGE_ARRAY_RELEASE 0
    mov eax, [rdi + FORGE_ARR_STATE_OFF]
    cmp eax, FORGE_BORROW_MUT
    je %%mut
    cmp eax, FORGE_BORROW_SHARED
    jne forge_array_fail
    dec dword [rdi + FORGE_ARR_SHARED_OFF]
    jnz %%done
    mov dword [rdi + FORGE_ARR_STATE_OFF], FORGE_BORROW_OWNED
    jmp %%done
%%mut:
    mov dword [rdi + FORGE_ARR_STATE_OFF], FORGE_BORROW_OWNED
    inc qword [rdi + FORGE_ARR_GEN_OFF]
%%done:
%endmacro

; FORGE_ARRAY_NO_MUT_OVERLAP : rdi, rsi descriptors. Fail iff same
; region, touched ranges [base_slot, base_slot+span) intersect
; (base_slot is the range low end; offset is the logical origin,
; which for a reverse view is the high end), and
; either side is BORROWED_MUT. Shared+shared and disjoint pass.
; Clobbers rax, rcx, rdx.
%macro FORGE_ARRAY_NO_MUT_OVERLAP 0
    mov rax, [rdi + FORGE_ARR_REGION_OFF]
    cmp rax, [rsi + FORGE_ARR_REGION_OFF]
    jne %%ok
    mov eax, [rdi + FORGE_ARR_STATE_OFF]
    cmp eax, FORGE_BORROW_MUT
    je %%rdi_mut
    cmp eax, FORGE_BORROW_SHARED
    jne %%ok
    cmp dword [rsi + FORGE_ARR_STATE_OFF], FORGE_BORROW_MUT
    jne %%ok
    jmp %%check
%%rdi_mut:
    mov eax, [rsi + FORGE_ARR_STATE_OFF]
    cmp eax, FORGE_BORROW_SHARED
    je %%check
    cmp eax, FORGE_BORROW_MUT
    jne %%ok
%%check:
    mov rax, [rdi + FORGE_ARR_BASE_OFF]
    mov rcx, rax
    add rcx, [rdi + FORGE_ARR_SPAN_OFF]     ; rdi hi (exclusive)
    mov rdx, [rsi + FORGE_ARR_BASE_OFF]
    cmp rdx, rcx
    jge %%ok                                ; rsi lo >= rdi hi
    add rdx, [rsi + FORGE_ARR_SPAN_OFF]     ; rsi hi (exclusive)
    cmp rax, rdx
    jge %%ok                                ; rdi lo >= rsi hi
    jmp forge_array_fail
%%ok:
%endmacro

; FORGE_ARRAY_TRANSPOSE2 : rank-2 view in place on the descriptor's
; own shape/stride tables: swap entries 0/1, toggle MODE_TRANSPOSE.
; Applying twice restores shape, stride and mode. Clobbers rax, rcx, rdx.
%macro FORGE_ARRAY_TRANSPOSE2 0
    cmp dword [rdi + FORGE_ARR_RANK_OFF], 2
    jne forge_array_fail
    mov rax, [rdi + FORGE_ARR_SHAPE_OFF]
    mov rcx, [rax]
    mov rdx, [rax + 8]
    mov [rax], rdx
    mov [rax + 8], rcx
    mov rax, [rdi + FORGE_ARR_STRIDE_OFF]
    mov rcx, [rax]
    mov rdx, [rax + 8]
    mov [rax], rdx
    mov [rax + 8], rcx
    xor dword [rdi + FORGE_ARR_MODE_OFF], FORGE_MODE_TRANSPOSE
%endmacro

; FORGE_ARRAY_REVERSE axis_reg32, scratch_reg64 : reverse one axis
; in place: offset += (shape[axis]-1)*stride[axis];
; stride[axis] = -stride[axis]; toggle MODE_REVERSE. Applying
; twice restores offset/stride/mode. Clobbers rax, rcx, rdx.
%macro FORGE_ARRAY_REVERSE 2
    cmp %1, [rdi + FORGE_ARR_RANK_OFF]
    jae forge_array_fail
    mov eax, %1
    mov rcx, [rdi + FORGE_ARR_SHAPE_OFF]
    mov rcx, [rcx + rax*8]
    dec rcx
    mov rdx, [rdi + FORGE_ARR_STRIDE_OFF]
    mov %2, [rdx + rax*8]
    imul rcx, %2
    add [rdi + FORGE_ARR_OFFSET_OFF], rcx
    neg %2
    mov [rdx + rax*8], %2
    xor dword [rdi + FORGE_ARR_MODE_OFF], FORGE_MODE_REVERSE
%endmacro

; FORGE_ARRAY_CONSUME token_reg64 : OWNED + current generation ->
; CONSUMED, generation++ (stale aliases/memo keys invalidated).
%macro FORGE_ARRAY_CONSUME 1
    cmp dword [rdi + FORGE_ARR_STATE_OFF], FORGE_BORROW_OWNED
    jne forge_array_fail
    cmp %1, [rdi + FORGE_ARR_GEN_OFF]
    jne forge_array_fail
    mov dword [rdi + FORGE_ARR_STATE_OFF], FORGE_BORROW_CONSUMED
    inc qword [rdi + FORGE_ARR_GEN_OFF]
    mov qword [rdi + FORGE_ARR_MEMO_OFF], 0
%endmacro

; FORGE_ARRAY_RING0 token_reg64, cap_reg32 : OWNED + token +
; cap>=PROVED -> CONSUMED at the privileged sink; no re-entry.
%macro FORGE_ARRAY_RING0 2
    cmp %2, FORGE_CAP_PROVED
    jb forge_array_fail
    FORGE_ARRAY_CONSUME %1
%endmacro

; FORGE_ARRAY_MEMO_OK : memoization requires MODE_PURE and not
; BORROWED_MUT / CONSUMED (impure or mutating nodes never memoize).
%macro FORGE_ARRAY_MEMO_OK 0
    test dword [rdi + FORGE_ARR_MODE_OFF], FORGE_MODE_PURE
    jz forge_array_fail
    mov eax, [rdi + FORGE_ARR_STATE_OFF]
    cmp eax, FORGE_BORROW_MUT
    je forge_array_fail
    cmp eax, FORGE_BORROW_CONSUMED
    je forge_array_fail
%endmacro

; FORGE_ARRAY_EXIT_OK : no borrowed descriptor leaks across exit.
%macro FORGE_ARRAY_EXIT_OK 0
    mov eax, [rdi + FORGE_ARR_STATE_OFF]
    cmp eax, FORGE_BORROW_SHARED
    je forge_array_fail
    cmp eax, FORGE_BORROW_MUT
    je forge_array_fail
%endmacro

%endif
