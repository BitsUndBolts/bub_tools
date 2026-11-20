; IOSCORE.COM - ISA multi-I/O card test and score (Bits und Bolts)
; NASM, 286-safe:  nasm -f bin IOSCORE.ASM -o bin/IOSCORE.COM
;
; IOSCORE 1.2   IOSCORE [name] [options]
;   name        card name, up to 8 characters (log = C:\IOTEST\name.TXT)
;   /IDE /NOIDE run / skip the IDE write test without asking (default: ask Y/N)
;   /M1../M4    serial port with the mouse (default /M1)
;   /N:n        mouse power cycles (default 10)
;   /KB:n       IDE write test file size in KB (default 4096)
;   /P:n        IDE write test passes (default 3)
;   /LPT:n      parallel port for the link test (default 1)
;   /COM:n      serial port for the link test (default 2)
;   /SRC:x      Pigeon source folder for the link test (default SOURCE= from C:\COO\COO.CFG + :\AI_WORK)
;   /NOLINK /NOMOUSE   skip a test
;   /NOWAIT     exit at the end without waiting for Esc
; Esc stops the tests; a second Esc closes IOSCORE.
;
; Finds: serial ports at 3F8/2F8/3E8/2E8 (UART type, FIFO measured in loopback, IRQ line,
; 10-bit decoding, loopback at 115200/57600/9600, modem lines), parallel ports at 3BC/378/278
; (SPP/PS2/ECP), floppy controllers at 3F0/370 (type, IRQ by reset), game port, IDE channels
; at 1F0/170/1E8/168 (control port, master/slave IDENTIFY, IRQ line), IRQ map with conflicts.
; Tests: serial mouse power-up ID, IDE write/verify on C:, Pigeon link speed (COO) over LPT
; and COM; then a score out of 100. Fixed panel at the top, log window below.

bits 16
cpu 286
org 100h

BUFSZ    equ 16384
WINTOP   equ 9                  ; first row of the scrolling log window
LBL      equ 03h                ; colours: labels
VAL      equ 0Eh                ; measured values
GOOD     equ 0Ah
BAD      equ 0Ch
DIM      equ 08h
WHITE    equ 0Fh
TITLE    equ 1Fh
TITLEV   equ 1Eh
SPEEDLEN equ 131072

%macro P 1+
    jmp %%a
%%s: db %1, 0
%%a:
    push si
    mov si, %%s
    call outs
    pop si
%endmacro

; panel position: row, column, colour (output goes to the panel until PEND)
%macro PAT 3
    mov byte [prow], %1
    mov byte [pcol], %2
    mov byte [pattr], %3
    mov byte [outtarget], 1
%endmacro
%macro PCOL 2
    mov byte [pcol], %1
    mov byte [pattr], %2
%endmacro
%macro PEND 0
    mov byte [outtarget], 0
%endmacro
%macro STATUS 1+
    call pstatus
    P %1
    call pdone
%endmacro

; run one part unless Esc stopped the tests; check Esc afterwards
%macro STEP 1
    cmp byte [stopreq], 0
    jne %%skip
    call %1
    call chk_esc
%%skip:
%endmacro

%macro SBL 1+
    jmp %%a
%%s: db %1, 0
%%a:
    push si
    mov si, %%s
    call sb_add
    pop si
%endmacro

%macro PFX 1
    jmp %%a
%%s: db %1, 0
%%a:
    mov di, %%s
    call prefix
%endmacro

%macro FIND 1
    jmp %%a
%%s: db %1, 0
%%a:
    mov si, tmpbuf
    mov di, %%s
    call strstr
%endmacro

; al = in(ubase + n)
%macro UIN 1
    mov dx, [ubase]
    add dx, %1
    in al, dx
%endmacro
; out(ubase + n, value)
%macro UOUT 2
    mov dx, [ubase]
    add dx, %1
    mov al, %2
    out dx, al
%endmacro

section .text

start:
    cld
    sti
    mov ah, 4Ah                 ; keep 64 KB, give the rest back (for COO)
    mov bx, 1000h
    int 21h
    call get_comspec
    call parse_args
    call init_ui
    call open_log
    call header
    call ask_cf
    STEP show_bda
    STEP serial_section
    STEP lpt_section
    STEP fdc_section
    STEP game_section
    STEP ide_section
    STEP irqmap_section
    cmp byte [optNoMouse], 0
    jne .nm
    STEP mouse_section
.nm:
    cmp byte [optNoCF], 0
    jne .ncf
    STEP cf_section
.ncf:
    cmp byte [optNoLink], 0
    jne .nl
    STEP link_section
.nl:
    ; tests that Esc kept from running count as "not tested"
    cmp byte [stopreq], 0
    je .sc
    cmp byte [cfran], 0
    jne .s1
    cmp byte [optNoCF], 0
    jne .s1
    mov byte [optNoCF], 1
    mov ax, 3706h
    mov cx, 25
    call pclear
    mov byte [pattr], DIM
    P "not run"
    PEND
.s1:
    cmp byte [linkran], 0
    jne .sc
    mov byte [optNoLink], 1
.sc:
    call score_section
    call close_log
    cmp byte [optNoLink], 0
    jne .nu
    cmp byte [stopreq], 0
    jne .nu
    call upload_log
.nu:
    call flushline
    cmp byte [ui], 0
    je .x
    cmp byte [optNoWait], 0
    jne .x
    cmp byte [stopreq], 0
    jne .st
    STATUS "finished - press Esc to exit"
    jmp .k
.st:
    STATUS "tests stopped - press Esc to exit"
.k:
    mov ah, 0
    int 16h
    cmp al, 1Bh
    jne .k
.x:
    cmp byte [stopreq], 0
    jne .x2
    STATUS "finished"
    jmp .x3
.x2:
    STATUS "tests stopped"
.x3:
    call win_leave
    mov ax, 4C00h
    int 21h

chk_esc:                        ; CF=1 once the user pressed Esc (stop the tests)
    cmp byte [stopreq], 0
    jne .s
    push ax
    mov ah, 1
    int 16h
    jz .n
    mov ah, 0
    int 16h
    cmp al, 1Bh
    jne .n
    mov byte [stopreq], 1
    pop ax
    pusha
    call flushline
    cmp byte [midline], 0
    je .ml
    call nl
.ml:
    mov byte [lattr], 0Ch
    P "  >> Esc: tests stopped", 13, 10
    call pstatus
    P "stopping..."
    call pdone
    popa
.s:
    stc
    ret
.n:
    pop ax
    clc
    ret

; =====================================================================
; output
; =====================================================================
outc:                           ; AL = char
    cmp byte [outtarget], 0
    jne panel_char
    push bx
    mov bx, [lpos]
    mov [linebuf+bx], al
    inc bx
    mov [lpos], bx
    cmp al, 10
    je .fl
    cmp bx, 250
    jb .r
.fl:
    call flushline
.r:
    pop bx
    ret

flushline:
    pusha
    mov cx, [lpos]
    jcxz .r
    cmp byte [ui], 0
    jne .scr
    mov ah, 40h
    mov bx, 1
    mov dx, linebuf
    int 21h
    jmp .log
.scr:
    cmp byte [logonly], 0
    jne .log
    mov si, linebuf
    mov cx, [lpos]
    call win_write
.log:
    mov bx, [loghandle]
    or bx, bx
    jz .z
    mov cx, [lpos]
    mov ah, 40h
    mov dx, linebuf
    int 21h
.z:
    mov bx, [lpos]
    mov byte [midline], 1
    cmp byte [linebuf+bx-1], 10
    jne .z2
    mov byte [midline], 0
.z2:
    mov word [lpos], 0
    mov byte [lattr], 07h
.r:
    popa
    ret

; ---------------------------------------------------------------------
; screen: fixed panel (rows 0-8) and log window (rows WINTOP-24)
; ---------------------------------------------------------------------
init_ui:
    mov byte [ui], 0
    mov ax, 4400h               ; is stdout the console?
    mov bx, 1
    int 21h
    jc .r
    and dl, 82h
    cmp dl, 82h
    jne .r
    mov ah, 0Fh
    int 10h
    cmp ah, 80
    jne .r
    mov word [vseg], 0B800h
    cmp al, 7
    jne .c
    mov word [vseg], 0B000h
    jmp .ok
.c:
    cmp al, 3
    je .ok
    cmp al, 2
    jne .r
.ok:
    mov byte [ui], 1
    mov ax, 0600h
    mov bh, 07h
    xor cx, cx
    mov dx, (24 << 8) | 79
    int 10h
    call draw_skeleton
    mov byte [wcol], 0
    call win_cursor
.r:
    ret

panel_char:                     ; AL at [prow],[pcol] in colour [pattr]
    cmp byte [ui], 0
    je .r
    cmp al, 20h
    jb .r
    cmp byte [prow], 25
    jae .r
    cmp byte [pcol], 80
    jae .r
    pusha
    push es
    mov es, [vseg]
    mov bl, al
    mov al, [prow]
    mov ah, 80
    mul ah
    xor dx, dx
    mov dl, [pcol]
    add ax, dx
    shl ax, 1
    mov di, ax
    mov al, bl
    mov ah, [pattr]
    mov [es:di], ax
    inc byte [pcol]
    pop es
    popa
.r:
    ret

pspaces:                        ; CX spaces on the panel
    push ax
.l:
    mov al, ' '
    call outc
    loop .l
    pop ax
    ret

win_write:                      ; SI = text, CX = bytes, into the log window
    push es
    mov es, [vseg]
.l:
    lodsb
    cmp al, 10
    je .nl
    cmp al, 13
    je .n
    cmp byte [wcol], 80
    jb .put
    call win_scroll
.put:
    push ax
    mov al, [wcol]
    xor ah, ah
    add ax, 24 * 80
    shl ax, 1
    mov di, ax
    pop ax
    mov ah, [lattr]
    mov [es:di], ax
    inc byte [wcol]
    jmp .n
.nl:
    call win_scroll
.n:
    loop .l
    pop es
    call win_cursor
    ret

win_scroll:
    pusha
    mov ax, 0601h
    mov bh, 07h
    mov cx, WINTOP << 8
    mov dx, (24 << 8) | 79
    int 10h
    popa
    mov byte [wcol], 0
    ret

win_leave:                      ; room for the DOS prompt without scrolling the panel away
    cmp byte [ui], 0
    je .r
    pusha
    mov ax, 0604h
    mov bh, 07h
    mov cx, WINTOP << 8
    mov dx, (24 << 8) | 79
    int 10h
    mov ah, 02h
    xor bh, bh
    mov dx, 20 << 8
    int 10h
    popa
.r:
    ret

win_cursor:
    pusha
    mov ah, 02h
    xor bh, bh
    mov dh, 24
    mov dl, [wcol]
    int 10h
    popa
    ret

pstatus:                        ; status line (row 8); caller prints, then pdone
    push cx
    PAT 8, 0, DIM
    mov cx, 80
.l:
    mov al, 0C4h
    call outc
    loop .l
    PCOL 2, WHITE
    mov al, ' '
    call outc
    pop cx
    ret

pdone:
    mov al, ' '
    call outc
    PEND
    ret

draw_skeleton:
    PAT 0, 0, TITLE
    mov cx, 80
    call pspaces
    PCOL 1, TITLE
    P "IOSCORE 1.2  ISA I/O card test and score"
    PCOL 46, TITLE
    P "Card: "
    PCOL 52, TITLEV
    mov si, cardname
    call outs
    PAT 1, 1, LBL
    P "COM1"
    PAT 2, 1, LBL
    P "COM2"
    PAT 3, 1, LBL
    P "LPT1"
    PAT 4, 1, LBL
    P "FDC"
    PCOL 46, LBL
    P "game"
    PAT 5, 1, LBL
    P "IDE"
    PAT 6, 46, LBL
    P "IDE test"
    PAT 7, 1, LBL
    P "SCORE"
    PEND
    STATUS "starting"
    ret

row_for_base:                   ; AX = port base -> AL = panel row or FFh
    cmp ax, 3F8h
    je .one
    cmp ax, 3E8h
    jne .a
.one:
    mov al, 1
    ret
.a:
    cmp ax, 2F8h
    je .two
    cmp ax, 2E8h
    jne .b
.two:
    mov al, 2
    ret
.b:
    mov al, 0FFh
    ret

; clear part of a panel row: AL = row, AH = column, CX = width; leaves output on the panel
pclear:
    mov [prow], al
    mov [pcol], ah
    mov byte [pattr], 07h
    mov byte [outtarget], 1
    push ax
    call pspaces
    pop ax
    mov [pcol], ah
    ret

; points value in AX (0-25) on the panel, coloured
ppoints:
    mov byte [pattr], GOOD
    cmp ax, 25
    je .p
    mov byte [pattr], VAL
    cmp ax, 10
    jae .p
    mov byte [pattr], BAD
.p:
    jmp outdec

outs:                           ; SI -> zero terminated
    push ax
.l:
    lodsb
    or al, al
    jz .r
    call outc
    jmp .l
.r:
    pop ax
    ret

nl:
    push ax
    mov al, 13
    call outc
    mov al, 10
    call outc
    pop ax
    ret

outdec:                         ; AX unsigned
    pusha
    mov bx, 10
    xor cx, cx
.d:
    xor dx, dx
    div bx
    push dx
    inc cx
    or ax, ax
    jnz .d
.p:
    pop ax
    add al, '0'
    call outc
    loop .p
    popa
    ret

outdec32:                       ; DX:AX unsigned
    pusha
    xor cx, cx
    mov si, 10
.d:
    mov bx, ax
    mov ax, dx
    xor dx, dx
    div si
    xchg ax, bx
    div si
    push dx
    inc cx
    mov dx, bx
    mov di, ax
    or di, dx
    jnz .d
.p:
    pop ax
    add al, '0'
    call outc
    loop .p
    popa
    ret

outhex4:
    push ax
    and al, 0Fh
    add al, '0'
    cmp al, '9'
    jbe .x
    add al, 7
.x:
    call outc
    pop ax
    ret

outhex8:                        ; AL
    push ax
    push ax
    shr al, 4
    call outhex4
    pop ax
    call outhex4
    pop ax
    ret

outport:                        ; AX = port, printed as 3F8h
    push ax
    cmp ax, 0FFFh
    jbe .three
    push ax
    mov al, ah
    shr al, 4
    call outhex4
    pop ax
.three:
    push ax
    mov al, ah
    call outhex4
    pop ax
    call outhex8
    mov al, 'h'
    call outc
    pop ax
    ret

outch_or_hex:                   ; AL printable or <xx>
    cmp al, 20h
    jb .h
    cmp al, 7Eh
    ja .h
    jmp outc
.h:
    push ax
    mov al, '<'
    call outc
    pop ax
    call outhex8
    mov al, '>'
    jmp outc

section_title:                  ; SI -> title
    call nl
    push si
    call pstatus
    pop si
    push si
    call outs
    call pdone
    mov byte [lattr], 0Bh
    P "-- "
    pop si
    call outs
    P " ", 13, 10
    ret

; =====================================================================
; small helpers
; =====================================================================
getticks:                       ; AX = BIOS tick count, low word
    push ds
    push 40h
    pop ds
    mov ax, [6Ch]
    pop ds
    ret

wait_ticks:                     ; CX = ticks (55 ms)
    pusha
    call getticks
    mov bx, ax
.l:
    call getticks
    sub ax, bx
    cmp ax, cx
    jb .l
    popa
    ret

udelay:                         ; CX = rough microseconds (ISA reads)
    push ax
.l:
    in al, 61h
    loop .l
    pop ax
    ret

; prefix: DI -> literal; ZF=1 if tok starts with it; SI -> rest of tok
prefix:
    mov si, tok
.l:
    mov al, [di]
    or al, al
    jz .yes
    cmp al, [si]
    jne .no
    inc si
    inc di
    jmp .l
.yes:
    cmp al, al
.no:
    ret

getnum:                         ; SI -> digits; AX = value
    xor ax, ax
.l:
    mov bl, [si]
    sub bl, '0'
    cmp bl, 9
    ja .d
    mov cx, 10
    mul cx
    xor bh, bh
    add ax, bx
    inc si
    jmp .l
.d:
    ret

; strstr: SI = haystack, DI = needle (both zero terminated); CF=0 and SI = match
strstr:
    push bx
.o:
    mov bx, si
    push di
.i:
    mov al, [di]
    or al, al
    jz .found
    cmp al, [bx]
    jne .no
    inc bx
    inc di
    jmp .i
.no:
    pop di
    cmp byte [si], 0
    je .nf
    inc si
    jmp .o
.found:
    pop di
    pop bx
    clc
    ret
.nf:
    pop bx
    stc
    ret

; parse32: SI -> digits with commas; DX:AX = value
parse32:
    xor ax, ax
    mov [n32lo], ax
    mov [n32hi], ax
.l:
    mov al, [si]
    cmp al, ','
    je .sk
    sub al, '0'
    cmp al, 9
    ja .d
    xor ah, ah
    push ax
    mov ax, [n32hi]
    mov bx, 10
    mul bx
    mov cx, ax
    mov ax, [n32lo]
    mul bx
    add dx, cx
    pop bx
    add ax, bx
    adc dx, 0
    mov [n32lo], ax
    mov [n32hi], dx
.sk:
    inc si
    jmp .l
.d:
    mov ax, [n32lo]
    mov dx, [n32hi]
    ret

; back_to_number: SI -> a position just after a number (maybe with spaces);
; returns SI -> first digit of that number
back_to_number:
    dec si
.sp:
    cmp si, tmpbuf
    jbe .r
    cmp byte [si], ' '
    jne .dg
    dec si
    jmp .sp
.dg:
    cmp si, tmpbuf
    jbe .r
    mov al, [si-1]
    cmp al, ','
    je .b
    sub al, '0'
    cmp al, 9
    ja .r
.b:
    dec si
    jmp .dg
.r:
    ret

sb_init:
    mov word [sbp], cmdbuf
    mov byte [cmdbuf], 0
    ret

sb_add:                         ; SI -> zero terminated
    push di
    push ax
    mov di, [sbp]
.l:
    lodsb
    mov [di], al
    inc di
    or al, al
    jnz .l
    dec di
    mov [sbp], di
    pop ax
    pop di
    ret

; =====================================================================
; arguments
; =====================================================================
parse_args:
    mov si, 81h
.next:
    lodsb
    cmp al, ' '
    je .next
    cmp al, 9
    je .next
    cmp al, 13
    je .done
    or al, al
    je .done
    dec si
    mov di, tok
    mov cx, 70
.cp:
    lodsb
    cmp al, ' '
    jbe .end
    cmp al, 'a'
    jb .st
    cmp al, 'z'
    ja .st
    sub al, 20h
.st:
    mov [di], al
    inc di
    loop .cp
    inc si
.end:
    dec si
    mov byte [di], 0
    push si
    call do_token
    pop si
    jmp .next
.done:
    cmp byte [src], 0
    jne .r
    call src_from_cfg
.r:
    ret

do_token:
    cmp byte [tok], '/'
    je .opt
    mov si, tok                 ; card name
    mov di, cardname
    mov cx, 8
.n:
    lodsb
    cmp al, '.'
    je .ne
    or al, al
    jz .ne
    mov [di], al
    inc di
    loop .n
.ne:
    mov byte [di], 0
    ret
.opt:
    PFX "/?"
    jne .o1
    jmp usage
.o1:
    PFX "/NOLINK"
    jne .o2
    mov byte [optNoLink], 1
    ret
.o2:
    PFX "/NOCF"
    je .nocf
    PFX "/NOIDE"
    jne .o3
.nocf:
    mov byte [optNoCF], 1
    ret
.o3:
    PFX "/NOMOUSE"
    jne .o4
    mov byte [optNoMouse], 1
    ret
.o4:
    PFX "/NOWAIT"
    jne .nw
    mov byte [optNoWait], 1
    ret
.nw:
    PFX "/N:"
    jne .o5
    call getnum
    or ax, ax
    jz .r
    cmp ax, 50
    jbe .o4a
    mov ax, 50
.o4a:
    mov [cycles], ax
    ret
.o5:
    PFX "/KB:"
    jne .o6
    call getnum
    or ax, ax
    jz .r
    mov [cfkb], ax
    ret
.o6:
    PFX "/P:"
    jne .o7
    call getnum
    or ax, ax
    jz .r
    mov [cfpasses], ax
    ret
.o7:
    PFX "/LPT:"
    jne .o8
    mov al, [si]
    sub al, '1'
    cmp al, 2
    ja .r
    add al, '1'
    mov [lptdigit], al
    ret
.o8:
    PFX "/COM:"
    jne .o9
    mov al, [si]
    sub al, '1'
    cmp al, 3
    ja .r
    add al, '1'
    mov [comdigit], al
    ret
.o9:
    PFX "/SRC:"
    jne .o10
    mov di, src
.s:
    lodsb
    mov [di], al
    inc di
    or al, al
    jnz .s
    ret
.o10:
    PFX "/CF"
    je .cf
    PFX "/IDE"
    jne .om
.cf:
    mov byte [optCF], 1
    ret
.om:
    PFX "/M"
    jne .r
    mov al, [si]
    sub al, '1'
    cmp al, 3
    ja .r
    mov [mouseidx], al
.r:
    ret

usage:
    P "IOSCORE 1.2 - ISA I/O card test and score", 13, 10
    P "IOSCORE [name] [/M1-/M4] [/N:cycles] [/KB:size] [/P:passes]", 13, 10
    P "        [/LPT:n] [/COM:n] [/SRC:source] [/NOLINK] [/IDE|/NOIDE] [/NOMOUSE] [/NOWAIT]", 13, 10
    P "Esc stops the tests; a second Esc closes IOSCORE.", 13, 10
    call flushline
    mov ax, 4C01h
    int 21h

; SOURCE= from C:\COO\COO.CFG -> src = NAME:\AI_WORK
src_from_cfg:
    mov ax, 3D00h
    mov dx, sCooCfg
    int 21h
    jc .r
    mov bx, ax
    mov ah, 3Fh
    mov cx, 1000
    mov dx, tmpbuf
    int 21h
    jnc .rd
    xor ax, ax
.rd:
    mov si, ax
    mov byte [tmpbuf+si], 0
    mov ah, 3Eh
    int 21h
    FIND "SOURCE="
    jc .r
    add si, 7
    mov di, src
.c:
    lodsb
    cmp al, ' '
    jbe .e
    mov [di], al
    inc di
    jmp .c
.e:
    cmp di, src
    je .r
    mov byte [di], 0
    mov [sbp], di
    SBL ":\AI_WORK"
.r:
    ret

get_comspec:
    mov es, [2Ch]
    xor di, di
.l:
    cmp byte [es:di], 0
    je .def
    mov si, sComspecKey
    mov bx, di
.c:
    lodsb
    or al, al
    jz .match
    cmp al, [es:bx]
    jne .skip
    inc bx
    jmp .c
.match:
    mov di, comspec
.m:
    mov al, [es:bx]
    mov [di], al
    inc bx
    inc di
    or al, al
    jnz .m
    jmp .def
.skip:
    cmp byte [es:di], 0
    je .s3
    inc di
    jmp .skip
.s3:
    inc di
    jmp .l
.def:
    push cs
    pop es
    ret

; =====================================================================
; log file
; =====================================================================
open_log:
    mov ah, 39h
    mov dx, sDir
    int 21h
    call sb_init
    SBL "C:\IOTEST\"
    mov si, cardname
    call sb_add
    SBL ".TXT"
    mov si, cmdbuf
    mov di, logname
.c:
    lodsb
    mov [di], al
    inc di
    or al, al
    jnz .c
    mov ah, 3Ch
    xor cx, cx
    mov dx, logname
    int 21h
    jc .r
    mov [loghandle], ax
.r:
    ret

close_log:
    call flushline
    mov bx, [loghandle]
    or bx, bx
    jz .r
    mov ah, 3Eh
    int 21h
    mov word [loghandle], 0
.r:
    ret

upload_log:
    cmp byte [src], 0
    je .r
    call sb_init
    SBL "COO MD "
    mov si, src
    call sb_add
    SBL "\IOSCORE > NUL"
    call exec_cmd
    call sb_init
    SBL "COO PUT "
    mov si, logname
    call sb_add
    SBL " "
    mov si, src
    call sb_add
    SBL "\IOSCORE\"
    mov si, cardname
    call sb_add
    SBL ".TXT /Y > C:\IOTEST\IOS.TMP"
    call exec_cmd
    call readtmp
    FIND "copied"
    jc .f
    P "Log copied to "
    mov si, src
    call outs
    P "\IOSCORE\"
    mov si, cardname
    call outs
    P ".TXT", 13, 10
    ret
.f:
    P "Log NOT copied to the PC share (it stays in "
    mov si, logname
    call outs
    P ")", 13, 10
.r:
    ret

; =====================================================================
; header and BIOS table
; =====================================================================
header:
    P "IOSCORE 1.2 - ISA I/O card test and score (Bits und Bolts)", 13, 10
    P "Card: "
    mov si, cardname
    call outs
    P "   Date: "
    mov ah, 2Ah
    int 21h
    mov ax, cx
    call outdec
    mov al, '-'
    call outc
    mov al, dh
    call out2
    mov al, '-'
    call outc
    mov al, dl
    call out2
    mov al, ' '
    call outc
    mov ah, 2Ch
    int 21h
    mov al, ch
    call out2
    mov al, ':'
    call outc
    mov al, cl
    call out2
    call nl
    P "Mouse on COM"
    mov al, [mouseidx]
    add al, '1'
    call outc
    P ", "
    mov ax, [cycles]
    call outdec
    P " power-ups; IDE write test "
    mov ax, [cfkb]
    call outdec
    P " KB x "
    mov ax, [cfpasses]
    call outdec
    P " passes; link LPT"
    mov al, [lptdigit]
    call outc
    P " + COM"
    mov al, [comdigit]
    call outc
    P " via "
    cmp byte [src], 0
    jne .s
    P "(no source)"
    jmp .e
.s:
    mov si, src
    call outs
.e:
    call nl
    ret

out2:                           ; AL 0..99 with leading zero
    push ax
    xor ah, ah
    cmp al, 10
    jae .n
    push ax
    mov al, '0'
    call outc
    pop ax
.n:
    call outdec
    pop ax
    ret

show_bda:
    mov si, sTitleBios
    call section_title
    push es
    push 40h
    pop es
    xor bx, bx
.c:
    P "  COM"
    mov al, bl
    add al, '1'
    call outc
    P " "
    mov di, bx
    shl di, 1
    mov ax, [es:di]
    call portornone
    inc bx
    cmp bx, 4
    jb .c
    call nl
    xor bx, bx
.l:
    P "  LPT"
    mov al, bl
    add al, '1'
    call outc
    P " "
    mov di, bx
    shl di, 1
    mov ax, [es:di+8]
    call portornone
    inc bx
    cmp bx, 3
    jb .l
    call nl
    pop es
    ret

portornone:
    or ax, ax
    jnz .p
    P "-    "
    ret
.p:
    call outport
    P " "
    ret

bda_word:                       ; BX = offset in 40h:0 -> AX
    push es
    push 40h
    pop es
    mov ax, [es:bx]
    pop es
    ret

; =====================================================================
; serial ports
; =====================================================================
serial_section:
    mov si, sTitleSerial
    call section_title
    xor bx, bx
.l:
    mov [uidx], bl
    push bx
    shl bx, 1
    mov ax, [uartbases+bx]
    mov [ubase], ax
    call uart_test
    pop bx
    inc bx
    cmp bx, 4
    jb .l
    ; panel: row 1 = UART at 3F8h or 3E8h, row 2 = UART at 2F8h or 2E8h
    mov byte [prowsel], 1
    xor bx, bx
    cmp byte [u_type+0], 0
    jne .a
    mov bx, 2
    cmp byte [u_type+2], 0
    jne .a
    xor bx, bx
.a:
    call panel_uart_idx
    mov byte [prowsel], 2
    mov bx, 1
    cmp byte [u_type+1], 0
    jne .b
    mov bx, 3
    cmp byte [u_type+3], 0
    jne .b
    mov bx, 1
.b:
    call panel_uart_idx
    ret

uart_test:
    P "  "
    mov ax, [ubase]
    call outport
    ; BIOS name
    xor bx, bx
.bn:
    push bx
    shl bx, 1
    call bda_word
    pop bx
    cmp ax, [ubase]
    je .bf
    inc bx
    cmp bx, 4
    jb .bn
    P " (not in BIOS table)"
    jmp .bd
.bf:
    P " COM"
    mov al, bl
    add al, '1'
    call outc
.bd:
    ; save
    UIN 3
    and al, 7Fh
    mov [sLCR], al
    or al, 80h
    UOUT 3, al
    UIN 0
    mov [sDLL], al
    UIN 1
    mov [sDLM], al
    UOUT 3, [sLCR]
    UIN 1
    mov [sIER], al
    UIN 4
    mov [sMCR], al
    UIN 2
    mov [sIIR], al
    UIN 7
    mov [sSCR], al
    ; presence: loopback, MSR follows MCR
    UOUT 4, 10h
    UIN 6
    and al, 0F0h
    jnz .absent
    UOUT 4, 1Fh
    UIN 6
    and al, 0F0h
    cmp al, 0F0h
    je .present
.absent:
    UOUT 4, [sMCR]
    P ": no UART", 13, 10
    mov byte [utype], 0
    jmp store_uart
.present:
    UOUT 1, 0
    ; type
    mov byte [utype], 1          ; 8250
    UOUT 7, 55h
    UIN 7
    cmp al, 55h
    jne .typed
    UOUT 7, 0AAh
    UIN 7
    cmp al, 0AAh
    jne .typed
    mov byte [utype], 2          ; 16450
    UOUT 3, 83h
    UOUT 2, 0E7h
    UOUT 3, 03h
    UIN 2
    mov ah, al
    and al, 0C0h
    cmp al, 80h
    jne .t1
    mov byte [utype], 3          ; 16550 (FIFO bug)
    jmp .typed
.t1:
    cmp al, 0C0h
    jne .typed
    mov byte [utype], 4          ; 16550A
    test ah, 20h
    jz .typed
    mov byte [utype], 5          ; 16750
.typed:
    UOUT 2, 0
    ; address decoding: does the UART answer at base+400h too (10-bit decode)?
    mov byte [ualias], 0
    cmp byte [utype], 2
    jb .na
    UOUT 7, 5Ah
    mov dx, [ubase]
    add dx, 407h
    in al, dx
    cmp al, 5Ah
    jne .na
    UOUT 7, 0A5h
    mov dx, [ubase]
    add dx, 407h
    in al, dx
    cmp al, 0A5h
    jne .na
    mov byte [ualias], 1
.na:
    ; modem lines in loopback
    mov byte [mslbad], 0
    xor bx, bx
.ml:
    mov al, [mcrbits+bx]
    or al, 10h
    UOUT 4, al
    mov cx, 5
    call udelay
    UIN 6
    and al, 0F0h
    cmp al, [msrbits+bx]
    je .mok
    mov byte [mslbad], 1
.mok:
    inc bx
    cmp bx, 4
    jb .ml
    ; FIFO depth (loopback, 115200)
    UOUT 4, 10h
    mov ax, 1
    call set_div
    mov al, 0
    cmp byte [utype], 4
    jb .nf
    mov al, 0C7h
    cmp byte [utype], 5
    jne .nf
    UOUT 3, 83h
    mov al, 0E7h
.nf:
    UOUT 2, al
    UOUT 3, 03h
    call udrain
    mov cx, 20
    cmp byte [utype], 5
    jne .fs
    mov cx, 80
.fs:
    xor bl, bl
.s:
    push cx
    mov cx, 0FFFFh
.w:
    UIN 5
    test al, 20h
    jnz .t
    loop .w
.t:
    UOUT 0, bl
    inc bl
    pop cx
    loop .s
    mov cx, 0FFFFh
.te:
    UIN 5
    test al, 40h
    jnz .tw
    loop .te
.tw:
    mov cx, 400
    call udelay
    xor cx, cx
.r:
    UIN 5
    test al, 1
    jz .rd
    UIN 0
    inc cx
    cmp cx, 200
    jb .r
.rd:
    mov [fdepth], cx
    UOUT 2, 0
    ; loopback data at three speeds
    mov ax, 1
    call loop_test
    mov [lb115], ax
    mov ax, 2
    call loop_test
    mov [lb57], ax
    mov ax, 12
    call loop_test
    mov [lb96], ax
    ; IRQ line
    call irq_detect
    ; restore
    UOUT 3, 80h
    UOUT 0, [sDLL]
    UOUT 1, [sDLM]
    UOUT 3, [sLCR]
    UOUT 4, [sMCR]
    mov al, 0
    test byte [sIIR], 0C0h
    jz .rf
    mov al, 0C1h
.rf:
    UOUT 2, al
    UOUT 7, [sSCR]
    call udrain
    UIN 6
    UIN 2
    UOUT 1, [sIER]
    ; report
    P ": "
    mov bl, [utype]
    xor bh, bh
    shl bx, 1
    mov si, [utypenames+bx]
    call outs
    P ", receive buffer "
    mov ax, [fdepth]
    call outdec
    cmp ax, 1
    jne .bp
    P " byte (no FIFO)"
    jmp .bq
.bp:
    P " bytes"
.bq:
    P ", IRQ "
    mov ax, [irqbits]
    or ax, ax
    jnz .iq
    P "none seen (jumper off?)"
    jmp .iqd
.iq:
    call outbits
.iqd:
    call nl
    P "         address decode: "
    cmp byte [ualias], 0
    je .dc
    P "10-bit (also answers at +400h)"
    jmp .dd
.dc:
    P "more than 10 bits (or not testable)"
.dd:
    call nl
    P "         loopback 115200: "
    mov ax, [lb115]
    call okerr
    P "  57600: "
    mov ax, [lb57]
    call okerr
    P "  9600: "
    mov ax, [lb96]
    call okerr
    P "  modem lines: "
    xor ax, ax
    mov al, [mslbad]
    call okerr
    call nl
    ; fall through

store_uart:
    mov bl, [uidx]
    xor bh, bh
    mov al, [utype]
    mov [u_type+bx], al
    mov al, [ualias]
    mov [u_alias+bx], al
    mov ax, [lb115]
    or ax, [lb57]
    or ax, [lb96]
    or al, [mslbad]
    or al, ah
    mov [u_lbad+bx], al
    shl bx, 1
    mov ax, [fdepth]
    mov [u_fifo+bx], ax
    mov ax, [irqbits]
    mov [u_irq+bx], ax
    ret

panel_uart_idx:                 ; BX = UART index, [prowsel] = panel row
    mov al, [prowsel]
    mov ah, 1
    mov cx, 44
    call pclear
    mov byte [pattr], LBL
    push bx
    shl bx, 1
    mov si, [uartnames+bx]
    call outs
    mov ax, [uartbases+bx]
    pop bx
    cmp byte [u_type+bx], 0
    jne .p
    PCOL 6, BAD
    P "DISABLED"
    jmp .e
.p:
    PCOL 6, VAL
    call outport
    PCOL 11, LBL
    P "IRQ"
    PCOL 15, GOOD
    push bx
    shl bx, 1
    mov ax, [u_irq+bx]
    pop bx
    call plowbit
    mov al, [u_type+bx]
    push bx
    mov bl, al
    xor bh, bh
    mov al, [chipattr+bx]
    mov [pattr], al
    mov byte [pcol], 18
    shl bx, 1
    mov si, [chipshort+bx]
    call outs
    pop bx
    PCOL 26, LBL
    P "FIFO"
    PCOL 31, VAL
    push bx
    shl bx, 1
    mov ax, [u_fifo+bx]
    pop bx
    cmp ax, 1
    ja .ff
    P "none"
    jmp .lp
.ff:
    mov byte [pattr], GOOD
    call outdec
    P " B"
.lp:
    PCOL 37, LBL
    P "loop"
    PCOL 42, GOOD
    cmp byte [u_lbad+bx], 0
    je .lok
    mov byte [pattr], BAD
    P "err"
    jmp .e
.lok:
    P "ok"
.e:
    PEND
    ret

okerr:                          ; AX = errors
    or ax, ax
    jnz .e
    P "ok"
    ret
.e:
    call outdec
    P " errors"
    ret

set_div:                        ; AX = divisor, sets 8N1
    push ax
    UOUT 3, 80h
    pop ax
    push ax
    UOUT 0, al
    pop ax
    mov al, ah
    UOUT 1, al
    UOUT 3, 03h
    ret

udrain:
    mov cx, 64
.l:
    UIN 5
    test al, 1
    jz .r
    UIN 0
    loop .l
.r:
    UIN 5
    ret

loop_test:                      ; AX = divisor -> AX = errors (64 bytes, loopback)
    call set_div
    UOUT 4, 10h
    call udrain
    xor si, si
    xor bx, bx
.l:
    mov cx, 0FFFFh
.w:
    UIN 5
    test al, 20h
    jnz .t
    loop .w
.t:
    mov al, bl
    mov ah, 37
    mul ah
    add al, 5
    mov bh, al
    UOUT 0, bh
    mov cx, 0FFFFh
.rw:
    UIN 5
    test al, 1
    jnz .got
    loop .rw
    inc si
    jmp .n
.got:
    test al, 1Eh
    jz .ok1
    inc si
.ok1:
    UIN 0
    cmp al, bh
    je .n
    inc si
.n:
    inc bl
    cmp bl, 64
    jb .l
    mov ax, si
    ret

read_irr:                       ; BX = IRR slave:master
    mov al, 0Ah
    out 20h, al
    in al, 20h
    mov bl, al
    mov al, 0Ah
    out 0A0h, al
    in al, 0A0h
    mov bh, al
    ret

irq_detect:
    UOUT 4, 0Bh                 ; DTR RTS OUT2, normal mode
    UOUT 1, 0
    UIN 2
    UIN 5
    UIN 6
    UIN 0
    UIN 2
    mov word [irqbits], 0FFFFh
    mov byte [tmpflag], 3
.again:
    cli
    in al, 21h
    mov [pm1], al
    in al, 0A1h
    mov [pm2], al
    mov al, 0FFh
    out 21h, al
    out 0A1h, al
    call read_irr
    mov [irr0], bx
    UOUT 1, 02h                 ; THR empty interrupt
    mov cx, 30
    call udelay
    call read_irr
    mov [irr1], bx
    UOUT 1, 0
    UIN 2
    mov cx, 30
    call udelay
    call read_irr
    mov [irr2], bx
    mov al, [pm1]
    out 21h, al
    mov al, [pm2]
    out 0A1h, al
    sti
    mov ax, [irr0]
    not ax
    and ax, [irr1]
    mov bx, [irr2]
    not bx
    and ax, bx
    and ax, 0FFFAh              ; not IRQ0 (timer) or IRQ2 (cascade)
    and [irqbits], ax
    mov cx, 2
    call wait_ticks
    dec byte [tmpflag]
    jnz .again
    ret

; =====================================================================
; parallel ports (scan 3BCh, 378h, 278h)
; =====================================================================
lpt_section:
    mov si, sTitleLpt
    call section_title
    mov byte [lptfound], 0
    mov word [lptfirst], 0
    mov word [lptextra], 0
    xor bx, bx
.l:
    push bx
    shl bx, 1
    mov ax, [lptbases+bx]
    mov [pbase], ax
    P "  "
    call outport
    call lpt_present
    jnc .yes
    P ": nothing", 13, 10
    jmp .nx
.yes:
    call lpt_biosname
    P ": "
    call lpt_test
    inc byte [lptfound]
    cmp word [lptfirst], 0
    jne .x
    mov ax, [pbase]
    mov [lptfirst], ax
    mov al, [pecp]
    mov [lpt1ecp], al
    mov al, [pbidir]
    mov [lpt1bid], al
    mov al, [plptn]
    mov [lpt1n], al
    jmp .nx
.x:
    mov ax, [pbase]
    mov [lptextra], ax
.nx:
    pop bx
    inc bx
    cmp bx, 3
    jb .l
    P "  (an LPT IRQ cannot be seen without a loopback plug; usually 7 for 378h, 5 for 278h)", 13, 10
    ; panel row 3
    mov ax, 0103h
    mov cx, 44
    call pclear
    mov byte [pattr], LBL
    P "LPT"
    cmp byte [lptfound], 0
    jne .p
    PCOL 6, BAD
    P "DISABLED"
    PEND
    ret
.p:
    mov al, [lpt1n]
    add al, '0'
    cmp al, '0'
    jne .pn
    mov al, '?'
.pn:
    call outc
    PCOL 6, VAL
    mov ax, [lptfirst]
    call outport
    PCOL 11, LBL
    P "mode"
    PCOL 16, GOOD
    cmp byte [lpt1ecp], 0
    je .a
    P "ECP"
    jmp .e
.a:
    cmp byte [lpt1bid], 0
    je .b
    P "bidirectional"
    jmp .e
.b:
    mov byte [pattr], VAL
    P "SPP, output only"
.e:
    cmp byte [lpt1n], 0
    jne .e2
    PCOL 33, BAD
    P "no BIOS"
.e2:
    cmp word [lptextra], 0
    je .e3
    PCOL 41, VAL
    P "+"
    mov ax, [lptextra]
    call outport
.e3:
    PEND
    ret

lpt_present:                    ; [pbase]: data port latches 55h/AAh? CF=1 if not
    mov dx, [pbase]
    in al, dx
    mov [sdat], al
    add dx, 2
    in al, dx
    mov [sctl], al
    and al, 0DFh
    out dx, al
    mov dx, [pbase]
    mov al, 55h
    out dx, al
    mov cx, 3
    call udelay
    in al, dx
    mov ah, al
    mov al, 0AAh
    out dx, al
    mov cx, 3
    call udelay
    in al, dx
    mov bx, ax
    mov al, [sdat]
    out dx, al
    add dx, 2
    mov al, [sctl]
    out dx, al
    cmp bx, 55AAh
    je .y
    stc
    ret
.y:
    clc
    ret

lpt_biosname:                   ; prints " LPTn" or " (not in BIOS table)"; [plptn]
    xor bx, bx
.l:
    push bx
    shl bx, 1
    add bx, 8
    call bda_word
    pop bx
    cmp ax, [pbase]
    je .f
    inc bx
    cmp bx, 3
    jb .l
    mov byte [plptn], 0
    P " (not in BIOS table)"
    ret
.f:
    inc bl
    mov [plptn], bl
    P " LPT"
    mov al, bl
    add al, '0'
    jmp outc

lpt_test:
    mov dx, [pbase]
    in al, dx
    mov [sdat], al
    add dx, 2
    in al, dx
    mov [sctl], al
    or al, 20h
    out dx, al
    mov dx, [pbase]
    mov al, 55h
    out dx, al
    mov cx, 10
    call udelay
    in al, dx
    mov ah, al
    mov al, 0AAh
    out dx, al
    mov cx, 10
    call udelay
    in al, dx
    mov byte [pbidir], 1
    cmp ax, 55AAh
    jne .bd
    mov byte [pbidir], 0
.bd:
    mov dx, [pbase]
    add dx, 2
    mov al, [sctl]
    out dx, al
    mov dx, [pbase]
    mov al, [sdat]
    out dx, al
    ; ECP
    mov byte [pecp], 0
    cmp word [pbase], 3BCh
    je .noecp
    mov dx, [pbase]
    add dx, 2
    in al, dx
    mov ah, al
    add dx, 400h
    in al, dx
    cmp al, 0FFh
    je .noecp
    cmp al, ah
    je .noecp
    mov [secr], al
    and al, 3
    cmp al, 1
    jne .noecp
    mov al, 34h
    out dx, al
    in al, dx
    mov ah, al
    mov al, [secr]
    out dx, al
    cmp ah, 35h
    jne .noecp
    mov byte [pecp], 1
.noecp:
    cmp byte [pecp], 0
    je .ne
    P "ECP (extended capabilities port)", 13, 10
    ret
.ne:
    cmp byte [pbidir], 0
    je .spp
    P "bidirectional (PS/2 type)", 13, 10
    ret
.spp:
    P "SPP, output only (link uses nibble mode)", 13, 10
    ret

; =====================================================================
; floppy controller (3F0h, 370h), IRQ by a controller reset
; =====================================================================
fdc_wr:                         ; AL -> FIFO; CF=1 timeout
    push cx
    push ax
    mov dx, [fbase]
    add dx, 4
    mov cx, 0FFFFh
.w:
    in al, dx
    and al, 0C0h
    cmp al, 80h
    je .s
    loop .w
    pop ax
    pop cx
    stc
    ret
.s:
    pop ax
    inc dx
    out dx, al
    pop cx
    clc
    ret

fdc_rd:                         ; FIFO -> AL; CF=1 timeout
    push cx
    mov dx, [fbase]
    add dx, 4
    mov cx, 0FFFFh
.w:
    in al, dx
    and al, 0C0h
    cmp al, 0C0h
    je .r
    loop .w
    pop cx
    stc
    ret
.r:
    inc dx
    in al, dx
    pop cx
    clc
    ret

irq_mask_open:                  ; only timer and keyboard stay open
    cli
    in al, 21h
    mov [pm1], al
    in al, 0A1h
    mov [pm2], al
    mov al, 0FCh
    out 21h, al
    mov al, 0FFh
    out 0A1h, al
    sti
    ret

irq_mask_close:
    cli
    mov al, [pm1]
    out 21h, al
    mov al, [pm2]
    out 0A1h, al
    sti
    ret

new_irq_bits:                   ; BX = IRR now -> AX = lines that came up since [irr0]
    mov ax, [irr0]
    not ax
    and ax, bx
    and ax, 0FFF8h              ; not timer, keyboard, cascade
    ret

fdc_irq:                        ; reset the controller, see which IRQ line rises -> [fdcirqv]
    call irq_mask_open
    call read_irr
    mov [irr0], bx
    mov dx, [fbase]
    add dx, 2                   ; DOR
    mov al, 08h                 ; reset, IRQ/DMA enabled, motors off
    out dx, al
    mov cx, 20
    call udelay
    mov al, 0Ch
    out dx, al
    call getticks
    mov si, ax
.w:
    call read_irr
    call new_irq_bits
    or ax, ax
    jnz .g
    call getticks
    sub ax, si
    cmp ax, 3
    jb .w
.g:
    mov [fdcirqv], ax
    mov cx, 4
.s:
    mov al, 08h                 ; SENSE INTERRUPT STATUS, once per drive
    call fdc_wr
    jc .n
    call fdc_rd
    jc .n
    cmp al, 80h
    je .n
    call fdc_rd
.n:
    loop .s
    call irq_mask_close
    push es
    push 40h
    pop es
    mov byte [es:3Eh], 0        ; BIOS: recalibrate before the next access
    and byte [es:3Fh], 0F0h     ; BIOS: motors are off
    pop es
    ret

fdc_section:
    mov si, sTitleFdc
    call section_title
    mov word [fdcfirst], 0
    mov word [fdcextra], 0
    mov word [fdcirqv], 0
    mov byte [fdctype], 0
    xor bx, bx
.l:
    push bx
    shl bx, 1
    mov ax, [fdcbases+bx]
    mov [fbase], ax
    P "  "
    call outport
    P ": "
    mov dx, [fbase]
    add dx, 4
    in al, dx
    cmp al, 0FFh
    jne .some
    P "nothing", 13, 10
    jmp .nx
.some:
    mov al, 10h                 ; VERSION
    call fdc_wr
    jc .to
    call fdc_rd
    jc .to
    mov [fver], al
    mov bl, 1
    cmp al, 90h
    jne .v1
    P "enhanced controller (82077 / 37C65 class, VERSION = 90h)"
    jmp .vd
.v1:
    mov bl, 2
    cmp al, 80h
    jne .v2
    P "uPD765A / 8272A class (no VERSION command)"
    jmp .vd
.v2:
    mov bl, 3
    P "answered VERSION with "
    mov al, [fver]
    call outhex8
    P "h"
    jmp .vd
.to:
    mov bl, 4
    P "present, but does not answer (timeout)"
.vd:
    cmp word [fdcfirst], 0
    jne .ex
    mov ax, [fbase]
    mov [fdcfirst], ax
    mov [fdctype], bl
    cmp bl, 4
    je .nl
    call fdc_irq
    P ", IRQ "
    mov ax, [fdcirqv]
    or ax, ax
    jnz .iq
    P "none seen"
    jmp .nl
.iq:
    call outbits
    jmp .nl
.ex:
    mov ax, [fbase]
    mov [fdcextra], ax
.nl:
    call nl
.nx:
    pop bx
    inc bx
    cmp bx, 2
    jb .l
    ; panel row 4
    mov ax, 0104h
    mov cx, 44
    call pclear
    mov byte [pattr], LBL
    P "FDC"
    cmp word [fdcfirst], 0
    jne .p
    PCOL 6, BAD
    P "DISABLED"
    PEND
    ret
.p:
    PCOL 6, VAL
    mov ax, [fdcfirst]
    call outport
    PCOL 11, LBL
    P "IRQ"
    PCOL 15, GOOD
    mov ax, [fdcirqv]
    call plowbit
    PCOL 18, GOOD
    mov al, [fdctype]
    cmp al, 1
    jne .t2
    P "82077 class"
    jmp .te
.t2:
    mov byte [pattr], VAL
    cmp al, 2
    jne .t3
    P "765A class"
    jmp .te
.t3:
    cmp al, 3
    jne .t4
    P "version "
    mov al, [fver]
    call outhex8
    P "h"
    jmp .te
.t4:
    mov byte [pattr], BAD
    P "no answer"
.te:
    cmp word [fdcextra], 0
    je .tx
    PCOL 41, VAL
    P "+"
    mov ax, [fdcextra]
    call outport
.tx:
    PEND
    ret

; AX = IRQ bits -> lowest IRQ number on the panel (green), "-" (red) if none
plowbit:
    or ax, ax
    jnz .b
    mov byte [pattr], BAD
    mov al, '-'
    jmp outc
.b:
    call lowbit
    jmp outdec

lowbit:                         ; AX = bits -> AX = number of the lowest set bit
    push bx
    xor bx, bx
.f:
    test ax, 1
    jnz .d
    shr ax, 1
    inc bx
    cmp bx, 16
    jb .f
.d:
    mov ax, bx
    pop bx
    ret

outbits:                        ; AX = IRQ bits -> "14" or "3+4"
    pusha
    mov dx, ax
    xor bx, bx
    mov cx, 16
    mov byte [tmpflag], 0
.ib:
    test dx, 1
    jz .in
    cmp byte [tmpflag], 0
    je .if
    mov al, '+'
    call outc
.if:
    mov byte [tmpflag], 1
    mov ax, bx
    call outdec
.in:
    shr dx, 1
    inc bx
    loop .ib
    popa
    ret

; =====================================================================
; game port
; =====================================================================
game_section:
    mov si, sTitleGame
    call section_title
    mov dx, 201h
    in al, dx
    mov [g0], al
    out dx, al
    mov cx, 5
    call udelay
    in al, dx
    mov [g1], al
    mov cx, 3000
    call udelay
    in al, dx
    mov [g2], al
    P "  201h: "
    mov al, [g0]
    call outhex8
    P "h, after the trigger "
    mov al, [g1]
    call outhex8
    P "h, 3 ms later "
    mov al, [g2]
    call outhex8
    P "h: "
    mov byte [gstate], 0
    mov al, [g0]
    and al, [g1]
    and al, [g2]
    cmp al, 0FFh
    jne .x
    P "only FFh - no game port, or one with nothing plugged in (cannot tell)", 13, 10
    jmp .p
.x:
    mov al, [g1]
    and al, 0Fh
    jz .u
    mov ah, [g0]
    and ah, 0Fh
    cmp ah, al
    jne .pr
    mov ah, [g2]
    and ah, 0Fh
    cmp ah, al
    je .u
.pr:
    mov byte [gstate], 1
    mov al, [g2]
    and al, 0Fh
    mov ah, [g1]
    and ah, 0Fh
    cmp al, ah
    je .pp
    mov byte [gstate], 2
    P "game port present, joystick connected", 13, 10
    jmp .p
.pp:
    P "game port present (axis timers respond)", 13, 10
    jmp .p
.u:
    mov byte [gstate], 3
    P "unclear", 13, 10
.p:
    mov ax, 2E04h
    mov cx, 33
    call pclear
    mov byte [pattr], LBL
    P "game"
    PCOL 51, VAL
    mov al, [gstate]
    cmp al, 0
    jne .g1
    P "? (no joystick to test)"
    jmp .ge
.g1:
    mov byte [pattr], GOOD
    cmp al, 1
    jne .g2
    P "present"
    jmp .ge
.g2:
    cmp al, 2
    jne .g3
    P "present, joystick"
    jmp .ge
.g3:
    mov byte [pattr], VAL
    P "unclear"
.ge:
    PEND
    ret

; =====================================================================
; IDE (1F0h/3F6h, 170h/376h, 1E8h/3EEh, 168h/36Eh)
; =====================================================================
ide_wait_bsy:                   ; poll [ipoll] until BSY = 0, CX ticks; [idest]; CF=1 timeout
    push bx
    call getticks
    mov bx, ax
.l:
    mov dx, [ipoll]
    in al, dx
    mov [idest], al
    test al, 80h
    jz .ok
    call getticks
    sub ax, bx
    cmp ax, cx
    jb .l
    pop bx
    stc
    ret
.ok:
    pop bx
    clc
    ret

ide_ident:                      ; [ibase] [ictrl] [idsel] -> idbuf, [ideirq]; CF=1 none ([iderr])
    mov byte [iderr], 1
    mov word [ideirq], 0
    mov dx, [ibase]
    add dx, 6
    mov al, [idsel]
    out dx, al
    mov cx, 10
    call udelay
    mov dx, [ictrl]
    cmp byte [ictrlbad], 0
    je .a
    mov dx, [ibase]
    add dx, 7
.a:
    mov [ipoll], dx
    in al, dx
    cmp al, 0FFh
    je .none
    cmp al, 7Fh
    je .none
    or al, al
    jz .none
    mov cx, 18
    call ide_wait_bsy
    jc .none
    test byte [idest], 40h      ; drive ready
    jz .none
    call irq_mask_open
    call read_irr
    mov [irr0], bx
    mov dx, [ictrl]
    mov al, 0                   ; interrupts on (nIEN = 0)
    out dx, al
    mov dx, [ibase]
    add dx, 7
    mov al, 0ECh                ; IDENTIFY
    out dx, al
    mov cx, 5
    call udelay
    mov cx, 36
    call ide_wait_bsy
    jc .to
    test byte [idest], 08h
    jz .ab
    mov cx, 20
    call udelay
    call read_irr               ; the drive holds its IRQ line until the status is read
    call new_irq_bits
    mov [ideirq], ax
    mov dx, [ibase]
    mov di, idbuf
    mov cx, 256
    rep insw
    mov dx, [ibase]
    add dx, 7
    in al, dx
    call irq_mask_close
    clc
    ret
.to:
    mov byte [iderr], 2
    jmp .f
.ab:
    mov byte [iderr], 3
.f:
    mov dx, [ibase]
    add dx, 7
    in al, dx
    call irq_mask_close
.none:
    stc
    ret

ide_section:
    mov si, sTitleIde
    call section_title
    mov word [idefirst], 0
    mov word [ideextra], 0
    xor bx, bx
.ch:
    mov [ichan], bl
    push bx
    shl bx, 1
    mov ax, [idebases+bx]
    mov [ibase], ax
    mov ax, [idectrls+bx]
    mov [ictrl], ax
    mov word [ide_irqs+bx], 0
    call ide_channel
    pop bx
    inc bx
    cmp bx, 4
    jb .ch
    cmp word [idefirst], 0
    jne .r
    mov ax, 0105h
    mov cx, 78
    call pclear
    mov byte [pattr], LBL
    P "IDE"
    PCOL 6, BAD
    P "DISABLED (or no drive)"
    PEND
.r:
    ret

ide_channel:
    P "  "
    mov ax, [ibase]
    call outport
    P "-"
    mov ax, [ibase]
    add ax, 7
    call outport
    P " + "
    mov ax, [ictrl]
    call outport
    P ": "
    mov dx, [ibase]
    add dx, 7
    in al, dx
    mov [ist], al
    mov dx, [ictrl]
    in al, dx
    mov [ialt], al
    cmp byte [ist], 0FFh
    jne .some
    cmp byte [ialt], 0FFh
    jne .some
    P "nothing", 13, 10
    ret
.some:
    mov al, [ist]
    test al, 0C0h               ; neither BSY nor RDY: not an IDE status
    jnz .ide
    cmp byte [ialt], 0FFh
    jne .ide
    P "no IDE (reads "
    mov al, [ist]
    call outhex8
    P "h - not an IDE status, another card?)", 13, 10
    ret
.ide:
    P "status "
    mov al, [ist]
    call outhex8
    P "h, control port "
    mov byte [ictrlbad], 0
    mov al, [ialt]
    cmp al, [ist]
    je .cok
    mov byte [ictrlbad], 1
    P "does NOT answer (reads "
    mov al, [ialt]
    call outhex8
    P "h)"
    jmp .cd
.cok:
    P "answers"
.cd:
    call nl
    mov byte [idsel], 0A0h
    call ide_dev
    mov byte [idsel], 0B0h
    call ide_dev
    mov dx, [ibase]
    add dx, 6
    mov al, 0A0h
    out dx, al
    ret

ide_dev:
    P "    "
    cmp byte [idsel], 0A0h
    jne .s
    P "master: "
    jmp .i
.s:
    P "slave:  "
.i:
    call ide_ident
    jnc .found
    mov al, [iderr]
    cmp al, 2
    jne .e3
    P "timeout after IDENTIFY", 13, 10
    ret
.e3:
    cmp al, 3
    jne .e1
    P "answers, but not to IDENTIFY (ATAPI?)", 13, 10
    ret
.e1:
    P "none", 13, 10
    ret
.found:
    call ide_report
    mov bl, [ichan]
    xor bh, bh
    shl bx, 1
    mov ax, [ideirq]
    or [ide_irqs+bx], ax
    cmp word [idefirst], 0
    jne .x
    mov ax, [ibase]
    mov [idefirst], ax
    call panel_ide
    ret
.x:
    mov ax, [ibase]
    cmp ax, [idefirst]
    je .r
    cmp word [ideextra], 0
    jne .r
    mov [ideextra], ax
    mov ax, 4A05h               ; row 5, column 74
    mov cx, 6
    call pclear
    mov byte [pattr], VAL
    P "+"
    mov ax, [ideextra]
    call outport
    PEND
.r:
    ret

idstr:                          ; SI = word offset in idbuf, CX = words; print swapped, trimmed
    shl si, 1
    add si, idbuf
    mov di, tok
.c:
    mov al, [si+1]
    mov [di], al
    mov al, [si]
    mov [di+1], al
    add si, 2
    add di, 2
    loop .c
    mov byte [di], 0
.t:
    cmp di, tok
    je .p
    cmp byte [di-1], ' '
    ja .p
    dec di
    mov byte [di], 0
    jmp .t
.p:
    mov si, tok
.sk:
    cmp byte [si], ' '
    jne .o
    inc si
    jmp .sk
.o:
    jmp outs

ide_report:
    mov si, 27
    mov cx, 20
    call idstr
    P ", firmware "
    mov si, 23
    mov cx, 4
    call idstr
    call nl
    P "      "
    call ide_mb
    call outdec
    P " MB, CHS "
    mov ax, [idbuf+2]
    call outdec
    P "/"
    mov ax, [idbuf+6]
    call outdec
    P "/"
    mov ax, [idbuf+12]
    call outdec
    P ", buffer "
    mov ax, [idbuf+42]
    shr ax, 1
    call outdec
    P " KB, multiple "
    mov al, [idbuf+94]
    xor ah, ah
    call outdec
    P ", PIO mode "
    mov al, [idbuf+103]
    xor ah, ah
    call outdec
    call nl
    P "      IORDY: "
    mov ax, [idbuf+98]
    test ax, 0800h
    call yesno
    P ", LBA: "
    test ax, 0200h
    call yesno
    P ", DMA: "
    test ax, 0100h
    call yesno
    P ", IRQ: "
    mov ax, [ideirq]
    or ax, ax
    jnz .iq
    cmp byte [ictrlbad], 0
    je .in
    P "not measurable (control port missing)"
    jmp .id
.in:
    P "none seen (IRQ jumper off?)"
    jmp .id
.iq:
    call outbits
.id:
    call nl
    ret

panel_ide:                      ; rows 5 and 6
    mov ax, 0105h
    mov cx, 78
    call pclear
    mov byte [pattr], LBL
    P "IDE"
    PCOL 6, VAL
    mov ax, [ibase]
    call outport
    P "/"
    cmp byte [ictrlbad], 0
    je .c
    mov byte [pattr], BAD
    P "---"
    jmp .c2
.c:
    mov ax, [ictrl]
    call outport
.c2:
    PCOL 16, LBL
    P "IRQ"
    PCOL 20, GOOD
    mov ax, [ideirq]
    call plowbit
    PCOL 24, VAL
    mov si, 27
    mov cx, 20
    call idstr
    mov byte [pattr], WHITE
    P "  "
    call ide_mb
    call outdec
    P " MB"
    mov ax, 0106h
    mov cx, 44
    call pclear
    PCOL 6, LBL
    P "PIO"
    PCOL 10, VAL
    mov al, [idbuf+103]
    xor ah, ah
    call outdec
    PCOL 13, LBL
    P "IORDY"
    PCOL 19, VAL
    mov ax, [idbuf+98]
    test ax, 0800h
    call yesno
    PCOL 23, LBL
    P "buffer"
    PCOL 30, VAL
    mov ax, [idbuf+42]
    shr ax, 1
    call outdec
    P " KB"
    PCOL 36, LBL
    P "mult"
    PCOL 41, VAL
    mov al, [idbuf+94]
    xor ah, ah
    call outdec
    PEND
    ret

ide_mb:                         ; AX = LBA size in MB
    push cx
    push dx
    mov ax, [idbuf+120]
    mov dx, [idbuf+122]
    mov cx, 11
.sh:
    shr dx, 1
    rcr ax, 1
    loop .sh
    pop dx
    pop cx
    ret

yesno:                          ; ZF=1 -> no
    jz .n
    P "yes"
    ret
.n:
    P "no"
    ret

; =====================================================================
; IRQ map and conflicts
; =====================================================================
add_irq:                        ; AX = IRQ bits, SI = owner name
    push bx
    xor bx, bx
.l:
    test ax, 1
    jz .n
    inc byte [irqcnt+bx]
    push bx
    shl bx, 1
    cmp word [irqn1+bx], 0
    jne .two
    mov [irqn1+bx], si
    jmp .d
.two:
    mov [irqn2+bx], si
.d:
    pop bx
.n:
    shr ax, 1
    inc bx
    cmp bx, 16
    jb .l
    pop bx
    ret

irqmap_section:
    mov si, sTitleIrq
    call section_title
    xor ax, ax
    mov di, irqcnt
    mov cx, 16 + 32 + 32
    rep stosb
    mov byte [irqconf], 0
    xor bx, bx
.u:
    cmp byte [u_type+bx], 0
    je .un
    push bx
    shl bx, 1
    mov ax, [u_irq+bx]
    mov si, [uartnames+bx]
    call add_irq
    pop bx
.un:
    inc bx
    cmp bx, 4
    jb .u
    mov ax, [fdcirqv]
    mov si, sNameFdc
    call add_irq
    xor bx, bx
.i:
    push bx
    shl bx, 1
    mov ax, [ide_irqs+bx]
    mov si, [idenames+bx]
    call add_irq
    pop bx
    inc bx
    cmp bx, 4
    jb .i
    ; sound card from BLASTER=
    mov si, sBlasterKey
    call get_env
    jc .nb
    mov si, envval
.bl:
    lodsb
    or al, al
    jz .nb
    and al, 0DFh
    cmp al, 'I'
    jne .bl
    cmp si, envval + 1
    je .bi
    cmp byte [si-2], ' '
    jne .bl
.bi:
    call getnum
    cmp ax, 15
    ja .nb
    mov cx, ax
    mov ax, 1
    shl ax, cl
    mov si, sNameSound
    call add_irq
.nb:
    ; print
    xor bx, bx
    mov byte [tmpflag2], 0
.p:
    cmp byte [irqcnt+bx], 0
    je .pn
    mov byte [tmpflag2], 1
    cmp byte [irqcnt+bx], 1
    je .p1
    mov byte [irqconf], 1
    call flushline
    mov byte [lattr], 0Ch
.p1:
    P "  IRQ "
    mov ax, bx
    call outdec
    P ": "
    push bx
    shl bx, 1
    mov si, [irqn1+bx]
    call outs
    cmp word [irqn2+bx], 0
    je .p2
    P " and "
    mov si, [irqn2+bx]
    call outs
    P " - CONFLICT"
.p2:
    pop bx
    call nl
.pn:
    inc bx
    cmp bx, 16
    jb .p
    cmp byte [tmpflag2], 0
    jne .pe
    P "  no IRQ line seen", 13, 10
.pe:
    P "  LPT: not measurable (see above)", 13, 10
    cmp word [lptfirst], 278h
    jne .r
    cmp byte [irqcnt+5], 0
    je .r
    P "  note: an LPT at 278h often uses IRQ 5, like the sound card - check the LPT IRQ jumper", 13, 10
.r:
    ret

get_env:                        ; SI = "KEY=" -> envval; CF=1 missing
    push es
    mov es, [2Ch]
    mov [envkey], si
    xor di, di
.l:
    cmp byte [es:di], 0
    je .no
    mov si, [envkey]
    mov bx, di
.c:
    lodsb
    or al, al
    jz .match
    cmp al, [es:bx]
    jne .skip
    inc bx
    jmp .c
.match:
    mov di, envval
    mov cx, 78
.m:
    mov al, [es:bx]
    mov [di], al
    inc bx
    inc di
    or al, al
    jz .ok
    loop .m
    mov byte [di], 0
.ok:
    pop es
    clc
    ret
.skip:
    cmp byte [es:di], 0
    je .s3
    inc di
    jmp .skip
.s3:
    inc di
    jmp .l
.no:
    pop es
    stc
    ret

; =====================================================================
; CF test question
; =====================================================================
ask_cf:
    cmp byte [optNoCF], 0
    jne .r
    cmp byte [optCF], 0
    jne .r
    cmp byte [ui], 0
    jne .ask
    mov byte [optNoCF], 1
    P "IDE write test skipped (no screen to ask on - use /IDE to run it)", 13, 10
    ret
.ask:
    call pstatus
    P "waiting for your answer"
    call pdone
    mov ax, 3706h
    mov cx, 25
    call pclear
    mov byte [pattr], WHITE
    P "Y/N?"
    PEND
    call flushline
    mov byte [lattr], 0Eh
    P "Run IDE write test? It writes "
    mov ax, [cfkb]
    call outdec
    P " KB x "
    mov ax, [cfpasses]
    call outdec
    P " to C: (Y/N) "
    call flushline
.k:
    mov ah, 0
    int 16h
    cmp al, 1Bh
    je .no
    and al, 0DFh
    cmp al, 'Y'
    je .yes
    cmp al, 'J'
    je .yes
    cmp al, 'N'
    je .no
    jmp .k
.yes:
    P "yes", 13, 10
    mov ax, 3706h
    mov cx, 25
    call pclear
    mov byte [pattr], DIM
    P "later"
    PEND
    ret
.no:
    P "no", 13, 10
    mov byte [optNoCF], 1
    mov ax, 3706h
    mov cx, 25
    call pclear
    mov byte [pattr], DIM
    P "skipped"
    PEND
.r:
    ret

; =====================================================================
; serial mouse
; =====================================================================
mouse_section:
    mov si, sTitleMouse
    call section_title
    mov bl, [mouseidx]
    xor bh, bh
    shl bx, 1
    call bda_word
    or ax, ax
    jnz .p
    P "  COM"
    mov al, [mouseidx]
    add al, '1'
    call outc
    P " is not in the BIOS table - mouse test skipped", 13, 10
    mov byte [mousedone], 0
    ret
.p:
    mov [ubase], ax
    mov byte [mousedone], 1
    P "  COM"
    mov al, [mouseidx]
    add al, '1'
    call outc
    P " "
    mov ax, [ubase]
    call outport
    P ": power off 0.5 s, DTR, RTS 0.16 s later, listen 1 s (1200 baud 7N1)", 13, 10
    ; save
    UIN 3
    and al, 7Fh
    mov [sLCR], al
    or al, 80h
    UOUT 3, al
    UIN 0
    mov [sDLL], al
    UIN 1
    mov [sDLM], al
    UOUT 3, [sLCR]
    UIN 1
    mov [sIER], al
    UIN 4
    mov [sMCR], al
    UIN 2
    mov [sIIR], al
    UOUT 1, 0
    UOUT 2, 0
    mov ax, 96
    call set_div
    UOUT 3, 02h                 ; 7N1
    mov word [mouseok], 0
    mov word [mcyc], 0
    mov word [mlastid], 0
.cyc:
    call chk_esc
    jc .stop
    inc word [mcyc]
    call pstatus
    P "serial mouse: power-up "
    mov ax, [mcyc]
    call outdec
    P " of "
    mov ax, [cycles]
    call outdec
    call pdone
    call mouse_cycle
    call panel_mouse
    mov ax, [mcyc]
    cmp ax, [cycles]
    jb .cyc
    jmp .restore
.stop:
    mov ax, [mcyc]
    mov [cycles], ax
    or ax, ax
    jnz .restore
    mov byte [mousedone], 0
    mov word [cycles], 1
.restore:
    ; restore
    UOUT 3, 80h
    UOUT 0, [sDLL]
    UOUT 1, [sDLM]
    UOUT 3, [sLCR]
    UOUT 4, [sMCR]
    mov al, 0
    test byte [sIIR], 0C0h
    jz .rf
    mov al, 0C1h
.rf:
    UOUT 2, al
    call udrain
    UIN 6
    UIN 2
    UOUT 1, [sIER]
    P "  identified on "
    mov ax, [mouseok]
    call outdec
    P " of "
    mov ax, [cycles]
    call outdec
    P " power-ups", 13, 10
    ret

panel_mouse:                    ; "mouse 7/10 ID M3" on the mouse port's row
    mov ax, [ubase]
    call row_for_base
    cmp al, 0FFh
    je .r
    mov ah, 46
    mov cx, 33
    call pclear
    mov byte [pattr], LBL
    P "mouse"
    PCOL 52, GOOD
    mov ax, [mouseok]
    cmp ax, [mcyc]
    je .c
    mov byte [pattr], BAD
.c:
    call outdec
    P "/"
    mov ax, [mcyc]
    call outdec
    cmp byte [mid], 'M'
    jne .n
    mov ax, [mid]
    mov [mlastid], ax
.n:
    cmp byte [mlastid], 'M'
    jne .e
    PCOL 59, LBL
    P "ID"
    PCOL 62, VAL
    mov al, 'M'
    call outc
    mov al, [mlastid+1]
    cmp al, 21h
    jb .e
    cmp al, 7Eh
    ja .e
    cmp al, 'M'
    je .e
    call outc
.e:
    PEND
.r:
    ret

mouse_cycle:
    UOUT 4, 0
    mov cx, 9
    call wait_ticks
    call udrain
    UOUT 4, 1
    mov cx, 3
    call wait_ticks
    call udrain
    mov byte [merr], 0
    mov word [mbytes], 0
    mov word [mid], 0
    mov word [mfirst], 0FFFFh
    UOUT 4, 3
    call getticks
    mov [mt0], ax
.l:
    UIN 5
    mov ah, al
    and al, 1Eh
    or [merr], al
    test ah, 1
    jz .nd
    UIN 0
    inc word [mbytes]
    cmp word [mbytes], 1
    jne .b2
    mov [mid], al
    call getticks
    sub ax, [mt0]
    mov [mfirst], ax
    jmp .nd
.b2:
    cmp word [mbytes], 2
    jne .nd
    mov [mid+1], al
.nd:
    call getticks
    sub ax, [mt0]
    cmp ax, 18
    jb .l
    ; report
    P "    power-up "
    mov ax, [mcyc]
    cmp ax, 10
    jae .w
    P " "
.w:
    call outdec
    P ": "
    cmp word [mbytes], 0
    jne .some
    P "silent"
    jmp .er
.some:
    cmp byte [mid], 'M'
    jne .noid
    P "ID M"
    mov al, [mid+1]
    cmp al, 0
    je .id1
    cmp al, 'M'
    je .id1
    call outch_or_hex
.id1:
    test byte [merr], 18h
    jnz .idb
    inc word [mouseok]
.idb:
    jmp .tm
.noid:
    P "no ID, first byte "
    mov al, [mid]
    call outch_or_hex
.tm:
    P " after "
    mov ax, [mfirst]
    mov bx, 55
    mul bx
    call outdec
    P " ms, "
    mov ax, [mbytes]
    call outdec
    P " bytes"
.er:
    P ", line errors: "
    mov al, [merr]
    and al, 1Ch
    jnz .e
    P "none"
    jmp .x
.e:
    test al, 08h
    jz .e2
    P "framing "
.e2:
    test al, 10h
    jz .e3
    P "break "
.e3:
    test al, 04h
    jz .x
    P "parity"
.x:
    call nl
    ret

; =====================================================================
; CF write test (IDETEST core: 512-byte writes, 16 KB reads, two reads)
; =====================================================================
cf_section:
    mov byte [cfran], 1
    mov si, sTitleCf
    call section_title
    P "  "
    mov si, cfname
    call outs
    P ": "
    mov ax, [cfkb]
    call outdec
    P " KB written in 512-byte chunks, read back twice in 16 KB chunks, "
    mov ax, [cfpasses]
    call outdec
    P " passes", 13, 10
    mov ax, [cfkb]
    mov dx, 1024
    mul dx
    mov [totLo], ax
    mov [totHi], dx
    xor ax, ax
    mov [cfbadLo], ax
    mov [cfbadHi], ax
    mov [cfspots], ax
    mov byte [cferr], 0
    mov byte [cfwrite], 0
    mov word [pass], 1
.pass:
    P "    pass "
    mov ax, [pass]
    call outdec
    P ": "
    mov si, sWriting
    call panel_cf
    call cf_write
    jc .derr
    mov byte [printruns], 1
    mov si, sReading1
    call panel_cf
    call cf_verify
    jc .derr
    mov ax, [bad]
    mov [bad1], ax
    mov ax, [badHi]
    mov [bad1Hi], ax
    mov ax, [runs]
    mov [runs1], ax
    mov byte [printruns], 0
    mov si, sReading2
    call panel_cf
    call cf_verify
    jc .derr
    P "read 1: "
    mov ax, [bad1]
    mov dx, [bad1Hi]
    call outdec32
    P " bad bytes, read 2: "
    mov ax, [bad]
    mov dx, [badHi]
    call outdec32
    P " bad bytes"
    mov ax, [bad1]
    or ax, [bad1Hi]
    jz .p1
    mov ax, [bad1]
    cmp ax, [bad]
    jne .p0
    mov ax, [bad1Hi]
    cmp ax, [badHi]
    jne .p0
    P " (same damage: write side)"
    mov byte [cfwrite], 1
    jmp .p0
.p1:
    mov ax, [bad]
    or ax, [badHi]
    jz .p0
    P " (reads differ)"
.p0:
    call nl
    call flush_runlist
    mov ax, [bad1]
    add [cfbadLo], ax
    mov ax, [bad1Hi]
    adc [cfbadHi], ax
    mov ax, [runs1]
    add [cfspots], ax
    inc word [pass]
    mov ax, [pass]
    cmp ax, [cfpasses]
    jbe .pass
    jmp .end
.derr:
    cmp byte [stopreq], 0
    je .de
    call nl
    mov byte [cferr], 2
    jmp .dc
.de:
    push ax
    call nl
    P "    DOS error "
    pop ax
    call outhex8
    P "h - test stopped", 13, 10
    mov byte [cferr], 1
.dc:
    mov bx, [handle]
    or bx, bx
    jz .end
    mov ah, 3Eh
    int 21h
.end:
    mov word [handle], 0
    mov ah, 41h
    mov dx, cfname
    int 21h
    P "  result: "
    mov ax, 3706h
    mov cx, 25
    call pclear
    cmp byte [cferr], 0
    je .ok1
    cmp byte [cferr], 2
    jne .dosx
    mov byte [pattr], DIM
    P "stopped"
    PEND
    P "stopped (Esc)", 13, 10
    ret
.dosx:
    mov byte [pattr], BAD
    P "DOS error"
    PEND
    P "not completed (DOS error)", 13, 10
    ret
.ok1:
    mov ax, [cfbadLo]
    or ax, [cfbadHi]
    jnz .bad
    mov byte [pattr], GOOD
    P "PASS"
    mov byte [pattr], VAL
    P " 0 bad in "
    mov ax, [cfkb]
    mul word [cfpasses]
    call outdec32
    P " KB"
    PEND
    P "PASS, no wrong bytes", 13, 10
    ret
.bad:
    mov byte [pattr], BAD
    P "FAIL "
    mov ax, [cfbadLo]
    mov dx, [cfbadHi]
    call outdec32
    P " bad bytes"
    PEND
    P "FAIL, "
    mov ax, [cfbadLo]
    mov dx, [cfbadHi]
    call outdec32
    P " wrong bytes in "
    mov ax, [cfspots]
    call outdec
    P " places", 13, 10
    ret

panel_cf:                       ; SI = what is happening; shows "pass n/N <SI>"
    push si
    mov ax, 3706h
    mov cx, 25
    call pclear
    mov byte [pattr], VAL
    P "pass "
    mov ax, [pass]
    call outdec
    P "/"
    mov ax, [cfpasses]
    call outdec
    P " "
    pop si
    push si
    call outs
    PEND
    call pstatus
    P "IDE write test: pass "
    mov ax, [pass]
    call outdec
    P " of "
    mov ax, [cfpasses]
    call outdec
    P ", "
    pop si
    call outs
    call pdone
    ret

fillbuf:                        ; DI = buffer, CX = bytes, pattern for offset posHi:posLo
    mov ax, [posLo]
    mov dx, [posHi]
    shr dx, 1
    rcr ax, 1
    mov bx, ax
    shl ax, 1
    shl ax, 1
    add ax, bx
    add ax, 1234h
    shr cx, 1
.f:
    stosw
    add ax, 5
    loop .f
    ret

cf_write:                       ; CF=1, AL = DOS error
    mov ah, 3Ch
    xor cx, cx
    mov dx, cfname
    int 21h
    jc .r
    mov [handle], ax
    xor ax, ax
    mov [posLo], ax
    mov [posHi], ax
.wl:
    call chk_esc
    jc .stopw
    mov ax, [totLo]
    mov dx, [totHi]
    sub ax, [posLo]
    sbb dx, [posHi]
    or ax, dx
    jz .wd
    mov di, buf1
    mov cx, 512
    call fillbuf
    mov ah, 40h
    mov bx, [handle]
    mov cx, 512
    mov dx, buf1
    int 21h
    jc .r
    cmp ax, 512
    jne .full
    add word [posLo], 512
    adc word [posHi], 0
    jmp .wl
.wd:
    mov ah, 3Eh
    mov bx, [handle]
    int 21h
    mov word [handle], 0
    clc
.r:
    ret
.full:
    mov al, 0FFh
    stc
    ret
.stopw:
    mov al, 0FDh
    ret

cf_verify:
    mov ax, 3D00h
    mov dx, cfname
    int 21h
    jc .r
    mov [handle], ax
    xor ax, ax
    mov [posLo], ax
    mov [posHi], ax
    mov [bad], ax
    mov [badHi], ax
    mov [runs], ax
    mov [inrun], al
.rl:
    call chk_esc
    jnc .rg
    mov al, 0FDh
    ret
.rg:
    mov ax, [totLo]
    mov dx, [totHi]
    sub ax, [posLo]
    sbb dx, [posHi]
    or dx, dx
    jnz .full
    cmp ax, BUFSZ
    jae .full
    or ax, ax
    jz .rd
    mov cx, ax
    jmp .go
.full:
    mov cx, BUFSZ
.go:
    mov [n], cx
    mov ah, 3Fh
    mov bx, [handle]
    mov dx, buf1
    int 21h
    jc .r
    cmp ax, [n]
    jne .short
    mov di, buf2
    mov cx, [n]
    call fillbuf
    mov si, buf1
    mov di, buf2
    mov cx, [n]
.cmp:
    repe cmpsb
    jz .cd
    push cx
    mov ax, si
    dec ax
    sub ax, buf1
    xor dx, dx
    add ax, [posLo]
    adc dx, [posHi]
    mov bl, [si-1]
    mov bh, [di-1]
    call recbad
    pop cx
    or cx, cx
    jnz .cmp
.cd:
    mov ax, [n]
    add [posLo], ax
    adc word [posHi], 0
    jmp .rl
.rd:
    mov ah, 3Eh
    mov bx, [handle]
    int 21h
    mov word [handle], 0
    call endrun
    clc
.r:
    ret
.short:
    mov al, 0FEh
    stc
    ret

recbad:                         ; DX:AX offset, BL got, BH expected
    add word [bad], 1
    adc word [badHi], 0
    cmp byte [inrun], 0
    je .new
    cmp ax, [runEndLo]
    jne .fl
    cmp dx, [runEndHi]
    jne .fl
    add ax, 1
    adc dx, 0
    mov [runEndLo], ax
    mov [runEndHi], dx
    ret
.fl:
    ; a new run within 512 bytes of the last one belongs to the same place
    push ax
    push dx
    sub ax, [runEndLo]
    sbb dx, [runEndHi]
    or dx, dx
    jnz .far
    cmp ax, 512
    jae .far
    pop dx
    pop ax
    add ax, 1
    adc dx, 0
    mov [runEndLo], ax
    mov [runEndHi], dx
    ret
.far:
    pop dx
    pop ax
    call endrun
.new:
    mov [runStartLo], ax
    mov [runStartHi], dx
    mov [runGot], bl
    mov [runExp], bh
    mov byte [inrun], 1
    add ax, 1
    adc dx, 0
    mov [runEndLo], ax
    mov [runEndHi], dx
    ret

endrun:                         ; close the current place, remember it for printing
    cmp byte [inrun], 0
    je .r
    mov byte [inrun], 0
    inc word [runs]
    cmp byte [printruns], 0
    je .r
    mov bx, [nlist]
    cmp bx, 6
    jae .r
    push bx
    shl bx, 1
    shl bx, 1
    shl bx, 1
    mov ax, [runStartLo]
    mov [runlist+bx], ax
    mov ax, [runStartHi]
    mov [runlist+bx+2], ax
    mov al, [runExp]
    mov [runlist+bx+4], al
    mov al, [runGot]
    mov [runlist+bx+5], al
    pop bx
    inc bx
    mov [nlist], bx
.r:
    ret

flush_runlist:
    xor bx, bx
.l:
    cmp bx, [nlist]
    jae .d
    push bx
    shl bx, 1
    shl bx, 1
    shl bx, 1
    P "      damage at offset "
    mov ax, [runlist+bx+2]
    call outhex8
    mov ax, [runlist+bx]
    push ax
    mov al, ah
    call outhex8
    pop ax
    call outhex8
    P "h, expected "
    mov al, [runlist+bx+4]
    call outhex8
    P "h got "
    mov al, [runlist+bx+5]
    call outhex8
    P "h", 13, 10
    pop bx
    inc bx
    jmp .l
.d:
    mov word [nlist], 0
    ret

; =====================================================================
; Pigeon link speed (COO)
; =====================================================================
exec_cmd:                       ; runs COMMAND /C cmdbuf
    pusha
    push es
    call flushline
    mov si, cmdbuf
    mov di, cmdtail+1
    mov byte [di], ' '
    mov byte [di+1], '/'
    mov byte [di+2], 'C'
    mov byte [di+3], ' '
    add di, 4
.c:
    lodsb
    or al, al
    jz .e
    mov [di], al
    inc di
    cmp di, cmdtail+126
    jb .c
.e:
    mov byte [di], 0Dh
    mov ax, di
    sub ax, cmdtail+1
    mov [cmdtail], al
    mov word [epb], 0
    mov word [epb+2], cmdtail
    mov [epb+4], cs
    mov word [epb+6], 5Ch
    mov [epb+8], cs
    mov word [epb+10], 6Ch
    mov [epb+12], cs
    mov [cs:save_sp], sp
    mov [cs:save_ss], ss
    push cs
    pop es
    mov dx, comspec
    mov bx, epb
    mov ax, 4B00h
    int 21h
    cli
    mov ss, [cs:save_ss]
    mov sp, [cs:save_sp]
    sti
    push cs
    pop ds
    mov byte [execerr], 0
    jnc .ok
    mov byte [execerr], 1
.ok:
    pop es
    popa
    ret

readtmp:
    mov byte [tmpbuf], 0
    mov ax, 3D00h
    mov dx, tmpname
    int 21h
    jc .r
    mov bx, ax
    mov ah, 3Fh
    mov cx, 4000
    mov dx, tmpbuf
    int 21h
    jnc .rd
    xor ax, ax
.rd:
    mov si, ax
    mov byte [tmpbuf+si], 0
    mov ah, 3Eh
    int 21h
.r:
    ret

print_tmp:                      ; COO's output, for failures (last 300 chars, CR -> new line)
    P "      COO said: "
    mov si, tmpbuf
.len:
    cmp byte [si], 0
    je .l0
    inc si
    jmp .len
.l0:
    sub si, 300
    cmp si, tmpbuf
    jae .l1
    mov si, tmpbuf
.l1:
    lodsb
    or al, al
    jz .d
    cmp al, 13
    je .l1
    cmp al, 10
    jne .pc
    call nl
    P "      "
    jmp .l1
.pc:
    call outc
    jmp .l1
.d:
    jmp nl

link_section:
    mov byte [linkran], 1
    mov si, sTitleLink
    call section_title
    cmp byte [src], 0
    jne .s
    P "  no Pigeon source known (no SOURCE= in C:\COO\COO.CFG) - use /SRC:", 13, 10
    ret
.s:
    mov byte [portname], '/'
    mov byte [portname+1], 'L'
    mov byte [portname+2], 'P'
    mov byte [portname+3], 'T'
    mov al, [lptdigit]
    mov [portname+4], al
    mov byte [portname+5], 0
    mov byte [upname+6], 'L'
    call link_one
    call chk_esc
    mov si, lres
    mov di, lptres
    mov cx, LRESLEN
    rep movsb
    mov byte [portname+1], 'C'
    mov byte [portname+2], 'O'
    mov byte [portname+3], 'M'
    mov al, [comdigit]
    mov [portname+4], al
    mov byte [upname+6], 'C'
    cmp byte [stopreq], 0
    jne .r
    call link_one
    mov si, lres
    mov di, comres
    mov cx, LRESLEN
    rep movsb
.r:
    ret

link_one:
    xor ax, ax
    mov di, lres
    mov cx, LRESLEN
    rep stosb
    mov byte [lbaud], 0
    mov byte [lrow], 3
    cmp byte [portname+1], 'L'
    je .rw
    mov bl, [comdigit]
    sub bl, '1'
    xor bh, bh
    shl bx, 1
    call bda_word
    call row_for_base
    mov [lrow], al
.rw:
    mov si, sStatus
    call panel_link_busy
    P "  "
    mov si, portname+1
    call outs
    P ": "
    ; status
    call sb_init
    SBL "COO STATUS "
    mov si, portname
    call sb_add
    SBL " > "
    mov si, tmpname
    call sb_add
    call exec_cmd
    cmp byte [execerr], 0
    je .x1
    P "cannot start "
    mov si, comspec
    call outs
    call nl
    ret
.x1:
    call readtmp
    FIND "baud"
    jc .nb
    call back_to_number
    mov di, lbaud
    mov cx, 7
.bc:
    lodsb
    sub al, '0'
    cmp al, 9
    ja .bce
    add al, '0'
    mov [di], al
    inc di
    loop .bc
.bce:
    mov byte [di], 0
.nb:
    FIND "Link"
    jc .nolink
    add si, 4
.sp:
    cmp byte [si], ' '
    jne .ln
    inc si
    jmp .sp
.ln:
    lodsb
    cmp al, 13
    je .le
    cmp al, 10
    je .le
    or al, al
    jz .le
    call outc
    jmp .ln
.le:
    call nl
    jmp .get
.nolink:
    P "no Pigeon on this port", 13, 10
    call print_tmp
    jmp panel_link_fail
.get:
    call chk_esc
    jc .stopped
    mov si, sGet
    call panel_link_busy
    mov ah, 41h
    mov dx, spdname
    int 21h
    call sb_init
    SBL "COO GET "
    mov si, src
    call sb_add
    SBL "\IOSPEED.BIN "
    mov si, spdname
    call sb_add
    SBL " /Y "
    mov si, portname
    call sb_add
    SBL " > "
    mov si, tmpname
    call sb_add
    call exec_cmd
    call readtmp
    P "    to the 286:   "
    call parse_copy
    jc .gf
    mov [lres+LDOWN], ax
    mov [lres+LDOWN+2], dx
    call verify_speed
    jmp .put
.gf:
    call print_tmp
    jmp panel_link_fail
.put:
    call chk_esc
    jc .stopped
    mov si, sPut
    call panel_link_busy
    call sb_init
    SBL "COO PUT "
    mov si, spdname
    call sb_add
    SBL " "
    mov si, src
    call sb_add
    SBL "\"
    mov si, upname
    call sb_add
    SBL " /Y "
    mov si, portname
    call sb_add
    SBL " > "
    mov si, tmpname
    call sb_add
    call exec_cmd
    call readtmp
    P "    from the 286: "
    call parse_copy
    jc .pf
    mov [lres+LUP], ax
    mov [lres+LUP+2], dx
    P "    (check "
    mov si, src
    call outs
    P "\"
    mov si, upname
    call outs
    P " on the PC)", 13, 10
    mov byte [lres+LOK], 1
    jmp panel_link
.pf:
    call print_tmp
    jmp panel_link_fail
.stopped:
    call panel_link_start
    mov byte [pattr], DIM
    P "stopped"
    PEND
    ret

panel_link_start:
    mov al, [lrow]
    mov ah, 46
    mov cx, 33
    call pclear
    mov byte [pattr], LBL
    P "link"
    PCOL 51, VAL
    ret

panel_link_busy:                ; SI = what is happening
    push si
    call panel_link_start
    mov byte [pattr], WHITE
    pop si
    push si
    call outs
    PEND
    call pstatus
    P "Pigeon link "
    mov si, portname+1
    call outs
    P ": "
    pop si
    call outs
    call pdone
    ret

panel_link_fail:
    call panel_link_start
    mov byte [pattr], BAD
    P "failed"
    PEND
    ret

panel_link:                     ; "22995/52428 B/s @57600"
    call panel_link_start
    mov byte [pattr], GOOD
    cmp byte [lres+LVBAD], 0
    je .a
    mov byte [pattr], BAD
.a:
    cmp word [lres+LRETR], 0
    je .b
    mov byte [pattr], VAL
.b:
    mov ax, [lres+LDOWN]
    mov dx, [lres+LDOWN+2]
    call outdec32
    P "/"
    mov ax, [lres+LUP]
    mov dx, [lres+LUP+2]
    call outdec32
    P " B/s"
    cmp byte [lbaud], 0
    je .c
    mov byte [pattr], VAL
    P " @"
    mov si, lbaud
    call outs
.c:
    cmp word [lres+LRETR], 0
    je .d
    mov byte [pattr], BAD
    P " r"
    mov ax, [lres+LRETR]
    call outdec
.d:
    cmp byte [lres+LVBAD], 0
    je .e
    mov byte [pattr], BAD
    P " BAD DATA"
.e:
    PEND
    ret

; parse COO's "... bytes in 11.4 s (22,995 bytes/s), 4 retries" -> DX:AX bytes/s, retries added; CF=1 failed
parse_copy:
    FIND "copied"
    jc .f
    FIND "bytes/s"
    jc .f
    call back_to_number
    call parse32
    push ax
    push dx
    call outdec32
    P " bytes/s"
    FIND "retr"
    jc .nr
    call back_to_number
    call getnum
    add [lres+LRETR], ax
    P ", "
    call outdec
    P " retries"
.nr:
    call nl
    pop dx
    pop ax
    clc
    ret
.f:
    P "FAILED", 13, 10
    stc
    ret

verify_speed:                   ; compare C:\IOTEST\IOSPEED.BIN with the generator
    P "    check:        "
    mov ax, 3D00h
    mov dx, spdname
    int 21h
    jnc .o
    P "cannot open the file", 13, 10
    mov byte [lres+LVBAD], 1
    ret
.o:
    mov [handle], ax
    xor ax, ax
    mov [vbadLo], ax
    mov [vbadHi], ax
    mov [vtotLo], ax
    mov [vtotHi], ax
    mov bp, 1
.rl:
    mov ah, 3Fh
    mov bx, [handle]
    mov cx, BUFSZ
    mov dx, buf1
    int 21h
    jc .rd
    or ax, ax
    jz .rd
    add [vtotLo], ax
    adc word [vtotHi], 0
    mov cx, ax
    mov si, buf1
.c:
    mov ax, bp
    mul word [c25173]
    add ax, 13849
    mov bp, ax
    cmp ah, [si]
    je .e
    add word [vbadLo], 1
    adc word [vbadHi], 0
.e:
    inc si
    loop .c
    jmp .rl
.rd:
    mov ah, 3Eh
    mov bx, [handle]
    int 21h
    mov word [handle], 0
    cmp word [vtotLo], SPEEDLEN & 0FFFFh
    jne .size
    cmp word [vtotHi], SPEEDLEN >> 16
    jne .size
    mov ax, [vbadLo]
    or ax, [vbadHi]
    jnz .bad
    P "file identical (128 KB)", 13, 10
    ret
.size:
    P "wrong size: "
    mov ax, [vtotLo]
    mov dx, [vtotHi]
    call outdec32
    P " bytes", 13, 10
    mov byte [lres+LVBAD], 1
    ret
.bad:
    mov ax, [vbadLo]
    mov dx, [vbadHi]
    call outdec32
    P " wrong bytes (link or disk)", 13, 10
    mov byte [lres+LVBAD], 1
    ret

; =====================================================================
; score
; =====================================================================
link_points:                    ; SI -> result; BX = bytes/s (both directions added) per point
    cmp byte [si+LOK], 0
    je .z
    cmp byte [si+LVBAD], 0
    jne .z
    mov ax, [si+LDOWN]
    mov dx, [si+LDOWN+2]
    add ax, [si+LUP]
    adc dx, [si+LUP+2]
    ; points = sum / per-point, capped at 25
    cmp dx, bx
    jae .cap
    div bx
    cmp ax, 25
    jbe .rt
.cap:
    mov ax, 25
.rt:
    mov cx, [si+LRETR]
    cmp cx, 5
    jbe .r5
    mov cx, 5
.r5:
    sub ax, cx
    jnc .r
.z:
    xor ax, ax
.r:
    ret

score_section:
    mov si, sTitleScore
    call section_title
    mov word [total], 0
    ; COM link
    P "  COM link      "
    cmp byte [optNoLink], 0
    jne .cskip
    mov si, comres
    mov bx, 921                 ; 25 points = 115200 baud both ways (23040 B/s)
    call link_points
    add [total], ax
    call pts
    mov si, comres
    call link_detail
    jmp .lpt
.cskip:
    P " -/25  not tested", 13, 10
.lpt:
    P "  LPT link      "
    cmp byte [optNoLink], 0
    jne .lskip
    mov si, lptres
    mov bx, 3000                ; 25 points = 75000 B/s both ways added
    call link_points
    add [total], ax
    call pts
    mov si, lptres
    call link_detail
    jmp .mouse
.lskip:
    P " -/25  not tested", 13, 10
.mouse:
    P "  Serial mouse  "
    cmp byte [optNoMouse], 0
    jne .mskip
    xor ax, ax
    cmp byte [mousedone], 0
    je .m0
    mov ax, [mouseok]
    mov cx, 25
    mul cx
    div word [cycles]
.m0:
    add [total], ax
    call pts
    mov ax, [mouseok]
    call outdec
    P " of "
    mov ax, [cycles]
    call outdec
    P " power-ups identified", 13, 10
    jmp .cf
.mskip:
    P " -/25  not tested", 13, 10
.cf:
    P "  IDE test      "
    cmp byte [optNoCF], 0
    jne .fskip
    cmp byte [cferr], 2
    jne .fdo
    P " -/25  stopped", 13, 10
    jmp .tot
.fdo:
    xor ax, ax
    cmp byte [cferr], 0
    jne .f0
    mov dx, [cfbadLo]
    or dx, [cfbadHi]
    jnz .f0
    mov ax, 25
.f0:
    add [total], ax
    call pts
    mov ax, [cfbadLo]
    mov dx, [cfbadHi]
    call outdec32
    P " wrong bytes in "
    mov ax, [cfkb]
    mul word [cfpasses]
    call outdec32
    P " KB", 13, 10
    jmp .tot
.fskip:
    P " -/25  not tested", 13, 10
.tot:
    P "  TOTAL         "
    mov ax, [total]
    call outdec
    P "/100", 13, 10
    call panel_score
    cmp byte [optNoCF], 0
    jne .nk
    mov ax, [cfbadLo]
    or ax, [cfbadHi]
    jz .nk
    P "  !! IDE data corruption: do not use this card as a disk controller", 13, 10
.nk:
    ; one line for the scoreboard (log file only when the panel is on)
    call flushline
    mov byte [logonly], 1
    P "DATA;"
    mov si, cardname
    call outs
    P ";total="
    mov ax, [total]
    call outdec
    P ";com_down="
    mov ax, [comres+LDOWN]
    mov dx, [comres+LDOWN+2]
    call outdec32
    P ";com_up="
    mov ax, [comres+LUP]
    mov dx, [comres+LUP+2]
    call outdec32
    P ";com_retries="
    mov ax, [comres+LRETR]
    call outdec
    P ";lpt_down="
    mov ax, [lptres+LDOWN]
    mov dx, [lptres+LDOWN+2]
    call outdec32
    P ";lpt_up="
    mov ax, [lptres+LUP]
    mov dx, [lptres+LUP+2]
    call outdec32
    P ";lpt_retries="
    mov ax, [lptres+LRETR]
    call outdec
    P ";mouse="
    mov ax, [mouseok]
    call outdec
    P "/"
    mov ax, [cycles]
    call outdec
    P ";ide_bad="
    mov ax, [cfbadLo]
    mov dx, [cfbadHi]
    call outdec32
    call nl
    mov byte [logonly], 0
    ret

panel_score:
    mov ax, 0807h
    mov cx, 72
    call pclear
    mov byte [pattr], LBL
    P "COM"
    PCOL 12, VAL
    mov si, comres
    mov bx, 921
    call link_points
    cmp byte [optNoLink], 0
    je .c1
    call pdash
    jmp .c2
.c1:
    call ppoints
.c2:
    PCOL 16, LBL
    P "LPT"
    PCOL 20, VAL
    mov si, lptres
    mov bx, 3000
    call link_points
    cmp byte [optNoLink], 0
    je .l1
    call pdash
    jmp .l2
.l1:
    call ppoints
.l2:
    PCOL 24, LBL
    P "mouse"
    PCOL 30, VAL
    cmp byte [optNoMouse], 0
    je .m1
    call pdash
    jmp .m2
.m1:
    xor ax, ax
    cmp byte [mousedone], 0
    je .m0
    mov ax, [mouseok]
    mov cx, 25
    mul cx
    div word [cycles]
.m0:
    call ppoints
.m2:
    PCOL 34, LBL
    P "IDE"
    PCOL 38, VAL
    cmp byte [optNoCF], 0
    je .f1
    call pdash
    jmp .f2
.f1:
    cmp byte [cferr], 2
    jne .f1b
    call pdash
    jmp .f2
.f1b:
    xor ax, ax
    cmp byte [cferr], 0
    jne .f0
    mov dx, [cfbadLo]
    or dx, [cfbadHi]
    jnz .f0
    mov ax, 25
.f0:
    call ppoints
.f2:
    PCOL 46, LBL
    P "TOTAL"
    PCOL 52, GOOD
    mov ax, [total]
    cmp ax, 80
    jae .t
    mov byte [pattr], VAL
    cmp ax, 50
    jae .t
    mov byte [pattr], BAD
.t:
    call outdec
    P "/100"
    cmp byte [optNoCF], 0
    jne .x
    mov ax, [cfbadLo]
    or ax, [cfbadHi]
    jz .x
    PCOL 62, BAD
    P "IDE CORRUPTION!"
    jmp .y
.x:
    cmp byte [irqconf], 0
    je .xs
    PCOL 62, BAD
    P "IRQ CONFLICT!"
    jmp .y
.xs:
    cmp byte [stopreq], 0
    je .y
    PCOL 62, DIM
    P "(stopped)"
.y:
    PEND
    ret

pdash:
    mov byte [pattr], DIM
    mov al, '-'
    jmp outc

pts:                            ; AX = points
    cmp ax, 10
    jae .t
    P " "
.t:
    call outdec
    P "/25  "
    ret

link_detail:                    ; SI -> result
    cmp byte [si+LOK], 0
    jne .ok
    P "failed or not tested", 13, 10
    ret
.ok:
    mov ax, [si+LDOWN]
    mov dx, [si+LDOWN+2]
    call outdec32
    P " / "
    mov ax, [si+LUP]
    mov dx, [si+LUP+2]
    call outdec32
    P " bytes/s, "
    mov ax, [si+LRETR]
    call outdec
    P " retries"
    cmp byte [si+LVBAD], 0
    je .n
    P ", DATA ERRORS"
.n:
    call nl
    ret

; =====================================================================
; data
; =====================================================================
sTitleBios   db "BIOS port table (0040:0000)", 0
sTitleSerial db "Serial ports", 0
sTitleLpt    db "Parallel ports", 0
sTitleFdc    db "Floppy controller", 0
sTitleIde    db "IDE", 0
sTitleMouse  db "Serial mouse", 0
sTitleCf     db "IDE write test (drive C:)", 0
sTitleLink   db "Pigeon link speed (COO, 128 KB each way)", 0
sTitleScore  db "SCORE (first weights: 25 points each)", 0
sComspecKey  db "COMSPEC=", 0
sCooCfg      db "C:\COO\COO.CFG", 0
sDir         db "C:\IOTEST", 0
sStatus      db "asking the Pigeon", 0
sGet         db "sending 128 KB to the 286", 0
sPut         db "sending 128 KB from the 286", 0
sWriting     db "writing", 0
sReading1    db "reading 1", 0
sReading2    db "reading 2", 0
cfname       db "C:\IOTEST\IOSCORE.DAT", 0
tmpname      db "C:\IOTEST\IOS.TMP", 0
spdname      db "C:\IOTEST\IOSPEED.BIN", 0
upname       db "IOSUP_L.BIN", 0
comspec      db "C:\COMMAND.COM", 0
             times 60 db 0
cardname     db "CARD", 0, 0, 0, 0, 0
src          times 80 db 0
portname     db "/LPT1", 0

uartbases    dw 3F8h, 2F8h, 3E8h, 2E8h
uartnames    dw sCom1, sCom2, sCom3, sCom4
sCom1        db "COM1", 0
sCom2        db "COM2", 0
sCom3        db "COM3", 0
sCom4        db "COM4", 0
lptbases     dw 3BCh, 378h, 278h
fdcbases     dw 3F0h, 370h
idebases     dw 1F0h, 170h, 1E8h, 168h
idectrls     dw 3F6h, 376h, 3EEh, 36Eh
idenames     dw sIde0, sIde1, sIde2, sIde3
sIde0        db "IDE 1F0h", 0
sIde1        db "IDE 170h", 0
sIde2        db "IDE 1E8h", 0
sIde3        db "IDE 168h", 0
sNameFdc     db "floppy", 0
sNameSound   db "sound card (BLASTER)", 0
sBlasterKey  db "BLASTER=", 0
sTitleGame   db "Game port", 0
sTitleIrq    db "IRQ map (measured; sound card from BLASTER=)", 0
mcrbits      db 01h, 02h, 04h, 08h
msrbits      db 20h, 10h, 40h, 80h
utypenames   dw tyname0, tyname1, tyname2, tyname3, tyname4, tyname5
tyname0          db "none", 0
tyname1          db "8250 (no scratch register)", 0
tyname2          db "16450", 0
tyname3          db "16550 (FIFO unreliable)", 0
tyname4          db "16550A, FIFO", 0
tyname5          db "16750, 64-byte FIFO", 0
c25173       dw 25173

ui           db 0
outtarget    db 0
logonly      db 0
lattr        db 07h
vseg         dw 0B800h
wcol         db 0
prow         db 0
pcol         db 0
pattr        db 07h
chipshort    dw cs0, cs1, cs2, cs3, cs4, cs5
cs0          db "-", 0
cs1          db "8250", 0
cs2          db "16450", 0
cs3          db "16550", 0
cs4          db "16550A", 0
cs5          db "16750", 0
chipattr     db BAD, BAD, VAL, VAL, GOOD, GOOD
lbaud        times 8 db 0
optNoLink    db 0
optNoCF      db 0
optCF        db 0
optNoWait    db 0
stopreq      db 0
midline      db 0
cfran        db 0
linkran      db 0
irqconf      db 0
fdcirqv      dw 0
lptfirst     dw 0
optNoMouse   db 0
mouseidx     db 0
lptdigit     db '1'
comdigit     db '2'
cycles       dw 10
cfkb         dw 4096
cfpasses     dw 3
loghandle    dw 0
lpos         dw 0
handle       dw 0
nlist        dw 0
mouseok      dw 0
mousedone    db 0
cferr        db 0
cfbadLo      dw 0
cfbadHi      dw 0
total        dw 0

; link results: down (dword), up (dword), retries, ok, verify bad
LDOWN  equ 0
LUP    equ 4
LRETR  equ 8
LOK    equ 10
LVBAD  equ 11
LRESLEN equ 12
lres         times LRESLEN db 0
lptres       times LRESLEN db 0
comres       times LRESLEN db 0

section .bss
ubase    resw 1
pbase    resw 1
sLCR     resb 1
sDLL     resb 1
sDLM     resb 1
sIER     resb 1
sMCR     resb 1
sIIR     resb 1
sSCR     resb 1
utype    resb 1
mslbad   resb 1
tmpflag  resb 1
fdepth   resw 1
lb115    resw 1
lb57     resw 1
lb96     resw 1
irqbits  resw 1
irr0     resw 1
irr1     resw 1
irr2     resw 1
pm1      resb 1
pm2      resb 1
sdat     resb 1
sctl     resb 1
secr     resb 1
pbidir   resb 1
pecp     resb 1
idest    resb 1
iwmw     resw 1
mcyc     resw 1
merr     resb 1
mbytes   resw 1
mid      resw 1
mfirst   resw 1
uidx     resb 1
ualias   resb 1
prowsel  resb 1
u_type   resb 4
u_alias  resb 4
u_lbad   resb 4
u_fifo   resw 4
u_irq    resw 4
lptfound resb 1
lptextra resw 1
lpt1ecp  resb 1
lpt1bid  resb 1
lpt1n    resb 1
plptn    resb 1
fbase    resw 1
fver     resb 1
fdctype  resb 1
fdcfirst resw 1
fdcextra resw 1
g0       resb 1
g1       resb 1
g2       resb 1
gstate   resb 1
ibase    resw 1
ictrl    resw 1
ipoll    resw 1
idsel    resb 1
iderr    resb 1
ichan    resb 1
ist      resb 1
ialt     resb 1
ictrlbad resb 1
ideirq   resw 1
idefirst resw 1
ideextra resw 1
ide_irqs resw 4
irqcnt   resb 16
irqn1    resw 16
irqn2    resw 16
tmpflag2 resb 1
envkey   resw 1
envval   resb 80
mlastid  resw 1
lrow     resb 1
mt0      resw 1
totLo    resw 1
totHi    resw 1
posLo    resw 1
posHi    resw 1
n        resw 1
bad      resw 1
badHi    resw 1
bad1     resw 1
bad1Hi   resw 1
runs     resw 1
runs1    resw 1
inrun    resb 1
printruns resb 1
cfwrite  resb 1
cfspots  resw 1
runStartLo resw 1
runStartHi resw 1
runEndLo resw 1
runEndHi resw 1
runGot   resb 1
runExp   resb 1
runlist  resb 48
pass     resw 1
n32lo    resw 1
n32hi    resw 1
vbadLo   resw 1
vbadHi   resw 1
vtotLo   resw 1
vtotHi   resw 1
execerr  resb 1
save_sp  resw 1
save_ss  resw 1
sbp      resw 1
epb      resb 14
cmdtail  resb 130
cmdbuf   resb 200
logname  resb 80
tok      resb 80
linebuf  resb 260
alignb 2
idbuf    resb 512
tmpbuf   resb 4100
buf1     resb BUFSZ
buf2     resb BUFSZ
bss_end:
