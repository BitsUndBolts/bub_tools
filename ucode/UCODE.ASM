; UCODE.COM - show CPUID signature, platform ID (MSR 17h) and loaded microcode revision (MSR 8Bh)
; real mode only (no EMM386). Reads only (the 0 written to MSR 8Bh is the documented way to read it).
        bits 16
        org 100h
        smsw ax
        test al, 1
        jz .ok
        mov dx, m_v86
        mov ah, 9
        int 21h
        mov ax, 4C01h
        int 21h
.ok:    xor eax, eax
        xor edx, edx
        mov ecx, 8Bh
        wrmsr
        mov eax, 1
        cpuid
        mov [sig], eax
        mov ecx, 8Bh
        rdmsr
        mov [rev], edx
        mov ecx, 17h
        rdmsr
        shr edx, 18
        and dl, 7
        mov [plat], dl
        mov dx, m_sig
        call puts
        mov eax, [sig]
        call hex32
        mov dx, m_plat
        call puts
        mov al, [plat]
        add al, '0'
        call putc
        mov dx, m_mask
        call puts
        mov cl, [plat]
        mov al, 1
        shl al, cl
        call hex8
        mov dx, m_rev
        call puts
        mov eax, [rev]
        call hex32
        mov dx, m_crlf
        call puts
        mov ax, 4C00h
        int 21h
puts:   mov ah, 9
        int 21h
        ret
putc:   mov dl, al
        mov ah, 2
        int 21h
        ret
hex32:  push eax
        shr eax, 16
        call hex16
        pop eax
hex16:  push ax
        mov al, ah
        call hex8
        pop ax
hex8:   push ax
        shr al, 4
        call .n
        pop ax
.n:     and al, 0Fh
        add al, '0'
        cmp al, '9'
        jbe .p
        add al, 7
.p:     jmp putc
m_v86   db 'V86 mode - boot without EMM386.', 13, 10, '$'
m_sig   db 'CPUID signature: $'
m_plat  db 'h  platform ID: $'
m_mask  db ' (mask $'
m_rev   db 'h)  microcode revision: $'
m_crlf  db 'h', 13, 10, '$'
sig     dd 0
rev     dd 0
plat    db 0
