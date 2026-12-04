; ---------------------------------------------------------------------------
; BOOTFIX.COM 1.0 - makes an MS-DOS boot floppy start DOS from the drive it
; was started from (A: or B:), instead of always from A:.
; Bits und Bolts bub_tools.
;
;   BOOTFIX d:        show the state of the floppy in d: (A: or B:)
;   BOOTFIX d: /P     patch the boot sector and IO.SYS
;   BOOTFIX d: /U     undo both patches (the original bytes come back)
;
; 1. Boot sector (MS-DOS 4.0 - 6.22 code): it reads from its drive byte (24h),
;    which FORMAT always sets to 00h (A:). The patch makes the first jump go to
;    a small piece of code that stores the BIOS drive (DL) into that byte:
;        XOR AX,AX / MOV DS,AX / MOV [7C24],DL / JMP 7C3E
;    It lives in the last 11 bytes of the message " when ready", which then
;    reads "Replace and press any key". The jump EB 3C 90 becomes E9 D8 01.
; 2. IO.SYS: "TEST DL,80h / JNZ / XOR AX,AX ; boot from drive A" - the XOR
;    AX,AX (33 C0) becomes MOV AL,DL (8A C2): DOS keeps the floppy it was
;    started from. A boot from A: (DL = 00h) works exactly as before.
;
; Works with the BIOS only (INT 13h), on FAT12 floppies. 8086 or later.
; Build: nasm -f bin BOOTFIX.ASM -o bin/BOOTFIX.COM
; ---------------------------------------------------------------------------
        cpu     8086
        org     100h

MSG_OFF equ     1DBh            ; " when ready",13,10,0 -> code (11 bytes)
MAXFAT  equ     12              ; FAT sectors read (1.44 MB: 9, 2.88 MB: 9)

start:
        cld
        mov     di,bss_start
        mov     cx,bss_end-bss_start
        xor     al,al
        rep     stosb
        call    dma_init
        ; arguments
        mov     si,81h
        mov     cl,[80h]
        xor     ch,ch
        add     cx,si
        mov     byte [drive],0FFh
.arg:   cmp     si,cx
        jae     .args
        lodsb
        cmp     al,' '
        jbe     .arg
        cmp     al,':'
        je      .arg
        cmp     al,'/'
        je      .opt
        and     al,0DFh
        cmp     al,'A'
        je      .da
        cmp     al,'B'
        je      .db
        jmp     bad
.da:    mov     byte [drive],0
        jmp     .arg
.db:    mov     byte [drive],1
        jmp     .arg
.opt:   cmp     si,cx
        jae     bad
        lodsb
        and     al,0DFh
        cmp     al,'P'
        je      .p
        cmp     al,'U'
        je      .u
        cmp     al,'?' & 0DFh
        je      help
        jmp     bad
.p:     mov     byte [mode],1
        jmp     .arg
.u:     mov     byte [mode],2
        jmp     .arg
.args:  cmp     byte [drive],0FFh
        je      help
        mov     dx,t_head
        call    print
        call    analyse
        jc      exit1
        call    report
        cmp     byte [mode],1
        je      do_patch
        cmp     byte [mode],2
        je      do_undo
        mov     ax,4C00h
        int     21h

help:   mov     dx,t_help
        call    print
        mov     ax,4C00h
        int     21h
bad:    mov     dx,t_bad
        call    print
        mov     ax,4C02h
        int     21h
exit1:  mov     ax,4C01h
        int     21h

; ---------------------------------------------------------------------------
; read the floppy and find both places. CF: message shown
analyse:
        mov     word [spt],18          ; until the BPB is read
        mov     word [heads],2
        xor     ax,ax
        mov     bx,boot
        call    rd
        jc      .rerr
        ; BPB
        cmp     word [boot+0Bh],512
        jne     .nobpb
        mov     al,[boot+0Dh]
        or      al,al
        jz      .nobpb
        xor     ah,ah
        mov     [spc],ax
        mov     ax,[boot+18h]
        or      ax,ax
        jz      .nobpb
        cmp     ax,63
        ja      .nobpb
        mov     [spt],ax
        mov     ax,[boot+1Ah]
        or      ax,ax
        jz      .nobpb
        cmp     ax,2
        ja      .nobpb
        mov     [heads],ax
        mov     ax,[boot+16h]          ; sectors per FAT
        or      ax,ax
        jz      .nobpb
        cmp     ax,MAXFAT
        ja      .nobpb
        mov     [spf],ax
        mov     ax,[boot+0Eh]          ; FAT 1 starts after the reserved sectors
        mov     [fat1],ax
        mov     cl,[boot+10h]
        xor     ch,ch
        mov     ax,[spf]
        mul     cx
        add     ax,[fat1]
        mov     [rootlba],ax
        mov     ax,[boot+11h]          ; root entries * 32 / 512
        add     ax,15
        mov     cl,4
        shr     ax,cl
        add     ax,[rootlba]
        mov     [datalba],ax
        ; boot sector: original, patched, or something else?
        mov     byte [bs_state],0
        mov     si,boot+3Eh
        mov     di,code_head
        mov     cx,code_head_l
        repe    cmpsb
        jne     .bsdone
        mov     si,boot+1E6h
        mov     di,names
        mov     cx,22
        repe    cmpsb
        jne     .bsdone
        mov     si,boot+1BFh
        mov     di,msg_orig
        mov     cx,msg_orig_l
        repe    cmpsb
        jne     .bspat
        cmp     word [boot],3CEBh
        jne     .bsdone
        mov     byte [bs_state],1      ; original
        jmp     .bsdone
.bspat: mov     si,boot+1BFh
        mov     di,msg_new
        mov     cx,msg_new_l
        repe    cmpsb
        jne     .bsdone
        cmp     byte [boot],0E9h
        jne     .bsdone
        cmp     word [boot+1],01D8h
        jne     .bsdone
        mov     byte [bs_state],2      ; patched
.bsdone:
        ; root: the first entry must be IO.SYS
        mov     ax,[rootlba]
        mov     bx,root
        call    rd
        jc      .rerr
        mov     si,root
        mov     di,names
        mov     cx,11
        repe    cmpsb
        jne     .noio
        mov     ax,[root+1Ah]
        mov     [clus],ax
        mov     ax,[root+1Ch]
        mov     [iosize],ax
        mov     ax,[root+1Eh]
        mov     [iosize+2],ax
        ; FAT 1
        mov     cx,[spf]
        mov     ax,[fat1]
        mov     bx,fat
.f:     push    ax
        push    cx
        call    rd
        pop     cx
        pop     ax
        jc      .rerr
        add     bx,512
        inc     ax
        loop    .f
        call    find_io
        clc
        ret
.rerr:  mov     dx,t_rerr
        call    print
        stc
        ret
.nobpb: mov     dx,t_nobpb
        call    print
        stc
        ret
.noio:  mov     dx,t_noio
        call    print
        stc
        ret

; walk IO.SYS cluster by cluster and look for the pattern; io_state 0/1/2
find_io:
        mov     byte [io_state],0
        mov     word [last],0
        mov     ax,[clus]
.cl:    cmp     ax,2
        jb      .r
        cmp     ax,0FF0h
        jae     .r
        mov     [curcl],ax
        ; first sector of the cluster
        sub     ax,2
        mul     word [spc]
        add     ax,[datalba]
        mov     cx,[spc]
.s:     push    ax
        push    cx
        mov     [cursec],ax
        mov     bx,sec
        call    rd
        jc      .e
        call    scan_sec
        pop     cx
        pop     ax
        cmp     byte [io_state],0
        jne     .r
        inc     ax
        loop    .s
        mov     ax,[curcl]
        call    fat_next
        jmp     .cl
.e:     pop     cx
        pop     ax
.r:     ret

; FAT12: AX = cluster -> AX = next cluster
fat_next:
        mov     bx,ax
        shr     bx,1
        add     bx,ax
        mov     dx,[fat+bx]
        test    al,1
        jz      .ev
        mov     cl,4
        shr     dx,cl
        jmp     .r
.ev:    and     dx,0FFFh
.r:     mov     ax,dx
        ret

; look for the 7 pattern bytes in [last 6 bytes of the previous sector] + this sector
scan_sec:
        ; window = 6 bytes kept + 512 bytes
        mov     si,keep
        mov     di,win
        mov     cx,6
        rep     movsb
        mov     si,sec
        mov     cx,512
        rep     movsb
        mov     bx,win
        cmp     word [last],0
        jne     .go
        add     bx,6                   ; first sector: nothing kept
.go:    mov     di,bx
.l:     cmp     di,win+6+512-7+1
        jae     .keep
        mov     si,pat_head
        push    di
        mov     cx,5
        repe    cmpsb
        pop     di
        jne     .n
        mov     ax,[di+5]
        cmp     ax,0C033h              ; 33 C0
        je      .orig
        cmp     ax,0C28Ah              ; 8A C2
        je      .pat
.n:     inc     di
        jmp     .l
.orig:  mov     byte [io_state],1
        jmp     .found
.pat:   mov     byte [io_state],2
.found: ; position of byte 5 and byte 6 of the pattern
        lea     ax,[di+5]
        call    pos
        mov     [p1sec],dx
        mov     [p1off],ax
        lea     ax,[di+6]
        call    pos
        mov     [p2sec],dx
        mov     [p2off],ax
        ret
.keep:  mov     si,sec+512-6
        mov     di,keep
        mov     cx,6
        rep     movsb
        mov     ax,[cursec]
        mov     [lastsec],ax
        mov     word [last],1
        ret

; AX = address in win -> DX = sector, AX = offset in it
pos:    sub     ax,win+6
        jb      .prev
        mov     dx,[cursec]
        ret
.prev:  add     ax,512
        mov     dx,[lastsec]
        ret

report:
        mov     dx,t_bs
        call    print
        mov     bl,[bs_state]
        call    state_txt
        mov     dx,t_io
        call    print
        mov     bl,[io_state]
        call    state_txt
        ret

; BL = 0 unknown, 1 original, 2 patched
state_txt:
        mov     dx,t_unk
        cmp     bl,1
        jne     .p
        mov     dx,t_orig
.p:     cmp     bl,2
        jne     .s
        mov     dx,t_patched
.s:     jmp     print

do_patch:
        cmp     byte [bs_state],0
        je      .unk
        cmp     byte [io_state],0
        je      .unk
        cmp     byte [bs_state],2
        jne     .go
        cmp     byte [io_state],2
        jne     .go
        mov     dx,t_already
        call    print
        mov     ax,4C00h
        int     21h
.go:    mov     dx,t_qpatch
        call    ask
        jc      cancel
        ; IO.SYS first
        cmp     byte [io_state],1
        jne     .bs
        mov     al,8Ah
        mov     ah,0C2h
        call    put_io
        jc      werr
.bs:    cmp     byte [bs_state],1
        jne     .done
        mov     byte [boot],0E9h
        mov     word [boot+1],01D8h
        mov     si,msg_new                     ; "...any key",13,10,0
        mov     di,boot+1BFh
        mov     cx,msg_new_l
        rep     movsb
        mov     si,stub                        ; then the 11 bytes of code
        mov     di,boot+MSG_OFF
        mov     cx,11
        rep     movsb
        xor     ax,ax
        mov     si,boot
        call    wrv
        jc      werr
.done:  mov     dx,t_patchdone
        call    print
        mov     ax,4C00h
        int     21h
.unk:   mov     dx,t_cannot
        call    print
        jmp     exit1

do_undo:
        cmp     byte [bs_state],0
        je      .unk
        cmp     byte [io_state],0
        je      .unk
        cmp     byte [bs_state],1
        jne     .go
        cmp     byte [io_state],1
        jne     .go
        mov     dx,t_isorig
        call    print
        mov     ax,4C00h
        int     21h
.go:    mov     dx,t_qundo
        call    ask
        jc      cancel
        cmp     byte [io_state],2
        jne     .bs
        mov     al,33h
        mov     ah,0C0h
        call    put_io
        jc      werr
.bs:    cmp     byte [bs_state],2
        jne     .done
        mov     word [boot],3CEBh
        mov     byte [boot+2],90h
        mov     si,msg_orig
        mov     di,boot+1BFh
        mov     cx,msg_orig_l
        rep     movsb
        xor     ax,ax
        mov     si,boot
        call    wrv
        jc      werr
.done:  mov     dx,t_undodone
        call    print
        mov     ax,4C00h
        int     21h
.unk:   mov     dx,t_cannot
        call    print
        jmp     exit1

cancel: mov     dx,t_cancel
        call    print
        mov     ax,4C03h
        int     21h
werr:   cmp     al,03h
        jne     .o
        mov     dx,t_wprot
        call    print
        jmp     exit1
.o:     mov     dx,t_werr
        call    print
        jmp     exit1

; AL, AH = the two new bytes of IO.SYS (they may sit in two sectors)
put_io: mov     [nb1],al
        mov     [nb2],ah
        mov     ax,[p1sec]
        mov     bx,sec
        call    rd
        jc      .r
        mov     bx,[p1off]
        mov     al,[nb1]
        mov     [sec+bx],al
        mov     ax,[p2sec]
        cmp     ax,[p1sec]
        jne     .two
        mov     bx,[p2off]
        mov     al,[nb2]
        mov     [sec+bx],al
        mov     ax,[p1sec]
        mov     si,sec
        jmp     wrv
.two:   mov     ax,[p1sec]
        mov     si,sec
        call    wrv
        jc      .r
        mov     ax,[p2sec]
        mov     bx,sec
        call    rd
        jc      .r
        mov     bx,[p2off]
        mov     al,[nb2]
        mov     [sec+bx],al
        mov     ax,[p2sec]
        mov     si,sec
        jmp     wrv
.r:     ret

; ---------------------------------------------------------------------------
; disk: LBA AX of the floppy <-> [BX] / [SI], DMA-safe, 3 tries
dma_init:
        mov     ax,cs
        mov     cl,4
        shl     ax,cl
        add     ax,dmaarea
        mov     bx,dmaarea
        cmp     ax,0FE00h
        jbe     .ok
        add     bx,512
.ok:    mov     [dmabuf],bx
        ret

; AX = LBA -> CX, DH for INT 13h
chs:    xor     dx,dx
        div     word [spt]
        inc     dl
        mov     cl,dl                  ; sector
        xor     dx,dx
        div     word [heads]
        mov     dh,dl                  ; head
        mov     ch,al                  ; cylinder (< 256 on a floppy)
        ret

rd:     push    si
        push    di
        mov     [io_dst],bx
        call    chs
        mov     byte [tries],3
.t:     push    cx
        push    dx
        mov     ax,0201h
        mov     dl,[drive]
        mov     bx,[dmabuf]
        int     13h
        pop     dx
        pop     cx
        jnc     .ok
        mov     [ioerr],ah
        push    dx
        xor     ah,ah
        mov     dl,[drive]
        int     13h
        pop     dx
        dec     byte [tries]
        jnz     .t
        mov     al,[ioerr]
        stc
        jmp     .e
.ok:    mov     si,[dmabuf]
        mov     di,[io_dst]
        mov     cx,256
        rep     movsw
        mov     bx,[io_dst]
        clc
.e:     pop     di
        pop     si
        ret

; write [SI] to LBA AX, read back, compare. CF: AL = error (FDh = differs)
wrv:    mov     [w_lba],ax
        mov     [w_src],si
        mov     di,[dmabuf]
        mov     cx,256
        rep     movsw
        mov     ax,[w_lba]
        call    chs
        mov     ax,0301h
        mov     dl,[drive]
        mov     bx,[dmabuf]
        int     13h
        jnc     .rb
        mov     al,ah
        stc
        ret
.rb:    mov     ax,[w_lba]
        mov     bx,vsec
        call    rd
        jc      .r
        mov     si,[w_src]
        mov     di,vsec
        mov     cx,256
        repe    cmpsw
        mov     al,0FDh
        je      .ok
        stc
        ret
.ok:    clc
.r:     ret

; DX = question -> CF=0 yes
ask:    call    print
.k:     mov     ah,08h
        int     21h
        and     al,0DFh
        cmp     al,'Y'
        je      .y
        cmp     al,'N'
        je      .n
        cmp     al,1Bh & 0DFh
        je      .n
        jmp     .k
.y:     mov     dx,t_yes
        call    print
        clc
        ret
.n:     mov     dx,t_no
        call    print
        stc
        ret

print:  mov     ah,09h
        int     21h
        ret

; ---------------------------------------------------------------------------
mode    db      0
drive   db      0FFh

; the boot code of MS-DOS 4.0 - 6.22 starts like this (at 3Eh)
code_head db    0FAh,33h,0C0h,8Eh,0D0h,0BCh,00h,7Ch,16h,07h,0BBh,78h,00h
code_head_l equ $-code_head
names   db      'IO      SYSMSDOS   SYS'
msg_orig db     'Replace and press any key when ready',13,10,0
msg_orig_l equ  $-msg_orig
msg_new db      'Replace and press any key',13,10,0
msg_new_l equ   $-msg_new
; 11 bytes at 1DBh: XOR AX,AX / MOV DS,AX / MOV [7C24],DL / JMP 7C3E
stub    db      31h,0C0h, 8Eh,0D8h, 88h,16h,24h,7Ch, 0E9h
        dw      3Eh-(MSG_OFF+11)
; TEST DL,80h / JNZ +2 / then XOR AX,AX (33 C0) or MOV AL,DL (8A C2)
pat_head db     0F6h,0C2h,80h,75h,02h

t_head  db      'BOOTFIX 1.0 - lets a DOS floppy start DOS from the drive it was started from',13,10,'$'
t_bs    db      'Boot sector: $'
t_io    db      'IO.SYS:      $'
t_orig  db      'original (always reads DOS from A:)',13,10,'$'
t_patched db    'patched (uses the drive it was started from)',13,10,'$'
t_unk   db      'not recognised (only MS-DOS 4.0 - 6.22 style is supported)',13,10,'$'
t_rerr  db      'Cannot read the floppy.',13,10,'$'
t_nobpb db      'No valid FAT12 floppy boot sector (BPB).',13,10,'$'
t_noio  db      'IO.SYS is not the first root directory entry: not a bootable MS-DOS floppy.',13,10,'$'
t_cannot db     'Nothing done: both parts must be recognised.',13,10,'$'
t_already db    'Already patched, nothing to do.',13,10,'$'
t_isorig db     'Already original, nothing to undo.',13,10,'$'
t_qpatch db     13,10,'Patch the boot sector and IO.SYS on this floppy? BOOTFIX /U undoes it.',13,10
        db      'Y = patch, N = cancel: $'
t_qundo db      13,10,'Put the original bytes back into the boot sector and IO.SYS?',13,10
        db      'Y = undo, N = cancel: $'
t_patchdone db  'Done. The floppy now starts DOS from A: or B:, whichever it was started from.',13,10,'$'
t_undodone db   'Done. The original bytes are back.',13,10,'$'
t_cancel db     'Cancelled, nothing written.',13,10,'$'
t_wprot db      'The floppy is write-protected. Nothing (more) was written.',13,10,'$'
t_werr  db      'WRITING FAILED or the sector read back differs! Check the floppy.',13,10,'$'
t_yes   db      'Y',13,10,'$'
t_no    db      'N',13,10,'$'
t_bad   db      'Bad option. BOOTFIX /? shows the help.',13,10,'$'
t_help  db      'BOOTFIX 1.0 - lets a DOS floppy start DOS from the drive it was started from',13,10,13,10
        db      '  BOOTFIX d:       show the state of the floppy in d: (A: or B:)',13,10
        db      '  BOOTFIX d: /P    patch the boot sector and IO.SYS',13,10
        db      '  BOOTFIX d: /U    undo both patches',13,10,13,10
        db      'MS-DOS 4.0 - 6.22 boot floppies always load DOS from A:: the boot sector reads',13,10
        db      'from its drive byte (FORMAT writes A:) and IO.SYS assumes A: for any floppy.',13,10
        db      'After /P the floppy boots from B: too (with a boot menu or a BIOS that can).',13,10
        db      'The boot error message gets shorter: "Replace and press any key".',13,10,'$'

section .bss
bss_start:
dmabuf  resw    1
spt     resw    1
heads   resw    1
spc     resw    1
spf     resw    1
fat1    resw    1
rootlba resw    1
datalba resw    1
clus    resw    1
curcl   resw    1
cursec  resw    1
lastsec resw    1
last    resw    1
iosize  resd    1
bs_state resb   1
io_state resb   1
p1sec   resw    1
p1off   resw    1
p2sec   resw    1
p2off   resw    1
nb1     resb    1
nb2     resb    1
tries   resb    1
ioerr   resb    1
io_dst  resw    1
w_lba   resw    1
w_src   resw    1
boot    resb    512
root    resb    512
sec     resb    512
vsec    resb    512
keep    resb    6
win     resb    6+512
fat     resb    MAXFAT*512
dmaarea resb    1024
bss_end:
