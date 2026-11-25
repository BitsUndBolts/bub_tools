; ROMDUMP.COM - read the BIOS flash chip at the top of 4 GB to a file
; Intel PIIX/PIIX4 chipsets (440FX/BX/ZX ...), 386+ CPU, plain real mode (no EMM386).
; Usage: ROMDUMP file [KB]      KB = 64, 128, 256 (default) or 512
; Reads only. Temporarily sets PIIX4 XBCS bits 7+6 (extended + lower BIOS decode) and A20 (port 92h),
; puts both back before it ends.  Bits und Bolts / Claude, 2026.
; nasm -f bin ROMDUMP.ASM -o ROMDUMP.COM

        bits 16
        org 100h

start:
        mov dx, msg_hello
        call puts

        ; --- 386+ and real mode? ---
        pushf
        pop ax
        or ax, 7000h
        push ax
        popf
        pushf
        pop ax
        test ax, 7000h
        jnz .is386
        mov dx, msg_no386
        jmp fail
.is386:
        smsw ax
        test al, 1
        jz .real
        mov dx, msg_v86
        jmp fail
.real:
        ; --- parse command line: file name, optional KB ---
        mov si, 81h
        call skipsp
        cmp byte [si], 0Dh
        jne .havename
        mov dx, msg_usage
        jmp fail
.havename:
        mov [fname_ptr], si
.nm:    lodsb
        cmp al, ' '
        je .nmend
        cmp al, 9
        je .nmend
        cmp al, 0Dh
        je .nmend2
        jmp .nm
.nmend: mov byte [si-1], 0
        call skipsp
        cmp byte [si], 0Dh
        je .defsize
        xor bx, bx
.dig:   lodsb
        sub al, '0'
        jb .numend
        cmp al, 9
        ja .numend
        imul bx, bx, 10
        xor ah, ah
        add bx, ax
        jmp .dig
.numend:
        cmp bx, 64
        je .szok
        cmp bx, 128
        je .szok
        cmp bx, 256
        je .szok
        cmp bx, 512
        je .szok
        mov dx, msg_badsize
        jmp fail
.nmend2:
        mov byte [si-1], 0
.defsize:
        mov bx, 256
.szok:
        mov [kb], bx
        ; chunks of 32 KB
        mov ax, bx
        shr ax, 5
        mov [chunks], ax
        ; start = 4G - KB*1024
        movzx eax, bx
        shl eax, 10
        neg eax
        mov [src], eax

        ; --- find the PIIX through the PCI BIOS (int 1Ah B102h) ---
        mov di, piix_ids
.find:  mov cx, [di]
        test cx, cx
        jz .nopiix
        mov ax, 0B102h
        mov dx, 8086h
        xor si, si
        push di
        int 1Ah
        pop di
        jc .next
        test ah, ah
        jz .found
.next:  add di, 2
        jmp .find
.nopiix:
        mov dx, msg_nopiix
        jmp fail
.found:
        mov [piix_dev], cx
        movzx eax, bx           ; bus:devfn
        shl eax, 8
        or eax, 80000000h
        mov [pcibase], eax
        mov dx, msg_piix
        call puts
        mov ax, [piix_dev]
        call puthex16
        mov dx, msg_at
        call puts
        mov eax, [pcibase]
        shr eax, 8
        call puthex16
        call crlf
        mov eax, [pcibase]
        or al, 4Ch
        call pci_rd            ; bytes 4C..4F, XBCS = bits 16..23
        mov [xbcs_dw], eax
        mov dx, msg_xbcs
        call puts
        mov eax, [xbcs_dw]
        shr eax, 16
        call puthex8
        call crlf

        ; open file
        mov ah, 3Ch
        xor cx, cx
        mov dx, [fname_ptr]
        int 21h
        jnc .opened
        mov dx, msg_create
        jmp fail
.opened:
        mov [handle], ax

        ; set XBCS bit 7, A20 on
        cli
        mov eax, [xbcs_dw]
        or eax, 00C00000h          ; XBCS bit 7 extended BIOS + bit 6 lower BIOS (E0000 and FFFE0000-FFFEFFFF)
        mov ebx, eax
        mov eax, [pcibase]
        or al, 4Ch
        call pci_wr
        in al, 92h
        mov [p92], al
        or al, 2
        and al, 0FEh
        out 92h, al
        sti
        mov byte [changed], 1

        mov dx, msg_from
        call puts
        mov eax, [src]
        call puthex32
        mov dx, msg_kb
        call puts
        mov ax, [kb]
        call putdec
        call crlf

        ; GDT base
        xor eax, eax
        mov ax, cs
        shl eax, 4
        add eax, gdt
        mov [gdtr+2], eax

.chunk:
        cli
        lgdt [gdtr]
        mov eax, cr0
        or al, 1
        mov cr0, eax
        jmp short $+2
        mov bx, 8
        mov fs, bx
        and al, 0FEh
        mov cr0, eax
        jmp short $+2
        xor bx, bx
        mov fs, bx
        mov esi, [src]
        push cs
        pop es
        mov di, buf
        mov cx, 8192
        cld
.cp:    mov eax, [fs:esi]
        stosd
        add esi, 4
        loop .cp
        sti
        mov [src], esi
        ; write 32 KB
        mov ah, 40h
        mov bx, [handle]
        mov cx, 8000h
        mov dx, buf
        int 21h
        jc .wrerr
        cmp ax, 8000h
        jne .wrerr
        mov dl, '.'
        mov ah, 2
        int 21h
        dec word [chunks]
        jnz .chunk
        call crlf
        call restore
        mov ah, 3Eh
        mov bx, [handle]
        int 21h
        mov dx, msg_done
        call puts
        mov ax, 4C00h
        int 21h

.wrerr:
        call restore
        mov dx, msg_write
        jmp fail

; ---------------------------------------------------------------
restore:
        cmp byte [changed], 0
        je .r
        cli
        mov ebx, [xbcs_dw]
        mov eax, [pcibase]
        or al, 4Ch
        call pci_wr
        mov al, [p92]
        and al, 0FEh
        out 92h, al
        sti
        mov byte [changed], 0
        mov dx, msg_restored
        call puts
.r:     ret

pci_rd:                         ; eax = address -> eax = data
        push dx
        mov dx, 0CF8h
        out dx, eax
        mov dx, 0CFCh
        in eax, dx
        pop dx
        ret

pci_wr:                         ; eax = address, ebx = data
        push dx
        mov dx, 0CF8h
        out dx, eax
        mov dx, 0CFCh
        mov eax, ebx
        out dx, eax
        pop dx
        ret

fail:
        call puts
        mov ax, 4C01h
        int 21h

skipsp: cmp byte [si], ' '
        je .s
        cmp byte [si], 9
        jne .e
.s:     inc si
        jmp skipsp
.e:     ret

puts:   mov ah, 9
        int 21h
        ret

crlf:   mov dx, msg_crlf
        jmp puts

puthex32:
        push eax
        shr eax, 16
        call puthex16
        pop eax
puthex16:
        push ax
        mov al, ah
        call puthex8
        pop ax
puthex8:
        push ax
        shr al, 4
        call .nib
        pop ax
.nib:   and al, 0Fh
        add al, '0'
        cmp al, '9'
        jbe .p
        add al, 7
.p:     mov dl, al
        mov ah, 2
        int 21h
        ret

putdec:                         ; ax
        xor cx, cx
        mov bx, 10
.d:     xor dx, dx
        div bx
        push dx
        inc cx
        test ax, ax
        jnz .d
.o:     pop dx
        add dl, '0'
        mov ah, 2
        int 21h
        loop .o
        ret

; ---------------------------------------------------------------
        align 8
gdt:    dq 0
        dw 0FFFFh, 0            ; flat data, 4 GB, base 0
        db 0, 92h, 0CFh, 0
gdtr:   dw 15
        dd 0

msg_hello   db 'ROMDUMP 1.2 - BIOS flash reader (PIIX/PIIX4), read only', 13, 10, '$'
msg_usage   db 'Usage: ROMDUMP file [64|128|256|512]   (KB, default 256)', 13, 10, '$'
msg_no386   db 'Needs a 386 or later.', 13, 10, '$'
msg_v86     db 'CPU is in V86 mode (EMM386?) - boot without it.', 13, 10, '$'
msg_badsize db 'Size must be 64, 128, 256 or 512.', 13, 10, '$'
msg_nopiix  db 'No Intel PIIX/PIIX3/PIIX4 south bridge found.', 13, 10, '$'
msg_piix    db 'South bridge 8086:$'
msg_at      db 'h at bus:devfn $'
msg_xbcs    db 'PIIX XBCS = $'
msg_create  db 'Cannot create the file.', 13, 10, '$'
msg_write   db 'Write error (disk full?).', 13, 10, '$'
msg_from    db 'Reading from $'
msg_kb      db 'h, KB: $'
msg_restored db 'XBCS and A20 restored.', 13, 10, '$'
msg_done    db 'Done.', 13, 10, '$'
msg_crlf    db 13, 10, '$'

fname_ptr   dw 0
kb          dw 0
chunks      dw 0
handle      dw 0
src         dd 0
pcibase     dd 0
piix_dev    dw 0
piix_ids    dw 7110h, 7000h, 122Eh, 0
xbcs_dw     dd 0
p92         db 0
changed     db 0

        align 16
buf:
