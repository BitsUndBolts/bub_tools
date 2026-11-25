# UCODE

Shows which microcode update the CPU is actually running: CPUID signature, platform ID and the loaded
microcode revision. Answers "did the BIOS load my microcode?" without guessing from the BIOS file.

- Platform: MS-DOS, Intel P6 family or later (Pentium Pro, II, III, Celeron, Tualatin ...), real mode
  (no EMM386), single `.COM` (310 bytes)
- Binary: [`bin/UCODE.COM`](bin/UCODE.COM) (CRC32 E918DF33), source: [`UCODE.ASM`](UCODE.ASM)

## Usage

```
UCODE
CPUID signature: 000006B4h  platform ID: 4 (mask 10h)  microcode revision: 00000001h
```

| Field | Source | Meaning |
|---|---|---|
| CPUID signature | CPUID 1, EAX | family/model/stepping, e.g. 06B4h = Tualatin tB1 |
| platform ID | MSR 17h bits 52:50 | which "processor flags" bit a microcode entry must have for this CPU |
| mask | 1 << platform ID | compare with the `pf` field of the microcode entries in the BIOS |
| microcode revision | MSR 8Bh bits 63:32 | revision the BIOS loaded; **0 = no update loaded** |

It follows Intel's documented sequence: write 0 to MSR 8Bh, execute CPUID 1, read MSR 8Bh.
Exit code 0, or 1 in V86 mode.

## Matching against the BIOS

A BIOS microcode entry applies when its signature equals the CPUID signature **and** its processor-flags
field has the bit given by the platform ID. [`awardkit`](../awardkit/) extracts the microcode module
(`cpucode.bin` in Award 4.51PG); its README shows how to list the entries.

ASUS P2B with Celeron 1200 (06B4h): platform ID 4, mask 10h; the BIOS (ROM.by 4.23) holds 06B4 rev 01 pf 10h
and the CPU reports revision 01: the update is loaded.

## Build

```
nasm -f bin UCODE.ASM -o bin/UCODE.COM
```

## Known limits

- MSRs need real mode or ring 0: under EMM386 the `rdmsr` would fault, so UCODE refuses to run.
- No check that the CPU has MSRs at all: do not run it on a 486 or a Pentium (P5).
