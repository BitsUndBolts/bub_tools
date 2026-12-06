#!/usr/bin/env python3
"""BFIMAGE.PY - the BOOTFIX patches for a 1.44 MB floppy IMAGE of an MS-DOS 6.22 boot disk.

    python BFIMAGE.PY DISK.IMG              show the state
    python BFIMAGE.PY DISK.IMG PATCHED.IMG  write a patched copy
    python BFIMAGE.PY DISK.IMG ORIG.IMG --undo

Makes the disk start DOS from the drive it was started from (A: or B:):
  boot sector  EB 3C 90 -> E9 D8 01, and " when ready",13,10,0 at 1D8h -> 13,10,0 + 11 bytes of code
               (XOR AX,AX / MOV DS,AX / MOV [7C24],DL / JMP 7C3E)
  IO.SYS       TEST DL,80h / JNZ +2 / XOR AX,AX (33 C0) -> MOV AL,DL (8A C2)
The same bytes as BOOTFIX.COM writes to a real floppy. Nothing else is changed; the input is never written.
"""
import hashlib
import struct
import sys

IO_622_SHA256 = 'e443d6fb7303cd341d59a260262ae2aa20029a54d8e8daac83c1d4efa9042d75'   # MS-DOS 6.22 IO.SYS, 40,774 bytes

CODE_HEAD = bytes.fromhex('FA33C08ED0BC007C1607BB7800')       # boot code at 3Eh (MS-DOS 4.0 - 6.22)
NAMES = b'IO      SYSMSDOS   SYS'                               # at 1E6h
MSG_ORIG = b'Replace and press any key when ready\r\n\x00'        # at 1BFh
MSG_NEW = b'Replace and press any key\r\n\x00'
STUB = bytes.fromhex('31C08ED88816247CE958FE')                # at 1DBh
PAT_HEAD = bytes.fromhex('F6C2807502')
IO_ORIG, IO_NEW = b'\x33\xC0', b'\x8A\xC2'


def boot_state(b):
    if b[0x3E:0x3E + len(CODE_HEAD)] != CODE_HEAD or b[0x1E6:0x1FC] != NAMES:
        return 'unknown'
    if b[0:3] == b'\xEB\x3C\x90' and b[0x1BF:0x1BF + len(MSG_ORIG)] == MSG_ORIG:
        return 'original'
    if b[0:3] == b'\xE9\xD8\x01' and b[0x1BF:0x1BF + len(MSG_NEW)] == MSG_NEW and b[0x1DB:0x1E6] == STUB:
        return 'patched'
    return 'unknown'


def io_sectors(img):
    """IO.SYS: its sectors in the image (first root entry, FAT12 chain) and its size."""
    b = img[:512]
    bps, spc, res, nfats, rootent = struct.unpack_from('<HBHBH', b, 0x0B)
    spf = struct.unpack_from('<H', b, 0x16)[0]
    if bps != 512:
        raise SystemExit('not a 512-byte-sector floppy')
    fat = img[res * 512:(res + spf) * 512]
    root = res + nfats * spf
    data = root + (rootent * 32 + 511) // 512
    e = img[root * 512:root * 512 + 32]
    if e[:11] != b'IO      SYS':
        raise SystemExit('IO.SYS is not the first root entry: not a bootable MS-DOS floppy')
    clus, size = struct.unpack_from('<H', e, 26)[0], struct.unpack_from('<I', e, 28)[0]
    secs = []
    while 2 <= clus < 0xFF0:
        first = data + (clus - 2) * spc
        secs += range(first, first + spc)
        off = clus + clus // 2
        v = struct.unpack_from('<H', fat, off)[0]
        clus = v >> 4 if clus & 1 else v & 0xFFF
    return secs, size


def io_bytes(img):
    secs, size = io_sectors(img)
    return b''.join(img[s * 512:s * 512 + 512] for s in secs)[:size], secs


def main():
    args = [a for a in sys.argv[1:] if not a.startswith('--')]
    undo = '--undo' in sys.argv
    if not args:
        print(__doc__)
        return 2
    img = bytearray(open(args[0], 'rb').read())
    bs = boot_state(img)
    io, secs = io_bytes(img)
    i = io.find(PAT_HEAD + IO_ORIG)
    j = io.find(PAT_HEAD + IO_NEW)
    io_state = 'original' if i >= 0 else 'patched' if j >= 0 else 'unknown'
    known = hashlib.sha256(io).hexdigest() == IO_622_SHA256
    print(f'boot sector: {bs}')
    print(f'IO.SYS:      {io_state}' + ('  (MS-DOS 6.22, known SHA-256)' if known else ''))
    if len(args) < 2:
        return 0
    if 'unknown' in (bs, io_state):
        print('Nothing written: both parts must be recognised.')
        return 1
    want = 'patched' if not undo else 'original'
    if bs != want:
        if undo:
            img[0:3] = b'\xEB\x3C\x90'
            img[0x1BF:0x1BF + len(MSG_ORIG)] = MSG_ORIG
        else:
            img[0:3] = b'\xE9\xD8\x01'
            img[0x1BF:0x1BF + len(MSG_NEW)] = MSG_NEW
            img[0x1DB:0x1E6] = STUB
    if io_state != want:
        pos = (i if not undo else j) + len(PAT_HEAD) if (i >= 0 if not undo else j >= 0) else None
        if pos is None:
            print('IO.SYS pattern not found for this direction.')
            return 1
        for k, byte in enumerate(IO_NEW if not undo else IO_ORIG):
            s = secs[(pos + k) // 512]
            img[s * 512 + (pos + k) % 512] = byte
    open(args[1], 'wb').write(img)
    print(f'written: {args[1]} ({"undone" if undo else "patched"})')
    return 0


if __name__ == '__main__':
    sys.exit(main())
