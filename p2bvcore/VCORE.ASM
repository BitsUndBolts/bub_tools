; P2B 1014 (ROM.by 4.23) - hardware monitor Vcore window per CPU type
; replaces E000:96EA..E000:9711 (40 bytes) in the system BIOS (stn.bin)
; returns BX = high:low limit in W83781D counts (16 mV); error if reading >= high or <= low
; CPU tests (pushad/cpuid/cmp/popad, ZF = match) already in the BIOS:
;   CE4E 065x  CE75 066x  CE87 067x  CE99 068x  CEBD 06Bx (Tualatin, added by ROM.by)
        bits 16
        org 96EAh
vcore_window:
        mov bx, 8970h           ; 1.79-2.19 V : Deschutes / Covington / Mendocino / Katmai (as stock)
        call 0CE4Eh
        je .done
        call 0CE75h
        je .done
        call 0CE87h
        je .done
        mov bx, 7354h           ; 1.34-1.84 V : Coppermine 068x (as stock)
        call 0CE99h
        je .done
        mov bx, 6B50h           ; NEW 1.296-1.696 V : Tualatin 06Bx (accepts 51h..6Ah = 81..106 counts)
        call 0CEBDh
        je .done
        mov bx, 0BBA2h          ; 2.59-2.99 V : everything else (Klamath 2.8 V, as stock)
.done:  ret
        times 40 - ($ - $$) db 90h   ; pad (unreachable), last bytes adjusted for checksum
