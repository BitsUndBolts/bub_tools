# BOOTVIEW

Shows the boot sector of a floppy or hard disk and explains it in plain words: a map of the first
sectors of the disk, every field of the boot sector with what it means, where the boot code takes its
drive from, and a one-line verdict on whether (and from where) the disk can boot.

It was written for the Bits und Bolts video *"Why you cannot boot from drive B:"*: DOS FORMAT writes
drive **A: (00h)** into every floppy boot sector, also when it formats drive B:, and the MS-DOS 4.0 -
6.22 boot code reads its sectors from that byte instead of from the drive the BIOS started it from.

- Platform: MS-DOS 2.0 or later, 8086 or later, single `.COM` file (about 18 KB), 80x25 text (colour or mono)
- Drives: floppies (BIOS drive 00h/01h) and hard disks (80h/81h) up to cylinder 1023 (CHS, about 8.4 GB)
- Binary: [`bin/BOOTVIEW.COM`](bin/BOOTVIEW.COM), source: [`BOOTVIEW.ASM`](BOOTVIEW.ASM), tests: [`BVTEST.PY`](BVTEST.PY)

## Usage

```
BOOTVIEW [d:] [/W]
BOOTVIEW /?
```

| Option | Meaning |
|--------|---------|
| `A:` `B:` | floppy drive, BIOS drive 00h / 01h (default A:) |
| `C:` `D:` | hard disk, BIOS drive 80h / 81h |
| `/W` | allow changes on floppies: **E** sets the drive number byte, **R** puts the original back |

The letters follow the **BIOS** order, not DOS: with "swap floppy drives" on in the BIOS setup,
`A:` here is the drive the BIOS boots from.

## The screen

```
 BOOTVIEW 1.0  │  Drive B: = BIOS drive 01h  │  1.44 MB 3.5" floppy drive
 Map: █ IO.SYS  █ MSDOS.SYS  █ COMMAND.COM  ░ data
 ██▓█▓█▓█▓██▓█▓█▓█▓██▓█▓█▓█▓█▓█▓█▓█████░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░
 BFAT 1    FAT 2    ROOT DIR      DATA AREA
 Sector 0 (CHS 0/0/1)  Boot sector
 The BIOS loads this one sector to 0000:7C00 and runs it. Holds the BPB.
── Boot sector - sector 0 of drive B: ──────────────────────────────────────────
 Jump          EB 3C 90 -> code at 3Eh   Heads         2
 OEM name      MSDOS5.0                  Hidden sect.  0
 Bytes/sector  512                       Drive number  A: (00h)
 Sect./cluster 1 (512 bytes)             Serial number 234C-19EA
 Reserved      1                         Volume label  BOOTB
 FAT copies    2                         FS type text  FAT12
 Root entries  224                       Boot files    IO.SYS MSDOS.SYS
 Total sectors 2880 = 1440 KB            Signature     55 AA = valid
 Media byte    F0h 3.5" 1.44 MB          Boot code by  MS-DOS 4.0 - 6.22
 Sectors/FAT   9                         Drive from    byte 24h - BIOS ignored
 Sect./track   18                        System files  OK: 1st and 2nd entry
── Drive number ────────────────────────────────────────────────────────────────
 The BIOS drive this boot code reads from: A: (00h), B: (01h), C: (80h). FORMAT
 writes A: (00h) on every floppy - also when it formats drive B:.
 The boot code ignores the BIOS and loads DOS from the drive in byte 24h:
 A: (00h). Started from B: (01h) it would load DOS from A: (00h). "Swap floppy
 drives" makes this drive A: and it boots.
 ←→ Map  ↑↓ Field  PgUp/PgDn Area  H Hex  A-D Drive  Esc Quit
```
(a 1.44 MB disk formatted with `FORMAT B: /S` under MS-DOS 6.22, on an Octek FOX II 286)

- **Disk map**: boot sector, FAT copies, root directory, one cell per sector, then the data area
  squeezed into the rest of the line; the system files are coloured where they are stored. On a hard
  disk the MBR and the gap before the partition come first. ←/→ move along the map (the white cell),
  PgUp/PgDn jump between areas; the two lines below say which sectors the cell holds, their
  cylinder/head/sector, and what that area is for.
- **Fields**: every value of the boot sector, written out (`A: (00h)`, `2880 = 1440 KB`); ↑/↓ select a
  field and the lines below explain it.
- **Boot code by**: recognised by the texts and file names in the sector (MS-DOS 3.x, 4.0 - 6.22,
  Windows 95/98, PC DOS / DR-DOS, FreeDOS, Windows NT / Vista, mkfs).
- **Drive from**: BOOTVIEW looks for the instruction that stores the BIOS drive into the drive byte
  (`MOV [7C24],DL` / `MOV [BP+24],DL`: boots from any drive) or the one that loads it from there
  (`MOV DL,[7C24]` / `MOV DL,[BP+24]`: the BIOS drive is ignored). For DOS 3.x (no extended BPB) it
  looks at offset 1FDh instead.
- **System files**: the MS-DOS boot code only compares the first two root directory entries with
  IO.SYS and MSDOS.SYS; anything else ends in "Non-System disk or disk error".
- **Verdict** (bottom lines): what the boot code will do on this drive.
- **H** shows the sector in hex, coloured: BPB fields cyan, the drive byte yellow, the signature
  magenta, the selected field inverse (the "Drive from" field marks the instruction it found).
- **Tab** (hard disks) switches between the partition boot sector and the MBR with its partition table.
- **A**-**D** switch drives; pressing the current letter reads the disk again (after changing the floppy).

## Changing the drive byte (/W)

For the experiments in the video: **E** asks for the new value (0 = A: 00h, 1 = B: 01h, 8 = C: 80h)
and asks again with **Y**/**N** before anything is written.

- Only floppies, only the drive number byte, only one sector (sector 0).
- Before the first change the original sector is saved to `BOOTV_A.SEC` / `BOOTV_B.SEC` in the
  current folder. An existing file is kept (it is the original) - unless it belongs to another disk
  (another serial number): then BOOTVIEW refuses until you rename or delete it.
- The sector is read back after writing and compared.
- **R** writes the saved original back (after Y/N, same serial number checks).
- A write-protected disk is reported and nothing changes.

## Exit codes

| Code | Meaning |
|------|---------|
| 0 | ok |
| 2 | bad options |

## Build

With [NASM](https://www.nasm.us/), flat binary, 8086 instructions only (`cpu 8086` in the source):

```
nasm -f bin BOOTVIEW.ASM -o bin/BOOTVIEW.COM
```

## Testing

[`BVTEST.PY`](BVTEST.PY) runs `bin/BOOTVIEW.COM` in an x86 emulator ([unicorn](https://www.unicorn-engine.org/),
`pip install unicorn`) with a fake BIOS and DOS, and checks 23 cases: the edit/restore round trip (backup
file = original, exactly two writes, disk restored), a write-protected disk, a backup from another disk, no
room for the backup, a 720 KB disk in a 1.44 MB drive, system files in the wrong order, boot code that saves
DL (Windows 9x style), an old DOS 3.x BPB, an mkfs boot sector, a hard disk with MBR and FAT16 partition, no
DMA transfer across a 64 KB boundary at 256 load addresses, mono mode, and a clean start with random memory.
The test disks use a made-up boot sector with MS-DOS-like patterns, no real DOS code.

```
python BVTEST.PY                         all tests
BVSHOTS=shots.html python BVTEST.PY      also every screen as coloured HTML
```

On real hardware it ran on an Octek FOX II (Harris 286, MS-DOS 6.22): a 1.44 MB disk in drive B:
(BIOS swap off) and a 256 MB CF card as C:, both read and shown correctly.
