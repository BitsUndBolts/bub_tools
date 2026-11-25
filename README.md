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
| [fragmap](fragmap/) | FRAGMAP | Colour map of a FAT12/16 disk for DOS: shows where files are split (read-only) |
| [v2guard](v2guard/) | V2GUARD | Windows 9x: keeps the 3dfx Voodoo2 driver quiet (no start error, no tab) when the card is out |
| [ioscore](ioscore/) | IOSCORE | Tests and scores an ISA multi-I/O card for DOS: ports, IRQs, chips, mouse, IDE write test |
| [romdump](romdump/) | ROMDUMP | Reads the BIOS flash chip of an Intel PIIX/PIIX3/PIIX4 board to a file from DOS (read-only) |
| [ucode](ucode/) | UCODE | Shows CPUID signature, platform ID and the microcode revision the CPU really loaded |
| [awardkit](awardkit/) | AWARDKIT | Python: take Award 4.51PG BIOS images apart, patch, rebuild, verify with the BIOS's own code in an emulator |
| [p2bvcore](p2bvcore/) | P2BVCORE | ASUS P2B + Tualatin: root cause and BIOS fix of the "Hardware Monitor found an error" Vcore message |

## How the repository is organized

Each tool lives in its own lowercase folder and has its own `README.md` with usage, build
instructions and any warnings. Start there.

```
bub_tools/
  README.md        this overview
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

1. Create `<tool>/` with the source, a `README.md` and, after building, `bin/`.
2. Add a row to the table above.
3. Commit source and binary together.
