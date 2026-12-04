; ---------------------------------------------------------------------------
; BOOTMENU.COM 1.0 - a boot menu in the MBR of hard disk C: that can start
; drive A:, drive B: (also with the A:/B: swap done in software) or C:.
; Bits und Bolts bub_tools.
;
;   BOOTMENU        show the state
;   BOOTMENU /I     install (or update) the boot menu on C:
;   BOOTMENU /U     remove it: the original MBR code comes back
;
; Hold Shift while the PC starts: the menu appears. Without Shift the PC
; starts from C: as before (the original MBR code runs), with no delay.
;
; On the disk: sector 0 = a small loader (the partition table stays as it
; is), sector 1 = the original MBR, sectors 2-9 = the menu. Sectors 1-9 must
; be unused (the gap before the first partition).
;
; 8086 or later. Build: nasm -f bin BOOTMENU.ASM -o bin/BOOTMENU.COM
; ---------------------------------------------------------------------------
        cpu     8086
        org     100h

STUB_AT   equ   0600h           ; the loader moves itself here
MENU_AT   equ   0800h           ; the menu is loaded here
ORIG_LBA  equ   1               ; original MBR
MENU_LBA  equ   2               ; first menu sector
MENU_SECS equ   8               ; menu sectors (4 KB)
NEED_SECS equ   MENU_LBA+MENU_SECS  ; sectors 0..9 are used
SIG_OFF   equ   430             ; 'BOOTMENU10' in sector 0

section .text
; ===========================================================================
; the installer (DOS)
start:
        cld
        mov     si,81h
        mov     cl,[80h]
        xor     ch,ch
        add     cx,si
.arg:   cmp     si,cx
        jae     .args
        lodsb
        cmp     al,' '
        jbe     .arg
        cmp     al,'/'
        jne     .bad
        cmp     si,cx
        jae     .bad
        lodsb
        and     al,0DFh
        cmp     al,'I'
        je      .i
        cmp     al,'U'
        je      .u
        cmp     al,'?' & 0DFh
        je      .help
        jmp     .bad
.i:     mov     byte [mode],1
        jmp     .arg
.u:     mov     byte [mode],2
        jmp     .arg
.help:  mov     dx,t_help
        call    print
        mov     ax,4C00h
        int     21h
.bad:   mov     dx,t_bad
        call    print
        mov     ax,4C02h
        int     21h
.args:  mov     dx,t_head
        call    print
        call    disk_state
        jc      exit1
        cmp     byte [mode],1
        je      do_install
        cmp     byte [mode],2
        je      do_remove
        mov     ax,4C00h
        int     21h
exit1:  mov     ax,4C01h
        int     21h
exit3:  mov     dx,t_cancel
        call    print
        mov     ax,4C03h
        int     21h

; read geometry, sector 0, and show what is there. CF = cannot go on
disk_state:
        push    es
        mov     ah,08h
        mov     dl,80h
        int     13h
        pop     es
        jc      .nohd
        or      dl,dl
        jz      .nohd
        mov     al,cl
        and     al,3Fh
        xor     ah,ah
        mov     [spt],ax
        mov     al,dh
        xor     ah,ah
        inc     ax
        mov     [heads],ax
        mov     al,ch
        mov     ah,cl
        mov     cl,6
        shr     ah,cl
        inc     ax
        mov     [cyls],ax
        mov     dx,t_geo
        call    print
        mov     ax,[cyls]
        call    pdec
        mov     dl,'/'
        call    pchr
        mov     ax,[heads]
        call    pdec
        mov     dl,'/'
        call    pchr
        mov     ax,[spt]
        call    pdec
        call    pcrlf
        ; sector 0
        xor     ax,ax
        mov     bx,mbr
        call    rd
        jc      .rerr
        cmp     word [mbr+510],0AA55h
        jne     .nosig
        ; first partition
        mov     word [first],0FFFFh
        mov     si,mbr+1BEh
        mov     cx,4
.p:     cmp     byte [si+4],0
        je      .pn
        cmp     word [si+10],0
        jne     .pn
        mov     ax,[si+8]
        cmp     ax,[first]
        jae     .pn
        mov     [first],ax
.pn:    add     si,16
        loop    .p
        mov     dx,t_first
        call    print
        mov     ax,[first]
        cmp     ax,0FFFFh
        jne     .pf
        mov     dx,t_nopart
        call    print
        jmp     .pi
.pf:    call    pdec
        call    pcrlf
.pi:    call    is_ours
        mov     dx,t_notinst
        jne     .st
        mov     dx,t_inst
.st:    call    print
        clc
        ret
.nohd:  mov     dx,t_nohd
        call    print
        stc
        ret
.rerr:  mov     dx,t_rerr
        call    print
        stc
        ret
.nosig: mov     dx,t_nosig
        call    print
        stc
        ret

; ZF=1 when sector 0 holds the boot menu loader
is_ours:
        mov     si,mbr+SIG_OFF
        mov     di,sig_text
        mov     cx,10
        repe    cmpsb
        ret

do_install:
        call    is_ours
        je      .upd
        ; a fresh install: sectors 1-9 must be free
        cmp     word [spt],NEED_SECS
        jb      .short
        mov     ax,[first]
        cmp     ax,NEED_SECS
        jb      .short
        mov     ax,1
.z:     cmp     ax,NEED_SECS
        jae     .zok
        push    ax
        mov     bx,sec
        call    rd
        pop     ax
        jc      .rerr
        mov     si,sec
        mov     cx,512
.zz:    cmp     byte [si],0
        jne     .used
        inc     si
        loop    .zz
        inc     ax
        jmp     .z
.short: mov     dx,t_short
        call    print
        jmp     exit1
.used:  push    ax
        mov     dx,t_used
        call    print
        pop     ax
        call    pdec
        call    pcrlf
        jmp     exit1
.rerr:  mov     dx,t_rerr
        call    print
        jmp     exit1
.zok:   mov     dx,t_qinst
        call    ask
        jc      exit3
        ; the original MBR: to a file, and to sector 1
        call    save_file
        jc      exit1
        mov     ax,ORIG_LBA
        mov     si,mbr
        call    wrv
        jc      .werr
        jmp     .menu
.upd:   mov     dx,t_qupd
        call    ask
        jc      exit3
.menu:  ; the menu, sectors 2-9
        mov     ax,MENU_LBA
        mov     si,menu_img
.m:     push    ax
        push    si
        call    wrv
        pop     si
        pop     ax
        jc      .werr
        add     si,512
        inc     ax
        cmp     ax,MENU_LBA+MENU_SECS
        jb      .m
        ; the loader into sector 0: loader code + this disk's table
        mov     si,stub_img
        mov     di,sec
        mov     cx,SIG_OFF+10
        rep     movsb
        mov     si,mbr+SIG_OFF+10
        mov     cx,512-SIG_OFF-10
        rep     movsb
        xor     ax,ax
        mov     si,sec
        call    wrv
        jc      .werr
        mov     dx,t_done
        call    print
        mov     ax,4C00h
        int     21h
.werr:  mov     dx,t_werr
        call    print
        jmp     exit1

do_remove:
        call    is_ours
        je      .ok
        mov     dx,t_notours
        call    print
        jmp     exit1
.ok:    mov     ax,ORIG_LBA
        mov     bx,orig
        call    rd
        jc      .rerr
        cmp     word [orig+510],0AA55h
        jne     .bad
        mov     si,orig+SIG_OFF
        mov     di,sig_text
        mov     cx,10
        repe    cmpsb
        je      .bad
        mov     dx,t_qrem
        call    ask
        jc      exit3
        ; original code + the current table
        mov     si,orig
        mov     di,sec
        mov     cx,SIG_OFF+10
        rep     movsb
        mov     si,mbr+SIG_OFF+10
        mov     cx,512-SIG_OFF-10
        rep     movsb
        xor     ax,ax
        mov     si,sec
        call    wrv
        jc      .werr
        ; clear sectors 1-9 again
        mov     di,sec
        mov     cx,256
        xor     ax,ax
        rep     stosw
        mov     ax,1
.c:     push    ax
        mov     si,sec
        call    wrv
        pop     ax
        jc      .werr
        inc     ax
        cmp     ax,NEED_SECS
        jb      .c
        mov     dx,t_removed
        call    print
        mov     ax,4C00h
        int     21h
.rerr:  mov     dx,t_rerr
        call    print
        jmp     exit1
.bad:   mov     dx,t_badorig
        call    print
        jmp     exit1
.werr:  mov     dx,t_werr
        call    print
        jmp     exit1

; BOOTMENU.MBR in the current folder: write it, or check that it holds this MBR
save_file:
        mov     ax,3D00h
        mov     dx,f_name
        int     21h
        jc      .new
        mov     bx,ax
        mov     ah,3Fh
        mov     cx,512
        mov     dx,orig
        int     21h
        pushf
        push    ax
        mov     ah,3Eh
        int     21h
        pop     ax
        popf
        jc      .diff
        cmp     ax,512
        jne     .diff
        mov     si,orig
        mov     di,mbr
        mov     cx,256
        repe    cmpsw
        jne     .diff
        clc
        ret
.diff:  mov     dx,t_fdiff
        call    print
        stc
        ret
.new:   mov     ah,3Ch
        xor     cx,cx
        mov     dx,f_name
        int     21h
        jc      .fail
        mov     bx,ax
        mov     ah,40h
        mov     cx,512
        mov     dx,mbr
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
        mov     dx,t_fsaved
        call    print
        clc
        ret
.fail:  mov     dx,t_ffail
        call    print
        stc
        ret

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
.y:     mov     dl,'Y'
        call    pchr
        call    pcrlf
        clc
        ret
.n:     mov     dl,'N'
        call    pchr
        call    pcrlf
        stc
        ret

; sector AX (0..9: cylinder 0, head 0) of C: to [BX]. CF on error
rd:     mov     cx,ax
        inc     cx
        mov     ax,0201h
        mov     dx,0080h
        mov     byte [tries],3
.t:     push    ax
        push    bx
        push    cx
        push    dx
        int     13h
        pop     dx
        pop     cx
        pop     bx
        pop     ax
        jnc     .ok
        push    ax
        push    dx
        xor     ah,ah
        int     13h
        pop     dx
        pop     ax
        dec     byte [tries]
        jnz     .t
        stc
.ok:    ret

; write [SI] to sector AX of C:, read back and compare. CF on error
wrv:    mov     [w_sec],ax
        mov     [w_src],si
        mov     cx,ax
        inc     cx
        mov     bx,si
        mov     ax,0301h
        mov     dx,0080h
        int     13h
        jc      .r
        mov     ax,[w_sec]
        mov     bx,vsec
        call    rd
        jc      .r
        mov     si,[w_src]
        mov     di,vsec
        mov     cx,256
        repe    cmpsw
        je      .r
        stc
.r:     ret

print:  mov     ah,09h
        int     21h
        ret
pchr:   mov     ah,02h
        int     21h
        ret
pcrlf:  mov     dl,13
        call    pchr
        mov     dl,10
        jmp     pchr
pdec:   xor     cx,cx
        mov     bx,10
.d:     xor     dx,dx
        div     bx
        push    dx
        inc     cx
        or      ax,ax
        jnz     .d
.p:     pop     dx
        add     dl,'0'
        call    pchr
        loop    .p
        ret

mode    db      0
sig_text db     'BOOTMENU10'
f_name  db      'BOOTMENU.MBR',0
t_head  db      'BOOTMENU 1.0 - boot menu for A:, B: and C: in the MBR of C:  (Bits und Bolts)',13,10,'$'
t_geo   db      'Hard disk C: (BIOS drive 80h), cylinders/heads/sectors: $'
t_first db      'First partition starts at sector $'
t_nopart db     '- (no partition)',13,10,'$'
t_inst  db      'Boot menu: INSTALLED. Hold Shift while the PC starts to see it.',13,10,'$'
t_notinst db    'Boot menu: not installed. BOOTMENU /I installs it.',13,10,'$'
t_nohd  db      'There is no hard disk C: (BIOS drive 80h).',13,10,'$'
t_rerr  db      'Cannot read the hard disk.',13,10,'$'
t_nosig db      'Sector 0 of C: has no 55h AAh signature: not a valid MBR. Nothing done.',13,10,'$'
t_short db      'Not enough room: the menu needs sectors 1-9 free before the first partition',13,10
        db      '(and at least 10 sectors per track). Nothing done.',13,10,'$'
t_used  db      'The gap before the first partition is in use (a disk manager or another boot',13,10
        db      'program?). Nothing done. First used sector: $'
t_qinst db      13,10,'Install the boot menu on C:?',13,10
        db      '- sector 0: the MBR code is replaced by the menu loader (partition table kept)',13,10
        db      '- sector 1: a copy of the original MBR, also saved to BOOTMENU.MBR here',13,10
        db      '- sectors 2-9: the menu',13,10
        db      'BOOTMENU /U puts the original back.  Y = install, N = cancel: $'
t_qupd  db      13,10,'The boot menu is installed. Write this version over it (the saved original',13,10
        db      'MBR in sector 1 is kept)?  Y = update, N = cancel: $'
t_qrem  db      13,10,'Remove the boot menu and put the original MBR code back (partition table',13,10
        db      'kept)?  Y = remove, N = cancel: $'
t_done  db      'Done. Hold Shift while the PC starts to get the menu; without Shift it starts',13,10
        db      'from C: as before.',13,10,'$'
t_removed db    'Done. The original MBR code is back, sectors 1-9 are cleared.',13,10,'$'
t_werr  db      'WRITING FAILED or the sector read back differs. Check the disk!',13,10
        db      'The original MBR is in BOOTMENU.MBR in this folder.',13,10,'$'
t_notours db    'The boot menu is not installed: nothing to remove.',13,10,'$'
t_badorig db    'Sector 1 does not hold a saved MBR. Nothing done. (Restore BOOTMENU.MBR by hand.)',13,10,'$'
t_fsaved db     'Original MBR saved to BOOTMENU.MBR.',13,10,'$'
t_fdiff db      'BOOTMENU.MBR here holds a different sector. Rename or delete it first.',13,10,'$'
t_ffail db      'Cannot write BOOTMENU.MBR in this folder. Nothing done.',13,10,'$'
t_cancel db     'Cancelled, nothing written.',13,10,'$'
t_bad   db      'Bad option. BOOTMENU /? shows the help.',13,10,'$'
t_help  db      'BOOTMENU 1.0 - boot menu for A:, B: and C: in the MBR of C:  (Bits und Bolts)',13,10,13,10
        db      '  BOOTMENU       show the state',13,10
        db      '  BOOTMENU /I    install the boot menu on C: (or update it)',13,10
        db      '  BOOTMENU /U    remove it: the original MBR code comes back',13,10,13,10
        db      'Hold Shift while the PC starts to get the menu:',13,10
        db      '  C  hard disk C: as usual        A  floppy A: (BIOS drive 00h)',13,10
        db      '  B  floppy B: (BIOS drive 01h)   S  floppy B: as drive 00h (software swap)',13,10
        db      'Without Shift the PC starts from C: as before, with no delay.',13,10
        db      'It uses sectors 0-9 of C: (the gap before the first partition must be free).',13,10,'$'

; the images written to the disk
stub_img        equ     section.stub.start
menu_img        equ     section.menu.start

; ===========================================================================
; the loader in sector 0 (runs at 0000:7C00, moves itself to 0000:0600)
section stub follows=.text vstart=STUB_AT
stub:
        cli
        xor     ax,ax
        mov     ss,ax
        mov     sp,7C00h
        mov     ds,ax
        mov     es,ax
        sti
        cld
        mov     si,7C00h
        mov     di,STUB_AT
        mov     cx,256
        rep     movsw
        jmp     0:st_go
st_go:  mov     [st_drive],dl
        mov     ah,02h          ; Shift held?
        int     16h
        test    al,03h
        jz      st_orig
        mov     bx,MENU_AT
        mov     cl,MENU_LBA+1
        mov     al,MENU_SECS
        call    st_read
        jc      st_err
        mov     dl,[st_drive]
        jmp     0:MENU_AT
st_orig:
        mov     bx,7C00h
        mov     cl,ORIG_LBA+1
        mov     al,1
        call    st_read
        jc      st_err
        cmp     word [7DFEh],0AA55h
        jne     st_err
        mov     dl,[st_drive]
        jmp     0:7C00h
; AL sectors from cylinder 0, head 0, sector CL to ES:BX
st_read:
        mov     [st_n],al
        mov     [st_sec],cl
        mov     byte [st_try],3
.t:     mov     ax,0200h
        mov     al,[st_n]
        xor     ch,ch
        mov     cl,[st_sec]
        xor     dh,dh
        mov     dl,[st_drive]
        push    bx
        int     13h
        pop     bx
        jnc     .ok
        xor     ah,ah
        mov     dl,[st_drive]
        int     13h
        dec     byte [st_try]
        jnz     .t
        stc
.ok:    ret
st_err: mov     si,st_msg
.p:     lodsb
        or      al,al
        jz      .h
        mov     ah,0Eh
        mov     bx,7
        int     10h
        jmp     .p
.h:     int     18h
        jmp     .h
st_msg  db      'BOOTMENU: cannot read the hard disk',13,10,0
st_drive db     0
st_n    db      0
st_sec  db      0
st_try  db      0
        times   SIG_OFF-($-stub) db 0
        db      'BOOTMENU10'
stub_end:

; ===========================================================================
; the menu (sectors 2-9, runs at 0000:0800)
section menu follows=stub vstart=MENU_AT
menu:
        cli
        xor     ax,ax
        mov     ds,ax
        mov     es,ax
        mov     ss,ax
        mov     sp,7C00h
        sti
        cld
        mov     [m_hdd],dl
        mov     ah,0Fh
        int     10h
        cmp     al,7
        jne     .col
        mov     word [m_vseg],0B000h
        jmp     .ft
.col:   cmp     al,3
        je      .ft
        cmp     al,2
        je      .ft
        mov     ax,0003h
        int     10h
.ft:    ; floppy drive types, before any swap
        mov     dl,0
        call    ftype
        mov     [m_ft0],bl
        mov     dl,1
        call    ftype
        mov     [m_ft1],bl

m_show: call    cls
        mov     si,s_title
        call    puts
        mov     si,s_opts1
        call    puts
        mov     bl,[m_ft0]
        call    put_ftype
        mov     si,s_opts2
        call    puts
        mov     bl,[m_ft1]
        call    put_ftype
        mov     si,s_opts3
        call    puts
        cmp     byte [m_swapped],0
        je      .k
        mov     si,s_swapon
        call    puts
.k:     xor     ah,ah
        int     16h
        and     al,0DFh
        cmp     al,'C'
        je      boot_c
        cmp     al,'A'
        je      boot_a
        cmp     al,'B'
        je      boot_b
        cmp     al,'S'
        je      boot_s
        jmp     .k

; DL = drive -> BL = BIOS type (0 = none)
ftype:  push    es
        mov     ah,08h
        xor     bx,bx
        xor     cx,cx
        int     13h
        pop     es
        jc      .no
        mov     al,cl
        and     al,3Fh
        jz      .no
        or      bl,bl
        jnz     .r
        mov     bl,0FFh         ; there, type unknown
.r:     ret
.no:    xor     bl,bl
        ret

put_ftype:
        xor     bh,bh
        cmp     bl,0FFh
        jne     .t
        mov     bl,7
.t:     cmp     bl,7
        jbe     .ok
        mov     bl,7
.ok:    shl     bx,1
        mov     si,[ft_tab+bx]
        jmp     puts

boot_c: call    cls
        mov     si,s_c
        call    puts
        mov     bx,7C00h
        mov     cx,ORIG_LBA+1
        mov     dl,[m_hdd]
        mov     [m_dl],dl
        call    rd_sect
        jc      rd_fail
        cmp     word [7DFEh],0AA55h
        jne     rd_fail
        jmp     go_boot

boot_a: mov     byte [m_rd],0
        mov     byte [m_dl],0
        mov     byte [m_phys],'A'
        jmp     boot_fl
boot_b: mov     byte [m_rd],1
        mov     byte [m_dl],1
        mov     byte [m_phys],'B'
        jmp     boot_fl
boot_s: call    install_swap
        mov     byte [m_rd],0
        mov     byte [m_dl],0
        mov     byte [m_phys],'B'

boot_fl:
        call    cls
        cmp     byte [m_swapped],0
        je      .ld
        mov     si,s_swap1
        call    puts
        mov     ax,[0413h]
        call    put_dec
        mov     si,s_swap2
        call    puts
.ld:    mov     si,s_load1
        call    puts
        mov     al,[m_phys]
        call    putc
        mov     si,s_load2
        call    puts
        mov     al,[m_rd]
        call    put_hex2
        mov     si,s_load3
        call    puts
        mov     bx,7C00h
        mov     cx,0001h
        mov     dl,[m_rd]
        call    rd_sect
        jc      rd_fail
        mov     si,s_loaded
        call    puts
        ; signature
        cmp     word [7DFEh],0AA55h
        je      .sig
        mov     si,s_nosig
        call    puts
.sig:   ; the drive byte
        mov     si,s_dbyte
        call    puts
        cmp     byte [7C26h],29h
        je      .ext
        cmp     byte [7C26h],28h
        je      .ext
        mov     si,s_oldbpb
        call    puts
        mov     byte [m_src],0FFh
        jmp     .start
.ext:   mov     byte [m_attr],0Fh
        mov     al,[7C24h]
        call    put_drive
        mov     byte [m_attr],07h
        call    newline
        ; where does the boot code take its drive from?
        call    scan_src
        mov     si,s_src
        call    puts
        mov     al,[m_src]
        mov     si,s_src0
        cmp     al,1
        jne     .s2
        mov     si,s_src1
.s2:    cmp     al,2
        jne     .s3
        mov     si,s_src2
.s3:    call    puts
.start: mov     si,s_start
        call    puts
        mov     al,[m_dl]
        call    put_drive
        mov     si,s_dot
        call    puts
        ; what will happen
        mov     al,[m_src]
        cmp     al,2
        jne     .v1
        mov     al,[7C24h]
        cmp     al,[m_dl]
        je      .match
        mov     byte [m_attr],0Ch
        mov     si,s_v_mis1
        call    puts
        mov     al,[7C24h]
        call    put_drive
        mov     si,s_v_mis2
        call    puts
        jmp     .vend
.match: mov     byte [m_attr],0Ah
        mov     si,s_v_match
        call    puts
        jmp     .vend
.v1:    cmp     al,1
        jne     .vend
        mov     byte [m_attr],0Ah
        mov     si,s_v_dl
        call    puts
.vend:  mov     byte [m_attr],07h
        mov     si,s_press
        call    puts
        xor     ah,ah
        int     16h
        cmp     al,27
        jne     go_boot
        jmp     m_show

; start the sector at 0000:7C00 with DL = m_dl
go_boot:
        call    newline
        mov     ah,02h          ; BIOS cursor below our text
        xor     bh,bh
        mov     dh,[m_row]
        xor     dl,dl
        int     10h
        mov     ah,01h
        mov     cx,0607h
        int     10h
        cli
        xor     ax,ax
        mov     ds,ax
        mov     es,ax
        mov     ss,ax
        mov     sp,7C00h
        sti
        mov     dl,[m_dl]
        xor     si,si
        xor     di,di
        xor     bx,bx
        jmp     0:7C00h

rd_fail:
        mov     byte [m_attr],0Ch
        mov     si,s_rdfail
        call    puts
        mov     al,[m_err]
        call    put_hex2
        mov     si,s_rdfail2
        call    puts
        mov     byte [m_attr],07h
        xor     ah,ah
        int     16h
        jmp     m_show

; read 1 sector, CX = cylinder/sector, DH = 0, DL = drive -> [BX]. CF: m_err
rd_sect:
        mov     byte [m_try],3
.t:     push    bx
        push    cx
        push    dx
        mov     ax,0201h
        xor     dh,dh
        int     13h
        pop     dx
        pop     cx
        pop     bx
        jnc     .ok
        mov     [m_err],ah
        push    dx
        xor     ah,ah
        int     13h
        pop     dx
        dec     byte [m_try]
        jnz     .t
        stc
.ok:    ret

; take 1 KB at the top of memory for the INT 13h hook that swaps 00h/01h
install_swap:
        cmp     byte [m_swapped],0
        jne     .r
        mov     ax,[0413h]
        dec     ax
        mov     [0413h],ax
        mov     cl,6
        shl     ax,cl
        mov     es,ax
        xor     di,di
        mov     si,hook
        mov     cx,hook_end-hook
        rep     movsb
        cli
        mov     ax,[13h*4]
        mov     [es:hk_old-hook],ax
        mov     ax,[13h*4+2]
        mov     [es:hk_old-hook+2],ax
        mov     word [13h*4],0
        mov     [13h*4+2],es
        sti
        xor     ax,ax
        mov     es,ax
        mov     byte [m_swapped],1
.r:     ret

; MOV [drive byte],DL = uses the BIOS drive; MOV DL,[drive byte] = uses the byte
scan_src:
        mov     byte [m_src],0
        mov     si,pat_save
        call    find_pats
        jc      .rd
        mov     byte [m_src],1
        ret
.rd:    mov     si,pat_read
        call    find_pats
        jc      .r
        mov     byte [m_src],2
.r:     ret

; SI = two patterns (4 bytes, 3 bytes). CF=0 when one is in 7C00..7DFF
find_pats:
        mov     cx,4
        call    find
        jnc     .r
        add     si,4
        mov     cx,3
        call    find
.r:     ret

; SI = pattern, CX = length -> CF=0 when found in the sector at 7C00
find:   push    si
        mov     di,7C00h
        mov     dx,512
        sub     dx,cx
.p:     push    cx
        push    si
        push    di
        repe    cmpsb
        pop     di
        pop     si
        pop     cx
        je      .f
        inc     di
        dec     dx
        jnz     .p
        pop     si
        stc
        ret
.f:     pop     si
        clc
        ret

; ---- screen (direct video memory, cursor in m_row/m_col)
cls:    push    es
        mov     es,[m_vseg]
        xor     di,di
        mov     ax,0720h
        mov     cx,2000
        rep     stosw
        pop     es
        mov     word [m_row],0
        mov     byte [m_attr],07h
        mov     ah,01h
        mov     cx,2000h
        int     10h
        ret

; AL = char. 10 = new line, 1 = next byte is the colour
putc:   cmp     al,10
        je      newline
        push    ax
        push    di
        push    es
        mov     es,[m_vseg]
        push    ax
        mov     al,[m_row]
        mov     ah,80
        mul     ah
        add     al,[m_col]
        adc     ah,0
        shl     ax,1
        mov     di,ax
        pop     ax
        mov     ah,[m_attr]
        stosw
        pop     es
        pop     di
        pop     ax
        inc     byte [m_col]
        cmp     byte [m_col],80
        jb      .r
        jmp     newline
.r:     ret
newline:
        mov     byte [m_col],0
        cmp     byte [m_row],24
        jae     .r
        inc     byte [m_row]
.r:     ret

puts:   lodsb
        or      al,al
        jz      .e
        cmp     al,1
        jne     .c
        lodsb
        mov     [m_attr],al
        jmp     puts
.c:     call    putc
        jmp     puts
.e:     ret

put_hex2:
        push    ax
        push    cx
        mov     ah,al
        mov     cl,4
        shr     al,cl
        call    .d
        mov     al,ah
        and     al,0Fh
        call    .d
        pop     cx
        pop     ax
        ret
.d:     add     al,'0'
        cmp     al,'9'
        jbe     .o
        add     al,7
.o:     jmp     putc

put_dec:
        xor     cx,cx
        mov     bx,10
.d:     xor     dx,dx
        div     bx
        push    dx
        inc     cx
        or      ax,ax
        jnz     .d
.p:     pop     ax
        add     al,'0'
        call    putc
        loop    .p
        ret

; AL = BIOS drive -> "B: (01h)"
put_drive:
        push    ax
        cmp     al,2
        jb      .f
        cmp     al,80h
        jb      .q
        cmp     al,83h
        ja      .q
        sub     al,80h-2
.f:     add     al,'A'
        call    putc
        mov     al,':'
        call    putc
        jmp     .h
.q:     mov     al,'?'
        call    putc
.h:     mov     si,s_par
        call    puts
        pop     ax
        call    put_hex2
        mov     si,s_hpar
        jmp     puts

; ---- the INT 13h hook: BIOS drives 00h and 01h change places (copied to the top of memory)
hook:   cmp     dl,1
        ja      .pass
        mov     [cs:hk_fn-hook],ah
        xor     dl,1
        pushf
        call    far [cs:hk_old-hook]
        pushf
        cmp     byte [cs:hk_fn-hook],08h
        je      .k
        xor     dl,1
.k:     popf
        retf    2
.pass:  jmp     far [cs:hk_old-hook]
hk_old  dd      0
hk_fn   db      0
hook_end:

pat_save db     88h,16h,24h,7Ch, 88h,56h,24h
pat_read db     8Ah,16h,24h,7Ch, 8Ah,56h,24h

m_vseg  dw      0B800h
m_row   db      0
m_col   db      0
m_attr  db      07h
m_hdd   db      80h
m_ft0   db      0
m_ft1   db      0
m_swapped db    0
m_rd    db      0
m_dl    db      0
m_phys  db      0
m_src   db      0
m_err   db      0
m_try   db      0

ft_tab  dw      f0, f1, f2, f3, f4, f5, f5, f7
f0      db      1,08h,'not present',1,07h,0
f1      db      '360 KB',0
f2      db      '1.2 MB',0
f3      db      '720 KB',0
f4      db      '1.44 MB',0
f5      db      '2.88 MB',0
f7      db      'present',0

s_title db      1,1Fh,' BOOTMENU 1.0  ',0B3h,'  boot menu in the MBR of C:  ',0B3h,'  Bits und Bolts                   ',1,07h,10,10
        db      '  Start from:',10,10,0
s_opts1 db      '   ',1,0Fh,'C',1,07h,'   Hard disk C: as usual (the original MBR code)',10,10
        db      '   ',1,0Fh,'A',1,07h,'   Floppy A:   BIOS drive 00h   ',0
s_opts2 db      10,10,'   ',1,0Fh,'B',1,07h,'   Floppy B:   BIOS drive 01h   ',0
s_opts3 db      10,'       started with DL = 01h, like a BIOS that could boot from B:',10,10
        db      '   ',1,0Fh,'S',1,07h,'   Floppy B: with the drive swap in software',10
        db      '       a 1 KB INT 13h hook makes the B: drive BIOS drive 00h (A: becomes 01h),',10
        db      '       like "Swap floppy drives" in the BIOS setup',10,10
        db      '  Press C, A, B or S.',10,0
s_swapon db     10,'  ',1,0Eh,'The drive swap is on (until the next restart).',1,07h,10,0
s_c     db      'Starting the original MBR code of C: ...',10,0
s_swap1 db      1,0Eh,'Drive swap installed: ',1,07h,'BIOS drive 00h is now the B: drive, 01h the A: drive.',10
        db      'The hook takes 1 KB at the top of memory: ',0
s_swap2 db      ' KB left for DOS.',10,10,0
s_load1 db      'Reading the boot sector of drive ',0
s_load2 db      ': (as BIOS drive ',0
s_load3 db      'h) to 0000:7C00 ... ',0
s_loaded db     1,0Ah,'done',1,07h,10,10,0
s_nosig db      1,0Ch,'No 55h AAh signature at its end - a BIOS would not start it.',1,07h,10,0
s_dbyte db      'Its drive number byte (offset 24h) says:    ',0
s_oldbpb db     '- (old BPB without this byte)',10,0
s_src   db      'Its boot code takes the drive from:         ',0
s_src0  db      'not found',10,0
s_src1  db      1,0Fh,'the BIOS (DL)',1,07h,10,0
s_src2  db      1,0Fh,'the drive byte - DL is ignored',1,07h,10,0
s_start db      10,'It is started with DL = ',0
s_dot   db      '.',10,0
s_v_mis1 db     '=> It will look for DOS on ',0
s_v_mis2 db     ', not on this disk!',10,0
s_v_match db    '=> The drive byte matches the drive it starts as: it should boot.',10,0
s_v_dl  db      '=> It uses the drive it is started from: it should boot.',10,0
s_press db      10,'Press any key to start it, Esc = back to the menu.',10,0
s_rdfail db     10,'Cannot read it: BIOS error ',0
s_rdfail2 db    'h. Press a key for the menu.',10,0
s_par   db      ' (',0
s_hpar  db      'h)',0

menu_end:
%if menu_end - menu > MENU_SECS*512
%error "the menu does not fit into its sectors"
%endif
        times   MENU_SECS*512-(menu_end-menu) db 0

; ---- installer variables and buffers: after the menu image in memory
; (absolute addresses: the stub and menu sections have their own origins)
VARS    equ     section.menu.start + MENU_SECS*512
spt     equ     VARS
heads   equ     VARS+2
cyls    equ     VARS+4
first   equ     VARS+6
tries   equ     VARS+8
w_sec   equ     VARS+10
w_src   equ     VARS+12
mbr     equ     VARS+16
orig    equ     mbr+512
sec     equ     orig+512
vsec    equ     sec+512
