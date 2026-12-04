; ---------------------------------------------------------------------------
; BOOTVIEW.COM 1.0 - shows the boot sector of a floppy or hard disk and
; explains it in plain words. Bits und Bolts bub_tools.
;
;   BOOTVIEW [d:] [/W]
;
; 8086 or later, MS-DOS 2.0 or later, 80x25 text (colour or mono).
; Reads with the BIOS only (INT 13h). Writes only with /W, only floppies,
; only the drive byte, and saves the original sector to a file first.
;
; Build: nasm -f bin BOOTVIEW.ASM -o bin/BOOTVIEW.COM
; ---------------------------------------------------------------------------
        cpu     8086
        org     100h

SCRW    equ     80
MAPX    equ     1               ; first column of the disk map
MAPW    equ     78              ; cells in the disk map
FIXMAX  equ     54              ; most cells for the areas before the data
SBLEN   equ     240             ; string builder size
DEFFLD  equ     13              ; field shown first: Drive number

; area kinds of the disk map
K_MBR   equ     0
K_GAP   equ     1
K_BOOT  equ     2
K_RES   equ     3
K_FAT1  equ     4
K_FAT2  equ     5
K_ROOT  equ     6
K_DATA  equ     7
K_UNK   equ     8
MAXREG  equ     8

; screen rows
R_TITLE equ     0
R_LEG   equ     1
R_MAP   equ     2
R_LABEL equ     3
R_CELL  equ     4
R_HEAD  equ     6
R_FLD   equ     7
NFROWS  equ     11
R_SEP   equ     18
R_EXPL  equ     19
R_VERD  equ     21
NVERD   equ     3
R_KEYS  equ     24

; colours
A_TITLE equ     1Fh
A_KEYS  equ     30h
A_LBL   equ     07h
A_VAL   equ     0Fh
A_SEL   equ     70h
A_LINE  equ     08h
A_HTXT  equ     0Bh
A_TXT   equ     07h
A_GOOD  equ     0Ah
A_WARN  equ     0Eh
A_BAD   equ     0Ch
A_DIM   equ     08h

; field record: label, value routine, explanation, hex offset, hex length, arg
FREC    equ     10
H_DRV   equ     8000h           ; offset relative to the drive byte
H_BN1   equ     4000h           ; first boot file name
H_INS   equ     2000h           ; instruction that touches the drive byte
H_PART  equ     1000h           ; partition entry (arg)
H_NONE  equ     0FFFFh

%macro FLD 6
        dw      %1, %2, %3, %4
        db      %5, %6
%endmacro

%macro LD32 1
        mov     ax,[%1]
        mov     dx,[%1+2]
%endmacro
%macro ST32 1
        mov     [%1],ax
        mov     [%1+2],dx
%endmacro
%macro ADD32 1
        add     ax,[%1]
        adc     dx,[%1+2]
%endmacro
%macro SBS 1                    ; append a string to the builder
        mov     si,%1
        call    sb_str
%endmacro

; ===========================================================================
start:
        cld
        ; DOS does not clear the memory after the program: clear all variables
        mov     di,bss_start
        mov     cx,bss_end-bss_start
        xor     al,al
        rep     stosb
        call    parse_args
        call    dma_init
        call    video_init
        mov     byte [fsel],DEFFLD
        call    load_drive
.loop:
        call    draw_all
        call    show_screen
        xor     ah,ah
        int     16h
        call    handle_key
        jnc     .loop
        call    video_done
        mov     ax,4C00h
        int     21h

; ---------------------------------------------------------------------------
; command line: [d:] [/W] [/?]
parse_args:
        mov     si,81h
        mov     cl,[80h]
        xor     ch,ch
        add     cx,si
        mov     [argend],cx
.next:  cmp     si,[argend]
        jae     .done
        lodsb
        cmp     al,' '
        jbe     .next
        cmp     al,'/'
        je      .opt
        call    upcase
        cmp     al,'A'
        jb      .bad
        cmp     al,'D'
        ja      .bad
        call    letter2drv
        mov     [cur_drive],al
        cmp     si,[argend]
        jae     .done
        cmp     byte [si],':'
        jne     .next
        inc     si
        jmp     .next
.opt:   cmp     si,[argend]
        jae     .bad
        lodsb
        call    upcase
        cmp     al,'W'
        je      .w
        cmp     al,'?'
        je      .help
        cmp     al,'H'
        je      .help
        jmp     .bad
.w:     mov     byte [opt_write],1
        jmp     .next
.done:  ret
.help:  mov     dx,help_txt
        mov     ah,9
        int     21h
        mov     ax,4C00h
        int     21h
.bad:   mov     dx,bad_txt
        mov     ah,9
        int     21h
        mov     ax,4C02h
        int     21h

upcase: cmp     al,'a'
        jb      .r
        cmp     al,'z'
        ja      .r
        sub     al,20h
.r:     ret

; A,B -> 00h,01h; C,D -> 80h,81h
letter2drv:
        sub     al,'A'
        cmp     al,2
        jb      .r
        add     al,80h-2
.r:     ret

; BIOS drive -> letter in BIOS order
drv2letter:
        cmp     al,80h
        jae     .h
        add     al,'A'
        ret
.h:     sub     al,80h-2
        add     al,'A'
        ret

; ---------------------------------------------------------------------------
; a 512-byte buffer that does not cross a 64 KB boundary (floppy DMA)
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

; ---------------------------------------------------------------------------
; video
video_init:
        mov     ah,0Fh
        int     10h
        cmp     al,7
        jne     .col
        mov     word [vseg],0B000h
        mov     byte [mono],1
        jmp     .cur
.col:   cmp     al,3
        je      .cur
        cmp     al,2
        je      .cur
        mov     ax,0003h
        int     10h
.cur:   mov     ah,03h
        xor     bh,bh
        int     10h
        mov     [oldcur],cx
        mov     ah,01h
        mov     cx,2000h
        int     10h
        ret

video_done:
        push    es
        mov     es,[vseg]
        xor     di,di
        mov     ax,0720h
        mov     cx,2000
        rep     stosw
        pop     es
        mov     ah,02h
        xor     bh,bh
        xor     dx,dx
        int     10h
        mov     ah,01h
        mov     cx,[oldcur]
        int     10h
        ret

; copy the screen buffer to the video memory
show_screen:
        push    es
        mov     es,[vseg]
        mov     si,scr
        xor     di,di
        mov     cx,2000
        cmp     byte [mono],0
        jne     .mono
        rep     movsw
        pop     es
        ret
.mono:  lodsw
        test    ah,70h
        jz      .fg
        mov     ah,70h
        jmp     .put
.fg:    test    ah,08h
        mov     ah,07h
        jz      .put
        mov     ah,0Fh
.put:   stosw
        loop    .mono
        pop     es
        ret

; DH=row DL=col -> DI in the screen buffer
gotoxy: push    ax
        mov     al,dh
        mov     ah,SCRW
        mul     ah
        add     al,dl
        adc     ah,0
        shl     ax,1
        add     ax,scr
        mov     di,ax
        pop     ax
        ret

; AH=attr SI=string: write it
puts:   lodsb
        or      al,al
        jz      .e
        stosw
        jmp     puts
.e:     ret

; AH=attr SI=string CX=width: exactly CX cells (cut or padded)
putsw:  jcxz    .e
.l:     lodsb
        or      al,al
        jz      .pad
        stosw
        loop    .l
        ret
.pad:   mov     al,' '
        rep     stosw
.e:     ret

; a line of the screen: DH=row, AH=attr, fill with AL
hline:  mov     dl,0
        call    gotoxy
        mov     cx,SCRW
        rep     stosw
        ret

; separator: DH=row, SI=title (or 0)
sepline:
        mov     ah,A_LINE
        mov     al,0C4h
        call    hline
        or      si,si
        jz      .r
        mov     dl,2
        call    gotoxy
        mov     ah,A_HTXT
        mov     al,' '
        stosw
        call    puts
        mov     al,' '
        stosw
.r:     ret

; SI=text, DH=row, BL=lines, AH=attr: word-wrapped at 78 columns from col 1
wrap:   mov     [w_attr],ah
        mov     [w_row],dh
        mov     [w_lines],bl
.line:  cmp     byte [w_lines],0
        je      .done
        mov     dh,[w_row]
        mov     dl,1
        call    gotoxy
        mov     bx,si
        xor     cx,cx
.len:   cmp     byte [bx],0
        je      .got
        inc     bx
        inc     cx
        cmp     cx,79
        jb      .len
.got:   cmp     cx,78
        jbe     .put
        mov     bx,si
        add     bx,78
.back:  cmp     bx,si
        je      .hard
        cmp     byte [bx],' '
        je      .sp
        dec     bx
        jmp     .back
.hard:  mov     cx,78
        jmp     .put
.sp:    mov     cx,bx
        sub     cx,si
        call    .out
        inc     si
        jmp     .nextl
.put:   call    .out
.nextl: inc     byte [w_row]
        dec     byte [w_lines]
        jmp     .line
.done:  ret
.out:   mov     ah,[w_attr]
        mov     dx,78
        sub     dx,cx
.o:     jcxz    .pad
        lodsb
        stosw
        dec     cx
        jmp     .o
.pad:   mov     cx,dx
        mov     al,' '
        rep     stosw
        ret

; ---------------------------------------------------------------------------
; string builder (sbuf). All keep registers unless noted.
sb_reset:
        mov     word [sbp],sbuf
        mov     byte [sbuf],0
        ret

sb_chr: push    di
        mov     di,[sbp]
        cmp     di,sbuf+SBLEN-1
        jae     .f
        mov     [di],al
        inc     di
        mov     byte [di],0
        mov     [sbp],di
.f:     pop     di
        ret

; SI = string (SI is moved past it)
sb_str: push    ax
.l:     lodsb
        or      al,al
        jz      .e
        call    sb_chr
        jmp     .l
.e:     pop     ax
        ret

sb_hex2:
        push    ax
        push    cx
        mov     ah,al
        mov     cl,4
        shr     al,cl
        call    .dig
        mov     al,ah
        and     al,0Fh
        call    .dig
        pop     cx
        pop     ax
        ret
.dig:   add     al,'0'
        cmp     al,'9'
        jbe     .o
        add     al,7
.o:     jmp     sb_chr

sb_hex4:
        push    ax
        mov     al,ah
        call    sb_hex2
        pop     ax
        jmp     sb_hex2

; decimal; AX (sb_dec16) or DX:AX (sb_dec32). Changes AX, DX.
sb_dec16:
        xor     dx,dx
sb_dec32:
        push    bx
        push    cx
        push    si
        xor     si,si
        mov     cx,10
.d:     call    div32_16
        push    bx
        inc     si
        mov     bx,ax
        or      bx,dx
        jnz     .d
.p:     pop     ax
        add     al,'0'
        call    sb_chr
        dec     si
        jnz     .p
        pop     si
        pop     cx
        pop     bx
        ret

; 11-byte directory name at SI -> "IO.SYS"
sb_name83:
        push    ax
        push    cx
        push    si
        mov     cx,8
.n:     lodsb
        cmp     al,' '
        je      .s
        call    sb_chr
.s:     loop    .n
        cmp     byte [si],' '
        je      .x
        mov     al,'.'
        call    sb_chr
        mov     cx,3
.e:     lodsb
        cmp     al,' '
        je      .es
        call    sb_chr
.es:    loop    .e
.x:     pop     si
        pop     cx
        pop     ax
        ret

; SI, CX: text field, non-printable as '.', trailing spaces cut
sb_fixed:
        push    ax
        push    bx
        push    cx
        push    si
        mov     bx,si
        add     bx,cx
.t:     jcxz    .z
        cmp     byte [bx-1],' '
        je      .tr
        cmp     byte [bx-1],0
        jne     .c
.tr:    dec     bx
        dec     cx
        jmp     .t
.c:     lodsb
        cmp     al,20h
        jb      .dot
        cmp     al,7Eh
        jbe     .ok
.dot:   mov     al,'.'
.ok:    call    sb_chr
        loop    .c
        jmp     .x
.z:     mov     al,'-'
        call    sb_chr
.x:     pop     si
        pop     cx
        pop     bx
        pop     ax
        ret

; AL = BIOS drive -> "B: (01h)"
sb_drive:
        push    ax
        push    si
        push    ax
        cmp     al,2
        jb      .let
        cmp     al,80h
        jb      .q
        cmp     al,83h
        ja      .q
.let:   call    drv2letter
        call    sb_chr
        mov     al,':'
        call    sb_chr
        jmp     .h
.q:     mov     al,'?'
        call    sb_chr
.h:     SBS     s_sppar
        pop     ax
        call    sb_hex2
        SBS     s_hpar
        pop     si
        pop     ax
        ret

; DX:AX sectors -> " = 1440 KB" or " = 1004 MB". Changes AX, DX.
sb_size:
        push    bx
        push    cx
        push    si
        SBS     s_eq
        or      dx,dx
        jnz     .mb
        cmp     ax,8192
        jae     .mb
        shr     ax,1
        call    sb_dec16
        SBS     s_kb
        jmp     .e
.mb:    mov     cx,2048
        call    div32_16
        call    sb_dec32
        SBS     s_mb
.e:     pop     si
        pop     cx
        pop     bx
        ret

; sector number with CHS: "Sector 12 (CHS 0/0/13)" pieces
; DX:AX = LBA -> "c/h/s" or "-"
sb_chs: push    ax
        push    dx
        push    si
        call    lba2chs
        jc      .no
        mov     ax,[chs_c]
        call    sb_dec16
        mov     al,'/'
        call    sb_chr
        mov     al,[chs_h]
        xor     ah,ah
        call    sb_dec16
        mov     al,'/'
        call    sb_chr
        mov     al,[chs_s]
        xor     ah,ah
        call    sb_dec16
        jmp     .e
.no:    SBS     s_nochs
.e:     pop     si
        pop     dx
        pop     ax
        ret

; ---------------------------------------------------------------------------
; 32-bit helpers
; DX:AX * CX -> DX:AX (low 32 bits)
mul32_16:
        push    bx
        mov     bx,dx
        mul     cx
        push    ax
        push    dx
        mov     ax,bx
        mul     cx
        pop     dx
        add     dx,ax
        pop     ax
        pop     bx
        ret

; DX:AX / CX -> DX:AX quotient, BX remainder
div32_16:
        push    si
        mov     si,ax
        mov     ax,dx
        xor     dx,dx
        div     cx
        xchg    ax,si
        div     cx
        mov     bx,dx
        mov     dx,si
        pop     si
        ret

; ---------------------------------------------------------------------------
; disk access with the BIOS
; LBA DX:AX -> chs_c/chs_h/chs_s with c_spt/c_heads. CF: beyond CHS.
lba2chs:
        push    ax
        push    bx
        push    cx
        push    dx
        mov     cx,[c_spt]
        jcxz    .bad
        call    div32_16
        inc     bl
        mov     [chs_s],bl
        mov     cx,[c_heads]
        jcxz    .bad
        call    div32_16
        mov     [chs_h],bl
        mov     [chs_c],ax
        or      dx,dx
        jnz     .bad
        cmp     ax,1023
        ja      .bad
        clc
        jmp     .e
.bad:   stc
.e:     pop     dx
        pop     cx
        pop     bx
        pop     ax
        ret

; AH = 02h read / 03h write one sector at chs_* with the DMA buffer
bios_rw:
        push    bx
        push    cx
        push    dx
        push    si
        push    di
        push    bp
        mov     al,1
        mov     bx,[chs_c]
        mov     ch,bl
        mov     cl,bh
        ror     cl,1
        ror     cl,1
        and     cl,0C0h
        or      cl,[chs_s]
        mov     dh,[chs_h]
        mov     dl,[cur_drive]
        mov     bx,[dmabuf]
        int     13h
        pop     bp
        pop     di
        pop     si
        pop     dx
        pop     cx
        pop     bx
        ret

disk_reset:
        push    ax
        push    dx
        xor     ah,ah
        mov     dl,[cur_drive]
        int     13h
        pop     dx
        pop     ax
        ret

; read LBA DX:AX to [BX]. CF=1: AL = BIOS error (FEh beyond CHS)
read_lba:
        push    cx
        push    si
        push    di
        mov     [rl_dst],bx
        call    lba2chs
        jc      .far
        mov     byte [io_tries],3
.t:     mov     ah,02h
        call    bios_rw
        jnc     .ok
        mov     [io_err],ah
        call    disk_reset
        dec     byte [io_tries]
        jnz     .t
        mov     al,[io_err]
        stc
        jmp     .e
.far:   mov     al,0FEh
        stc
        jmp     .e
.ok:    mov     si,[dmabuf]
        mov     di,[rl_dst]
        mov     cx,256
        rep     movsw
        clc
.e:     pop     di
        pop     si
        pop     cx
        ret

; write [SI] to LBA DX:AX and read it back. CF=1: AL = error (FDh = differs)
write_lba:
        push    bx
        push    cx
        push    si
        push    di
        mov     [wl_lba],ax
        mov     [wl_lba+2],dx
        mov     [wl_src],si
        call    lba2chs
        mov     al,0FEh
        jc      .fail
        mov     di,[dmabuf]
        mov     cx,256
        rep     movsw
        mov     byte [io_tries],3
.t:     mov     ah,03h
        call    bios_rw
        jnc     .rb
        mov     [io_err],ah
        cmp     ah,03h
        je      .err
        call    disk_reset
        dec     byte [io_tries]
        jnz     .t
.err:   mov     al,[io_err]
        jmp     .fail
.rb:    LD32    wl_lba
        mov     bx,secchk
        call    read_lba
        jc      .fail
        mov     si,[wl_src]
        mov     di,secchk
        mov     cx,256
        repe    cmpsw
        mov     al,0FDh
        jne     .fail
        clc
        jmp     .e
.fail:  stc
.e:     pop     di
        pop     si
        pop     cx
        pop     bx
        ret

; find the string SI (CX bytes) in the 512 bytes at BX. CF=0: AX = offset
memfind:
        push    bx
        push    cx
        push    dx
        push    si
        push    di
        mov     dx,cx
        mov     di,bx
        mov     ax,512
        sub     ax,dx
        jb      .nf
        inc     ax
        mov     cx,ax
.p:     push    cx
        push    si
        push    di
        mov     cx,dx
        repe    cmpsb
        pop     di
        pop     si
        pop     cx
        je      .f
        inc     di
        loop    .p
.nf:    stc
        jmp     .e
.f:     mov     ax,di
        sub     ax,bx
        clc
.e:     pop     di
        pop     si
        pop     dx
        pop     cx
        pop     bx
        ret

; ===========================================================================
; read the drive and work out everything
load_drive:
        mov     di,state_start
        mov     cx,state_end-state_start
        xor     al,al
        rep     stosb
        mov     byte [part_sel],0FFh
        mov     byte [fslot_idx],0FFh
        mov     byte [fslot_idx+1],0FFh
        mov     byte [fslot_idx+2],0FFh
        mov     byte [page],0
        mov     word [hexbase],0
        mov     byte [fsel+1],0
        mov     al,[cur_drive]
        and     al,80h
        jz      .geo
        mov     byte [is_hdd],1
.geo:   push    es
        mov     ah,08h
        mov     dl,[cur_drive]
        xor     di,di
        int     13h
        pop     es
        jc      .nodrv
        mov     [ftype],bl
        mov     [ndrv],dl
        mov     al,cl
        and     al,3Fh
        jz      .nodrv
        xor     ah,ah
        mov     [g_spt],ax
        mov     al,dh
        xor     ah,ah
        inc     ax
        mov     [g_heads],ax
        mov     al,ch
        mov     ah,cl
        mov     cl,6
        shr     ah,cl
        inc     ax
        mov     [g_cyl],ax
        cmp     byte [is_hdd],0
        je      .gok
        mov     al,[cur_drive]
        and     al,7Fh
        cmp     al,[ndrv]
        jae     .nodrv
.gok:   mov     ax,[g_spt]
        mov     [c_spt],ax
        mov     ax,[g_heads]
        mov     [c_heads],ax
        mov     ax,[g_cyl]
        mul     word [g_heads]
        mov     cx,[g_spt]
        call    mul32_16
        ST32    g_total
        ST32    part_count
        ; sector 0
        xor     ax,ax
        xor     dx,dx
        mov     bx,sec_mbr
        call    read_lba
        jnc     .r0
        mov     [st_err],al
        jmp     .regions
.nodrv: mov     byte [nodrive],1
        mov     byte [st_err],0FFh
        jmp     .regions
.r0:    cmp     byte [is_hdd],0
        jne     .hdd
        mov     si,sec_mbr
        mov     di,sec_boot
        mov     cx,256
        rep     movsw
        mov     byte [boot_ok],1
        jmp     .bpb
.hdd:   call    mbr_analyze
        cmp     byte [part_sel],0FFh
        je      .bpb
        LD32    boot_lba
        mov     bx,sec_boot
        call    read_lba
        jnc     .r1
        mov     [boot_err],al
        jmp     .bpb
.r1:    mov     byte [boot_ok],1
.bpb:   call    bpb_analyze
        call    code_analyze
        call    root_load
.regions:
        call    build_regions
        call    build_cells
        ; cursor on the boot sector
        mov     byte [cur_cell],0
        xor     bx,bx
.fb:    cmp     bl,[nregs]
        jae     .r
        cmp     byte [reg_kind+bx],K_BOOT
        je      .fbok
        inc     bx
        jmp     .fb
.fbok:  mov     al,[reg_first+bx]
        mov     [cur_cell],al
.r:     ret

; ---------------------------------------------------------------------------
; MBR: where its code comes from, which partition boots
mbr_analyze:
        mov     bx,sec_mbr
        mov     si,pat_invpt
        mov     cx,pat_invpt_l
        call    memfind
        mov     word [mbr_origin],s_or_mbrdos
        jnc     .p
        mov     si,sec_mbr
        mov     cx,446
.z:     lodsb
        or      al,al
        jnz     .unk
        loop    .z
        mov     word [mbr_origin],s_or_mbrnone
        jmp     .p
.unk:   mov     word [mbr_origin],s_or_unknown
.p:     cmp     word [sec_mbr+1FEh],0AA55h
        jne     .done
        mov     si,sec_mbr+1BEh
        xor     cx,cx
.a:     cmp     byte [si+4],0
        je      .an
        test    byte [si],80h
        jnz     .sel
.an:    add     si,16
        inc     cx
        cmp     cx,4
        jb      .a
        mov     si,sec_mbr+1BEh
        xor     cx,cx
.b:     mov     al,[si+4]
        call    is_fat_type
        jnc     .sel
        add     si,16
        inc     cx
        cmp     cx,4
        jb      .b
        jmp     .done
.sel:   mov     [part_sel],cl
        mov     ax,[si+8]
        mov     dx,[si+10]
        ST32    boot_lba
        mov     ax,[si+12]
        mov     dx,[si+14]
        ST32    part_count
.done:  ret

is_fat_type:
        cmp     al,01h
        je      .y
        cmp     al,04h
        je      .y
        cmp     al,06h
        je      .y
        cmp     al,0Bh
        je      .y
        cmp     al,0Ch
        je      .y
        cmp     al,0Eh
        je      .y
        stc
        ret
.y:     clc
        ret

; ---------------------------------------------------------------------------
; the BPB (the disk's data table) and the layout it describes
bpb_analyze:
        cmp     byte [boot_ok],0
        je      .no
        mov     si,sec_boot
        mov     ax,[si+0Bh]
        cmp     ax,512
        je      .bps
        cmp     ax,1024
        je      .bps
        cmp     ax,2048
        je      .bps
        cmp     ax,4096
        jne     .no
.bps:   mov     [bps],ax
        mov     al,[si+0Dh]
        or      al,al
        jz      .no
        mov     ah,al
        dec     ah
        test    al,ah
        jnz     .no
        xor     ah,ah
        mov     [spc],ax
        mov     ax,[si+0Eh]
        or      ax,ax
        jz      .no
        mov     [nres],ax
        mov     al,[si+10h]
        or      al,al
        jz      .no
        cmp     al,4
        ja      .no
        xor     ah,ah
        mov     [nfats],ax
        mov     ax,[si+11h]
        mov     [rootent],ax
        mov     ax,[si+18h]
        or      ax,ax
        jz      .no
        cmp     ax,63
        ja      .no
        mov     [bspt],ax
        mov     ax,[si+1Ah]
        or      ax,ax
        jz      .no
        cmp     ax,255
        ja      .no
        mov     [bheads],ax
        cmp     byte [si+15h],0F0h
        jb      .no
        mov     ax,[si+13h]
        xor     dx,dx
        or      ax,ax
        jnz     .tot
        mov     ax,[si+20h]
        mov     dx,[si+22h]
.tot:   ST32    totsec
        mov     word [off_drv],24h
        mov     ax,[si+16h]
        xor     dx,dx
        or      ax,ax
        jnz     .s16
        mov     word [off_drv],40h
        mov     byte [fs_bits],32
        mov     ax,[si+2Ch]
        mov     dx,[si+2Eh]
        ST32    rootclus
        mov     ax,[si+24h]
        mov     dx,[si+26h]
.s16:   ST32    spf
        mov     bx,[off_drv]
        mov     al,[si+bx+2]
        cmp     al,29h
        je      .ext
        cmp     al,28h
        jne     .lay
.ext:   mov     [ext_sig],al
.lay:   LD32    boot_lba
        add     ax,[nres]
        adc     dx,0
        ST32    fat_start
        LD32    spf
        mov     cx,[nfats]
        call    mul32_16
        ADD32   fat_start
        ST32    root_start
        mov     ax,[rootent]
        mov     cx,32
        mul     cx
        add     ax,[bps]
        adc     dx,0
        sub     ax,1
        sbb     dx,0
        mov     cx,[bps]
        call    div32_16
        mov     [root_secs],ax
        LD32    root_start
        add     ax,[root_secs]
        adc     dx,0
        ST32    data_start
        LD32    boot_lba
        ADD32   totsec
        sub     ax,[data_start]
        sbb     dx,[data_start+2]
        jc      .no
        ST32    data_count
        cmp     byte [fs_bits],32
        je      .ok
        mov     cx,[spc]
        call    div32_16
        mov     byte [fs_bits],12
        or      dx,dx
        jnz     .f16
        cmp     ax,4085
        jb      .ok
.f16:   mov     byte [fs_bits],16
.ok:    mov     byte [bpb_ok],1
        cmp     byte [is_hdd],0
        jne     .r
        ; a floppy: the disk's own geometry counts (a 720 KB disk in a 1.44 MB drive)
        mov     ax,[bspt]
        mov     [c_spt],ax
        mov     ax,[bheads]
        mov     [c_heads],ax
        LD32    totsec
        ST32    part_count
.r:     ret
.no:    mov     byte [bpb_ok],0
        ret

; ---------------------------------------------------------------------------
; the boot code: who wrote it, which files it loads, where it gets its drive
code_analyze:
        cmp     byte [boot_ok],0
        je      .r
        ; the drive byte the code might use: 24h/40h, or 1FDh (DOS 3.x)
        mov     ax,[off_drv]
        cmp     byte [ext_sig],0
        jne     .d
        mov     ax,1FDh
.d:     mov     [drv_off],ax
        mov     al,[sec_boot]
        cmp     al,0EBh
        je      .j
        cmp     al,0E9h
        je      .j
        mov     byte [noboot],2
        mov     word [origin],s_or_nocode
        jmp     .names
.j:     call    find_origin
.names: call    find_bootnames
        call    scan_drvsrc
.r:     ret

find_origin:
        mov     si,orig_tab
.l:     mov     di,[si]
        or      di,di
        jz      .unk
        push    si
        mov     cx,[si+2]
        mov     si,di
        mov     bx,sec_boot
        call    memfind
        pop     si
        jnc     .f
        add     si,6
        jmp     .l
.f:     mov     ax,[si+4]
        cmp     ax,s_or_ms4
        jne     .set
        cmp     byte [ext_sig],0
        jne     .set
        mov     ax,s_or_ms3
.set:   mov     [origin],ax
        cmp     ax,s_or_mkfs
        jne     .r
        mov     byte [noboot],1
.r:     ret
.unk:   mov     word [origin],s_or_unknown
        ret

; the two system file names in the boot sector, in the order they appear
find_bootnames:
        mov     word [bn1],0
        mov     word [bn2],0
        mov     si,names_tab
.l:     cmp     byte [si],0
        je      .e
        push    si
        mov     cx,11
        mov     bx,sec_boot
        call    memfind
        pop     si
        jc      .n
        mov     dx,[bn1]
        or      dx,dx
        jz      .set1
        cmp     ax,dx
        jb      .ins1
        mov     dx,[bn2]
        or      dx,dx
        jz      .set2
        cmp     ax,dx
        jae     .n
.set2:  mov     [bn2],ax
        jmp     .n
.ins1:  mov     [bn2],dx
.set1:  mov     [bn1],ax
.n:     add     si,11
        jmp     .l
.e:     ret

; MOV [drive byte],DL saves the BIOS drive; MOV DL,[drive byte] reads it
scan_drvsrc:
        mov     byte [drv_src],0
        mov     al,88h
        call    mk_abs
        call    try_pat
        jnc     .save
        cmp     word [drv_off],80h
        jae     .rd
        mov     al,88h
        call    mk_bp
        call    try_pat
        jnc     .save
.rd:    mov     al,8Ah
        call    mk_abs
        call    try_pat
        jnc     .read
        cmp     word [drv_off],80h
        jae     .r
        mov     al,8Ah
        call    mk_bp
        call    try_pat
        jnc     .read
.r:     ret
.save:  mov     byte [drv_src],1
        jmp     .ins
.read:  mov     byte [drv_src],2
.ins:   mov     [src_ins],ax
        mov     [src_len],cl
        ret

mk_abs: mov     [pbuf],al
        mov     byte [pbuf+1],16h
        mov     ax,[drv_off]
        add     ax,7C00h
        mov     [pbuf+2],ax
        mov     cx,4
        ret
mk_bp:  mov     [pbuf],al
        mov     byte [pbuf+1],56h
        mov     al,[drv_off]
        mov     [pbuf+2],al
        mov     cx,3
        ret
; CX kept, CF=0 found: AX = offset
try_pat:
        mov     si,pbuf
        mov     bx,sec_boot
        jmp     memfind

; ---------------------------------------------------------------------------
; root directory: where are the system files?
root_load:
        cmp     byte [bpb_ok],0
        je      .r
        cmp     byte [fs_bits],32
        je      .f32
        cmp     word [root_secs],0
        je      .r
        LD32    root_start
        jmp     .rd
.f32:   LD32    rootclus
        sub     ax,2
        sbb     dx,0
        mov     cx,[spc]
        call    mul32_16
        ADD32   data_start
.rd:    mov     bx,sec_root
        call    read_lba
        jc      .r
        mov     byte [root_ok],1
        call    find_files
.r:     call    sys_check
        ret

find_files:
        xor     bp,bp
.s:     call    slot_name
        or      si,si
        jz      .next
        mov     di,sec_root
        xor     cx,cx
.e:     mov     al,[di]
        or      al,al
        jz      .next
        cmp     al,0E5h
        je      .skip
        mov     al,[di+0Bh]
        cmp     al,0Fh
        je      .skip
        test    al,08h
        jnz     .skip
        push    cx
        push    si
        push    di
        mov     cx,11
        repe    cmpsb
        pop     di
        pop     si
        pop     cx
        jne     .skip
        mov     bx,bp
        mov     [fslot_idx+bx],cl
        shl     bx,1
        shl     bx,1
        mov     ax,[di+1Ah]
        xor     dx,dx
        cmp     byte [fs_bits],32
        jne     .c
        mov     dx,[di+14h]
.c:     sub     ax,2
        sbb     dx,0
        jc      .next
        mov     cx,[spc]
        call    mul32_16
        ADD32   data_start
        mov     [fslot_start+bx],ax
        mov     [fslot_start+bx+2],dx
        mov     ax,[di+1Ch]
        mov     dx,[di+1Eh]
        add     ax,[bps]
        adc     dx,0
        sub     ax,1
        sbb     dx,0
        mov     cx,[bps]
        push    bx
        call    div32_16
        add     ax,[spc]
        adc     dx,0
        sub     ax,1
        sbb     dx,0
        mov     cx,[spc]
        call    div32_16
        call    mul32_16
        pop     bx
        mov     [fslot_cnt+bx],ax
        mov     [fslot_cnt+bx+2],dx
        jmp     .next
.skip:  add     di,32
        inc     cx
        cmp     cx,16
        jb      .e
.next:  inc     bp
        cmp     bp,3
        jb      .s
        ret

; BP = slot -> SI = its name (11 bytes) or 0
slot_name:
        xor     si,si
        cmp     bp,2
        je      .cmd
        mov     bx,bp
        shl     bx,1
        mov     ax,[bn1+bx]
        or      ax,ax
        jz      .r
        add     ax,sec_boot
        mov     si,ax
.r:     ret
.cmd:   mov     si,pat_command
        ret

; sysck: 0 nothing to check, 1 fine, 2 not 1st/2nd entry, 3 missing, 4 root unreadable
sys_check:
        mov     byte [sysck],0
        cmp     word [bn1],0
        je      .r
        cmp     byte [root_ok],0
        jne     .rok
        mov     byte [sysck],4
        ret
.rok:   call    strict_dos
        jc      .any
        cmp     word [bn2],0
        je      .any
        mov     al,[fslot_idx]
        mov     ah,[fslot_idx+1]
        cmp     al,0FFh
        je      .miss
        cmp     ah,0FFh
        je      .miss
        cmp     ax,0100h
        jne     .order
        mov     byte [sysck],1
        ret
.order: mov     byte [sysck],2
        ret
.any:   cmp     byte [fslot_idx],0FFh
        je      .miss
        mov     byte [sysck],1
        ret
.miss:  mov     byte [sysck],3
.r:     ret

; CF=0 when the boot code checks only the first two root entries (MS-DOS / PC DOS)
strict_dos:
        mov     ax,[origin]
        cmp     ax,s_or_ms4
        je      .y
        cmp     ax,s_or_ms3
        je      .y
        cmp     ax,s_or_pcdos
        je      .y
        cmp     ax,s_or_msdos
        je      .y
        stc
        ret
.y:     clc
        ret

; ---------------------------------------------------------------------------
; the areas of the disk map
; ra_start/ra_count, BL = kind
addreg: mov     ax,[ra_count]
        or      ax,[ra_count+2]
        jz      .r
        xor     ah,ah
        mov     al,[nregs]
        cmp     al,MAXREG
        jae     .r
        mov     si,ax
        mov     [reg_kind+si],bl
        shl     si,1
        shl     si,1
        LD32    ra_start
        mov     [reg_start+si],ax
        mov     [reg_start+si+2],dx
        LD32    ra_count
        mov     [reg_count+si],ax
        mov     [reg_count+si+2],dx
        inc     byte [nregs]
.r:     ret

%macro AREA 1
        mov     bl,%1
        call    addreg
%endmacro

build_regions:
        mov     byte [nregs],0
        cmp     byte [nodrive],0
        jne     .r
        cmp     byte [st_err],0
        je      .ok0
        xor     ax,ax
        xor     dx,dx
        ST32    ra_start
        LD32    g_total
        ST32    ra_count
        AREA    K_UNK
.r:     ret
.ok0:   cmp     byte [is_hdd],0
        je      .part
        xor     ax,ax
        xor     dx,dx
        ST32    ra_start
        inc     ax
        ST32    ra_count
        AREA    K_MBR
        cmp     byte [part_sel],0FFh
        jne     .gap
        mov     ax,1
        xor     dx,dx
        ST32    ra_start
        LD32    g_total
        sub     ax,1
        sbb     dx,0
        ST32    ra_count
        AREA    K_UNK
        ret
.gap:   mov     ax,1
        xor     dx,dx
        ST32    ra_start
        LD32    boot_lba
        sub     ax,1
        sbb     dx,0
        jc      .part
        ST32    ra_count
        AREA    K_GAP
.part:  LD32    boot_lba
        ST32    ra_start
        mov     ax,1
        xor     dx,dx
        ST32    ra_count
        AREA    K_BOOT
        cmp     byte [bpb_ok],0
        jne     .bpb
        LD32    boot_lba
        add     ax,1
        adc     dx,0
        ST32    ra_start
        LD32    part_count
        sub     ax,1
        sbb     dx,0
        jc      .r2
        ST32    ra_count
        AREA    K_UNK
.r2:    ret
.bpb:   mov     ax,[nres]
        dec     ax
        jz      .fat
        xor     dx,dx
        ST32    ra_count
        LD32    boot_lba
        add     ax,1
        adc     dx,0
        ST32    ra_start
        AREA    K_RES
.fat:   LD32    fat_start
        ST32    ra_start
        LD32    spf
        ST32    ra_count
        AREA    K_FAT1
        cmp     word [nfats],2
        jb      .root
        LD32    fat_start
        ADD32   spf
        ST32    ra_start
        LD32    spf
        mov     cx,[nfats]
        dec     cx
        call    mul32_16
        ST32    ra_count
        AREA    K_FAT2
.root:  LD32    root_start
        ST32    ra_start
        mov     ax,[root_secs]
        xor     dx,dx
        ST32    ra_count
        AREA    K_ROOT
        LD32    data_start
        ST32    ra_start
        LD32    data_count
        ST32    ra_count
        AREA    K_DATA
        ret

; region SI*4 count -> AX = min(count, cap)
reg_min:
        mov     ax,[reg_count+si]
        cmp     word [reg_count+si+2],0
        jne     .cap
        cmp     ax,[cap]
        jbe     .r
.cap:   mov     ax,[cap]
.r:     ret

build_cells:
        mov     byte [ncells],0
        mov     al,[nregs]
        or      al,al
        jz      .r
        mov     word [cap],FIXMAX
.capl:  xor     dx,dx
        xor     cx,cx
.s:     mov     al,[nregs]
        dec     al
        cmp     cl,al
        jae     .sd
        mov     si,cx
        shl     si,1
        shl     si,1
        call    reg_min
        add     dx,ax
        inc     cx
        jmp     .s
.sd:    cmp     dx,FIXMAX
        jbe     .go
        dec     word [cap]
        jmp     .capl
.go:    xor     cx,cx           ; region
        xor     di,di           ; next cell
.g:     cmp     cl,[nregs]
        jae     .done
        mov     si,cx
        shl     si,1
        shl     si,1
        mov     al,[nregs]
        dec     al
        cmp     cl,al
        jae     .last
        call    reg_min
        jmp     .put
.last:  mov     ax,MAPW
        sub     ax,di
        cmp     word [reg_count+si+2],0
        jne     .put
        cmp     ax,[reg_count+si]
        jbe     .put
        mov     ax,[reg_count+si]
.put:   mov     bx,cx
        mov     [reg_cells+bx],al
        mov     dx,di
        mov     [reg_first+bx],dl
        push    cx
        mov     cx,ax
        jcxz    .nc
.f:     mov     [cell_reg+di],bl
        inc     di
        loop    .f
.nc:    pop     cx
        inc     cx
        jmp     .g
.done:  mov     ax,di
        mov     [ncells],al
.r:     ret

; AL = cell -> cr_reg, cr_j, cr_first, cr_last (LBA)
cell_range:
        push    bx
        push    cx
        push    si
        xor     ah,ah
        mov     bx,ax
        mov     bl,[cell_reg+bx]
        xor     bh,bh
        mov     [cr_reg],bl
        sub     al,[reg_first+bx]
        mov     [cr_j],ax
        mov     cl,[reg_cells+bx]
        xor     ch,ch
        mov     [cr_n],cx
        shl     bx,1
        shl     bx,1
        mov     si,bx
        mov     ax,[reg_count+si]
        mov     dx,[reg_count+si+2]
        call    div32_16
        ST32    cr_q
        mov     [cr_r],bx
        mov     ax,[cr_j]
        call    cell_off
        add     ax,[reg_start+si]
        adc     dx,[reg_start+si+2]
        ST32    cr_first
        mov     ax,[cr_j]
        inc     ax
        call    cell_off
        add     ax,[reg_start+si]
        adc     dx,[reg_start+si+2]
        sub     ax,1
        sbb     dx,0
        ST32    cr_last
        pop     si
        pop     cx
        pop     bx
        ret

; AX = j -> DX:AX = j*q + (j*r)/n
cell_off:
        push    bx
        push    cx
        push    ax
        mov     cx,ax
        LD32    cr_q
        call    mul32_16
        ST32    tmp32
        pop     ax
        mul     word [cr_r]
        div     word [cr_n]
        xor     dx,dx
        ADD32   tmp32
        pop     cx
        pop     bx
        ret

; which system file lies in the cell cr_first..cr_last? AL = slot or FFh
cell_file:
        push    bx
        push    cx
        xor     bx,bx
.l:     cmp     byte [fslot_idx+bx],0FFh
        je      .n
        mov     si,bx
        shl     si,1
        shl     si,1
        mov     ax,[fslot_cnt+si]
        or      ax,[fslot_cnt+si+2]
        jz      .n
        ; start <= cr_last ?
        mov     ax,[fslot_start+si]
        mov     dx,[fslot_start+si+2]
        cmp     dx,[cr_last+2]
        ja      .n
        jb      .s2
        cmp     ax,[cr_last]
        ja      .n
.s2:    ; start + count - 1 >= cr_first ?
        add     ax,[fslot_cnt+si]
        adc     dx,[fslot_cnt+si+2]
        sub     ax,1
        sbb     dx,0
        cmp     dx,[cr_first+2]
        jb      .n
        ja      .y
        cmp     ax,[cr_first]
        jb      .n
.y:     mov     al,bl
        jmp     .e
.n:     inc     bx
        cmp     bx,3
        jb      .l
        mov     al,0FFh
.e:     pop     cx
        pop     bx
        ret

; ===========================================================================
; keys
handle_key:
        cmp     al,3            ; Ctrl+C quits too
        je      .quit
        cmp     al,27
        jne     .k1
        cmp     byte [hexmode],0
        je      .quit
        mov     byte [hexmode],0
        clc
        ret
.quit:  stc
        ret
.k1:    or      al,al
        jz      .ext
        cmp     al,0E0h
        je      .ext
        cmp     al,9
        je      .tab
        call    upcase
        cmp     al,'H'
        je      .hex
        cmp     al,'E'
        je      .edit
        cmp     al,'R'
        je      .rest
        cmp     al,'A'
        jb      .no
        cmp     al,'D'
        ja      .no
        call    letter2drv
        mov     [cur_drive],al
        call    load_drive
        mov     byte [fsel],DEFFLD
.no:    clc
        ret
.tab:   cmp     byte [is_hdd],0
        je      .no
        xor     byte [page],1
        call    sync_hex
        jmp     .no
.hex:   xor     byte [hexmode],1
        call    sync_hex
        jmp     .no
.edit:  call    do_edit
        jmp     .no
.rest:  call    do_restore
        jmp     .no
.ext:   mov     al,ah
        mov     bl,[cur_cell]
        cmp     al,4Bh
        je      .left
        cmp     al,4Dh
        je      .right
        cmp     al,47h
        je      .home
        cmp     al,4Fh
        je      .end
        cmp     al,48h
        je      .up
        cmp     al,50h
        je      .down
        cmp     al,49h
        je      .pgup
        cmp     al,51h
        je      .pgdn
        jmp     .no
.left:  or      bl,bl
        jz      .no
        dec     bl
.setc:  mov     [cur_cell],bl
        jmp     .no
.right: inc     bl
        cmp     bl,[ncells]
        jae     .no
        jmp     .setc
.home:  xor     bl,bl
        jmp     .setc
.end:   mov     bl,[ncells]
        or      bl,bl
        jz      .no
        dec     bl
        jmp     .setc
.up:    call    cur_fsel
        cmp     byte [bx],0
        je      .no
        dec     byte [bx]
        call    sync_hex
        jmp     .no
.down:  call    cur_fsel
        mov     al,[bx]
        inc     al
        cmp     al,[pg_count]
        jae     .no
        mov     [bx],al
        call    sync_hex
        jmp     .no
.pgup:  cmp     byte [hexmode],0
        je      .rprev
        mov     word [hexbase],0
        jmp     .no
.pgdn:  cmp     byte [hexmode],0
        je      .rnext
        mov     word [hexbase],256
        jmp     .no
.rprev: ; first cell of this area, or of the one before
        mov     al,bl
        or      al,al
        jz      .no
        call    cell_range
        mov     bl,[cr_reg]
        xor     bh,bh
        mov     al,[reg_first+bx]
        cmp     al,[cur_cell]
        jb      .rp1
        or      bx,bx
        jz      .no
        dec     bx
        mov     al,[reg_first+bx]
.rp1:   mov     [cur_cell],al
        jmp     .no
.rnext: mov     al,bl
        call    cell_range
        mov     bl,[cr_reg]
        xor     bh,bh
        inc     bx
        cmp     bl,[nregs]
        jae     .no
        mov     al,[reg_first+bx]
        mov     [cur_cell],al
        jmp     .no

; BX -> selected field of this page; sets pg_tab, pg_count
cur_fsel:
        call    page_info
        mov     bl,[page]
        xor     bh,bh
        add     bx,fsel
        ret

page_info:
        cmp     byte [page],0
        jne     .m
        mov     word [pg_tab],fields_boot
        mov     byte [pg_count],NBOOTF
        mov     byte [pg_cols],2
        ret
.m:     mov     word [pg_tab],fields_mbr
        mov     byte [pg_count],NMBRF
        mov     byte [pg_cols],1
        ret

; hex view shows the half with the selected field
sync_hex:
        call    cur_fsel
        mov     al,[bx]
        call    field_range
        jcxz    .r
        mov     word [hexbase],0
        cmp     ax,256
        jb      .r
        mov     word [hexbase],256
.r:     ret

; ===========================================================================
; fields
; AL = field index (current page) -> BX = record
field_rec:
        push    ax
        call    page_info
        xor     ah,ah
        mov     bl,FREC
        mul     bl
        add     ax,[pg_tab]
        mov     bx,ax
        pop     ax
        ret

; AL = field -> AX = offset in the sector, CX = length (0 = none)
field_range:
        push    bx
        call    field_rec
        mov     ax,[bx+6]
        mov     cl,[bx+8]
        xor     ch,ch
        cmp     ax,H_NONE
        je      .none
        test    ax,H_DRV
        jnz     .drv
        test    ax,H_BN1
        jnz     .bn
        test    ax,H_INS
        jnz     .ins
        test    ax,H_PART
        jnz     .part
        jmp     .e
.drv:   cmp     byte [ext_sig],0
        je      .none
        and     ax,0FFFh
        add     ax,[off_drv]
        jmp     .e
.bn:    mov     ax,[bn1]
        or      ax,ax
        jz      .none
        jmp     .e
.ins:   cmp     byte [drv_src],0
        je      .none
        mov     ax,[src_ins]
        mov     cl,[src_len]
        jmp     .e
.part:  mov     al,[bx+9]
        mov     ah,16
        mul     ah
        add     ax,1BEh
        jmp     .e
.none:  xor     cx,cx
.e:     pop     bx
        ret

; AL = field -> value in sbuf, attribute in fattr
field_value:
        push    ax
        call    sb_reset
        mov     byte [fattr],A_VAL
        call    field_rec
        mov     al,[bx+9]
        mov     [farg],al
        mov     dx,[bx+2]
        pop     ax
        cmp     byte [page],0
        jne     .call
        cmp     byte [boot_ok],0
        jne     .call
        SBS     s_dash
        ret
.call:  jmp     dx

; ---- value routines (sbuf) ----
v_jump: mov     al,[sec_boot]
        call    sb_hex2
        mov     al,' '
        call    sb_chr
        mov     al,[sec_boot+1]
        call    sb_hex2
        mov     al,' '
        call    sb_chr
        mov     al,[sec_boot+2]
        call    sb_hex2
        mov     al,[sec_boot]
        cmp     al,0EBh
        je      .s
        cmp     al,0E9h
        jne     .r
        mov     ax,[sec_boot+1]
        add     ax,3
        jmp     .t
.s:     mov     al,[sec_boot+1]
        cbw
        add     ax,2
.t:     SBS     s_tocode
        or      ah,ah
        jnz     .t4
        call    sb_hex2
        jmp     .th
.t4:    call    sb_hex4
.th:
        mov     al,'h'
        call    sb_chr
.r:     ret

v_oem:  mov     si,sec_boot+3
        mov     cx,8
        jmp     sb_fixed

v_word: ; generic: word at [farg] of the boot sector
        mov     bl,[farg]
        xor     bh,bh
        mov     ax,[sec_boot+bx]
        jmp     sb_dec16

v_byte: mov     bl,[farg]
        xor     bh,bh
        mov     al,[sec_boot+bx]
        xor     ah,ah
        jmp     sb_dec16

v_spc:  mov     al,[sec_boot+0Dh]
        xor     ah,ah
        push    ax
        call    sb_dec16
        SBS     s_lpar
        pop     ax
        mul     word [sec_boot+0Bh]
        call    sb_dec32
        SBS     s_bytes
        ret

v_total:
        mov     ax,[sec_boot+13h]
        xor     dx,dx
        or      ax,ax
        jnz     .t
        mov     ax,[sec_boot+20h]
        mov     dx,[sec_boot+22h]
.t:     push    ax
        push    dx
        call    sb_dec32
        pop     dx
        pop     ax
        jmp     sb_size

v_media:
        mov     al,[sec_boot+15h]
        call    sb_hex2
        mov     al,'h'
        call    sb_chr
        mov     al,[sec_boot+15h]
        mov     si,media_tab
.l:     mov     ah,[si]
        or      ah,ah
        jz      .r
        cmp     ah,al
        je      .f
        add     si,3
        jmp     .l
.f:     mov     si,[si+1]
        mov     al,' '
        call    sb_chr
        jmp     sb_str
.r:     ret

v_spf:  mov     ax,[sec_boot+16h]
        xor     dx,dx
        or      ax,ax
        jnz     .p
        mov     ax,[sec_boot+24h]
        mov     dx,[sec_boot+26h]
.p:     jmp     sb_dec32

v_hidden:
        mov     ax,[sec_boot+1Ch]
        mov     dx,[sec_boot+1Eh]
        jmp     sb_dec32

v_drive:
        cmp     byte [ext_sig],0
        jne     .d
        SBS     s_oldbpb
        ret
.d:     mov     bx,[off_drv]
        mov     al,[sec_boot+bx]
        call    sb_drive
        mov     byte [fattr],A_GOOD
        cmp     al,[cur_drive]
        je      .r
        mov     byte [fattr],A_BAD
.r:     ret

v_serial:
        cmp     byte [ext_sig],0
        je      .no
        mov     bx,[off_drv]
        mov     ax,[sec_boot+bx+5]
        call    sb_hex4
        mov     al,'-'
        call    sb_chr
        mov     ax,[sec_boot+bx+3]
        jmp     sb_hex4
.no:    SBS     s_dash
        ret

v_label:
        mov     cx,11
        mov     ax,7
        jmp     v_ext29
v_fstype:
        mov     cx,8
        mov     ax,18
v_ext29:
        cmp     byte [ext_sig],29h
        jne     .no
        add     ax,[off_drv]
        add     ax,sec_boot
        mov     si,ax
        jmp     sb_fixed
.no:    SBS     s_dash
        ret

v_bootfiles:
        mov     ax,[bn1]
        or      ax,ax
        jz      .none
        add     ax,sec_boot
        mov     si,ax
        call    sb_name83
        mov     ax,[bn2]
        or      ax,ax
        jz      .r
        add     ax,sec_boot
        push    ax
        mov     al,' '
        call    sb_chr
        pop     si
        call    sb_name83
.r:     ret
.none:  SBS     s_nonenamed
        ret

v_sig:  mov     si,sec_boot
v_sig2: mov     ax,[si+1FEh]
        cmp     ax,0AA55h
        jne     .bad
        SBS     s_sigok
        mov     byte [fattr],A_GOOD
        ret
.bad:   push    ax
        call    sb_hex2
        mov     al,' '
        call    sb_chr
        pop     ax
        mov     al,ah
        call    sb_hex2
        SBS     s_sigbad
        mov     byte [fattr],A_BAD
        ret

v_origin:
        mov     si,[origin]
        or      si,si
        jnz     .s
        mov     si,s_dash
.s:     jmp     sb_str

v_drvsrc:
        mov     al,[drv_src]
        cmp     al,1
        je      .bios
        cmp     al,2
        je      .byte
        SBS     s_src0
        mov     byte [fattr],A_TXT
        ret
.bios:  SBS     s_src1
        mov     byte [fattr],A_GOOD
        ret
.byte:  SBS     s_src2a
        mov     ax,[drv_off]
        cmp     ah,0
        je      .b1
        call    sb_hex4
        jmp     .b2
.b1:    call    sb_hex2
.b2:    SBS     s_src2b
        mov     byte [fattr],A_WARN
        ret

v_sysfiles:
        mov     bl,[sysck]
        xor     bh,bh
        shl     bx,1
        mov     si,[sysck_tab+bx]
        mov     al,[sysck_attr+bx]
        mov     [fattr],al
        cmp     byte [sysck],1
        jne     .s
        call    strict_dos
        jc      .s
        mov     si,s_sys1s
.s:     jmp     sb_str

; ---- MBR page ----
v_mbrcode:
        mov     si,[mbr_origin]
        jmp     sb_str

v_part: mov     al,[farg]
        mov     ah,16
        mul     ah
        add     ax,sec_mbr+1BEh
        mov     di,ax
        mov     al,[di+4]
        or      al,al
        jnz     .p
        SBS     s_pempty
        mov     byte [fattr],A_DIM
        ret
.p:     call    sb_hex2
        mov     al,'h'
        call    sb_chr
        mov     al,' '
        call    sb_chr
        mov     al,[di+4]
        call    ptype_name
        call    sb_str
        test    byte [di],80h
        jz      .na
        SBS     s_pactive
        mov     byte [fattr],A_GOOD
.na:    SBS     s_pstart
        mov     ax,[di+8]
        mov     dx,[di+10]
        call    sb_dec32
        SBS     s_psize
        mov     ax,[di+12]
        mov     dx,[di+14]
        push    ax
        push    dx
        call    sb_dec32
        SBS     s_psect
        pop     dx
        pop     ax
        jmp     sb_size

; AL = type -> SI = name
ptype_name:
        mov     si,ptype_tab
.l:     cmp     byte [si],0FFh
        je      .o
        cmp     [si],al
        je      .f
        add     si,3
        jmp     .l
.f:     mov     si,[si+1]
        ret
.o:     mov     si,s_pt_other
        ret

v_mbrsig:
        mov     si,sec_mbr
        jmp     v_sig2

v_geom: mov     ax,[g_cyl]
        call    sb_dec16
        SBS     s_gcyl
        mov     ax,[g_heads]
        call    sb_dec16
        SBS     s_gheads
        mov     ax,[g_spt]
        call    sb_dec16
        SBS     s_gspt
        LD32    g_total
        jmp     sb_size

; ===========================================================================
; drawing
draw_all:
        ; clear
        mov     di,scr
        mov     ax,0720h
        mov     cx,2000
        rep     stosw
        call    draw_title
        call    draw_keys
        cmp     byte [nodrive],0
        jne     .err
        cmp     byte [st_err],0
        jne     .nl
        call    draw_legend
.nl:    call    draw_map
        cmp     byte [st_err],0
        jne     .err
        call    draw_cellinfo
        cmp     byte [hexmode],0
        jne     .hex
        call    draw_fields
        call    draw_verdict
        jmp     .msg
.hex:   call    draw_hex
        jmp     .msg
.err:   call    draw_error
.msg:   cmp     byte [msg_on],0
        je      .r
        mov     byte [msg_on],0
        mov     si,mbuf
        mov     dh,R_VERD
        mov     bl,NVERD
        mov     ah,[msg_attr]
        call    wrap
.r:     ret

draw_title:
        mov     dh,R_TITLE
        mov     ah,A_TITLE
        mov     al,' '
        call    hline
        call    sb_reset
        SBS     s_title
        mov     al,[cur_drive]
        call    drv2letter
        call    sb_chr
        SBS     s_tbios
        mov     al,[cur_drive]
        call    sb_hex2
        SBS     s_th
        cmp     byte [nodrive],0
        jne     .nod
        cmp     byte [is_hdd],0
        jne     .hd
        mov     bl,[ftype]
        cmp     bl,6
        jbe     .ft
        xor     bl,bl
.ft:    xor     bh,bh
        shl     bx,1
        mov     si,[ftype_tab+bx]
        call    sb_str
        jmp     .w
.hd:    SBS     s_thd
        LD32    g_total
        mov     cx,2048
        call    div32_16
        call    sb_dec32
        SBS     s_mb
        jmp     .w
.nod:   SBS     s_tnone
.w:     mov     dx,0001h
        call    gotoxy
        mov     si,sbuf
        mov     ah,A_TITLE
        mov     cx,74
        call    putsw
        cmp     byte [opt_write],0
        je      .r
        mov     dx,R_TITLE*256+76
        call    gotoxy
        mov     si,s_tw
        mov     ah,1Eh
        call    puts
.r:     ret

draw_keys:
        mov     dh,R_KEYS
        mov     ah,A_KEYS
        mov     al,' '
        call    hline
        mov     dx,R_KEYS*256+1
        call    gotoxy
        call    sb_reset
        cmp     byte [hexmode],0
        je      .n
        SBS     s_keyshex
        jmp     .p
.n:     SBS     s_keys
        cmp     byte [is_hdd],0
        je      .k2
        SBS     s_keytab
.k2:    cmp     byte [opt_write],0
        je      .k3
        SBS     s_keyw
.k3:    SBS     s_keyesc
.p:     mov     si,sbuf
        mov     ah,A_KEYS
        jmp     puts

draw_legend:
        mov     dx,R_LEG*256+1
        call    gotoxy
        mov     ah,A_DIM
        mov     si,s_leg
        call    puts
        xor     bp,bp
.l:     cmp     byte [fslot_idx+bp],0FFh
        je      .n
        mov     bx,bp
        mov     ah,[fslot_attr+bx]
        mov     al,0DBh
        stosw
        mov     al,' '
        stosw
        push    di
        call    slot_name
        call    sb_reset
        call    sb_name83
        pop     di
        mov     ah,A_TXT
        mov     si,sbuf
        call    puts
        mov     ax,0720h
        stosw
        stosw
.n:     inc     bp
        cmp     bp,3
        jb      .l
        mov     ah,A_TXT
        mov     al,0B0h
        stosw
        mov     ax,0720h
        stosw
        mov     si,s_legdata
        mov     ah,A_DIM
        jmp     puts

draw_map:
        xor     cx,cx
.c:     cmp     cl,[ncells]
        jae     .lab
        mov     al,cl
        call    cell_range
        mov     bl,[cr_reg]
        xor     bh,bh
        mov     al,[reg_kind+bx]
        mov     [cr_kind],al
        cmp     al,K_DATA
        je      .data
        cmp     al,K_UNK
        je      .unk
        mov     bl,al
        mov     ah,[kind_attr+bx]
        mov     al,0DBh
        ; one cell per sector: every second one shaded
        mov     bl,[cr_reg]
        shl     bx,1
        shl     bx,1
        cmp     word [reg_count+bx+2],0
        jne     .put
        mov     dx,[reg_count+bx]
        shr     bx,1
        shr     bx,1
        cmp     dl,[reg_cells+bx]
        jne     .put
        or      dh,dh
        jnz     .put
        test    byte [cr_j],1
        jz      .put
        mov     al,0B2h
        jmp     .put
.data:  call    cell_file
        cmp     al,0FFh
        je      .free
        mov     bl,al
        mov     ah,[fslot_attr+bx]
        mov     al,0DBh
        jmp     .put
.free:  mov     ax,07B0h
        jmp     .put
.unk:   mov     ax,08FAh
.put:   cmp     cl,[cur_cell]
        jne     .put2
        mov     ax,0FDBh
.put2:  mov     dh,R_MAP
        mov     dl,cl
        add     dl,MAPX
        call    gotoxy
        stosw
        inc     cx
        jmp     .c
.lab:   ; area names under the map
        xor     bx,bx
.lb:    cmp     bl,[nregs]
        jae     .mark
        mov     dh,R_LABEL
        mov     dl,[reg_first+bx]
        add     dl,MAPX
        call    gotoxy
        mov     al,[reg_kind+bx]
        push    bx
        mov     bl,al
        mov     ah,[kind_attr+bx]
        cmp     ah,A_DIM
        jne     .la
        mov     ah,A_TXT
.la:    shl     bx,1
        mov     si,[kind_short+bx]
        mov     dx,[kind_tiny+bx]
        pop     bx
        mov     cl,[reg_cells+bx]
        xor     ch,ch
        push    si
        push    cx
.ln:    cmp     byte [si],0
        je      .lfit
        inc     si
        loop    .ln
        pop     cx
        pop     si
        mov     si,dx
        jmp     .lput
.lfit:  pop     cx
        pop     si
.lput:
        push    bx
        call    putsw
        pop     bx
        inc     bx
        jmp     .lb
.mark:  ret

draw_cellinfo:
        cmp     byte [ncells],0
        je      .r
        mov     al,[cur_cell]
        call    cell_range
        call    sb_reset
        LD32    cr_first
        cmp     ax,[cr_last]
        jne     .many
        cmp     dx,[cr_last+2]
        jne     .many
        SBS     s_sector
        call    sb_dec32
        SBS     s_chs
        LD32    cr_first
        call    sb_chs
        jmp     .nm
.many:  SBS     s_sectors
        call    sb_dec32
        mov     al,'-'
        call    sb_chr
        LD32    cr_last
        call    sb_dec32
        SBS     s_chs
        LD32    cr_first
        call    sb_chs
        SBS     s_to
        LD32    cr_last
        call    sb_chs
.nm:    SBS     s_rpar2
        mov     bl,[cr_reg]
        xor     bh,bh
        mov     bl,[reg_kind+bx]
        mov     [cr_kind],bl
        shl     bx,1
        mov     si,[kind_long+bx]
        call    sb_str
        mov     byte [cr_file],0FFh
        cmp     byte [cr_kind],K_DATA
        jne     .p1
        call    cell_file
        mov     [cr_file],al
        cmp     al,0FFh
        je      .p1
        SBS     s_dashsp
        mov     bl,al
        xor     bh,bh
        mov     bp,bx
        call    slot_name
        call    sb_name83
.p1:    mov     dx,R_CELL*256+1
        call    gotoxy
        mov     si,sbuf
        mov     ah,A_VAL
        mov     cx,78
        call    putsw
        ; second line: what this area is
        call    sb_reset
        mov     al,[cr_file]
        cmp     al,0FFh
        je      .kind
        mov     bl,al
        xor     bh,bh
        mov     bp,bx
        call    slot_name
        call    sb_name83
        mov     bx,bp
        shl     bx,1
        mov     si,[fslot_expl+bx]
        call    sb_str
        jmp     .p2
.kind:  mov     bl,[cr_kind]
        xor     bh,bh
        cmp     bl,K_BOOT
        jne     .k
        cmp     byte [is_hdd],0
        je      .k
        mov     si,x_k_pboot
        call    sb_str
        jmp     .p2
.k:     shl     bx,1
        mov     si,[kind_expl+bx]
        call    sb_str
.p2:    mov     dx,(R_CELL+1)*256+1
        call    gotoxy
        mov     si,sbuf
        mov     ah,A_TXT
        mov     cx,78
        call    putsw
.r:     ret

draw_fields:
        call    page_info
        ; header line
        call    sb_reset
        cmp     byte [page],0
        jne     .hm
        cmp     byte [is_hdd],0
        jne     .hp
        SBS     s_hboot
        mov     al,[cur_drive]
        call    drv2letter
        call    sb_chr
        mov     al,':'
        call    sb_chr
        jmp     .hd
.hp:    SBS     s_hpboot
        mov     al,[part_sel]
        cmp     al,0FFh
        je      .hpn
        inc     al
        xor     ah,ah
        call    sb_dec16
        SBS     s_hpsec
        LD32    boot_lba
        call    sb_dec32
        jmp     .hd
.hpn:   SBS     s_hnopart
        jmp     .hd
.hm:    SBS     s_hmbr
.hd:    mov     dh,R_HEAD
        mov     si,sbuf
        call    sepline
        cmp     byte [is_hdd],0
        je      .fl
        mov     dx,R_HEAD*256+62
        call    gotoxy
        mov     si,s_tabmbr
        cmp     byte [page],0
        je      .tb
        mov     si,s_tabboot
.tb:    mov     ah,A_HTXT
        call    puts
.fl:    ; the fields
        xor     cx,cx
.f:     cmp     cl,[pg_count]
        jae     .sep
        push    cx
        mov     al,cl
        call    field_value
        pop     cx
        push    cx
        ; position
        mov     al,cl
        mov     dl,1
        mov     bx,64
        cmp     byte [pg_cols],1
        je      .pos
        mov     bx,24
        cmp     al,NFROWS
        jb      .pos
        sub     al,NFROWS
        mov     dl,41
.pos:   add     al,R_FLD
        mov     dh,al
        call    gotoxy
        ; label
        mov     al,cl
        call    field_rec
        mov     si,[bx]
        mov     bx,64
        cmp     byte [pg_cols],1
        je      .w
        mov     bx,24
.w:     mov     ah,A_LBL
        call    is_sel
        jne     .l1
        mov     ah,A_SEL
.l1:    push    cx
        mov     cx,14
        call    putsw
        pop     cx
        ; value
        mov     ah,[fattr]
        call    is_sel
        jne     .v1
        mov     ah,A_SEL
.v1:    mov     si,sbuf
        mov     cx,bx
        call    putsw
        pop     cx
        inc     cx
        jmp     .f
.sep:   ; explanation of the selected field
        call    cur_fsel
        mov     al,[bx]
        call    field_rec
        mov     si,[bx]
        mov     dh,R_SEP
        call    sepline
        call    cur_fsel
        mov     al,[bx]
        call    field_rec
        mov     si,[bx+4]
        or      si,si
        jnz     .ex
        mov     al,[bx+9]
        mov     [farg],al
        call    sb_reset
        call    x_part
        mov     si,sbuf
.ex:    mov     dh,R_EXPL
        mov     bl,2
        mov     ah,A_TXT
        jmp     wrap

; CL = field -> ZF=1 when it is the selected one
is_sel: push    bx
        push    ax
        call    cur_fsel
        cmp     cl,[bx]
        pop     ax
        pop     bx
        ret

; dynamic explanation of a partition entry
x_part: mov     al,[farg]
        mov     ah,16
        mul     ah
        add     ax,sec_mbr+1BEh
        mov     di,ax
        SBS     s_xp1
        mov     al,[farg]
        inc     al
        xor     ah,ah
        call    sb_dec16
        cmp     byte [di+4],0
        jne     .u
        SBS     s_xpempty
        ret
.u:     SBS     s_xp2
        mov     ax,[di+8]
        mov     dx,[di+10]
        call    sb_dec32
        SBS     s_xp3
        mov     ax,[di+12]
        mov     dx,[di+14]
        call    sb_dec32
        SBS     s_xp4
        test    byte [di],80h
        jz      .na
        SBS     s_xpact
        ret
.na:    SBS     s_xpnact
        ret

; the conclusion at the bottom
draw_verdict:
        call    sb_reset
        mov     byte [vattr],A_TXT
        cmp     byte [page],0
        jne     .mbr
        cmp     byte [boot_ok],0
        jne     .b
        cmp     byte [part_sel],0FFh
        jne     .berr
        SBS     s_v_nopart
        mov     byte [vattr],A_BAD
        jmp     .out
.berr:  SBS     s_v_berr
        mov     al,[boot_err]
        call    sb_ioerr
        mov     byte [vattr],A_BAD
        jmp     .out
.b:     cmp     byte [noboot],2
        jne     .b1
        SBS     s_v_nocode
        mov     byte [vattr],A_BAD
        jmp     .out
.b1:    cmp     byte [noboot],1
        jne     .b2
        SBS     s_v_mkfs
        mov     byte [vattr],A_WARN
        jmp     .out
.b2:    cmp     word [sec_boot+1FEh],0AA55h
        je      .b3
        SBS     s_v_nosig
        mov     byte [vattr],A_BAD
        jmp     .out
.b3:    cmp     byte [sysck],2
        jne     .b4
        SBS     s_v_order
        mov     byte [vattr],A_BAD
        jmp     .out
.b4:    cmp     byte [sysck],3
        jne     .b5
        SBS     s_v_miss
        mov     byte [vattr],A_BAD
        jmp     .out
.b5:    mov     al,[drv_src]
        cmp     al,1
        jne     .b6
        SBS     s_v_bios
        mov     byte [vattr],A_GOOD
        jmp     .out
.b6:    cmp     al,2
        je      .byte
        SBS     s_v_unk
        jmp     .out
.byte:  ; reads the drive byte: compare with this drive
        SBS     s_v_rd1
        mov     ax,[drv_off]
        or      ah,ah
        jnz     .b16
        call    sb_hex2
        jmp     .b17
.b16:   call    sb_hex4
.b17:   SBS     s_v_rd1b
        mov     bx,[drv_off]
        mov     al,[sec_boot+bx]
        mov     [vbyte],al
        call    sb_drive
        SBS     s_v_rd2
        mov     al,[vbyte]
        cmp     al,[cur_drive]
        jne     .mis
        mov     byte [vattr],A_GOOD
        cmp     byte [is_hdd],0
        jne     .hok
        cmp     al,0
        jne     .asb
        SBS     s_v_aok
        jmp     .out
.asb:   SBS     s_v_bok1
        call    sb_drive
        SBS     s_v_bok2
        mov     byte [vattr],A_WARN
        jmp     .out
.hok:   SBS     s_v_hok
        jmp     .out
.mis:   mov     byte [vattr],A_BAD
        SBS     s_v_mis1
        mov     al,[cur_drive]
        call    sb_drive
        SBS     s_v_mis2
        mov     al,[vbyte]
        call    sb_drive
        mov     al,'.'
        call    sb_chr
        cmp     byte [is_hdd],0
        jne     .out
        cmp     byte [vbyte],0
        jne     .out
        SBS     s_v_swap
        jmp     .out
.mbr:   cmp     byte [part_sel],0FFh
        jne     .m1
        SBS     s_v_mnopart
        mov     byte [vattr],A_BAD
        jmp     .out
.m1:    SBS     s_v_mbr1
        LD32    boot_lba
        call    sb_dec32
        SBS     s_v_mbr2
        mov     byte [vattr],A_GOOD
.out:   mov     si,sbuf
        mov     dh,R_VERD
        mov     bl,NVERD
        mov     ah,[vattr]
        jmp     wrap

; AL = BIOS error -> text
sb_ioerr:
        mov     si,ioerr_tab
.l:     mov     ah,[si]
        cmp     ah,0FFh
        je      .unk
        cmp     ah,al
        je      .f
        add     si,3
        jmp     .l
.f:     mov     si,[si+1]
        jmp     sb_str
.unk:   push    ax
        SBS     s_ioerr
        pop     ax
        call    sb_hex2
        mov     al,'h'
        jmp     sb_chr

draw_error:
        call    sb_reset
        cmp     byte [nodrive],0
        je      .rd
        SBS     s_e_nod1
        mov     al,[cur_drive]
        call    sb_drive
        SBS     s_e_nod2
        jmp     .p
.rd:    SBS     s_e_read
        mov     al,[cur_drive]
        call    sb_drive
        SBS     s_e_read2
        mov     al,[st_err]
        call    sb_ioerr
        mov     al,'.'
        call    sb_chr
.p:     mov     si,sbuf
        mov     dh,R_HEAD+1
        mov     bl,2
        mov     ah,A_BAD
        call    wrap
        mov     si,s_e_hint2
        cmp     byte [nodrive],0
        jne     .h
        mov     si,s_e_hint
.h:
        mov     dh,R_HEAD+4
        mov     bl,2
        mov     ah,A_TXT
        jmp     wrap

; hex view of the current page's sector
draw_hex:
        call    page_info
        ; colour of each byte
        mov     di,bytemap
        mov     cx,512
        mov     al,A_TXT
        rep     stosb
        xor     cx,cx
.fl:    cmp     cl,[pg_count]
        jae     .spec
        push    cx
        mov     al,cl
        call    field_range
        mov     dl,03h
        call    paint
        pop     cx
        inc     cx
        jmp     .fl
.spec:  cmp     byte [page],0
        jne     .sg
        cmp     byte [ext_sig],0
        je      .sg
        mov     ax,[off_drv]
        mov     cx,1
        mov     dl,A_WARN
        call    paint
.sg:    mov     ax,1FEh
        mov     cx,2
        mov     dl,0Dh
        call    paint
        call    cur_fsel
        mov     al,[bx]
        call    field_range
        mov     dl,A_SEL
        call    paint
        ; header
        call    sb_reset
        SBS     s_hexh
        cmp     byte [page],0
        je      .h1
        SBS     s_hexmbr
        jmp     .h2
.h1:    SBS     s_hexboot
.h2:    SBS     s_hexbytes
        mov     ax,[hexbase]
        call    sb_hex4
        mov     al,'-'
        call    sb_chr
        mov     ax,[hexbase]
        add     ax,255
        call    sb_hex4
        SBS     s_hexsel
        call    cur_fsel
        mov     al,[bx]
        call    field_rec
        mov     si,[bx]
        call    sb_str
        mov     si,sbuf
        mov     dh,R_HEAD
        call    sepline
        ; the bytes
        mov     si,sec_boot
        cmp     byte [page],0
        je      .src
        mov     si,sec_mbr
.src:   mov     [hx_src],si
        xor     cx,cx           ; row
.row:   cmp     cx,16
        jae     .r
        mov     dh,cl
        add     dh,R_FLD
        mov     dl,1
        call    gotoxy
        mov     ax,cx
        push    cx
        mov     cl,4
        shl     ax,cl
        pop     cx
        add     ax,[hexbase]
        mov     [hx_off],ax
        call    sb_reset
        call    sb_hex4
        mov     si,sbuf
        mov     ah,A_DIM
        call    puts
        mov     ax,0720h
        stosw
        stosw
        push    cx
        xor     cx,cx
.b:     mov     bx,[hx_off]
        add     bx,cx
        mov     ah,[bytemap+bx]
        mov     si,[hx_src]
        mov     al,[si+bx]
        push    ax
        call    sb_reset
        call    sb_hex2
        pop     ax
        mov     al,[sbuf]
        stosw
        mov     al,[sbuf+1]
        stosw
        mov     ax,0720h
        stosw
        inc     cx
        cmp     cx,16
        jb      .b
        stosw
        xor     cx,cx
.a:     mov     bx,[hx_off]
        add     bx,cx
        mov     ah,[bytemap+bx]
        mov     si,[hx_src]
        mov     al,[si+bx]
        cmp     al,20h
        jb      .dot
        cmp     al,7Eh
        jbe     .ch
.dot:   mov     al,'.'
.ch:    stosw
        inc     cx
        cmp     cx,16
        jb      .a
        pop     cx
        inc     cx
        jmp     .row
.r:     mov     dx,(R_FLD+16)*256+1
        call    gotoxy
        mov     si,hexleg
.hl:    lodsb
        or      al,al
        jz      .hle
        mov     ah,al
        call    puts
        jmp     .hl
.hle:   ret

; AX = offset, CX = length, DL = colour -> bytemap
paint:  jcxz    .r
        mov     bx,ax
.l:     cmp     bx,512
        jae     .r
        mov     [bytemap+bx],dl
        inc     bx
        loop    .l
.r:     ret

; ===========================================================================
; changes (/W): the drive byte of a floppy boot sector, and restore

; sbuf holds the question; AH = attr -> AX = key
ask_key:
        mov     [ask_attr],ah
        mov     si,sbuf
        mov     di,abuf
        mov     cx,SBLEN
        rep     movsb
        call    draw_all
        mov     si,abuf
        mov     dh,R_VERD
        mov     bl,NVERD
        mov     ah,[ask_attr]
        call    wrap
        call    show_screen
        xor     ah,ah
        int     16h
        ret

; sbuf holds the question -> CF=0 yes, CF=1 no
ask_yn: mov     si,sbuf
        mov     di,ybuf
        mov     cx,SBLEN
        rep     movsb
.k:     mov     si,ybuf
        mov     di,sbuf
        mov     cx,SBLEN
        rep     movsb
        mov     ah,A_WARN
        call    ask_key
        call    upcase
        cmp     al,'Y'
        je      .y
        cmp     al,'N'
        je      .n
        cmp     al,27
        je      .n
        jmp     .k
.y:     clc
        ret
.n:     stc
        ret

; message from sbuf (AH = attr), shown once
set_msg:
        mov     [msg_attr],ah
        mov     si,sbuf
        mov     di,mbuf
        mov     cx,SBLEN
        rep     movsb
        mov     byte [msg_on],1
        ret

msg_str:                        ; SI = text, AH = attr
        push    ax
        call    sb_reset
        call    sb_str
        pop     ax
        jmp     set_msg

; checks shared by E and R. CF=1: message set
edit_ok:
        mov     ah,A_WARN
        mov     si,s_m_needw
        cmp     byte [opt_write],0
        je      .no
        mov     si,s_m_onlyfl
        cmp     byte [is_hdd],0
        jne     .no
        mov     si,s_m_nodisk
        cmp     byte [boot_ok],0
        je      .no
        ; backup file name
        mov     al,[cur_drive]
        call    drv2letter
        mov     [fname+6],al
        clc
        ret
.no:    call    msg_str
        stc
        ret

do_edit:
        call    edit_ok
        jc      .r
        mov     si,s_m_nobyte
        mov     ah,A_WARN
        cmp     byte [ext_sig],0
        je      .msg
.ask:   call    sb_reset
        SBS     s_q_drv1
        mov     bx,[off_drv]
        mov     al,[sec_boot+bx]
        call    sb_drive
        SBS     s_q_drv2
        mov     ah,A_WARN
        call    ask_key
        cmp     al,27
        je      .r
        mov     ah,0
        cmp     al,'0'
        je      .got
        mov     ah,1
        cmp     al,'1'
        je      .got
        mov     ah,80h
        cmp     al,'8'
        je      .got
        jmp     .ask
.got:   mov     [newdrv],ah
        mov     bx,[off_drv]
        cmp     ah,[sec_boot+bx]
        jne     .conf
        mov     si,s_m_same
        mov     ah,A_WARN
        jmp     .msg
.conf:  call    sb_reset
        SBS     s_q_w1
        mov     al,[newdrv]
        call    sb_drive
        SBS     s_q_w2
        mov     al,[cur_drive]
        call    sb_drive
        SBS     s_q_w3
        SBS     fname
        SBS     s_q_w4
        call    ask_yn
        jc      .r
        call    backup_save
        jc      .r
        ; patch and write
        mov     si,sec_boot
        mov     di,secnew
        mov     cx,256
        rep     movsw
        mov     bx,[off_drv]
        mov     al,[newdrv]
        mov     [secnew+bx],al
        xor     ax,ax
        xor     dx,dx
        mov     si,secnew
        call    write_lba
        jc      .werr
        call    load_drive
        call    sb_reset
        SBS     s_m_done1
        mov     al,[newdrv]
        call    sb_drive
        SBS     s_m_done2
        SBS     fname
        SBS     s_m_done3
        mov     ah,A_GOOD
        jmp     set_msg
.werr:  call    write_err
        ret
.msg:   call    msg_str
.r:     ret

; AL = error of write_lba -> message
write_err:
        push    ax
        call    sb_reset
        pop     ax
        cmp     al,03h
        jne     .o
        SBS     s_m_wprot
        jmp     .s
.o:     cmp     al,0FDh
        jne     .b
        SBS     s_m_differ
        jmp     .s
.b:     SBS     s_m_werr
        call    sb_ioerr
        mov     al,')'
        call    sb_chr
.s:     mov     ah,A_BAD
        call    set_msg
        call    load_drive
        ret

; keep the original: write BOOTV_x.SEC once. CF=1: message set
backup_save:
        mov     ax,3D00h
        mov     dx,fname
        int     21h
        jc      .new
        ; already there: it must belong to this disk
        mov     bx,ax
        mov     ah,3Fh
        mov     cx,512
        mov     dx,secold
        int     21h
        pushf
        push    ax
        mov     ah,3Eh
        int     21h
        pop     ax
        popf
        jc      .other
        cmp     ax,512
        jne     .other
        call    same_serial
        jne     .other
        clc
        ret
.other: call    sb_reset
        SBS     fname
        SBS     s_m_other
        mov     ah,A_BAD
        call    set_msg
        stc
        ret
.new:   mov     ah,3Ch
        xor     cx,cx
        mov     dx,fname
        int     21h
        jc      .fail
        mov     bx,ax
        mov     ah,40h
        mov     cx,512
        mov     dx,sec_boot
        int     21h
        pushf
        push    ax
        mov     ah,3Eh
        int     21h
        pop     ax
        popf
        jc      .fail
        cmp     ax,512
        jne     .fail
        clc
        ret
.fail:  call    sb_reset
        SBS     s_m_bakfail1
        SBS     fname
        SBS     s_m_bakfail2
        mov     ah,A_BAD
        call    set_msg
        stc
        ret

; ZF=1 when secold has the serial number of sec_boot
same_serial:
        mov     bx,[off_drv]
        mov     ax,[secold+bx+3]
        cmp     ax,[sec_boot+bx+3]
        jne     .r
        mov     ax,[secold+bx+5]
        cmp     ax,[sec_boot+bx+5]
.r:     ret

do_restore:
        call    edit_ok
        jc      .r
        mov     ax,3D00h
        mov     dx,fname
        int     21h
        jnc     .op
        call    sb_reset
        SBS     s_m_nobak1
        SBS     fname
        SBS     s_m_nobak2
        mov     ah,A_WARN
        jmp     set_msg
.op:    mov     bx,ax
        mov     ah,3Fh
        mov     cx,512
        mov     dx,secold
        int     21h
        pushf
        push    ax
        mov     ah,3Eh
        int     21h
        pop     ax
        popf
        jc      .bad
        cmp     ax,512
        jne     .bad
        cmp     word [secold+1FEh],0AA55h
        jne     .bad
        cmp     byte [ext_sig],0
        je      .cmp
        call    same_serial
        jne     .other
.cmp:   mov     si,secold
        mov     di,sec_boot
        mov     cx,256
        repe    cmpsw
        jne     .ask
        mov     si,s_m_isorig
        mov     ah,A_GOOD
        jmp     msg_str
.ask:   call    sb_reset
        SBS     s_q_r1
        SBS     fname
        SBS     s_q_r2
        mov     al,[cur_drive]
        call    sb_drive
        SBS     s_q_r3
        call    ask_yn
        jc      .r
        xor     ax,ax
        xor     dx,dx
        mov     si,secold
        call    write_lba
        jc      .werr
        call    load_drive
        mov     si,s_m_restored
        mov     ah,A_GOOD
        jmp     msg_str
.werr:  jmp     write_err
.bad:   call    sb_reset
        SBS     fname
        SBS     s_m_badbak
        mov     ah,A_BAD
        jmp     set_msg
.other: call    sb_reset
        SBS     fname
        SBS     s_m_other
        mov     ah,A_BAD
        jmp     set_msg
.r:     ret

; ===========================================================================
; data
cur_drive       db      0
opt_write       db      0
mono            db      0
vseg            dw      0B800h
fname           db      'BOOTV_A.SEC',0

; patterns
pat_invpt       db      'Invalid partition table'
pat_invpt_l     equ     $-pat_invpt
pat_command     db      'COMMAND COM'
pat_nboot       db      'not a bootable'
pat_kernel      db      'KERNEL  SYS'
pat_ibmbio      db      'IBMBIO  COM'
pat_ntldr       db      'NTLDR'
pat_bootmgr     db      'BOOTMGR'
pat_winboot     db      'WINBOOT SYS'
pat_invsys      db      'Invalid system disk'
pat_nonsys      db      'Non-System disk'
pat_io          db      'IO      SYS'

; pattern, length, origin
orig_tab:
        dw      pat_nboot, 14, s_or_mkfs
        dw      pat_kernel, 11, s_or_freedos
        dw      pat_ibmbio, 11, s_or_pcdos
        dw      pat_bootmgr, 7, s_or_vista
        dw      pat_ntldr, 5, s_or_nt
        dw      pat_winboot, 11, s_or_win9x
        dw      pat_invsys, 19, s_or_win9x
        dw      pat_nonsys, 15, s_or_ms4
        dw      pat_io, 11, s_or_msdos
        dw      0

names_tab:
        db      'IO      SYS'
        db      'MSDOS   SYS'
        db      'IBMBIO  COM'
        db      'IBMDOS  COM'
        db      'KERNEL  SYS'
        db      'WINBOOT SYS'
        db      'NTLDR      '
        db      'BOOTMGR    '
        db      0

s_or_mkfs       db      'mkfs/mtools: no boot',0
s_or_freedos    db      'FreeDOS',0
s_or_pcdos      db      'PC DOS / DR-DOS',0
s_or_vista      db      'Windows Vista or later',0
s_or_nt         db      'Windows NT/2000/XP',0
s_or_win9x      db      'Windows 95/98 (DOS 7)',0
s_or_ms4        db      'MS-DOS 4.0 - 6.22',0
s_or_ms3        db      'MS-DOS 3.x',0
s_or_msdos      db      'MS-DOS',0
s_or_unknown    db      'unknown',0
s_or_nocode     db      'none (no jump)',0
s_or_mbrdos     db      'DOS/Windows FDISK',0
s_or_mbrnone    db      'none (empty)',0

; fields of the boot sector page (left column, then right column)
fields_boot:
        FLD     l_jump,   v_jump,     x_jump,   0, 3, 0
        FLD     l_oem,    v_oem,      x_oem,    3, 8, 0
        FLD     l_bps,    v_word,     x_bps,    0Bh, 2, 0Bh
        FLD     l_spc,    v_spc,      x_spc,    0Dh, 1, 0
        FLD     l_res,    v_word,     x_res,    0Eh, 2, 0Eh
        FLD     l_nfats,  v_byte,     x_nfats,  10h, 1, 10h
        FLD     l_rootent,v_word,     x_rootent,11h, 2, 11h
        FLD     l_total,  v_total,    x_total,  13h, 2, 0
        FLD     l_media,  v_media,    x_media,  15h, 1, 0
        FLD     l_spf,    v_spf,      x_spf,    16h, 2, 0
        FLD     l_spt,    v_word,     x_spt,    18h, 2, 18h
        FLD     l_heads,  v_word,     x_heads,  1Ah, 2, 1Ah
        FLD     l_hidden, v_hidden,   x_hidden, 1Ch, 4, 0
        FLD     l_drive,  v_drive,    x_drive,  H_DRV+0, 1, 0
        FLD     l_serial, v_serial,   x_serial, H_DRV+3, 4, 0
        FLD     l_label,  v_label,    x_label,  H_DRV+7, 11, 0
        FLD     l_fstype, v_fstype,   x_fstype, H_DRV+18, 8, 0
        FLD     l_bootf,  v_bootfiles,x_bootf,  H_BN1, 11, 0
        FLD     l_sig,    v_sig,      x_sig,    1FEh, 2, 0
        FLD     l_origin, v_origin,   x_origin, H_NONE, 0, 0
        FLD     l_drvsrc, v_drvsrc,   x_drvsrc, H_INS, 4, 0
        FLD     l_sysf,   v_sysfiles, x_sysf,   H_NONE, 0, 0
NBOOTF  equ     ($-fields_boot)/FREC

fields_mbr:
        FLD     l_mcode,  v_mbrcode,  x_mcode,  0, 0, 0
        FLD     l_p1,     v_part,     0,        H_PART, 16, 0
        FLD     l_p2,     v_part,     0,        H_PART, 16, 1
        FLD     l_p3,     v_part,     0,        H_PART, 16, 2
        FLD     l_p4,     v_part,     0,        H_PART, 16, 3
        FLD     l_sig,    v_mbrsig,   x_sig,    1FEh, 2, 0
        FLD     l_geom,   v_geom,     x_geom,   H_NONE, 0, 0
NMBRF   equ     ($-fields_mbr)/FREC

l_jump          db      'Jump',0
l_oem           db      'OEM name',0
l_bps           db      'Bytes/sector',0
l_spc           db      'Sect./cluster',0
l_res           db      'Reserved',0
l_nfats         db      'FAT copies',0
l_rootent       db      'Root entries',0
l_total         db      'Total sectors',0
l_media         db      'Media byte',0
l_spf           db      'Sectors/FAT',0
l_spt           db      'Sect./track',0
l_heads         db      'Heads',0
l_hidden        db      'Hidden sect.',0
l_drive         db      'Drive number',0
l_serial        db      'Serial number',0
l_label         db      'Volume label',0
l_fstype        db      'FS type text',0
l_bootf         db      'Boot files',0
l_sig           db      'Signature',0
l_origin        db      'Boot code by',0
l_drvsrc        db      'Drive from',0
l_sysf          db      'System files',0
l_mcode         db      'MBR code by',0
l_p1            db      'Partition 1',0
l_p2            db      'Partition 2',0
l_p3            db      'Partition 3',0
l_p4            db      'Partition 4',0
l_geom          db      'BIOS geometry',0

x_jump  db 'The first 3 bytes: a jump over the data table (BPB) to the boot code. DOS also checks it to see that the disk is formatted.',0
x_oem   db 'Name of the program that wrote this boot sector (FORMAT or SYS). DOS does not use it.',0
x_bps   db 'Size of one sector in bytes. 512 on every PC floppy and hard disk.',0
x_spc   db 'DOS gives space to files in clusters (blocks) of this many sectors.',0
x_res   db 'Sectors before the first FAT. Normally 1: only this boot sector.',0
x_nfats db 'The FAT (File Allocation Table) records which clusters belong to which file. DOS keeps 2 copies for safety.',0
x_rootent db 'How many files and folders fit into the root directory (32 bytes each).',0
x_total db 'Sectors in this file system. Together with the sector size it gives the disk size.',0
x_media db 'Short code for the disk type, also the first byte of the FAT. F0h = 3.5" 1.44 MB floppy, F8h = hard disk.',0
x_spf   db 'Size of one FAT copy in sectors.',0
x_spt   db 'Sectors on one track. The boot code needs it to turn a sector number into cylinder/head/sector for the BIOS.',0
x_heads db 'Number of heads (sides). Also needed to turn a sector number into cylinder/head/sector.',0
x_hidden db 'Sectors on the disk before this partition (MBR and gap). Always 0 on a floppy.',0
x_drive db 'The BIOS drive this boot code reads from: A: (00h), B: (01h), C: (80h). FORMAT writes A: (00h) on every floppy - also when it formats drive B:.',0
x_serial db 'Volume serial number. FORMAT makes it from the date and time. DOS uses it to notice a disk change.',0
x_label db 'Copy of the volume label (FORMAT /V). The real label is an entry in the root directory.',0
x_fstype db 'Text only: "FAT12" or "FAT16". DOS does not read it, it calculates the type itself.',0
x_bootf db 'The system files the boot code looks for in the root directory and loads. IO.SYS comes first.',0
x_sig   db 'The last 2 bytes must be 55h AAh. Most BIOSes do not start a boot sector without them.',0
x_origin db 'Which system wrote this boot code, recognized by the texts and file names in it.',0
x_drvsrc db 'Where the boot code gets the drive to load DOS from: from the BIOS (register DL, the drive it was started from) or from the drive number byte.',0
x_sysf  db 'MS-DOS boot code only looks at the first two entries of the root directory: IO.SYS must be the 1st, MSDOS.SYS the 2nd.',0
x_mcode db 'Code the BIOS runs first on a hard disk. It finds the active partition and loads that partition',27h,'s boot sector to 0000:7C00.',0
x_geom  db 'The geometry the BIOS reports (INT 13h). BOOTVIEW uses it to turn sector numbers into cylinder/head/sector.',0

s_xp1   db 'Entry ',0
s_xpempty db ' of the partition table is empty.',0
s_xp2   db ' of the partition table: starts at sector ',0
s_xp3   db ', ',0
s_xp4   db ' sectors long. ',0
s_xpact db 'Active: the MBR code boots this partition.',0
s_xpnact db 'Not active: the MBR code does not boot it.',0

media_tab:
        db      0F0h
        dw      s_m_f0
        db      0F8h
        dw      s_m_f8
        db      0F9h
        dw      s_m_f9
        db      0FCh
        dw      s_m_fc
        db      0FDh
        dw      s_m_fd
        db      0FEh
        dw      s_m_fe
        db      0FFh
        dw      s_m_ff
        db      0
s_m_f0  db      '3.5" 1.44 MB',0
s_m_f8  db      'hard disk',0
s_m_f9  db      '720K / 1.2M',0
s_m_fc  db      '5.25" 180K',0
s_m_fd  db      '5.25" 360K',0
s_m_fe  db      '5.25" 160K',0
s_m_ff  db      '5.25" 320K',0

ptype_tab:
        db      01h
        dw      s_pt01
        db      04h
        dw      s_pt04
        db      05h
        dw      s_pt05
        db      06h
        dw      s_pt06
        db      07h
        dw      s_pt07
        db      0Bh
        dw      s_pt0b
        db      0Ch
        dw      s_pt0b
        db      0Eh
        dw      s_pt06
        db      0Fh
        dw      s_pt05
        db      82h
        dw      s_pt82
        db      83h
        dw      s_pt83
        db      0FFh
s_pt01  db      'FAT12',0
s_pt04  db      'FAT16 (under 32 MB)',0
s_pt05  db      'extended',0
s_pt06  db      'FAT16',0
s_pt07  db      'NTFS/HPFS',0
s_pt0b  db      'FAT32',0
s_pt82  db      'Linux swap',0
s_pt83  db      'Linux',0
s_pt_other db   'other',0
s_pempty db     'empty',0
s_pactive db    ', active',0
s_pstart db     ', from sector ',0
s_psize db      ', ',0
s_psect db      ' sectors',0

ioerr_tab:
        db      01h
        dw      s_io01
        db      02h
        dw      s_io02
        db      03h
        dw      s_io03
        db      04h
        dw      s_io04
        db      06h
        dw      s_io06
        db      08h
        dw      s_io08
        db      09h
        dw      s_io09
        db      0Ch
        dw      s_io0c
        db      10h
        dw      s_io10
        db      20h
        dw      s_io20
        db      40h
        dw      s_io40
        db      80h
        dw      s_io80
        db      0AAh
        dw      s_io80
        db      0FEh
        dw      s_iofe
        db      0FFh
s_io01  db      'the BIOS does not know this command (01h)',0
s_io02  db      'no address mark: unformatted disk? (02h)',0
s_io03  db      'the disk is write-protected (03h)',0
s_io04  db      'sector not found (04h)',0
s_io06  db      'disk changed (06h)',0
s_io08  db      'DMA overrun (08h)',0
s_io09  db      'DMA across a 64 KB boundary (09h)',0
s_io0c  db      'unknown media type (0Ch)',0
s_io10  db      'CRC error: damaged sector (10h)',0
s_io20  db      'controller failure (20h)',0
s_io40  db      'seek failed (40h)',0
s_io80  db      'no disk in the drive, or drive not ready (80h)',0
s_iofe  db      'the sector is beyond cylinder 1023 (CHS limit)',0
s_ioerr db      'BIOS error ',0

kind_attr       db      0Dh, 08h, 0Ch, 04h, 0Bh, 03h, 0Ah, 07h, 08h
kind_short      dw      k_s_mbr, k_s_gap, k_s_boot, k_s_res, k_s_fat1, k_s_fat2, k_s_root, k_s_data, k_s_unk
kind_tiny       dw      k_t_mbr, k_s_gap, k_t_boot, k_t_res, k_t_fat1, k_t_fat2, k_t_root, k_t_data, k_t_unk
kind_long       dw      k_l_mbr, k_l_gap, k_l_boot, k_l_res, k_l_fat1, k_l_fat2, k_l_root, k_l_data, k_l_unk
kind_expl       dw      x_k_mbr, x_k_gap, x_k_boot, x_k_res, x_k_fat1, x_k_fat2, x_k_root, x_k_data, x_k_unk
k_s_mbr  db     'MBR',0
k_t_mbr  db     'M',0
k_t_boot db     'B',0
k_t_res  db     'res',0
k_t_fat1 db     'F1',0
k_t_fat2 db     'F2',0
k_t_root db     'ROOT',0
k_t_data db     'DATA',0
k_t_unk  db     '?',0
k_s_gap  db     'gap',0
k_s_boot db     'BOOT',0
k_s_res  db     'reserved',0
k_s_fat1 db     'FAT 1',0
k_s_fat2 db     'FAT 2',0
k_s_root db     'ROOT DIR',0
k_s_data db     'DATA AREA',0
k_s_unk  db     'unknown',0
k_l_mbr  db     'Master Boot Record (MBR)',0
k_l_gap  db     'Gap before the partition',0
k_l_boot db     'Boot sector',0
k_l_res  db     'Reserved sectors',0
k_l_fat1 db     'FAT, copy 1',0
k_l_fat2 db     'FAT, copy 2',0
k_l_root db     'Root directory',0
k_l_data db     'Data area',0
k_l_unk  db     'Unknown',0
x_k_mbr  db     'The BIOS loads this sector first from a hard disk. It starts a partition.',0
x_k_gap  db     'Unused sectors between the MBR and the partition (rest of the 1st track).',0
x_k_boot db     'The BIOS loads this one sector to 0000:7C00 and runs it. Holds the BPB.',0
x_k_pboot db    'The MBR code loads this sector to 0000:7C00 and runs it. Holds the BPB.',0
x_k_res  db     'More reserved sectors (FAT32 keeps a backup boot sector here).',0
x_k_fat1 db     'File Allocation Table: a map of which clusters each file uses.',0
x_k_fat2 db     'Second copy of the FAT, kept in case the first one gets damaged.',0
x_k_root db     'Root directory: 32 bytes per file - name, size, date and first cluster.',0
x_k_data db     'Data area: the contents of the files and folders, in clusters.',0
x_k_unk  db     'No valid data table (BPB), so BOOTVIEW cannot tell what is in here.',0

fslot_attr      db      0Eh, 06h, 09h
fslot_expl      dw      x_f_sys, x_f_sys, x_f_cmd
x_f_sys db      ' is stored here. The boot code finds it in the root directory.',0
x_f_cmd db      ' is stored here: the DOS prompt, started after the system files.',0

sysck_tab       dw      s_dash, s_sys1, s_sys2, s_sys3, s_sys4
sysck_attr      dw      A_TXT, A_GOOD, A_BAD, A_BAD, A_WARN
s_sys1  db      'OK: found',0
s_sys1s db      'OK: 1st and 2nd entry',0
s_sys2  db      'not 1st/2nd entry!',0
s_sys3  db      'missing!',0
s_sys4  db      'root not readable',0

ftype_tab       dw      s_ft0, s_ft1, s_ft2, s_ft3, s_ft4, s_ft5, s_ft5
s_ft0   db      'floppy drive',0
s_ft1   db      '360 KB 5.25" floppy drive',0
s_ft2   db      '1.2 MB 5.25" floppy drive',0
s_ft3   db      '720 KB 3.5" floppy drive',0
s_ft4   db      '1.44 MB 3.5" floppy drive',0
s_ft5   db      '2.88 MB 3.5" floppy drive',0

s_title db      'BOOTVIEW 1.0  ',0B3h,'  Drive ',0
s_tbios db      ': = BIOS drive ',0
s_th    db      'h  ',0B3h,'  ',0
s_thd   db      'hard disk, ',0
s_tnone db      'not in the BIOS',0
s_tw    db      '/W',0
s_keys  db      27,26,' Map  ',24,25,' Field  PgUp/PgDn Area  H Hex  A-D Drive',0
s_keytab db     '  Tab MBR',0
s_keyw  db      '  E Edit  R Restore',0
s_keyesc db     '  Esc Quit',0
s_keyshex db    24,25,' Field  PgUp/PgDn Half  H or Esc Back',0
s_leg   db      'Map: ',0
s_legdata db    'data',0

s_dash  db      '-',0
s_dashsp db     ' - ',0
s_sppar db      0FFh,'(',0
s_hpar  db      'h)',0
s_lpar  db      ' (',0
s_bytes db      ' bytes)',0
s_eq    db      ' = ',0
s_kb    db      ' KB',0
s_mb    db      ' MB',0
s_nochs db      'beyond CHS',0
s_tocode db     ' -> code at ',0
s_oldbpb db     '- (old BPB)',0
s_nonenamed db  'none named',0
s_sigok db      '55 AA = valid',0
s_sigbad db     ' = missing!',0
s_src0  db      'not found',0
s_src1  db      'BIOS (DL)',0
s_src2a db      'byte ',0
s_src2b db      'h - BIOS ignored',0
s_gcyl  db      ' cylinders, ',0
s_gheads db     ' heads, ',0
s_gspt  db      ' sectors',0
s_sector db     'Sector ',0
s_sectors db    'Sectors ',0
s_chs   db      ' (CHS ',0
s_to    db      ' to ',0
s_rpar2 db      ')  ',0
s_hboot db      'Boot sector - sector 0 of drive ',0
s_hpboot db     'Partition boot sector - partition ',0
s_hpsec db      ', sector ',0
s_hnopart db    '- no partition found',0
s_hmbr  db      'Master Boot Record (MBR) - sector 0',0
s_tabmbr db     'Tab: MBR',0
s_tabboot db    'Tab: boot sector',0
s_hexh  db      'Hex: ',0
hexleg  db      03h,'cyan',0,07h,' = BPB  ',0,0Eh,'yellow',0,07h,' = drive byte  ',0
        db      0Dh,'magenta',0,07h,' = signature  ',0,70h,'inverse',0,07h,' = selected field',0,0
s_hexboot db    'boot sector',0
s_hexmbr db     'MBR',0
s_hexbytes db   ', bytes ',0
s_hexsel db     ', selected: ',0

; verdicts
s_v_nopart db   'No partition to start: the MBR has no active DOS partition.',0
s_v_berr db     'The partition boot sector cannot be read: ',0
s_v_nocode db   'No boot code here (no jump at the start): this disk cannot start anything.',0
s_v_mkfs db     'This boot code cannot start DOS: it only prints a message. FORMAT /S or SYS puts DOS boot code here.',0
s_v_nosig db    'The 55h AAh signature is missing: most BIOSes refuse to start this boot sector.',0
s_v_order db    'IO.SYS and MSDOS.SYS are not the first two root entries: the boot code stops with "Non-System disk or disk error".',0
s_v_miss db     'The system files are missing: the boot code stops with "Non-System disk or disk error".',0
s_v_bios db     'The boot code loads DOS from the drive the BIOS started it from (DL): it works from A:, B: or C:.',0
s_v_unk db      'BOOTVIEW could not find how this boot code picks its drive.',0
s_v_rd1 db      'The boot code ignores the BIOS and loads DOS from the drive in byte ',0
s_v_rd1b db     'h: ',0
s_v_rd2 db      '. ',0
s_v_aok db      'This disk is in A: (00h), so it boots here.',0
s_v_bok1 db     'It boots only when started as ',0
s_v_bok2 db     ' (from a boot menu) - not with "swap floppy drives".',0
s_v_hok db      'That is this disk, so it boots here.',0
s_v_mis1 db     'Started from ',0
s_v_mis2 db     ' it would load DOS from ',0
s_v_swap db     ' "Swap floppy drives" makes this drive A: and it boots.',0
s_v_mnopart db  'No active partition: the MBR code would stop with "Missing operating system" or similar.',0
s_v_mbr1 db     'The BIOS loads this MBR from C: (80h). Its code loads the boot sector of the active partition (sector ',0
s_v_mbr2 db     ') and starts it with the drive in DL.',0

; errors
s_e_nod1 db     'The BIOS reports no drive ',0
s_e_nod2 db     '.',0
s_e_read db     'Cannot read sector 0 of drive ',0
s_e_read2 db    ': ',0
s_e_hint2 db    'Press A, B, C or D for another drive. Esc quits.',0
s_e_hint db     'Insert a disk and press the drive letter again to read it, or A, B, C, D for another drive. Esc quits.',0

; edit and restore
s_m_needw db    'Changes are switched off. Start BOOTVIEW with /W to change the drive byte (E) or restore the original (R).',0
s_m_onlyfl db   'BOOTVIEW changes floppy disks only.',0
s_m_nodisk db   'There is no readable boot sector to change.',0
s_m_nobyte db   'This boot sector has no drive number byte (old BPB): nothing to change.',0
s_m_same db     'The drive byte already has this value.',0
s_q_drv1 db     'New drive byte - now ',0
s_q_drv2 db     '. Press 0 = A: (00h), 1 = B: (01h), 8 = C: (80h), Esc = cancel.',0
s_q_w1  db      'Write drive byte ',0
s_q_w2  db      ' into the boot sector of drive ',0
s_q_w3  db      '? The original sector is saved to ',0
s_q_w4  db      ' first.   Y = write   N = cancel',0
s_m_done1 db    'Done: the drive byte is now ',0
s_m_done2 db    '. The original sector is in ',0
s_m_done3 db    ' - R puts it back.',0
s_m_wprot db    'The disk is write-protected. Nothing was changed.',0
s_m_differ db   'Written, but the sector read back is different! Check the disk.',0
s_m_werr db     'Writing failed (',0
s_m_other db    ' holds the boot sector of another disk (other serial number). Rename or delete it first.',0
s_m_bakfail1 db 'Could not save ',0
s_m_bakfail2 db ' in this folder (disk full or write-protected?). Nothing was changed.',0
s_m_nobak1 db   'No ',0
s_m_nobak2 db   ' in this folder: there is nothing to restore (E makes it).',0
s_m_badbak db   ' is not a saved boot sector.',0
s_m_isorig db   'The disk already has the saved original boot sector.',0
s_q_r1  db      'Write the saved boot sector from ',0
s_q_r2  db      ' back to drive ',0
s_q_r3  db      '?   Y = write   N = cancel',0
s_m_restored db 'Restored: the original boot sector is back on the disk.',0

help_txt:
 db 'BOOTVIEW 1.0 - shows the boot sector of a floppy or hard disk and explains it',13,10
 db 'Bits und Bolts bub_tools',13,10,13,10
 db 'BOOTVIEW [d:] [/W]',13,10,13,10
 db '  d:   A: or B: = floppy drive (BIOS drive 00h / 01h)',13,10
 db '       C: or D: = hard disk (BIOS drive 80h / 81h)',13,10
 db '       The letters follow the BIOS, not DOS: with "swap floppy drives"',13,10
 db '       on, A: here is the drive the BIOS boots from.',13,10
 db '  /W   allow changes on floppies: E sets the drive number byte of the',13,10
 db '       boot sector, R puts the original back. The original is saved',13,10
 db '       to BOOTV_A.SEC / BOOTV_B.SEC in the current folder first.',13,10,13,10
 db 'Keys: arrows = map and fields, H = hex view, Tab = MBR (hard disks),',13,10
 db '      A-D = other drive or read again, Esc = quit.',13,10
 db 'Reads with the BIOS (INT 13h) only. Nothing is written without /W.',13,10,'$'
bad_txt db 'BOOTVIEW: bad option. BOOTVIEW /? shows the help.',13,10,'$'

; ===========================================================================
section .bss
bss_start:
argend          resw    1
dmabuf          resw    1
oldcur          resw    1
cur_cell        resb    1
page            resb    1
fsel            resb    2
hexmode         resb    1
hexbase         resw    1
pg_tab          resw    1
pg_count        resb    1
pg_cols         resb    1
fattr           resb    1
farg            resb    1
vattr           resb    1
vbyte           resb    1
newdrv          resb    1
ask_attr        resb    1
msg_on          resb    1
msg_attr        resb    1
w_attr          resb    1
w_row           resb    1
w_lines         resb    1
sbp             resw    1
io_tries        resb    1
io_err          resb    1
rl_dst          resw    1
wl_lba          resd    1
wl_src          resw    1
chs_c           resw    1
chs_h           resb    1
chs_s           resb    1
ra_start        resd    1
ra_count        resd    1
cap             resw    1
tmp32           resd    1
cr_reg          resb    1
cr_kind         resb    1
cr_file         resb    1
cr_j            resw    1
cr_n            resw    1
cr_r            resw    1
cr_q            resd    1
cr_first        resd    1
cr_last         resd    1
hx_src          resw    1
hx_off          resw    1
pbuf            resb    4

state_start:
st_err          resb    1
nodrive         resb    1
is_hdd          resb    1
ftype           resb    1
ndrv            resb    1
g_cyl           resw    1
g_heads         resw    1
g_spt           resw    1
g_total         resd    1
c_heads         resw    1
c_spt           resw    1
part_sel        resb    1
boot_ok         resb    1
boot_err        resb    1
boot_lba        resd    1
part_count      resd    1
bpb_ok          resb    1
fs_bits         resb    1
ext_sig         resb    1
off_drv         resw    1
drv_off         resw    1
bps             resw    1
spc             resw    1
nres            resw    1
nfats           resw    1
rootent         resw    1
bspt            resw    1
bheads          resw    1
totsec          resd    1
spf             resd    1
fat_start       resd    1
root_start      resd    1
root_secs       resw    1
data_start      resd    1
data_count      resd    1
rootclus        resd    1
root_ok         resb    1
drv_src         resb    1
src_ins         resw    1
src_len         resb    1
origin          resw    1
mbr_origin      resw    1
noboot          resb    1
bn1             resw    1
bn2             resw    1
sysck           resb    1
fslot_idx       resb    3
fslot_start     resd    3
fslot_cnt       resd    3
nregs           resb    1
reg_kind        resb    MAXREG
reg_start       resd    MAXREG
reg_count       resd    MAXREG
reg_cells       resb    MAXREG
reg_first       resb    MAXREG
ncells          resb    1
cell_reg        resb    MAPW
state_end:

sbuf            resb    SBLEN
mbuf            resb    SBLEN
abuf            resb    SBLEN
ybuf            resb    SBLEN
sec_mbr         resb    512
sec_boot        resb    512
sec_root        resb    512
secchk          resb    512
secnew          resb    512
secold          resb    512
bytemap         resb    512
dmaarea         resb    1024
scr             resb    4000
bss_end:
