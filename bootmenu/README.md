# BOOTMENU

A boot menu in the MBR of hard disk C: that can start the floppy in **A:**, the floppy in **B:** (also with the
A:/B: swap done in software), or **C:** as usual. Hold **Shift** while the PC starts to see it; without Shift
the PC starts from C: exactly as before, with no delay. The BIOS is not touched.

Made for the Bits und Bolts video *"Why you cannot boot from drive B:"*: it starts a floppy boot sector from
B: the way a BIOS with a "boot from B:" option would, and shows on screen what the boot sector will do with
it before it starts it.

- Platform: MS-DOS 2.0 or later for the installer, 8086 or later, single `.COM` file (8 KB)
- Disk: hard disk C: (BIOS drive 80h) with a standard MBR, at least 10 sectors per track and sectors 1-9 free
  (the gap before the first partition: FDISK leaves the rest of the first track empty)
- Binary: [`bin/BOOTMENU.COM`](bin/BOOTMENU.COM), source: [`BOOTMENU.ASM`](BOOTMENU.ASM), tests: [`BMTEST.PY`](BMTEST.PY)

## Usage

```
BOOTMENU        show the state (geometry, first partition, installed or not)
BOOTMENU /I     install the boot menu on C: (or update an installed one)
BOOTMENU /U     remove it: the original MBR code comes back
BOOTMENU /?     help
```

`/I` and `/U` ask **Y**/**N** before anything is written. Every sector written is read back and compared.

## The menu

![BOOTMENU 1.0: Start from C (hard disk as usual), A (floppy A:, BIOS drive 00h, here not present), B (floppy B:, BIOS drive 01h, started with DL = 01h) or S (floppy B: with the drive swap in software)](img/bootmenu-menu.png)

- **C** runs the original MBR code (saved in sector 1) with DL = 80h - the normal start.
- **A** / **B** read sector 0 of the floppy (BIOS drive 00h / 01h) to 0000:7C00 and start it with DL = that drive.
- **S** first takes 1 KB at the top of conventional memory (the BIOS memory size at 0040:0013 goes down by
  1, so DOS later shows 639 KB) and puts an INT 13h hook there that swaps BIOS drives 00h and 01h for every
  call except the drive count of function 08h. Then it starts the B: drive as drive 00h. The hook stays until
  the next restart - like the BIOS option, but in software.

Before a floppy boot sector is started, the screen shows what it will do:

```
Reading the boot sector of drive B: (as BIOS drive 01h) to 0000:7C00 ... done

Its drive number byte (offset 24h) says:    A: (00h)
Its boot code takes the drive from:         the drive byte - DL is ignored

It is started with DL = B: (01h).
=> It will look for DOS on A: (00h), not on this disk!

Press any key to start it, Esc = back to the menu.
```

With a drive byte of 01h the boot sector and the start drive agree, and the boot gets one step further, as far as
IO.SYS (which then wants A: for the rest of DOS, see [BOOTFIX](../bootfix/)):

![The same screen for a disk with drive byte 01h: "The drive byte matches the drive it starts as: it should boot", followed by "Starting MS-DOS..."](img/bootmenu-b-byte01-starting-ms-dos.png)

The drive source is found the same way as in [BOOTVIEW](../bootview/): `MOV [7C24],DL` / `MOV [BP+24],DL`
(uses the BIOS drive) or `MOV DL,[7C24]` / `MOV DL,[BP+24]` (uses the byte). The cursor is left below this text,
so the boot sector's own messages ("Non-System disk or disk error", "Starting MS-DOS...") appear underneath.

## What is on the disk

| Sector (CHS 0/0/n) | Content |
|--------|---------|
| 0 | the loader (430 bytes) + `BOOTMENU10` mark + the original disk signature and partition table |
| 1 | the original MBR, unchanged (also saved to `BOOTMENU.MBR` in the current folder by `/I`) |
| 2-9 | the menu (4 KB) |

The loader moves itself to 0000:0600, checks Shift (INT 16h AH=02h), and then either loads the original MBR to
0000:7C00 and starts it, or loads the menu to 0000:0800. `/I` refuses when sectors 1-9 are not all zero (a disk
manager, another boot program), when the first partition starts before sector 10, or when a `BOOTMENU.MBR` in
the folder holds a different sector. `/U` writes the original MBR code back with the current partition table
and clears sectors 1-9.

## Exit codes

| Code | Meaning |
|------|---------|
| 0 | ok |
| 1 | refused or a disk error (the message says which) |
| 2 | bad options |
| 3 | cancelled (N) |

## Build

With [NASM](https://www.nasm.us/), flat binary, 8086 instructions only. One source: the installer, the loader
(`section stub`, origin 0600h) and the menu (`section menu`, origin 0800h) are assembled together.

```
nasm -f bin BOOTMENU.ASM -o bin/BOOTMENU.COM
```

## Testing

[`BMTEST.PY`](BMTEST.PY) (`pip install unicorn`) runs the installer under a fake DOS and then boots the
installed disk on a small PC emulator whose BIOS calls go through the interrupt vector table, so the swap hook
really runs. 22 checks: install, status, update, remove (original sector back byte for byte), refusals (gap in
use, too few sectors per track, different `BOOTMENU.MBR`, N), no Shift = original MBR, menu C / A (no drive) /
B (byte 00h and 01h) / S (639 KB, reads go to the physical B: drive) / Esc. With `--dos IMAGE` it also runs
the real boot code of a DOS boot floppy from the menu (3 more checks).

```
python BMTEST.PY
python BMTEST.PY --dos BOOTB.IMG
```

On real hardware: installed on an Octek FOX II 286 (BUBios/286, a 256 MB CF card with a SystemSoft MBR).
No Shift: DOS 6.22 from C: as before. Menu B with the DOS 6.22 floppy (byte 00h): "Non-System disk or disk
error". Menu S: DOS 6.22 starts from the B: drive. Menu B with the byte set to 01h: the boot sector loads IO.SYS
from B: ("Starting MS-DOS...") and then IO.SYS hangs - see the video notes: IO.SYS itself always assumes A:.
