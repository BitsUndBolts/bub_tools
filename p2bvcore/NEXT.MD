# Prompt: ASUS P2B Tualatin Vcore fix - full run including flashing

Replace the placeholders before use, then copy everything below the line into a new session and connect
the folders PATH_TO_BUB_TOOLS and PATH_TO_BIOS_IMAGE (or its parent share folder).

| Placeholder | Meaning | Example |
|---|---|---|
| `PATH_TO_BUB_TOOLS` | local clone of bub_tools | `D:\git\bub_tools` |
| `PATH_TO_BIOS_IMAGE` | folder with P2BORIG.BIN / P2BVCORE.BIN, inside the Pigeon PC share | `D:\share\bios\p2b` |
| `PC_SHARE` | the Pigeon source name of that share, as COO sees it | `PC:` |
| `SHARE_BIOS_DIR` | PATH_TO_BIOS_IMAGE as COO sees it | `PC:\BIOS\P2B` |
| `DOS_WORK_DIR` | work folder on the DOS PC | `C:\BIOS` |

---

I'm Alex (Bits und Bolts). I'm recording this for a video. My ASUS P2B (Tualatin Celeron 1200 on my HAWK 370)
is reachable through DOSAI (DOS PC); my Pigeon PC share is PC_SHARE. Today we fix the POST message
"Hardware Monitor found an error, enter POWER MANAGEMENT SETUP for details" for good, which means flashing the
BIOS. I'm at the PC the whole time and have an Xgecu T56 programmer ready.

All earlier work is in my tools repo **PATH_TO_BUB_TOOLS** - read these first, completely:
- `p2bvcore/README.md` - root cause, every address and table, the patch, what was verified (the main reference)
- `awardkit/README.md` - the Award 4.51PG tool and format notes; `romdump/README.md`; `ucode/README.md`
The BIOS images are in `PATH_TO_BIOS_IMAGE` = `SHARE_BIOS_DIR` (P2BORIG.BIN = original dump,
P2BVCORE.BIN = patched, not flashed). On the DOS PC `DOS_WORK_DIR` holds ROMDUMP.COM 1.2, UCODE.COM and
P2BORIG.BIN. Use the tools as they are; don't rewrite them. Repeat every step on the live system and stop at
each GATE when something differs from the README.

Workspace: `pip install capstone unicorn lhafile`, NASM. Python cannot import the upper-case `.PY` files by
name; run them as scripts (`python3 AWARDKIT.PY ...`), MAKEBIOS.PY/P2BTEST.PY load awardkit themselves.
To get a repo binary onto the DOS PC: copy it into PATH_TO_BIOS_IMAGE with the device tools, then
`COO GET SHARE_BIOS_DIR\FILE DOS_WORK_DIR /Y`.

## Step 1 - Dump
- `dos_info`: no EMM386 / V86, CPUID 06B4h. Check DOS_WORK_DIR\ROMDUMP.COM is 1.2 (CRC32 F79C3329 =
  romdump/bin/ROMDUMP.COM); otherwise copy it from the repo.
- `ROMDUMP DOS_WORK_DIR\NOW1.BIN 256` and `ROMDUMP DOS_WORK_DIR\NOW2.BIN 256`, `COO PUT` both to
  SHARE_BIOS_DIR.
- GATE: NOW1 == NOW2, and `AWARDKIT.PY verify NOW1.BIN` = all checks OK.
  If MD5 = 39aae07d0c433df045406ad1c437d6fc: identical to the research dump, continue.
  If not: `AWARDKIT.PY diff P2BORIG.BIN NOW1.BIN`. Changes only in 38000-3BFFF (DMI/ESCD, written by the BIOS)
  are fine - continue with NOW1.BIN as the base. Anything else: stop and show me.

## Step 2 - Investigate (re-confirm, short)
- `dos_port` on 295h/296h: 4Eh=80h -> 4Fh=5Ch, reg 20h (Vcore, expect ~5Fh), 47h/49h (VID), 27h-2Ah.
- `AWARDKIT.PY extract NOW1.BIN mods`, `disasm mods/20000_stn.bin 96EA 9712 --seg E000`: must be the original
  chain from the README (CE4E/CE75/CE87 -> 8970h, CE99 -> 7354h, else BBA2h);
  `disasm mods/20000_stn.bin CEBD CECF --seg E000` must be the `cmp ax,06B0h` test.

## Step 3 - Microcode / BIOS Patcher check
- `AWARDKIT.PY microcode mods/07403_cpucode.bin`: 06B4 rev 01 pf 10h present, checksums OK.
- `UCODE.COM` on the P2B: platform ID 4, microcode revision 01h.

## Step 4 - Build and verify
- `python3 p2bvcore/MAKEBIOS.PY NOW1.BIN P2BVCORE.BIN` -> RESULT: PASS
  (with the research dump the MD5 must be 8e68b78a2989f2977e2ca1bf29608880)
- `python3 p2bvcore/P2BTEST.PY NOW1.BIN P2BVCORE.BIN` -> RESULT: PASS
- `AWARDKIT.PY verify`, `emu-bootblock`, `emu-decompress <img> stn.bin` on the new image: all OK.
- GATE: show me the results before going on.

## Step 5 - Flash (only after my explicit "go" in this chat)
1. Identify the flash chip: ask me to read the marking (DIP32 socket on the P2B) and check the P2B manual for a
   flash write-protect / boot-block jumper; tell me what to set.
2. Choose the flash tool: Uniflash (DOS; backup, write, verify; supports many Intel/SST/Winbond/AMD chips on
   440BX/PIIX4) or ASUS's own flash utility for this board generation. Explain the choice, get it via the
   Pigeon sources (pigeon_guide SOURCES, add_link). Do not write a flasher.
3. Copy the new image as DOS_WORK_DIR\P2BVCORE.BIN; check its CRC32 on the DOS side equals the built file.
4. Let the tool back up the chip first and compare that backup with NOW1.BIN.
5. Stop and ask me: chip, tool, exact command line, file, MD5/CRC32, recovery plan (T56 + P2BORIG.BIN on the
   share and on a floppy/Gotek; the boot block is unchanged, so boot-block recovery from floppy also works).
   Wait for my "go".
6. Flash in the foreground; tell me what the screen should show. No EMM386, no Windows.
7. Before any reboot: `ROMDUMP DOS_WORK_DIR\AFTER.BIN 256`, compare with P2BVCORE.BIN byte for byte.
   Different -> do NOT reboot: flash again or I use the T56.
8. Reboot (I press reset, or dos_reboot), then: no "Hardware Monitor found an error" at POST; POWER MANAGEMENT
   SETUP shows VCORE 1.5V without [Err] (I send a photo; the chassis fan [Err] stays, no fan connected);
   DOSAI comes back; UCODE.COM still shows rev 01.
9. Afterwards: add the result (chip, tool, outcome) to p2bvcore/README.md ("Status") and to the DOSAI notes file on the DOS PC.

## Rules
- Never flash without my explicit "go" in this chat. No EMM386 during dump or flash.
- Keep P2BORIG.BIN untouched. Keep updates short - I'm recording.
