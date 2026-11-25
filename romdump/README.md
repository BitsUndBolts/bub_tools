# ROMDUMP

Reads the BIOS flash chip of an Intel PIIX-family board (430/440 chipsets) into a file, from plain DOS.
It reads the chip itself through its mapping at the top of the 4 GB address space, **not** the shadow copy at
E000/F000 (that one is the unpacked, already modified run-time image and is useless as a backup).

- Platform: MS-DOS, 386 or later, real mode (no EMM386 / QEMM, no Windows DOS box), single `.COM` (1216 bytes)
- Chipsets: south bridge Intel PIIX (8086:122E), PIIX3 (8086:7000) or PIIX4/4E (8086:7110), found through the
  PCI BIOS (any bus/device). **Tested on PIIX4 only** (ASUS P2B, 440BX).
- Binary: [`bin/ROMDUMP.COM`](bin/ROMDUMP.COM) (CRC32 F79C3329), source: [`ROMDUMP.ASM`](ROMDUMP.ASM)
- Read only: it never sends a command to the flash chip.

## Usage

```
ROMDUMP file [64|128|256|512]        size in KB, default 256
ROMDUMP C:\BIOS\ORIG.BIN 256
```

Output (ASUS P2B):
```
ROMDUMP 1.2 - BIOS flash reader (PIIX/PIIX4), read only
South bridge 8086:7110h at bus:devfn 0020
PIIX XBCS = 20
Reading from FFFC0000h, KB: 256
........
XBCS and A20 restored.
Done.
```
One dot per 32 KB. 256 KB takes about 1 s on a Celeron 1200.

| Exit code | Meaning |
|---|---|
| 0 | file written |
| 1 | usage, not a 386, V86 mode (EMM386), no PIIX found, file could not be created/written |

## How it works

1. Refuses to run in V86 mode (`smsw` PE bit), because flat real mode needs real mode.
2. Finds the PIIX with `INT 1Ah AX=B102h` (PCI BIOS "find device"): first 7110h, then 7000h, then 122Eh.
   *Do not assume device 7*: on the ASUS P2B the PIIX4 is device **4** (bus:devfn 0020h).
3. Reads XBCS (PCI config byte 4Eh of function 0) and sets, for the time of the read:
   - bit 7 **Extended BIOS enable**: decode FFF80000-FFFDFFFF (needed for chips over 128 KB)
   - bit 6 **Lower BIOS enable**: decode E0000-EFFFF *and* **FFFE0000-FFFEFFFF**
4. Enables A20 through port 92h (bit 1; bit 0 = reset is always written as 0).
5. Flat real mode ("unreal"): loads a GDT with a 4 GB data descriptor, sets PE, loads FS, clears PE.
   FS keeps the 4 GB limit; `mov eax,[fs:esi]` then reads any 32-bit address. This is redone with interrupts
   off for each 32 KB block, so a TSR or interrupt that reloads FS cannot break it.
6. Copies `4 GB - size` .. `4 GB - 1` in 32 KB blocks into a buffer and writes it with DOS.
7. Puts XBCS and port 92h back exactly as they were (also on a write error).

## Check every dump

- **Read twice and compare** (two files must be identical).
- **Read 512 KB once** on an unknown board: a 256 KB chip shows up twice (FFF80000 = FFFC0000), a 128 KB chip
  four times. That tells the real chip size.
- An image of an Award 4.51PG BIOS starts with LH5 modules (`-lh5-` at offset 2) and ends with
  `Award BootBlock Bios` at size-2000h. [`awardkit`](../awardkit/) `list` checks every module CRC and both
  boot-block checksums: if they pass, the dump is complete.

## What was learned (ASUS P2B, 2026-11-25)

- The BIOS leaves **XBCS = 20h** (bits 6 and 7 off). ROMDUMP 1.0/1.1 set only bit 7: the 64 KB at
  FFFE0000-FFFEFFFF read as FFh, while the same chip bytes appeared correctly in the FFFA0000 alias of a
  512 KB read. Version 1.2 also sets bit 6, and a single 256 KB read is then byte-identical to the image
  rebuilt from the alias. If a dump has a 64 KB block of FFh at -128 KB, the lower BIOS decode is off.
- Under DOSAI: `dos_run DOS_WORK_DIR\ROMDUMP.COM DOS_WORK_DIR\X.BIN 256`, then
  `COO PUT DOS_WORK_DIR\X.BIN SHARE_BIOS_DIR /Y` (the target folder must exist: `COO MD` first;
  `COO PUT *.*` refuses a missing directory). DOS_WORK_DIR = a folder on the DOS PC (e.g. `C:\BIOS`),
  SHARE_BIOS_DIR = a folder on the Pigeon's PC share as COO names it (e.g. `PC:\BIOS`).

## Build

```
nasm -f bin ROMDUMP.ASM -o bin/ROMDUMP.COM
```

## Known limits

- Only Intel PIIX family. VIA, SiS, ALi or ICH (FWH) boards decode the BIOS differently; the same idea works
  but the decode enable registers differ (ICH: FWH_DEC_EN1 / BIOS_CNTL).
- It returns what the chipset maps, nothing more. On a board type not tested yet, compare one dump with a
  programmer read (Xgecu T56) before relying on it as the only backup.
- No checksum or chip ID: identification of the flash chip needs a flash tool or the chip marking.
