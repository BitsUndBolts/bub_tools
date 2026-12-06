# BOOTFIX

Lets an MS-DOS boot floppy start DOS from the drive it was started from - A: **or B:** - instead of always
from A:. Two small patches, both undone byte for byte with `/U`.

Made for the Bits und Bolts video *"Why you cannot boot from drive B:"*. Use it together with
[BOOTMENU](../bootmenu/) (or a BIOS that can boot B:) to really start DOS from B:.

- Platform: MS-DOS 2.0 or later, 8086 or later, single `.COM` file (about 3 KB)
- Floppies: FAT12 boot floppies made by `FORMAT /S` or `SYS` of **MS-DOS 6.22** (boot sector and IO.SYS are
  recognised by their bytes; MS-DOS 4.0 - 6.x with the same code should work, anything else is refused)
- Binary: [`bin/BOOTFIX.COM`](bin/BOOTFIX.COM), source: [`BOOTFIX.ASM`](BOOTFIX.ASM), tests: [`BFTEST.PY`](BFTEST.PY)
- For a disk image instead of a real floppy: [`BFIMAGE.PY`](BFIMAGE.PY) (Python 3, see [below](#disk-images))

## Usage

```
BOOTFIX d:       show the state of the floppy in d: (A: or B:)
BOOTFIX d: /P    patch the boot sector and IO.SYS (asks Y/N)
BOOTFIX d: /U    undo both patches (asks Y/N)
```

The drive letter is the BIOS drive (A: = 00h, B: = 01h). Every sector written is read back and compared.

## Why a DOS floppy only boots from A:

1. **The boot sector** reads its sectors from the drive number byte at offset 24h, not from the drive the BIOS
   started it from (register DL) - and FORMAT writes A: (00h) there on every floppy, also in drive B:.
2. **IO.SYS** loads the rest of DOS from the drive its init code picks:
   ```
   TEST DL,80H      ; BOOT FROM FLOPPY ?
   JNZ  GOTHRD      ; NO.
   XOR  AX,AX       ; INDICATE BOOT FROM DRIVE A
   ```
   (Microsoft's own code and comment, `MSINIT.ASM` in the published
   [MS-DOS 4.0 source](https://github.com/microsoft/MS-DOS); MS-DOS 6.22's IO.SYS has the same bytes.)
   Started from B:, IO.SYS loads itself from B: ("Starting MS-DOS..."), then tries A: forever.

## The patches

| Where | Original | Patched |
|-------|----------|---------|
| Boot sector, offset 0 | `EB 3C 90` (JMP 3Eh) | `E9 D8 01` (JMP 1DBh) |
| Boot sector, 1D8h-1E5h | `" when ready",13,10,0` | `13,10,0` + 11 bytes of code: `XOR AX,AX` / `MOV DS,AX` / `MOV [7C24],DL` / `JMP 3Eh` |
| IO.SYS (6.22: offset 1E6Bh) | `33 C0` (`XOR AX,AX`) | `8A C2` (`MOV AL,DL`) |

The boot sector now writes the real BIOS drive into its drive byte before its own code runs, and passes it on
to IO.SYS; IO.SYS keeps it. A start from A: (DL = 00h) behaves exactly as before. The only visible change: the
boot error message ends after "Replace and press any key". The drive byte on the disk itself stays 00h, so
BOOTVIEW still shows "A: (00h)" - but its "Drive from" line now says "the BIOS (DL)".

IO.SYS is found through the root directory (it must be the first entry, as the boot sector requires) and its
FAT12 cluster chain; the two bytes may sit in two different sectors.

## Disk images

[`BFIMAGE.PY`](BFIMAGE.PY) makes the same two patches in a 1.44 MB disk image, for example one made with
[FLOPIMG](../flopimg/), so the disk can be written patched:

```
python BFIMAGE.PY DISK.IMG                  show the state
python BFIMAGE.PY DISK.IMG PATCHED.IMG      write a patched copy
python BFIMAGE.PY PATCHED.IMG ORIG.IMG --undo
```

It contains no DOS code. It checks the image's IO.SYS against the SHA-256 of the MS-DOS 6.22 IO.SYS
(`e443d6fb...2d75`, 40,774 bytes), writes the same bytes as `BOOTFIX.COM` (checked byte for byte on the test disk)
and never writes the input file.

## Exit codes

| Code | Meaning |
|------|---------|
| 0 | ok (or nothing to do) |
| 1 | not readable, not recognised, write-protected or a write error |
| 2 | bad options |
| 3 | cancelled (N) |

## Build

```
nasm -f bin BOOTFIX.ASM -o bin/BOOTFIX.COM
```

## Testing

[`BFTEST.PY`](BFTEST.PY) needs an image of a real MS-DOS 6.22 boot floppy (it holds Microsoft's IO.SYS, so it is
not in this repository; FLOPIMG `/read` makes one) and `pip install unicorn`:

```
python BFTEST.PY BOOTB.IMG --other DOS71.IMG
```

11 checks: state before and after, exactly 19 bytes changed (jump, message, 2 in IO.SYS), the patched floppy
started as drive 01h boots DOS to the date prompt reading only drive 01h, started as drive 00h reads only 00h,
the shorter error message, `/U` restores the image byte for byte, N writes nothing, drive A: works, a DOS 7.1
floppy is refused. Through BOOTMENU's **B**, the patched floppy boots to a `B:\>` prompt in the emulator.
Not yet run on real hardware.
