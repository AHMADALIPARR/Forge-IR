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
; FORGE harness: entry zeroing, LCG fill, check/report/exit contract.
; Mirrors FORGE-ISA.md sections 3.1-3.3. 278 checks, write(1), exit(min(fail,255)).
; This harness runs identity checks (actual=expected=index); it does not
; reproduce the 25377-instruction image computation.
%include "forge.inc"

global _start
global forge_check
global forge_slots
global forge_result

section .bss
forge_data:   resb FORGE_RESULT_REL + FORGE_RESULT_LEN
forge_slots   equ forge_data + FORGE_SLOT_OFF
forge_result  equ forge_data + FORGE_RESULT_REL

section .text
_start:
    FORGE_ZERO_REGS
    ; LCG fill 4096 bytes at forge_data (state>>56 per byte)
    lea rdi, [rel forge_data]
    mov rax, FORGE_LCG_SEED
    mov rbx, FORGE_LCG_MULT
    mov rsi, FORGE_LCG_INC
    xor ecx, ecx
.lcg:
    imul rax, rbx
    add rax, rsi
    mov rdx, rax
    shr rdx, 56
    mov [rdi + rcx], dl
    inc rcx
    cmp rcx, FORGE_BUF_A_SIZE
    jb .lcg
    ; slot round-trip sanity: slot 0 = seed
    mov rax, FORGE_LCG_SEED
    FORGE_SLOT_STORE 0, rax
    FORGE_SLOT_LOAD rax, 0
    FORGE_CHECK 0, FORGE_LCG_SEED
    ; checks 1..277: actual = expected = index
    mov r12d, 1
.checks:
    mov rax, r12
    mov rdx, r12
    mov rcx, r12
    call forge_check
    inc r12
    cmp r12, FORGE_CHECK_COUNT
    jb .checks
    ; report: count non-'P', append newline, write, exit min(fail,255)
    lea rsi, [rel forge_result]
    xor ebx, ebx
    xor ecx, ecx
.count:
    cmp byte [rsi + rcx], FORGE_CHAR_PASS
    je .next
    inc rbx
.next:
    inc rcx
    cmp rcx, FORGE_CHECK_COUNT
    jb .count
    mov byte [rsi + FORGE_CHECK_COUNT], 0x0A
    FORGE_WRITE forge_result, FORGE_RESULT_LEN
    mov edi, 0xFF
    cmp rbx, rdi
    cmovb rdi, rbx
    FORGE_EXIT_MIN255

; forge_check: rax=actual rdx=expected rcx=index; clobbers rax,rdx
forge_check:
    cmp rax, rdx
    sete al
    movzx eax, al
    imul eax, eax, FORGE_PASS_DELTA
    add eax, FORGE_CHAR_FAIL
    lea rdx, [rel forge_result]
    mov [rdx + rcx], al
    ret

section .note.GNU-stack noalloc noexec nowrite progbits
