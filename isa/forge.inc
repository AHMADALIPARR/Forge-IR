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
; FORGE ISA ABI -- derived from opcode-engine/engine.bin
; Measured: 117487 bytes, 25377 instructions, 278 checks, 2 syscalls.
; Source of truth: isa/FORGE-ISA.md (measured, ELF not executed there).
%ifndef FORGE_INC
%define FORGE_INC

; --- Image identity ---
%define FORGE_IMAGE_BYTES     117487
%define FORGE_INSN_COUNT      25377
%define FORGE_CHECK_COUNT     278
%define FORGE_RESULT_LEN      279        ; 278 chars + newline

; --- Syscalls (only kernel surface in image) ---
%define FORGE_SYS_WRITE       1
%define FORGE_SYS_EXIT        60
%define FORGE_STDOUT          1

; --- Result encoding: 'F'=0x46, 'P'=0x46+10=0x50 ---
%define FORGE_CHAR_FAIL       0x46
%define FORGE_CHAR_PASS       0x50
%define FORGE_PASS_DELTA      10

; --- Memory map (image-relative offsets, FORGE-ISA.md section 3.5) ---
%define FORGE_BUF_A_OFF       0x1D000    ; 4096 B LCG buffer
%define FORGE_BUF_A_SIZE      4096
%define FORGE_BUF_B_OFF       0x1E000
%define FORGE_SLOT_BASE_OFF   0x2F600    ; 64 slots x 8 B
%define FORGE_SLOT_COUNT      64
%define FORGE_SLOT_SIZE       8
%define FORGE_RESULT_OFF      0x2F800    ; 278 B + newline
; Harness-local layout mirrors offsets relative to forge_data base:
%define FORGE_SLOT_OFF        (FORGE_SLOT_BASE_OFF - FORGE_BUF_A_OFF)
%define FORGE_RESULT_REL      (FORGE_RESULT_OFF - FORGE_BUF_A_OFF)

; --- LCG constants (PCG64 multiplier/increment, seed) ---
%define FORGE_LCG_SEED        0x0123456789ABCDEF
%define FORGE_LCG_MULT        0x5851F42D4C957F2D
%define FORGE_LCG_INC         0x14057B7EF767814F

; --- Register / slot mapping (calling convention, section 4.3) ---
; rax = accumulator / check actual / return
; rdx = check expected / mul-div high half
; rcx = loop counter / check index
; rdi = isqrt/fib argument, syscall arg1
; rsi = syscall arg2 (result buffer)
; rbx,rsi,rdi,r8-r15 = block-constant working set
; rbp = general register (no frame discipline)
; rsp = valid stack assumed at entry, push/pop + call only
; xmm0,xmm1 = vector work; xmm2-xmm7 zeroed at entry
; Slot n address: forge_data + FORGE_SLOT_OFF + n*FORGE_SLOT_SIZE

; --- Macros ---
; FORGE_ZERO_REGS: entry zeroing, 15 GPR + xmm0-7 (rsp untouched)
%macro FORGE_ZERO_REGS 0
    xor rax, rax
    xor rbx, rbx
    xor rcx, rcx
    xor rdx, rdx
    xor rsi, rsi
    xor rdi, rdi
    xor rbp, rbp
    xor r8, r8
    xor r9, r9
    xor r10, r10
    xor r11, r11
    xor r12, r12
    xor r13, r13
    xor r14, r14
    xor r15, r15
    pxor xmm0, xmm0
    pxor xmm1, xmm1
    pxor xmm2, xmm2
    pxor xmm3, xmm3
    pxor xmm4, xmm4
    pxor xmm5, xmm5
    pxor xmm6, xmm6
    pxor xmm7, xmm7
%endmacro

; FORGE_CHECK index, expected_imm64
; rax must hold actual. Clobbers rax, rdx, rcx. Calls forge_check.
%macro FORGE_CHECK 2
    mov rdx, %2
    mov ecx, %1
    call forge_check
%endmacro

; FORGE_SLOT_LOAD reg, slot_index
%macro FORGE_SLOT_LOAD 2
    mov %1, [rel forge_slots + (%2)*FORGE_SLOT_SIZE]
%endmacro

; FORGE_SLOT_STORE slot_index, reg
%macro FORGE_SLOT_STORE 2
    mov [rel forge_slots + (%1)*FORGE_SLOT_SIZE], %2
%endmacro

; FORGE_WRITE buf_label, len : write(1, buf, len), clobbers rax,rdi,rsi,rdx,rcx,r11
%macro FORGE_WRITE 2
    mov eax, FORGE_SYS_WRITE
    mov edi, FORGE_STDOUT
    lea rsi, [rel %1]
    mov edx, %2
    syscall
%endmacro

; FORGE_EXIT code_reg32 : exit(min(code,255)) -- code in edi on entry path
%macro FORGE_EXIT_MIN255 0
    mov eax, FORGE_SYS_EXIT
    syscall
%endmacro

%endif
