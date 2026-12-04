#!/usr/bin/env python3
"""BVTEST.PY - tests for BOOTVIEW.COM in an x86 emulator (unicorn) with a fake BIOS and DOS.

    pip install unicorn
    python BVTEST.PY [path\\to\\BOOTVIEW.COM]      (default: bin/BOOTVIEW.COM)
    BVSHOTS=shots.html python BVTEST.PY        also writes every screen as coloured HTML

The memory is filled with random bytes before each run (as on a real PC), floppy reads that
would cross a 64 KB DMA boundary fail with error 09h, and the test disks use a made-up boot
sector with MS-DOS-like patterns (no real DOS code is included).
"""
"""Run BOOTVIEW.COM in a 16-bit emulator with a fake BIOS/DOS.

disks: {biosdrive: (bytearray image, cyl, heads, spt, floppytype)}
keys: list of (ascii, scan) pairs; a screen is captured each time the program waits for a key.
"""
import struct, sys
from unicorn import *
from unicorn.x86_const import *

SEG = 0x1000
BASE = SEG * 16


class Emu:
    def __init__(self, com, disks, keys, cmdline=b'', files=None, video_mode=3, seg=SEG):
        self.seg = seg; base = seg*16
        self.mu = Uc(UC_ARCH_X86, UC_MODE_16)
        self.mu.mem_map(0, 0x110000)
        import random
        rnd = random.Random(seg)
        self.mu.mem_write(seg*16, bytes(rnd.getrandbits(8) for _ in range(0x10000)))
        self.disks = disks
        self.keys = list(keys)
        self.screens = []
        self.out = b''
        self.files = files if files is not None else {}
        self.handles = {}
        self.video_mode = video_mode
        self.exitcode = None
        self.dma_errors = 0
        self.writes = []
        mu = self.mu
        mu.mem_write(base, b'\xCD\x20' + bytes(0xFE))
        cl = cmdline
        mu.mem_write(base + 0x80, bytes([len(cl)]) + cl + b'\r')
        mu.mem_write(base + 0x100, com)
        for r in (UC_X86_REG_CS, UC_X86_REG_DS, UC_X86_REG_ES, UC_X86_REG_SS):
            mu.reg_write(r, seg)
        mu.reg_write(UC_X86_REG_SP, 0xFFFE)
        mu.mem_write(base + 0xFFFE, b'\0\0')
        mu.hook_add(UC_HOOK_INTR, self.intr)
        self.stop = False

    # -- helpers
    def r(self, reg):
        return self.mu.reg_read(reg)

    def w(self, reg, v):
        self.mu.reg_write(reg, v & 0xFFFF)

    def cf(self, on):
        f = self.r(UC_X86_REG_EFLAGS)
        f = (f | 1) if on else (f & ~1)
        self.mu.reg_write(UC_X86_REG_EFLAGS, f)

    def screen(self):
        seg = 0xB000 if self.video_mode == 7 else 0xB800
        return bytes(self.mu.mem_read(seg * 16, 4000))

    def run(self, limit=50_000_000):
        try:
            self.mu.emu_start(self.seg*16 + 0x100, 0, count=limit)
        except UcError as e:
            ip = self.r(UC_X86_REG_IP)
            cs = self.r(UC_X86_REG_CS)
            raise RuntimeError(f"emu error {e} at {cs:04X}:{ip:04X}")
        return self

    # -- interrupts
    def intr(self, mu, intno, ud):
        ah = self.r(UC_X86_REG_AH)
        if intno == 0x10:
            if ah == 0x0F:
                self.w(UC_X86_REG_AX, (80 << 8) | self.video_mode)
                mu.reg_write(UC_X86_REG_BH, 0)
            elif ah == 0x03:
                self.w(UC_X86_REG_CX, 0x0607)
                self.w(UC_X86_REG_DX, 0)
        elif intno == 0x13:
            self.int13(ah)
        elif intno == 0x16:
            if ah in (0, 0x10):
                self.screens.append(self.screen())
                if not self.keys:
                    self.stop = True
                    mu.emu_stop()
                    return
                a, s = self.keys.pop(0)
                self.w(UC_X86_REG_AX, (s << 8) | a)
        elif intno == 0x21:
            self.int21(ah)
        elif intno == 0x20:
            self.exitcode = 0
            mu.emu_stop()
        else:
            raise RuntimeError(f"unexpected INT {intno:02X}")

    def int13(self, ah):
        mu = self.mu
        dl = self.r(UC_X86_REG_DL)
        d = self.disks.get(dl)
        if ah == 0x00:
            mu.reg_write(UC_X86_REG_AH, 0)
            self.cf(False)
            return
        if ah == 0x08:
            if d is None:
                if dl < 0x80:
                    for reg in (UC_X86_REG_BX, UC_X86_REG_CX, UC_X86_REG_DX):
                        self.w(reg, 0)
                    self.w(UC_X86_REG_AX, 0)
                    self.cf(False)
                else:
                    self.w(UC_X86_REG_AX, 0x0100)
                    self.cf(True)
                return
            img, cyl, heads, spt, ftype = d
            c = cyl - 1
            self.w(UC_X86_REG_CX, ((c & 0xFF) << 8) | ((c >> 2) & 0xC0) | spt)
            ndrv = 2 if dl < 0x80 else sum(1 for k in self.disks if k >= 0x80)
            self.w(UC_X86_REG_DX, ((heads - 1) << 8) | ndrv)
            self.w(UC_X86_REG_BX, ftype)
            self.w(UC_X86_REG_AX, 0)
            self.w(UC_X86_REG_ES, 0xF000)
            self.w(UC_X86_REG_DI, 0x1234)
            self.cf(False)
            return
        if ah in (0x02, 0x03):
            if d is None or d[0] is None:
                mu.reg_write(UC_X86_REG_AH, 0x80)
                self.cf(True)
                return
            img, cyl, heads, spt, ftype = d
            cx = self.r(UC_X86_REG_CX)
            dh = self.r(UC_X86_REG_DH)
            al = self.r(UC_X86_REG_AL)
            c = (cx >> 8) | ((cx & 0xC0) << 2)
            s = cx & 0x3F
            lba = (c * heads + dh) * spt + (s - 1)
            es = self.r(UC_X86_REG_ES)
            bx = self.r(UC_X86_REG_BX)
            phys = es * 16 + bx
            if dl < 0x80 and (phys & 0xFFFF) + 512 * al > 0x10000:
                self.dma_errors += 1
                mu.reg_write(UC_X86_REG_AH, 0x09)
                self.cf(True)
                return
            if s == 0 or s > spt or dh >= heads or (lba + al) * 512 > len(img):
                mu.reg_write(UC_X86_REG_AH, 0x04)
                self.cf(True)
                return
            if ah == 0x02:
                mu.mem_write(phys, bytes(img[lba * 512:(lba + al) * 512]))
            else:
                if getattr(self, 'wprot', False):
                    mu.reg_write(UC_X86_REG_AH, 0x03)
                    self.cf(True)
                    return
                img[lba * 512:(lba + al) * 512] = mu.mem_read(phys, 512 * al)
                self.writes.append((dl, lba))
            mu.reg_write(UC_X86_REG_AH, 0)
            self.cf(False)
            return
        raise RuntimeError(f"INT 13h AH={ah:02X}")

    def asciiz(self, off):
        ds = self.r(UC_X86_REG_DS)
        b = bytes(self.mu.mem_read(ds * 16 + off, 128))
        return b.split(b'\0')[0].decode()

    def int21(self, ah):
        mu = self.mu
        ds = self.r(UC_X86_REG_DS)
        dx = self.r(UC_X86_REG_DX)
        if ah == 0x09:
            b = bytes(mu.mem_read(ds * 16 + dx, 4000))
            self.out += b.split(b'$')[0]
        elif ah == 0x4C:
            self.exitcode = self.r(UC_X86_REG_AL)
            mu.emu_stop()
        elif ah == 0x3D:
            n = self.asciiz(dx)
            if n not in self.files:
                self.w(UC_X86_REG_AX, 2)
                self.cf(True)
                return
            h = 5 + len(self.handles)
            self.handles[h] = [n, 0]
            self.w(UC_X86_REG_AX, h)
            self.cf(False)
        elif ah == 0x3C:
            n = self.asciiz(dx)
            if getattr(self, 'nofiles', False):
                self.w(UC_X86_REG_AX, 5)
                self.cf(True)
                return
            self.files[n] = bytearray()
            h = 5 + len(self.handles)
            self.handles[h] = [n, 0]
            self.w(UC_X86_REG_AX, h)
            self.cf(False)
        elif ah == 0x3F:
            h = self.r(UC_X86_REG_BX)
            cx = self.r(UC_X86_REG_CX)
            n, pos = self.handles[h]
            data = self.files[n][pos:pos + cx]
            mu.mem_write(ds * 16 + dx, bytes(data))
            self.handles[h][1] += len(data)
            self.w(UC_X86_REG_AX, len(data))
            self.cf(False)
        elif ah == 0x40:
            h = self.r(UC_X86_REG_BX)
            cx = self.r(UC_X86_REG_CX)
            n, pos = self.handles[h]
            self.files[n][pos:pos + cx] = mu.mem_read(ds * 16 + dx, cx)
            self.handles[h][1] += cx
            self.w(UC_X86_REG_AX, cx)
            self.cf(False)
        elif ah == 0x3E:
            self.handles.pop(self.r(UC_X86_REG_BX), None)
            self.cf(False)
        else:
            raise RuntimeError(f"INT 21h AH={ah:02X}")


def text(scr):
    lines = []
    for row in range(25):
        b = bytes(scr[row * 160 + i * 2] for i in range(80))
        lines.append(b.decode('cp437').replace('\xa0', ' ').rstrip())
    return '\n'.join(lines)


PAL = ['#000', '#00a', '#0a0', '#0aa', '#a00', '#a0a', '#a50', '#aaa',
       '#555', '#55f', '#5f5', '#5ff', '#f55', '#f5f', '#ff5', '#fff']


def html(scr, title=''):
    out = [f'<div class="s" title="{title}">']
    for row in range(25):
        for i in range(80):
            ch = scr[row * 160 + i * 2]
            at = scr[row * 160 + i * 2 + 1]
            c = bytes([ch]).decode('cp437')
            if ch == 0:
                c = ' '
            c = {'<': '&lt;', '>': '&gt;', '&': '&amp;'}.get(c, c)
            out.append(f'<span style="color:{PAL[at & 15]};background:{PAL[(at >> 4) & 7]}">{c}</span>')
        out.append('\n')
    out.append('</div>')
    return ''.join(out)


def page(screens, path):
    body = '\n'.join(f'<h3>{t}</h3>' + html(s, t) for t, s in screens)
    open(path, 'w').write(
        '<html><head><meta charset="utf-8"><style>body{background:#222;color:#ccc;font-family:sans-serif}'
        '.s{font-family:"DejaVu Sans Mono",monospace;font-size:15px;line-height:17px;white-space:pre;'
        'background:#000;display:inline-block;padding:4px}</style></head><body>' + body + '</body></html>')


# key helpers
LEFT, RIGHT, UP, DOWN = (0, 0x4B), (0, 0x4D), (0, 0x48), (0, 0x50)
HOME, END, PGUP, PGDN = (0, 0x47), (0, 0x4F), (0, 0x49), (0, 0x51)
ESC, TAB, ENTER = (27, 1), (9, 0x0F), (13, 0x1C)


def ch(c):
    return (ord(c), 0)

# ---- test disks
"""Test disk images for BOOTVIEW: a DOS 6.22 floppy (real boot sector),
a hard disk with MBR + FAT16 partition, and some broken variants."""


def synth_boot(drive=0x00, oem=b'MSDOS5.0', save_dl=False, msg=b'Non-System disk or disk error'):
    """A boot sector with an MS-DOS-like BPB and code PATTERNS only (no real DOS code)."""
    b = bytearray(512)
    b[0:3] = b'\xEB\x3C\x90'
    b[3:11] = oem
    struct.pack_into('<HBHBHHBHHHI', b, 0x0B, 512, 1, 1, 2, 224, 2880, 0xF0, 9, 18, 2, 0)
    b[0x24] = drive
    b[0x26] = 0x29
    b[0x27:0x2B] = b'\xEA\x19\x4C\x23'
    b[0x2B:0x36] = b'BOOTB      '
    b[0x36:0x3E] = b'FAT12   '
    code = b'\xFA\x33\xC0\x8E\xD0\xBC\x00\x7C' + (b'\x88\x56\x24' if save_dl else b'') + \
        b'\xCD\x13\x8A\x16\x24\x7C\xEA\x00\x00\x70\x00'
    b[0x3E:0x3E + len(code)] = code
    b[0x1A0:0x1A0 + len(msg)] = msg
    b[0x1E6:0x1FC] = b'IO      SYSMSDOS   SYS'
    b[0x1FE:0x200] = b'\x55\xAA'
    return bytes(b)

BOOT622 = synth_boot()


def dirent(name, attr, clus, size):
    return name.encode().ljust(11)[:11] + bytes([attr]) + bytes(10) + \
        struct.pack('<HHHI', 0, 0, clus, size)


def floppy(boot=BOOT622, files=None):
    img = bytearray(1474560)
    img[0:512] = boot
    # FAT12 media bytes in both FATs
    for f in (1, 10):
        img[f * 512:f * 512 + 3] = b'\xF0\xFF\xFF'
    root = 19 * 512
    if files is None:
        files = [('IO      SYS', 0x07, 2, 40774), ('MSDOS   SYS', 0x07, 82, 38138),
                 ('BOOTB      ', 0x08, 0, 0), ('COMMAND COM', 0x20, 157, 54645)]
    for i, f in enumerate(files):
        img[root + i * 32: root + i * 32 + 32] = dirent(*f)
    return img


def hdd():
    cyl, heads, spt = 615, 4, 17
    total = cyl * heads * spt
    img = bytearray(total * 512)
    mbr = bytearray(512)
    mbr[0:16] = b'\xFA\x33\xC0\x8E\xD0\xBC\x00\x7C\x8B\xF4\x50\x07\x50\x1F\xFB\xFC'
    msg = b'Invalid partition table\0Error loading operating system\0Missing operating system\0'
    mbr[0x8B:0x8B + len(msg)] = msg
    start = spt
    count = total - start
    e = struct.pack('<B3sB3sII', 0x80, b'\x01\x01\x00', 0x06, b'\x03\xD0\xFF', start, count)
    mbr[0x1BE:0x1CE] = e
    mbr[0x1FE:0x200] = b'\x55\xAA'
    img[0:512] = mbr
    b = bytearray(BOOT622)
    spc, res, nfat, rootent = 4, 1, 2, 512
    spf = 41
    struct.pack_into('<HBHBHH B H HHI', b, 0x0B, 512, spc, res, nfat, rootent, 0 if count > 65535 else count,
                     0xF8, spf, spt, heads, start)
    struct.pack_into('<I', b, 0x20, count if count > 65535 else 0)
    b[0x24] = 0x80
    b[0x36:0x3E] = b'FAT16   '
    img[start * 512:start * 512 + 512] = b
    fat = start + res
    for f in range(nfat):
        o = (fat + f * spf) * 512
        img[o:o + 4] = b'\xF8\xFF\xFF\xFF'
    root = (fat + nfat * spf) * 512
    for i, f in enumerate([('IO      SYS', 7, 2, 40774), ('MSDOS   SYS', 7, 22, 38138),
                           ('COMMAND COM', 0x20, 41, 54645)]):
        img[root + i * 32:root + i * 32 + 32] = dirent(*f)
    return img, cyl, heads, spt



# ---- tests
import os
HERE = os.path.dirname(os.path.abspath(__file__))
com = open(sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, 'bin', 'BOOTVIEW.COM'), 'rb').read()
REAL = bytes(floppy())
shots=[]; fails=[]
def check(cond, what):
    print(("PASS " if cond else "FAIL ")+what)
    if not cond: fails.append(what)
def run(title, disks, keys, cmd=b' B:', show=(), **kw):
    e = Emu(com, disks, keys, cmdline=cmd, **{k:v for k,v in kw.items() if k in ('files','video_mode','seg')})
    for k,v in kw.items():
        if k not in ('files','video_mode','seg'): setattr(e,k,v)
    e.run()
    for i,s in enumerate(e.screens): shots.append((f"{title} #{i}", s))
    for i in show: print("=====",title,i); print(text(e.screens[i]))
    return e
def B(img): return {1:(img,80,2,18,4)}
Y=ch('y')
# A: E without /W
e=run("E without /W", B(bytearray(REAL)), [ch('e'), ESC])
check('Start BOOTVIEW with /W' in text(e.screens[1]), "E without /W explains /W")
# B: edit to 01 and restore
img=bytearray(REAL); files={}
e=run("edit+restore", B(img), [ch('e'), ch('1'), Y, ch('r'), Y, ESC], cmd=b' B: /W', files=files, show=())
check('BOOTV_B.SEC' in files and bytes(files['BOOTV_B.SEC'])==REAL[:512], "backup = original sector")
check(bytes(img)==REAL, "disk restored to the original")
check(e.writes==[(1,0),(1,0)], "exactly two writes to B: sector 0")
check('B: (01h). It boots only when started as B: (01h)' in text(e.screens[3]).replace('\n',' ') or 'B: (01h)' in text(e.screens[3]), "after edit verdict mentions B:")
# C: write protected
img=bytearray(REAL); files={}
e=run("wprot", B(img), [ch('e'), ch('1'), Y, ESC], cmd=b' B: /W', files=files, wprot=True, show=())
check('write-protected' in text(e.screens[3]), "write protect message")
check(bytes(img)==REAL, "wprot: disk unchanged")
# D: backup from another disk
other=bytearray(REAL[:512]); other[0x27]^=0xFF
img=bytearray(REAL); files={'BOOTV_B.SEC':other}
e=run("other backup", B(img), [ch('e'), ch('1'), Y, ESC], cmd=b' B:/W', files=files, show=())
check('another disk' in text(e.screens[3]), "backup of another disk refused")
check(bytes(img)==REAL, "other backup: disk unchanged")
# D2: cannot create backup
img=bytearray(REAL); files={}
e=run("no backup possible", B(img), [ch('e'), ch('1'), Y, ESC], cmd=b' B: /W', files=files, nofiles=True, show=())
check('Could not save' in text(e.screens[3]) and bytes(img)==REAL, "no backup -> nothing written")
# E: 720K disk in a 1.44 drive
b=bytearray(BOOT622)
struct.pack_into('<HBHBHHBHHH', b, 0x0B, 512, 2, 1, 2, 112, 1440, 0xF9, 3, 9, 2)
img=bytearray(1474560); img[:512]=b
img[7*512:7*512+32]=dirent('IO      SYS',7,2,40774); img[7*512+32:7*512+64]=dirent('MSDOS   SYS',7,42,38138)
e=run("720K", B(img), [END, ESC], show=())
check('720 KB' in text(e.screens[0]) and 'OK: 1st and 2nd' in text(e.screens[0]), "720K geometry and system files")
check('Sectors 1440' not in text(e.screens[1]), "720K last cell inside the disk")
# F: system files in wrong order
img=floppy(files=[('MSDOS   SYS',7,2,38138),('IO      SYS',7,80,40774)])
e=run("wrong order", B(img), [ESC], show=())
check('not 1st/2nd' in text(e.screens[0]) and 'Non-System disk' in text(e.screens[0]), "wrong order detected")
# G: Win9x-like code that saves DL
w=bytearray(BOOT622); w[3:11]=b'MSWIN4.1'; w[0x3E:0x41]=bytes([0x88,0x56,0x24])
w[0x1A0:0x1A0+19]=b'Invalid system disk'
e=run("win9x-like", B(floppy(boot=bytes(w))), [ESC], show=())
check('BIOS (DL)' in text(e.screens[0]) and 'Windows 95/98' in text(e.screens[0]), "saves DL -> BIOS (DL)")
# H: DOS 3.3 style (no extended BPB)
o=bytearray(BOOT622); o[0x26]=0; o[3:11]=b'MSDOS3.3'
e=run("dos3", B(floppy(boot=bytes(o))), [ESC], show=())
check('MS-DOS 3.x' in text(e.screens[0]) and 'old BPB' in text(e.screens[0]), "old BPB recognised")
# I: mkfs non-bootable
m=bytearray(512); m[0:3]=b'\xEB\x3C\x90'; m[3:11]=b'mkfs.fat'; m[0x0B:0x0B+0x1B]=BOOT622[0x0B:0x26]
m[0x26]=0x29; m[0x36:0x3E]=b'FAT12   '; t=b'This is not a bootable disk.  Please insert a bootable floppy'; m[0x5A:0x5A+len(t)]=t; m[510:512]=b'\x55\xAA'
e=run("mkfs", B(floppy(boot=bytes(m), files=[])), [ESC], show=())
check('only prints a message' in text(e.screens[0]), "mkfs boot sector recognised")
# J: DMA boundary: find a segment where dmaarea crosses 64K
import re
sym=None
for seg in range(0x1000,0x2000,0x10):
    e=Emu(com, B(bytearray(REAL)), [ESC], cmdline=b' B:', seg=seg); e.run()
    if e.dma_errors: fails.append(f"dma error at seg {seg:04X}"); break
check(not any('dma' in f for f in fails), "no DMA boundary errors at 256 load segments")
# K: mono
e=run("mono", B(bytearray(REAL)), [ESC], video_mode=7)
check('Drive number' in text(e.screens[0]), "mono mode draws to B000")
# L: random memory must not change the start screen (variables are cleared)
for seg in (0x1000, 0x1234, 0x2F00):
    e=Emu(com, B(bytearray(REAL)), [ESC], cmdline=b' B:', seg=seg); e.run()
    t0=text(e.screens[0])
    check('Hex:' not in t0 and 'Boot sector - sector 0' in t0 and 'Swap floppy' in t0, f"clean start screen with random memory (seg {seg:04X})")
# M: hard disk with MBR and a FAT16 partition
hd,c,h,s_ = hdd()
e=run("hdd", {0x80:(hd,c,h,s_,0)}, [TAB, DOWN, ESC], cmd=b' C:')
check('Partition boot sector - partition 1, sector 17' in text(e.screens[0]) and 'C: (80h). That is this disk' in text(e.screens[0]).replace('\n',' '), "hard disk: partition boot sector")
check('06h FAT16, active' in text(e.screens[1]) and 'Entry 1 of the partition table' in text(e.screens[2]), "hard disk: MBR page and partition entry")
if os.environ.get('BVSHOTS'): page(shots, os.environ['BVSHOTS'])
print("FAILS:", fails)
sys.exit(1 if fails else 0)
