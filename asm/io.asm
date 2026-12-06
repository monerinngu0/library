
; io.asm - NASM x86-64 Linux
; System V AMD64 ABI
;
; write_char: dil = character
; write_str:  rdi = address, rsi = length
; write_int:  rdi = signed 64-bit integer
; write_nl:   append newline
; flush:      flush output buffer
;
; Preserves: rbx, rbp, r12-r15
; Call flush before returning from main.

%ifndef MONE_IO_ASM
%define MONE_IO_ASM

%define MONE_OUT_CAP 65536

section .bss
    mone_out_buf: resb MONE_OUT_CAP
    mone_out_pos: resq 1

section .text

; ----------------------------------------
; write_char
; dil = character
; ----------------------------------------

write_char:
    mov rax, [rel mone_out_pos]
    lea rdx, [rel mone_out_buf]

    mov [rdx + rax], dil
    inc rax
    mov [rel mone_out_pos], rax

    cmp rax, MONE_OUT_CAP
    jne .done

    sub rsp, 8
    call flush
    add rsp, 8

.done:
    ret

; ----------------------------------------
; write_str
; rdi = address
; rsi = length
; ----------------------------------------

write_str:
    push rbx
    push r12
    sub rsp, 8

    mov rbx, rdi
    mov r12, rsi

.loop:
    test r12, r12
    jz .done

    ; Remaining buffer capacity
    mov rax, [rel mone_out_pos]
    mov r10, MONE_OUT_CAP
    sub r10, rax

    ; Copy min(length, capacity) bytes
    mov rcx, r12
    cmp rcx, r10
    cmova rcx, r10

    mov r10, rcx

    lea rdi, [rel mone_out_buf]
    add rdi, rax
    mov rsi, rbx

    rep movsb

    add rbx, r10
    sub r12, r10
    add qword [rel mone_out_pos], r10

    cmp qword [rel mone_out_pos], MONE_OUT_CAP
    jne .loop

    call flush
    jmp .loop

.done:
    add rsp, 8
    pop r12
    pop rbx
    ret

; ----------------------------------------
; write_int
; rdi = signed 64-bit integer
; ----------------------------------------

write_int:
    sub rsp, 40

    mov rax, rdi
    mov r9, rdi
    mov r10, 10

    lea r8, [rsp + 32]

    ; Convert negative value to magnitude
    test rax, rax
    jns .digits
    neg rax

.digits:
    xor edx, edx
    div r10

    add dl, '0'
    dec r8
    mov [r8], dl

    test rax, rax
    jnz .digits

    ; Add minus sign if negative
    test r9, r9
    jns .output

    dec r8
    mov byte [r8], '-'

.output:
    mov rdi, r8
    lea rsi, [rsp + 32]
    sub rsi, r8

    call write_str

    add rsp, 40
    ret

; ----------------------------------------
; write_nl
; ----------------------------------------

write_nl:
    mov dil, 10
    jmp write_char

; ----------------------------------------
; flush
; ----------------------------------------

flush:
    mov r9, [rel mone_out_pos]
    test r9, r9
    jz .done

    lea r8, [rel mone_out_buf]

.write:
    mov eax, 1
    mov edi, 1
    mov rsi, r8
    mov rdx, r9
    syscall

    cmp rax, -4
    je .write

    test rax, rax
    jle .error

    add r8, rax
    sub r9, rax
    jnz .write

    mov qword [rel mone_out_pos], 0

.done:
    ret

.error:
    mov eax, 60
    mov edi, 1
    syscall

; ----------------------------------------
; Input buffer
; ----------------------------------------

section .bss
    mone_in_buf: resb 65536
    mone_in_pos: resq 1
    mone_in_len: resq 1

section .text

; ----------------------------------------
; mone_read_byte (internal)
; Returns:
;   CF=0, al=byte
;   CF=1, EOF
; ----------------------------------------

mone_read_byte:
    mov rdx, [rel mone_in_pos]
    cmp rdx, [rel mone_in_len]
    jb .cached

.refill:
    xor eax, eax
    xor edi, edi
    lea rsi, [rel mone_in_buf]
    mov edx, 65536
    syscall

    test rax, rax
    jg .loaded
    jz .eof

    cmp rax, -4          ; EINTR
    je .refill
    jmp mone_io_error

.loaded:
    mov [rel mone_in_len], rax
    mov qword [rel mone_in_pos], 0
    xor edx, edx

.cached:
    lea rsi, [rel mone_in_buf]
    mov al, [rsi + rdx]
    inc rdx
    mov [rel mone_in_pos], rdx
    clc
    ret

.eof:
    stc
    ret

; ----------------------------------------
; read_int
; Returns:
;   CF=0, rax=signed 64-bit integer
;   CF=1, EOF
; ----------------------------------------

read_int:
    sub rsp, 8

.skip:
    call mone_read_byte
    jc .eof
    cmp al, ' '
    jbe .skip

    xor r8d, r8d         ; Result
    xor r9d, r9d         ; Sign flag

    cmp al, '-'
    jne .digits

    mov r9d, 1
    call mone_read_byte
    jc .finish

.digits:
    cmp al, '0'
    jb .finish
    cmp al, '9'
    ja .finish

    imul r8, r8, 10

    movzx edx, al
    sub edx, '0'
    add r8, rdx

    call mone_read_byte
    jnc .digits

.finish:
    mov rax, r8
    test r9d, r9d
    jz .done
    neg rax

.done:
    add rsp, 8
    clc
    ret

.eof:
    add rsp, 8
    stc
    ret

; ----------------------------------------
; read_str
; rdi = destination
; rsi = buffer capacity (including NUL)
; Returns:
;   CF=0, rax=string length
;   CF=1, EOF
;
; Exits on buffer overflow.
; ----------------------------------------

read_str:
    push r12
    push r13
    push r14

    mov r12, rdi         ; Destination
    mov r13, rsi         ; Capacity
    xor r14d, r14d       ; Length

    test r13, r13
    jz mone_io_error

.skip:
    call mone_read_byte
    jc .eof

    cmp al, ' '
    jbe .skip

.loop:
    ; Reserve one byte for NUL
    mov rdx, r13
    dec rdx
    cmp r14, rdx
    jae mone_io_error

    mov [r12 + r14], al
    inc r14

    call mone_read_byte
    jc .finish

    cmp al, ' '
    ja .loop

.finish:
    mov byte [r12 + r14], 0
    mov rax, r14

    pop r14
    pop r13
    pop r12
    clc
    ret

.eof:
    mov byte [r12], 0
    xor eax, eax

    pop r14
    pop r13
    pop r12
    stc
    ret

; ----------------------------------------
; Fatal I/O error
; ----------------------------------------

mone_io_error:
    mov eax, 60
    mov edi, 1
    syscall

%endif

