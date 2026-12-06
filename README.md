# bub_tools

A collection of small, useful tools for working with old retro hardware, written over time
for the **Bits und Bolts** channel, by Alex or together with Claude.

Repairing and testing vintage PCs keeps raising the same little problems: copying a floppy
exactly, checking a card, poking at a port. Instead of rewriting a helper each time, it is
kept here, documented and ready to use again. Many tools target MS-DOS, but anything that
helps on the bench belongs here.

## Tools

| Folder | Tool | Description |
|--------|------|-------------|
| [flopimg](flopimg/) | FLOPIMG | Floppy imaging for DOS: read, write, verify and repair bootable disks |
| [fragmap](fragmap/) | FRAGMAP | Fragmentation map for DOS: a colour map of a FAT12/16 disk that shows where files are split (read-only) |
| [bootview](bootview/) | BOOTVIEW | Boot sector viewer: shows and explains a floppy or hard disk boot sector and where its boot code takes the drive from |
| [bootmenu](bootmenu/) | BOOTMENU | MBR boot menu: hold Shift at start-up to boot C:, A:, B: or B: with a software drive swap |
| [bootfix](bootfix/) | BOOTFIX | Drive B boot fix: lets an MS-DOS 6.22 boot floppy start DOS from A: or B: |
| [v2guard](v2guard/) | V2GUARD | Voodoo2 guard for Windows 9x: keeps the 3dfx driver quiet (no start error, no tab) when the card is out |
| [ioscore](ioscore/) | IOSCORE | ISA I/O card test for DOS: ports, IRQs, chips, mouse and an IDE write test, with a score out of 100 |
| [romdump](romdump/) | ROMDUMP | BIOS backup for DOS: reads the flash chip of an Intel PIIX/PIIX3/PIIX4 board to a file (read-only) |
| [ucode](ucode/) | UCODE | CPU microcode check for DOS: CPUID signature, platform ID and the microcode revision the CPU really loaded |
| [awardkit](awardkit/) | AWARDKIT | Python: take Award 4.51PG BIOS images apart, patch, rebuild, verify with the BIOS's own code in an emulator |
| [p2bvcore](p2bvcore/) | P2BVCORE | ASUS P2B + Tualatin: root cause and BIOS fix of the "Hardware Monitor found an error" Vcore message |

## How the repository is organized

Each tool lives in its own lowercase folder and has its own `README.md` with usage, build
instructions and any warnings. Start there.

```
bub_tools/
  README.md        this overview
  MKLIST.PY        writes BUBTOOLS.JSN from the Tools table and the bin/ folders
  BUBTOOLS.JSN     the Pigeon live list of the DOS and Windows 9x tools
  <tool>/
    README.md      what the tool does, how to use and build it
    <source>       source code
    bin/           ready-to-use binary
```

Conventions:
- The built binary is committed in `bin/`, because the retro PCs usually have no toolchain.
- DOS tools use 8.3 file names so they work unchanged on the DOS PC.
- Python helpers keep upper-case 8.3 names too (`AWARDKIT.PY`); Python cannot `import` them by name, so
  scripts that reuse one load it with `importlib.machinery.SourceFileLoader`.
- BIOS images and other copyrighted firmware are not committed; a README names where they are kept and
  their MD5.
- A tool that can overwrite data asks for confirmation first and offers a read-only mode
  (verify / dry run) where that makes sense.

## Adding a tool

1. Create `<tool>/` with the source, a `README.md` (with a `- Platform:` line) and, after building, `bin/`.
2. Add a row to the table above. Start the description with a short head and a colon
   (`Floppy imaging for DOS: ...`): the head becomes the tool's note in the Pigeon list - keep it
   to about 20 characters without "for DOS", or it is cut on the DOS screen.
3. Run `python MKLIST.PY` to update the Pigeon list `BUBTOOLS.JSN` (below).
4. Commit source, binary and `BUBTOOLS.JSN` together.

## Get the tools on a DOS PC with the Pigeon

With a [Pigeon 1149](https://pigeon1149.com) on the old PC, every DOS and Windows 9x tool here is one command away -
no floppy, no download on another PC:

```
C:\> COO SOURCES+ BUBT https://raw.githubusercontent.com/BitsUndBolts/bub_tools/main/BUBTOOLS.JSN
C:\> COO DIR BUBT:\DOS
C:\> COO GET BUBT:\DOS\FLOPIMG.COM
```

The same list is also a folder of the pigeon1149.com list `BUB:` (`BUB:\BUBTOOLS`). The links point to the files on
`main`, so a new build is there as soon as it is pushed. `BUBTOOLS.JSN` is written by `MKLIST.PY` from the table above
and each tool's `bin/` folder: run `python MKLIST.PY` after adding, removing or renaming a tool or a file in a `bin/`
folder, or after changing a description in the table (`python MKLIST.PY --check` says whether the list is up to date).
A rebuilt binary needs no new list.
