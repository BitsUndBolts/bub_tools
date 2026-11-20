# IOSCORE

Tests an ISA multi-I/O card (serial, parallel, floppy, IDE, game port) in one go, shows what its
jumpers currently do (addresses, IRQ lines, chips), and gives the card a score out of 100. Made to
compare cheap I/O cards, many of which come without any documentation.

- Platform: MS-DOS, 286 or later, single `.COM` file (about 20 KB), 80x25 text mode
- Binary: [`bin/IOSCORE.COM`](bin/IOSCORE.COM), source: [`IOSCORE.ASM`](IOSCORE.ASM)
- Link test file: [`bin/IOSPEED.BIN`](bin/IOSPEED.BIN) (or make it with [`MKSPEED.PY`](MKSPEED.PY))
- The Pigeon link test needs the Pigeon (Pigeon 1149) and `COO.EXE`; everything else runs on any DOS PC

## Usage

```
IOSCORE [name] [options]
IOSCORE UMC863
```

At the start IOSCORE asks **"Run IDE write test? (Y/N)"** (J for Ja works too). The rest runs unattended,
about 2.5 minutes on a 286 with a 16450 card.

| Option | Meaning | Default |
|---|---|---|
| name | card name, up to 8 characters; log = `C:\IOTEST\name.TXT` | CARD |
| /IDE, /NOIDE | run / skip the IDE write test without asking | ask |
| /M1../M4 | serial port with the mouse | /M1 |
| /N:n | mouse power-ups | 10 |
| /KB:n, /P:n | IDE write test file size and passes | 4096 KB, 3 |
| /LPT:n, /COM:n | ports for the Pigeon link test | LPT1, COM2 |
| /SRC:x | Pigeon folder holding `IOSPEED.BIN` | `SOURCE=` from `C:\COO\COO.CFG` + `:\AI_WORK` |
| /NOLINK /NOMOUSE | skip a test | |
| /NOWAIT | exit at the end without waiting for Esc (for automated runs) | |
| /? | help | |

**Esc** stops the running test cleanly (UART settings restored, test file deleted) and shows the score of
what was done; tests that did not run count as "not tested". After the tests IOSCORE waits, and Esc closes
it. During a Pigeon transfer the Esc goes to COO, which cancels that transfer; IOSCORE then stops before the
next step.

The log is written to `C:\IOTEST\name.TXT` and, when the link test ran, copied to `<source>\IOSCORE\name.TXT`
on the PC share. Its last line (`DATA;name;total=...`) is meant for a scoreboard.

## Screen

The top 9 rows are a fixed panel that fills in while the tests run; the log scrolls below it. Labels are
cyan, measured values yellow, good results green, bad ones red. A function that does not answer at any
address shows **DISABLED** in red.

```
 IOSCORE 1.2  ISA I/O card test and score     Card: UMC863
 COM1 3F8h IRQ 4  16450   FIFO none  loop ok  mouse 10/10  ID M3
 COM2 2F8h IRQ 3  16450   FIFO none  loop ok  link 5461/5461 B/s @57600
 LPT1 378h mode SPP, output only              link 22995/50412 B/s
 FDC  3F0h IRQ 6  765A class                  game present
 IDE  1F0h/3F6h IRQ 14  CF 256MB  250 MB
      PIO 2  IORDY yes buffer 0 KB  mult 1    IDE test PASS 0 bad in 12288 KB
 SCORE  COM 11  LPT 24  mouse 25  IDE 25      TOTAL 85/100
-- finished - press Esc to exit ---------------------------------------------------
```

Row 1 shows the UART at 3F8h, or at 3E8h if a jumper moved it to COM3; row 2 the one at 2F8h/2E8h. The last
row says what is running now. When IOSCORE ends it leaves four empty lines at the bottom, so the DOS prompt
does not scroll the panel away. With the output redirected to a file, IOSCORE writes plain text and does
not ask (use `/IDE` to run the write test then).

## What it finds (for working out jumpers)

| Part | Addresses scanned | What is shown |
|---|---|---|
| BIOS port table | 0040:0000 | COM1-4 and LPT1-3 as the BIOS found them at boot |
| Serial ports | 3F8h, 2F8h, 3E8h, 2E8h | present or DISABLED; chip (8250, 16450, 16550, 16550A, 16750); receive buffer measured in loopback (1 byte = no FIFO, 16 = 16550A); **IRQ line** (THR-empty interrupt, read from the interrupt controller); address decoding (10-bit cards answer again at +400h); loopback data at 115200, 57600 and 9600; the four modem lines |
| Parallel ports | 3BCh, 378h, 278h | present or DISABLED; BIOS name or "not in BIOS table"; SPP / bidirectional (PS/2) / ECP |
| Floppy controller | 3F0h, 370h | present or DISABLED; 82077 class or uPD765A class; **IRQ line** (controller reset, as the BIOS does; the BIOS recalibrates on the next access) |
| Game port | 201h | present when the axis timers respond |
| IDE | 1F0h/3F6h, 170h/376h, 1E8h/3EEh, 168h/36Eh | per channel: whether the **control port** answers (some cards do not decode it), master and slave with model, firmware, size, CHS, buffer, multiple, PIO mode, IORDY/LBA/DMA, and the **IRQ line** (from the drive's interrupt after IDENTIFY). A reading that is not an IDE status (another card at that address) is reported as such |
| IRQ map | | all measured IRQ lines plus the sound card's from `BLASTER=`; two devices on one line are shown in red as a CONFLICT |

All UART, PIC, LPT and FDC registers that are touched are saved and restored, so a resident mouse driver
keeps working. IRQ tests mask the interrupt controller only for milliseconds (timer and keyboard stay on).

## Tests and score

First weights, 25 points each:

| Part | Test | Points |
|---|---|---|
| COM link | `COO STATUS`, `GET` and `PUT` of a 128 KB file on COM2; the download is checked byte by byte | (download + upload bytes/s) / 921, max 25 (25 = 115200 baud both ways), minus 1 per retry (max 5); 0 on data errors |
| LPT link | the same on LPT1 | (download + upload bytes/s) / 3000, max 25, minus 1 per retry (max 5); 0 on data errors |
| Serial mouse | power off 0.5 s, DTR, RTS 0.16 s later, listen 1 s at 1200 7N1; ID (`M`, `M3`, `MZ`), bytes and framing/break/parity errors per power-up | 25 × power-ups with ID and no framing/break errors / power-ups |
| IDE write test | on C:: 512-byte writes, 16 KB reads, each pass read back twice; damaged places with offset, expected and wrong byte (same core as IDETEST) | 25 with no wrong byte, otherwise 0 and a red warning: do not use the card as a disk controller |

The IDE write test writes one temporary file (`C:\IOTEST\IOSCORE.DAT`) and deletes it at the end. It only
runs after **Y** (or with `/IDE`).

## Link test file

`IOSPEED.BIN` (131,072 bytes) must be in the Pigeon source folder (`AI_WORK` on the PC share). Copy
`bin/IOSPEED.BIN` there, or make it with `python3 MKSPEED.PY`:
16-bit LCG, `s = (s*25173 + 13849) & 0xFFFF`, byte = `s >> 8`, starting at s = 1.
MD5 `bc272088c3eb351b62e2ef9d9cc574d5`. IOSCORE regenerates the same bytes to check the download, so no
reference copy is needed on the DOS PC.

## Exit codes

| Code | Meaning |
|------|---------|
| 0 | tests finished or stopped with Esc (the result is in the log) |
| 1 | help screen shown (`/?`) |

## Build

With [NASM](https://www.nasm.us/) 2.15 or newer, flat binary:

```
nasm -f bin IOSCORE.ASM -o bin/IOSCORE.COM
```

The source has `cpu 286`, so NASM refuses any 386 instruction (a 386 opcode halts a 286).
NASM traps: `st0`..`st7`, `k1`..`k7` and `dr0`..`dr7` are register names; do not use them as labels.

## Testing

Run on an Octek FOX II 286 (Harris 286 20 MHz, MS-DOS 6.22, Wintec 256 MB CF, AWE64 on IRQ 5) with a UMC
UM82C863F card: all sections, full runs with link and write tests (85-86/100), LPT1 moved to 278h by jumper,
Esc during the mouse and the write test. The DISABLED display has not yet been seen on a real card with a
function jumpered off.
The measurements match those made by hand on two other cards: a GoldStar Prime 2 (16450, mouse fine, the
Wintec CF card gets corrupted data) and an unnamed board 184-1-1291 (16550A, 115200 baud, clean CF, mouse
not identified).

## Known limits

- EPP is not detected; the LPT IRQ (needs a loopback plug) and the floppy DMA channel are not measured.
- The game port can only be confirmed with a joystick plugged in (or on the first read after power-up).
- An IDE channel with no drive on it cannot be told apart from a disabled one.
- The loopback test does not exercise the RS-232 line drivers; the mouse test does.
- The score weights are a first proposal.
