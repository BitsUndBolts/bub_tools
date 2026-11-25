# AWARDKIT

One Python tool to take an **Award Modular BIOS v4.51PG** image apart, change code in it, put it back
together exactly as the BIOS expects, and prove the result in an emulator **with the BIOS's own code**
(its boot-block checksum test and its decompressor) before anything is flashed.

Written for the ASUS P2B Tualatin Vcore fix ([`../p2bvcore`](../p2bvcore/)), kept generic where the format
is generic. Everything below was checked on that image (P2B 1014 Beta 003 + ROM.by 4.23, 256 KB);
other 4.51PG images are expected to work for `list/extract/find/disasm/patch/microcode/diff`.
`replace` and `emu-*` rely on layout facts marked *(P2B-verified)* below: check them on a new board.

- Platform: Python 3.8+ on the modern PC (Windows/Linux). Not a DOS tool.
- File: [`AWARDKIT.PY`](AWARDKIT.PY) (single file, no build step)
- Optional packages: `pip install capstone unicorn lhafile`
  (`disasm` needs capstone, `emu-*` need unicorn, `verify` uses lhafile as an independent second decoder)
- Python cannot `import` a file ending in upper-case `.PY`; scripts that reuse it load it with
  `importlib.machinery.SourceFileLoader` (see [`../p2bvcore/MAKEBIOS.PY`](../p2bvcore/MAKEBIOS.PY)).

## Commands

```
python3 AWARDKIT.PY list     IMG                       modules, CRC16, both boot-block checksums
python3 AWARDKIT.PY extract  IMG DIR                   decompress all modules -> DIR/<offset>_<name>
python3 AWARDKIT.PY find     FILE PATTERN [--seg E000] text "..." or hex "24 F0 3D ?? 06"; prints seg:off
python3 AWARDKIT.PY disasm   FILE START END [--seg E000]   16-bit disassembly, START/END = hex file offsets
python3 AWARDKIT.PY patch    FILE OFFSET PATCH OUT [--sumfix OFFSET]
python3 AWARDKIT.PY replace  IMG MODULE NEWFILE OUT    MODULE = name (stn.bin) or hex offset (20000)
python3 AWARDKIT.PY verify   IMG                       list + lhafile cross-check; exit 1 on any failure
python3 AWARDKIT.PY emu-decompress IMG MODULE          Award's decompressor (Unicorn) must rebuild MODULE
python3 AWARDKIT.PY emu-bootblock  IMG                 Award's boot block checks + system BIOS unpack
python3 AWARDKIT.PY microcode FILE                     list Intel microcode entries (2048-byte blocks)
python3 AWARDKIT.PY diff     A B                       differing byte ranges
```

`--seg` tells `find`/`disasm` where the file sits in memory. The Award system BIOS (first module of the top
128 KB, 128 KB, ID 5000:0000) runs at **E000:0000-F000:FFFF**, so use `--seg E000` for it: file offset
96EA = E000:96EA, file offset 1CEBD = F000:CEBD. Near call/jump targets in the disassembly are then real
offsets in that segment.

## Method (the order that worked)

1. **Dump** the chip on the board ([`../romdump`](../romdump/)), twice, compare. Keep the original untouched.
2. `list` - every CRC16 and both boot-block checksums must be OK on the dump, otherwise the dump is wrong.
3. `extract` - the system BIOS is the first module of the top 128 KB (on the P2B `stn.bin`, often
   `original.tmp` elsewhere); microcode is `cpucode.bin`; `awardext.rom`/`awardeyt.rom` hold more code.
4. `find` the message text (e.g. `"Hardware Monitor found"`) and setup strings, then the code that uses them.
   Messages are referenced by offset, so search for the 2-byte offset or for distinctive instruction patterns
   (e.g. `cpuid` tests `24 F0 3D ?? 06` = `and al,0F0h / cmp ax,06x0h`).
5. `disasm` around the hits, follow the calls, write down the logic and every table (see the P2B case).
6. Read the **live hardware** while the BIOS runs (DOSAI `dos_port`, `dos_mem`) to confirm what the code
   reads: register values, limits the BIOS programmed, CPUID.
7. Write the fix as a small NASM file with `org <address>` so call/jump offsets are exact; keep it inside
   the old routine if it fits (no relocation, no free-space hunting). `patch` it into the extracted module.
8. `replace` the module, then `verify`, `emu-bootblock`, `emu-decompress` for every module, `diff` the
   images (only the module's area may change) and diff the decompressed module (only your bytes).
9. Test the patched routine itself in Unicorn with the real register values (see `../p2bvcore/P2BTEST.PY`).
10. Only then flash, with a programmer backup ready.

## Award 4.51PG format notes

### Modules (LZH level-1 headers)

```
+00  hs        header length after byte +01 (total header = hs + 2)
+01  hsum      8-bit sum of the hs bytes from +02
+02  '-lh5-'   method (-lh0- = stored)
+07  csize     dword, compressed size (level 1: incl. extension headers; Award: none)
+0B  osize     dword, original size
+0F  ID        dword: offset word + segment word = module ID / load address (5000:0000 system BIOS,
               4E00:0000 modul.tmp, 0800:0000 pci32.rom, 40xx:0000 small modules ...)
+13  attr      20h
+14  level     01h
+15  nlen      name length, then the name
     CRC16     of the decompressed data (CRC-16/ARC: poly A001h reflected, init 0)
     OS id     ' ' (20h)
     ext size  0000h
+2+hs          compressed data, csize bytes, then ONE 00h byte (terminator)
```

Modules are stored in **chains**: the next header starts right after the previous module's 00h. The BIOS
walks a chain with `next = pos + hs + csize + 3`. `replace` therefore re-packs the whole chain (the other
modules keep their compressed bytes, the chain keeps its start address) and only grows into FFh space.

### LH5

Standard LHA -lh5-: 8 KB window (DICBIT 13), match length 3-256, NC=510, NP=14 (PBIT 4), NT=19 (TBIT 5,
special index 3), CBIT 9, blocks of a 16-bit token count, static canonical Huffman per block, MSB-first.
AWARDKIT's encoder: hash-chain LZSS with one-step lazy matching, Huffman lengths limited to 16 and complete
(Kraft sum exact - LHA-style decoders reject incomplete tables), blocks of 16000 tokens.
On the P2B system BIOS it makes 85,107 bytes where Award's tool made 85,029 (+0.1 %).
Award's own decompressor accepted 16000-token blocks (its encoder used 11688).

### The system BIOS module and the boot-block checks *(P2B-verified)*

The boot block (F000:E000 in the flash, "Award BootBlock Bios") copies the **top 128 KB of the flash to
1000:0000**, which puts flash FFFF0000 at 2000:0000, then (code at flash top-128K + 1EC6Ch, runs at 2000:EC6C):

1. **Check 1**: first module of the top 128 KB (= the system BIOS). 8-bit sum of
   `header + data + 00h terminator` must equal **the byte after the terminator**. On the P2B that byte sits at
   0x34C48 originally (F1h) and at 0x34C96 after the patch (49h).
2. **Check 2**: the 4 KB decompression block (starts with `= Award Decompression Bios =`, flash top-128K +
   16000h, copied to 2600:0000): 8-bit sum of bytes 0..0FFEh must equal byte 0FFFh.
3. Both OK: POST code C3h, `call far 2000:6020` with EBX = 50000000h -> system BIOS unpacked to 5000:0000,
   AX = 5000h. Any failure: AX = 1000h, jump to 2000:FFAB = **boot-block recovery** (floppy flash).

`list` and `verify` compute both checks; `emu-bootblock` runs that exact code and reports the result.
It finds the code by two byte patterns (`B8 00 10 8E D8 8B 1E 09 00 8B 0E 07 00` start,
`B8 00 50 73 03 B8 00 10` end); a different boot block will report "pattern not found".

### The decompressor *(P2B-verified)*

At decompression block + 20h (P2B: 2000:6020 when running from the RAM copy), far call, EBX = module ID.
For ID 50000000h it unpacks the module already sitting at 1000:0000. For any other ID it switches to
protected mode (its GDT is at 2000:6918 - that is why it must run from 2000:xxxx), searches the flash
chains at FFFC0000, FFFD0000 and after the first top-128K module for a header whose dword +0Fh equals EBX,
copies it to 1000:0000 and unpacks it. Output: system BIOS 5000:0000, modul.tmp 4E00:0000,
pci32.rom 0800:0000, cpucode.bin and cav_shdw.bin 4000:0000, small modules into a work buffer (3671Ch).
**The ID is not always the load address** - `emu-decompress` therefore accepts the exact output anywhere in
emulated memory (the start memory holds only the compressed flash copy and zeros).
asus.bmp shares ID 5000:0000 with the system BIOS, is loaded by other code and cannot be tested this way.

### Checksums inside the decompressed system BIOS

The 128 KB P2B system BIOS has an 8-bit sum of 8Eh (not 00h), so it is not a "sum to zero" image. Nothing
was found that checks it, but the patch keeps it unchanged anyway (`patch --sumfix` sets one unused byte).

## Tested (ASUS P2B, 2026-11-25)

| Test | Result |
|---|---|
| `list`/`verify` on the dump | 8 modules CRC OK, check 1 F1h OK, check 2 BCh OK, lhafile OK |
| full P2B workflow through the CLI (`extract`, `patch --sumfix 9711`, `replace`) | MD5 8e68b78a2989f2977e2ca1bf29608880, identical to the image verified by hand |
| `emu-bootblock` original / patched | AX=5000h, POST C3h, unpacked == own decoder |
| `emu-bootblock` with one flipped bit in the compressed system BIOS | AX=1000h (recovery), `list` shows CRC BAD + checksum 48h/49h, exit 1 |
| `emu-decompress` for all 7 testable modules, original and patched | exact output |
| chain test: awardepa.epa grown by 3000 bytes (other modules shift) | `verify` OK, all 7 modules exact through Award's decompressor, boot block OK |

## Known limits

- 4.51PG only. 6.00PG uses the same LH5 modules but other layouts and checksums: `list` may still parse
  modules, the boot-block parts will not match.
- `replace` cannot move a chain or put a module into another free area; it fails with "does not fit".
- The system BIOS sharing a chain with other modules (some 1 Mbit layouts) is refused - layout not known.
- `emu-*` emulate the CPU only: no chipset, no I/O (IN returns FFh). Enough for checksums and unpacking,
  not for running POST.
