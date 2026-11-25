# P2BVCORE - ASUS P2B + Tualatin: "Hardware Monitor found an error" fixed in the BIOS

Case study and fix. An ASUS P2B with a Tualatin Celeron (on a HAWK 370 slotket) shows at every POST:

```
Hardware Monitor found an error, enter POWER MANAGEMENT SETUP for details.
Press F1 to continue, DEL to enter SETUP
```
and the POWER MANAGEMENT SETUP page shows `VCORE Voltage : 1.5V [Err]` although 1.50 V is correct.

**Root cause:** the BIOS picks the allowed Vcore window by **CPUID model**, not by VID. Tualatin (06Bx) is not
in its list and falls through to the default for the 1997 Klamath Pentium II: **2.61-2.98 V**.
**Fix:** 40 bytes in place at E000:96EA that add the (already present) Tualatin test with a 1.30-1.70 V window.
Every other CPU keeps its stock window.

Status (2026-11-25): analysed, patched image built and verified in an emulator with the BIOS's own code.
**Not flashed yet** - see [`NEXT.MD`](NEXT.MD) for the session that flashes it.

| File | What |
|---|---|
| [`VCORE.ASM`](VCORE.ASM), [`bin/VCORE.BIN`](bin/VCORE.BIN) | the 40-byte patch (NASM, `org 96EAh`), CRC32 9A0AEAA3 |
| [`MAKEBIOS.PY`](MAKEBIOS.PY) | dump -> patched image, with all checks; must give the MD5 below |
| [`P2BTEST.PY`](P2BTEST.PY) | runs the BIOS's own Vcore/POST check code (Unicorn) on original and patched image |
| [`NEXT.MD`](NEXT.MD) | prompt for the session that repeats everything and flashes |
| tools used | [`../romdump`](../romdump/) (dump), [`../ucode`](../ucode/) (microcode check), [`../awardkit`](../awardkit/) (everything else) |

Placeholders used in this folder (fill in for your setup):

| Placeholder | Meaning | Example |
|---|---|---|
| `PATH_TO_BIOS_IMAGE` | folder on the modern PC holding the BIOS images (also reachable as a Pigeon PC share folder) | `D:\bios\p2b` |
| `PC_SHARE` | the Pigeon source name of that PC share, as COO sees it | `PC:` |
| `DOS_WORK_DIR` | work folder on the DOS PC | `C:\BIOS` |
| `PATH_TO_BUB_TOOLS` | local clone of this repository | `~/git/bub_tools` |

BIOS images are **not** in this repository (ASUS code, ROM.by modifications). Keep them in PATH_TO_BIOS_IMAGE:

| File in PATH_TO_BIOS_IMAGE | Size | MD5 |
|---|---|---|
| `P2BORIG.BIN` - flash dump, original | 262,144 | `39aae07d0c433df045406ad1c437d6fc` (CRC32 38B8DF3E) |
| `P2BVCORE.BIN` - patched | 262,144 | `8e68b78a2989f2977e2ca1bf29608880` (CRC32 161E511C) |
| `DUMP1.BIN`, `DUMP2.BIN` - first 512 KB reads (ROMDUMP 1.1, see romdump README) | 524,288 | identical |

On the DOS PC, DOS_WORK_DIR holds ROMDUMP.COM 1.2, UCODE.COM and a copy of P2BORIG.BIN.

## Reproduce

```
pip install capstone unicorn lhafile
python3 MAKEBIOS.PY P2BORIG.BIN P2BVCORE.BIN      -> MD5 8e68b78a..., RESULT: PASS
python3 P2BTEST.PY  P2BORIG.BIN P2BVCORE.BIN      -> RESULT: PASS
```
or step by step with awardkit (`AK = python3 ../awardkit/AWARDKIT.PY`):
```
AK list    P2BORIG.BIN                                   all OK, check 1 F1h at 34C48, check 2 BCh
AK extract P2BORIG.BIN mods                              mods/20000_stn.bin = system BIOS (E000-FFFF)
AK disasm  mods/20000_stn.bin 96EA 9712 --seg E000       the original window routine
AK patch   mods/20000_stn.bin 96EA bin/VCORE.BIN stnp.bin --sumfix 9711
AK replace P2BORIG.BIN stn.bin stnp.bin P2BVCORE.BIN     -> MD5 8e68b78a...
AK verify P2BVCORE.BIN ; AK emu-bootblock P2BVCORE.BIN ; AK emu-decompress P2BVCORE.BIN stn.bin
```

## The system

| Item | Value |
|---|---|
| Board | ASUS P2B (440BX), "heavily modified" by Alex |
| BIOS | Award Modular BIOS v4.51PG, `ASUS P2B ACPI BIOS Revision 1014 Beta 003`, `www.ROM.by, BIOS patch v.4.23`, date 10/10/03, BIOS ID string `10/10/2003-i440BX-<<P2B>>` |
| Flash | 256 KB (2 Mbit), mapped FFFC0000-FFFFFFFF |
| CPU | Intel Celeron 1200 (Tualatin), CPUID **06B4h**, platform ID 4 (MSR 17h), microcode rev **01** loaded |
| Slotket | HAWK 370 (Alex's own), AUTO voltage = Coppermine-style VID, 1.50 V; also manual Vcore jumpers |
| South bridge | PIIX4 8086:7110 at bus 0 **devfn 20h (device 4)** |
| Hardware monitor | **Winbond W83781D** on ISA, index port **295h**, data port **296h** (base 290h) |
| OS | MS-DOS 6.22 on a SanDisk 1 GB CF, HIMEM only (no EMM386), DOSAI on LPT1 (ECP) |
| Same CPU on an ASUS P3B-F | no error (Alex) - that BIOS knows the Tualatin |

## Hardware monitor, read live (DOSAI `dos_port`: `out 295h <reg>`, `in 296h`)

| Reg | Value | Meaning |
|---|---|---|
| 4Eh | 80h | bank select, bit 7 HBACS=1 -> 4Fh gives the vendor high byte |
| 4Fh | 5Ch | vendor 5CA3h = Winbond |
| 58h | 11h | chip ID (W83781D family). The AS99127F used on later ASUS boards has no ISA interface; this one answers on ISA |
| 40h | 01h | configuration: monitoring started |
| 20h | **5Fh** | VCORE A: 95 x 16 mV = **1.520 V** |
| 21h | 5Fh | VCORE B (not checked by the BIOS) |
| 22h | DAh | +3.3 V: 218 x 16 mV = 3.49 V (setup 3.5V) |
| 23h | B4h | +5 V: 180 x 16 mV x 1.68 = 4.84 V (setup 4.8V) |
| 24h | C9h | +12 V: 201 x 16 mV x 3.8 = 12.2 V (setup 12.2V) |
| 25h / 26h | DEh / 01h | -12 V (setup -12.4V) / -5 V (setup: Ignore) |
| 27h | 1Eh | temperature 30 °C (setup 31 °C) |
| 28h | FFh | fan 1 = Chassis fan: no pulses (setup `xxxxRPM [Err]`) |
| 29h | 41h | fan 2 = CPU fan: 1,350,000 / (65 x 4) = **5192 RPM** (setup 5192RPM) |
| 2Ah | FFh | fan 3 = Power fan (setup: Ignore) |
| 47h | A0h | bits 3:0 VID3..0 = **0000**, bits 5:4 / 7:6 fan 1/2 divisor = 4 |
| 49h | 00h | bit 0 VID4 = 0 -> the chip's VID inputs read 00000: **VID is not used** |
| 2Bh / 2Ch | **FFh / 00h** | Vcore A high/low limits: never programmed by the BIOS |
| 2Fh / 30h | EDh / B0h | +3.3 V limits (programmed) |

So the chip itself raises no alarm: the BIOS compares the readings in its own code.

## BIOS layout (P2BORIG.BIN)

| Offset | Flash | Module | ID / load | csize | osize |
|---|---|---|---|---|---|
| 00000 | FFFC0000 | pci32.rom | 0800:0000 | 20389 | 32768 |
| 04FCA | FFFC4FCA | awardepa.epa | 4002:0000 | 633 | 1602 |
| 0526B | FFFC526B | ACPITBL.BIN | 4003:0000 | 2631 | 7344 |
| 05CD9 | FFFC5CD9 | cav_shdw.bin | 4007:0000 | 4905 | 8326 |
| 0702A | FFFC702A | modul.tmp | 4E00:0000 | 948 | 3694 |
| 07403 | FFFC7403 | cpucode.bin | 4001:0000 | 21836 | 43086 |
| 0C976-1FFFF | | FFh | | | |
| **20000** | FFFE0000 | **stn.bin = system BIOS** | 5000:0000, runs at E000:0000-F000:FFFF | 85029 | 131072 |
| 34C47 / 34C48 | | 00h terminator / **boot-block checksum F1h** | | | |
| 36000 | FFFF6000 | `= Award Decompression Bios =` (4 KB, own checksum BCh at 36FFF) | | | |
| 37000 | FFFF7000 | 2 uncompressed microcode entries: 0651 rev 40, 0652 rev 2A (old Deschutes; not used for Tualatin) | | | |
| 38000 | FFFF8000 | DMI data (`ASUS P2B ACPI BIOS Revision...`, `Intel Pentium III Processor`, slots) - written by the BIOS | | | |
| 3A000 | FFFFA000 | ESCD (`ACFG`) - Plug and Play configuration, written by the BIOS | | | |
| 3C000 | FFFFC000 | asus.bmp | 5000:0000 | 5590 | 19806 |
| 3E000 | FFFFE000 | `Award BootBlock Bios v1.0` | | | |

Strings in the system BIOS: POST message `E000:2E0D`; setup page `POWER MANAGEMENT SETUP` F000:6580;
`** Voltage Monitor **`, `VCORE Voltage      :`, `  Ignore      `, `    x.xV [Err]` from F000:6CC0;
fan lines from F000:6E28.

DMI (38000) and ESCD (3A000) are data the running BIOS rewrites in the flash. They are part of the dump, so
flashing the patched image writes back this board's own current DMI/ESCD - another reason to build the patch
from a fresh dump of the same board.

## Microcode (BIOS Patcher check)

`AK microcode mods/07403_cpucode.bin`: 19 entries, all checksums OK, the first two added for Tualatin:

| Offset | Signature | Rev | Date | pf |
|---|---|---|---|---|
| 0104E | **06B4** | **01** | 01/10/2002 | 10h |
| 0184E | 06B1 | 1C | 02/15/2001 | 10h |
| 0204E... | 068A, 0686 (x2), 0683 (x2), 0681 (x2), 0673, 0672, 0665, 0660, 0653, 0652, 0651, 0650, 0634, 0633 | | | |

The CPU (UCODE.COM) reports platform ID 4 = mask 10h and revision 01: **the microcode is fine and has nothing
to do with the error.**

## The check code (system BIOS, all E000:xxxx)

### POST check: E000:935E (10 tries) -> E000:93CF

```
93CF  for ch = 0..6:                                  ; voltage channels, W83781D reg 20h+ch
          si = cs:[930E + 2*ch]  ; setup item;  0 -> skip
          call E516              ; read setup item -> AL; 0 = "Ignore" -> skip
          al = W83781D[20h+ch]   ; call AB8B (AB6B gives the base port 295h)
          bx = cs:[9300 + 2*ch]  ; bh = high, bl = low (raw counts)
          if ch == 0: call 96EA  ; VCORE: window from the CPU type (replaces bx)
          if ch == 1: skip       ; VCORE B
          if al >= bh or al <= bl: return CF=1 (error)
9435  temperature: item 67F4h; reg 27h >= 32h (50 °C) -> error
9437  for ch = 0..2:                                  ; fans, W83781D reg 28h+ch
          si = cs:[9322 + 2*ch] (items 6777h chassis, 6790h CPU, 67A9h power); Ignore -> skip
          al = reg 28h+ch;  al == FFh (no fan) -> SKIP;  al >= cs:[931C + 2*ch] -> error
      return CF=0
```

Before that, 934D runs 93AC up to 10 times until it passes: a CPU temperature check through SMBus (item 67DBh;
limit BH of 9712 = 463Ch -> 46h = 70 °C). A failed SMBus read counts as a pass, so with no sensor (setup shows
`CPU Temperature N/A`) it passes. Not analysed further.

Table E000:9300 (words, high byte = upper limit, low byte = lower limit, error if reading >= high or <= low):

| ch | reg | word | window | setup item (930E) |
|---|---|---|---|---|
| 0 | 20h VCORE | E796h | replaced by 96EA | 6826h |
| 1 | 21h VCORE B | E796h | not checked | 0000h |
| 2 | 22h +3.3 V | E7B5h | | 683Fh |
| 3 | 23h +5 V | CAA9h | | 6858h |
| 4 | 24h +12 V | D5B4h | | 6871h |
| 5 | 25h -12 V | F6B9h | | 688Ah |
| 6 | 26h -5 V | ECB2h | (reads 01h here: must stay on Ignore) | 68A3h |

Fan limits E000:931C: BBh (chassis), 78h (CPU), FAh (power); fan items E000:9322: 6777h, 6790h, 67A9h.

**The chassis fan "[Err]" does not cause the POST message**: the check skips FFh (no fan). It is only shown in
setup (display routine E000:9507, which calls 96EA at E000:952A for the VCORE line).

### The Vcore window: E000:96EA (original)

```
96EA  call CE4E ; jne -> bx = 8970h, ret     ; 065x Deschutes / Covington
96F3  call CE75 ; jne -> bx = 8970h, ret     ; 066x Mendocino
96FC  call CE87 ; jne -> bx = 8970h, ret     ; 067x Katmai
9705  call CE99 ; jne -> bx = 7354h, ret     ; 068x Coppermine
970E  bx = BBA2h, ret                        ; everything else (Klamath 063x ... and Tualatin)
```
(each `jne` skips the `mov bx/ret` pair; bytes `e861377504bb7089c3 ... bba2bbc3`, 40 bytes 96EA-9711)

| BX | accepted raw counts | accepted volts | CPUs |
|---|---|---|---|
| 8970h | 71h..88h | 1.808-2.176 V | 065x, 066x, 067x |
| 7354h | 55h..72h | 1.360-1.824 V | 068x |
| **BBA2h** | **A3h..BAh** | **2.608-2.976 V** | **all others - incl. Tualatin 06B1/06B4** |

### CPU test routines (each: `pushad / cpuid 1 / and al,0F0h / cmp ax,06x0h / popad / ret`, ZF = match)

| Address | Test | Used by |
|---|---|---|
| E000:CE4E | 0650h | 96EA |
| E000:CE60 | MSR 11Eh bit 23 (not a CPUID test) | |
| E000:CE75 | 0660h | 96EA, CPU name 6D56, CEF2, 89C7 |
| E000:CE87 | 0670h | 96EA, 6D5B, CEFA, E878 |
| E000:CE99 | 0680h | 96EA, 6D7A, CF12 |
| E000:CEAB | 06A0h | 6D84, CF02 |
| **E000:CEBD** | **06B0h** | 6D7F, CF0A - **but not 96EA** |

**What BIOS Patcher missed:** ROM.by 4.23 added the 06A0h/06B0h tests and wired them into the CPU name
(E000:6D56-6D87 -> "Pentium III") and E000:CED2-CF1A, but not into the hardware-monitor window 96EA.

## The fix (VCORE.ASM, 40 bytes at E000:96EA)

```
96EA  BB 70 89      mov bx,8970h        ; 2.0 V CPUs, as stock
96ED  E8 5E 37      call CE4E  / je 970F
96F2  E8 80 37      call CE75  / je 970F
96F7  E8 8D 37      call CE87  / je 970F
96FC  BB 54 73      mov bx,7354h        ; Coppermine, as stock
96FF  E8 97 37      call CE99  / je 970F
9704  BB 50 6B      mov bx,6B50h        ; NEW: Tualatin 06Bx, accepts 51h..6Ah = 1.296-1.696 V
9707  E8 B3 37      call CEBD  / je 970F
970C  BB A2 BB      mov bx,0BBA2h       ; everything else, as stock
970F  C3            ret
9710  90 DD         unreachable; DDh keeps the 8-bit sum of the 128 KB system BIOS at 8Eh
```
Why it is safe: the test routines save all registers (pushad/popad); `popad`, `ret` and `mov` do not
change flags, so each `je` sees its own `cmp`. Callers (9401 POST, 952A setup) only use BX; AL (the reading)
and CH (loop counter) are preserved - checked in the emulator (EAX unchanged).
Window: Alex wanted 1.3-1.7 V. Raw 16 mV counts: low 50h (80 = 1.280 V, rejected), high 6Bh (107 = 1.712 V,
rejected) -> accepted 81..106 = 1.296-1.696 V. 06A0h (PIII Xeon Cascades) was left on the stock window.

Result after `replace`: system BIOS 85,107 bytes compressed (Award's: 85,029), ends at 34C97, checksum
**49h at 34C96**, 4,969 bytes free before the decompression block. Only 20001-34C96 differ from the dump;
decompressed, 39 bytes differ, all in E000:96EA-9711.

## Verification done (all PASS)

1. Dump: two 512 KB reads identical; ROMDUMP 1.2 256 KB read identical to the image rebuilt from the alias.
2. `verify`: all 8 module CRC16 and header sums, boot-block check 1 (49h) and 2 (BCh), lhafile decodes all.
3. `emu-decompress`: **Award's own decompressor** (2000:6020) rebuilds the patched system BIOS byte-exact
   (and all other testable modules).
4. `emu-bootblock`: **Award's own boot block** (2000:EC6C) - both checksums OK, POST C3h, AX=5000h.
   Control: one flipped bit -> AX=1000h, recovery path.
5. `P2BTEST.PY`: **the BIOS's own POST check** with the live register values - original + 06B4 = ERROR,
   patched + 06B1/06B4 = ok, every other CPU same window as stock; patched accepts exactly 51h..6Ah.

Not verified (needs the real board): flashing, the full POST, the setup page display.

## How the work was done (for repeating it on another board)

1. `dos_info` (CPU, EMM386?), then `dos_port` on 295h/296h to identify the monitor chip and read it.
2. ROMDUMP twice + 512 KB read for the chip size; `COO PUT` to the share; compare.
3. awardkit `list` / `extract`; `find` the POST message and the setup strings; `find "24 F0 3D ?? 06"` to
   list every CPUID model test; `disasm` the code after the `[Err]` string (E000:9336 onward) - the check
   routines sit right behind it.
4. Decode tables (9300, 930E, 931C, 9322) and compare them with the live register values.
5. Patch inside the old routine; MAKEBIOS; P2BTEST; emu-*.

Other ASUS 440BX BIOSes of the same generation (P2B-F, P2B-D, P2B-S, P2B-LS, P2B-DS, P3B-F with old BIOS) may
use the same window code; on a new image look for the byte pattern of the original routine
(`E8 ?? ?? 75 04 BB 70 89 C3`) and the default `BB A2 BB C3` (`mov bx,0BBA2h / ret`). Not checked yet.

## Pitfalls met

- The PIIX4 is device 4 on the P2B, not 7 (find it via the PCI BIOS).
- XBCS bit 6 off -> FFFE0000-FFFEFFFF reads FFh (see romdump).
- `COO PUT DOS_WORK_DIR\*.* PC_SHARE\X /Y` needs `COO MD PC_SHARE\X` first.
- The Award decompressor must run from its RAM copy at 2000:xxxx (GDT at 2000:6918) with the top 128 KB at
  1000:0000; module IDs are not always load addresses (cpucode.bin 4001 -> 4000:0000).
- Python: a script named `dis.py` next to capstone breaks `import capstone` (shadows the stdlib `dis`).
- Python cannot import `AWARDKIT.PY` by name (upper-case extension): use SourceFileLoader.
