#!/usr/bin/env python3
"""BFTEST.PY - tests for BOOTFIX.COM: patches a real MS-DOS 6.22 boot floppy image under a fake DOS, then
boots the patched floppy as drive 01h and as drive 00h on a small PC emulator (unicorn) up to the DOS prompt.

    pip install unicorn
    python BFTEST.PY BOOTB.IMG [--other DOS71.IMG] [--com path\\to\\BOOTFIX.COM]

The image is not included: it holds Microsoft's IO.SYS. Make one with FLOPIMG /read of a FORMAT B: /S disk.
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
        elif ah == 0x02:
            self.out += bytes([self.r(UC_X86_REG_DL)])
        elif ah == 0x08:
            if not self.keys:
                self.stop = True
                self.mu.emu_stop()
                return
            a, sc = self.keys.pop(0)
            self.mu.reg_write(UC_X86_REG_AL, a)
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
        lines.append(b.decode('cp437').rstrip())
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

"""A tiny PC for boot tests: BIOS services in Python, but every INT goes through the
real interrupt vector table, so hooks installed by the guest (the 1 KB INT 13h swap) run."""
from unicorn import *
from unicorn.x86_const import *
import struct, random

BIOS_SEG = 0xF000
MAGIC = 0xEE


class PC:
    def __init__(self, hdd=None, fd0=None, fd1=None, shift=False, keys=(), seed=1):
        mu = self.mu = Uc(UC_ARCH_X86, UC_MODE_16)
        mu.mem_map(0, 0x110000)
        rnd = random.Random(seed)
        mu.mem_write(0x500, bytes(rnd.getrandbits(8) for _ in range(0x9F000 - 0x500)))
        # IVT -> BIOS stubs "INT EEh / RETF 2"
        for n in range(256):
            off = 0x100 + n * 8
            mu.mem_write(BIOS_SEG * 16 + off, bytes([0xCD, MAGIC, 0xCA, 0x02, 0x00]))
            mu.mem_write(n * 4, struct.pack('<HH', off, BIOS_SEG))
        mu.mem_write(0x400, bytes(256))
        mu.mem_write(0x413, struct.pack('<H', 640))
        mu.mem_write(0x410, struct.pack('<H', 0x4463))
        mu.mem_write(0x417, bytes([0x02 if shift else 0]))
        mu.mem_write(0x449, bytes([3]))
        mu.mem_write(0xB8000, b'\x20\x07' * 2000)
        self.disks = {}
        if hdd is not None:
            self.disks[0x80] = hdd          # (bytearray, cyl, heads, spt)
        if fd0 is not None:
            self.disks[0x00] = (fd0, 80, 2, 18)
        if fd1 is not None:
            self.disks[0x01] = (fd1, 80, 2, 18)
        self.floppy_types = {0: 4 if fd0 is not None else None, 1: 4 if fd1 is not None else None}
        self.keys = list(keys)
        self.tty = ''
        self.log = []                       # (physical drive, op, lba)
        self.stop_reason = None
        self.screens = []
        self.dl_at_stop = None
        self.ticks = 0
        self.ports = {}
        self.unknown = []
        self.ints = []
        mu.hook_add(UC_HOOK_INTR, self.intr)
        mu.hook_add(UC_HOOK_MEM_READ, self.tick, begin=0x46C, end=0x46F)
        mu.hook_add(UC_HOOK_INSN, self.port_in, None, 1, 0, UC_X86_INS_IN)
        mu.hook_add(UC_HOOK_INSN, self.port_out, None, 1, 0, UC_X86_INS_OUT)
        mu.hook_add(UC_HOOK_CODE, self.dos_entry, begin=0x700, end=0x700)
        mu.hook_add(UC_HOOK_CODE, self.at_7c00, begin=0x7C00, end=0x7C00)
        mu.hook_add(UC_HOOK_CODE, self.dos_entry, begin=0x900, end=0x900)

    def tick(self, mu, access, addr, size, value, ud):
        self.ticks += 1
        mu.mem_write(0x46C, struct.pack('<I', self.ticks // 4))

    def port_in(self, mu, port, size, ud):
        self.ports[('in', port)] = self.ports.get(('in', port), 0) + 1
        return 0

    def port_out(self, mu, port, size, value, ud):
        self.ports[('out', port)] = self.ports.get(('out', port), 0) + 1

    def boot_floppy(self, drive, limit=300_000_000):
        img = self.disks[drive][0]
        self.mu.mem_write(0x7C00, bytes(img[:512]))
        self.w(UC_X86_REG_CS, 0)
        self.w(UC_X86_REG_SS, 0)
        self.w(UC_X86_REG_SP, 0x400)
        self.w(UC_X86_REG_DX, drive)
        self.mu.emu_start(0x7C00, 0xFFFFFFFF, count=limit)
        if self.stop_reason is None:
            self.stop_reason = 'instruction limit'
        return self

    def r(self, reg):
        return self.mu.reg_read(reg)

    def w(self, reg, v):
        self.mu.reg_write(reg, v)

    def cf(self, on):
        f = self.r(UC_X86_REG_EFLAGS)
        self.w(UC_X86_REG_EFLAGS, (f | 1) if on else (f & ~1))

    def halt(self, why):
        self.stop_reason = why
        self.dl_at_stop = self.r(UC_X86_REG_DL)
        self.mu.emu_stop()

    stop_at_dos = True
    stop_at_floppy_boot = False

    def at_7c00(self, mu, addr, size, ud):
        if self.stop_at_floppy_boot and self.r(UC_X86_REG_CS) == 0 and self.log and self.log[-1][0] < 0x80:
            self.halt('floppy boot sector started')

    def dos_entry(self, mu, addr, size, ud):
        if self.stop_at_dos and self.r(UC_X86_REG_CS) == 0x70:
            self.halt(f'DOS loaded: jumped to 0070:{self.r(UC_X86_REG_IP):04X}')

    def screen(self):
        b = bytes(self.mu.mem_read(0xB8000, 4000))
        return '\n'.join(bytes(b[r * 160 + i * 2] for i in range(80)).decode('cp437').rstrip() for r in range(25))

    def boot(self, limit=200_000_000):
        img, c, h, s = self.disks[0x80]
        self.mu.mem_write(0x7C00, bytes(img[:512]))
        self.w(UC_X86_REG_CS, 0)
        self.w(UC_X86_REG_SS, 0)
        self.w(UC_X86_REG_SP, 0x400)
        self.w(UC_X86_REG_DX, 0x80)
        self.mu.emu_start(0x7C00, 0xFFFFFFFF, count=limit)
        if self.stop_reason is None:
            self.stop_reason = 'instruction limit'
        return self

    # --- interrupts
    def intr(self, mu, intno, ud):
        if intno != MAGIC:
            # a real INT: push flags, CS, IP and jump through the IVT
            sp = (self.r(UC_X86_REG_SP) - 6) & 0xFFFF
            ss = self.r(UC_X86_REG_SS)
            mu.mem_write(ss * 16 + sp, struct.pack('<HHH', self.r(UC_X86_REG_IP), self.r(UC_X86_REG_CS),
                                                   self.r(UC_X86_REG_EFLAGS) & 0xFFFF))
            self.w(UC_X86_REG_SP, sp)
            self.w(UC_X86_REG_EFLAGS, self.r(UC_X86_REG_EFLAGS) & ~0x300)
            off, seg = struct.unpack('<HH', mu.mem_read(intno * 4, 4))
            self.w(UC_X86_REG_CS, seg)
            self.w(UC_X86_REG_IP, off)
            return
        n = (self.r(UC_X86_REG_IP) - 2 - 0x100) // 8
        ah = self.r(UC_X86_REG_AH)
        self.ints.append((n, ah, self.r(UC_X86_REG_DL)))
        if n == 0x10:
            if ah == 0x0E:
                self.tty += chr(self.r(UC_X86_REG_AL))
            elif ah == 0x0F:
                self.w(UC_X86_REG_AX, 0x5003)
                self.w(UC_X86_REG_BH, 0)
            elif ah == 0x03:
                self.w(UC_X86_REG_CX, 0x0607)
        elif n == 0x11:
            self.w(UC_X86_REG_AX, 0x4463)
        elif n == 0x12:
            self.w(UC_X86_REG_AX, struct.unpack('<H', mu.mem_read(0x413, 2))[0])
        elif n == 0x13:
            self.int13(ah)
        elif n == 0x16:
            if ah in (0, 0x10):
                self.screens.append(self.screen())
                if not self.keys:
                    self.halt('waits for a key')
                    return
                k = self.keys.pop(0)
                self.w(UC_X86_REG_AX, (k[1] << 8) | k[0])
            elif ah in (1, 0x11):
                f = self.r(UC_X86_REG_EFLAGS)
                self.w(UC_X86_REG_EFLAGS, f | 0x40)     # ZF: no key
            elif ah == 2:
                self.w(UC_X86_REG_AL, mu.mem_read(0x417, 1)[0])
        elif n == 0x18:
            self.halt('INT 18h (no bootable disk)')
        elif n == 0x19:
            self.halt('INT 19h (reboot)')
        elif n == 0x1A:
            self.ticks += 50
            t = self.ticks // 4
            if ah == 0:
                self.w(UC_X86_REG_CX, t >> 16)
                self.w(UC_X86_REG_DX, t & 0xFFFF)
                self.w(UC_X86_REG_AL, 0)
            else:
                self.cf(True)
        elif n == 0x15:
            if ah == 0x88:
                self.w(UC_X86_REG_AX, 0)
                self.cf(False)
            else:
                self.cf(True)
                self.w(UC_X86_REG_AH, 0x86)
        elif n in (0x08, 0x09, 0x1C, 0x14, 0x17):
            pass
        else:
            self.unknown.append((n, ah))

    def int13(self, ah):
        mu = self.mu
        dl = self.r(UC_X86_REG_DL)
        d = self.disks.get(dl)
        if ah == 0x00:
            self.w(UC_X86_REG_AH, 0)
            self.cf(False)
            return
        if ah == 0x08:
            if d is None:
                if dl < 0x80:
                    for reg in (UC_X86_REG_AX, UC_X86_REG_BX, UC_X86_REG_CX, UC_X86_REG_DX):
                        self.w(reg, 0)
                    self.cf(False)
                else:
                    self.w(UC_X86_REG_AH, 1)
                    self.cf(True)
                return
            img, cyl, heads, spt = d
            c = cyl - 1
            self.w(UC_X86_REG_CX, ((c & 0xFF) << 8) | ((c >> 2) & 0xC0) | spt)
            self.w(UC_X86_REG_DX, ((heads - 1) << 8) | (2 if dl < 0x80 else 1))
            self.w(UC_X86_REG_BX, 4 if dl < 0x80 else 0)
            self.w(UC_X86_REG_AX, 0)
            self.cf(False)
            return
        if ah == 0x15:
            self.w(UC_X86_REG_AH, 0 if d is None else (1 if dl < 0x80 else 3))
            self.cf(False)
            return
        if ah == 0x16:
            self.w(UC_X86_REG_AH, 0 if d is not None else 0x80)
            self.cf(d is None)
            return
        if ah == 0x17 or ah == 0x18:
            self.w(UC_X86_REG_AH, 0)
            self.cf(False)
            return
        if ah == 0x41:
            self.cf(True)
            self.w(UC_X86_REG_AH, 1)
            return
        if ah in (0x02, 0x03):
            if d is None:
                self.log.append((dl, 'R' if ah == 2 else 'W', None))
                self.w(UC_X86_REG_AH, 0x80)
                self.cf(True)
                return
            img, cyl, heads, spt = d
            cx = self.r(UC_X86_REG_CX)
            dh = self.r(UC_X86_REG_DH)
            al = self.r(UC_X86_REG_AL)
            c = (cx >> 8) | ((cx & 0xC0) << 2)
            s = cx & 0x3F
            lba = (c * heads + dh) * spt + s - 1
            phys = self.r(UC_X86_REG_ES) * 16 + self.r(UC_X86_REG_BX)
            if s == 0 or s > spt or (lba + al) * 512 > len(img):
                self.w(UC_X86_REG_AH, 4)
                self.cf(True)
                return
            for i in range(al):
                self.log.append((dl, 'R' if ah == 2 else 'W', lba + i))
            if ah == 2:
                mu.mem_write(phys, bytes(img[lba * 512:(lba + al) * 512]))
                mu.ctl_remove_cache(phys, phys + 512 * al)
            else:
                img[lba * 512:(lba + al) * 512] = mu.mem_read(phys, 512 * al)
            self.w(UC_X86_REG_AH, 0)
            self.cf(False)
            return
        self.unknown.append((0x13, ah))
        self.w(UC_X86_REG_AH, 1)
        self.cf(True)

# ---- tests
import collections
import os, argparse
HERE = os.path.dirname(os.path.abspath(__file__))
ap = argparse.ArgumentParser()
ap.add_argument('image', help='a 1.44 MB MS-DOS 6.22 boot floppy image (FLOPIMG /read of a FORMAT /S disk)')
ap.add_argument('--com', default=os.path.join(HERE, 'bin', 'BOOTFIX.COM'))
ap.add_argument('--other', help='an image BOOTFIX must refuse, e.g. a DOS 7.1 boot floppy')
args = ap.parse_args()
com=open(args.com,'rb').read()
ORIG=bytes(open(args.image,'rb').read())
IO=ORIG.find(bytes.fromhex('F6C280750233C0'))+5   # where the 2 bytes sit in the image (IO.SYS contiguous)
fails=[]
def check(c,w):
    print(("PASS " if c else "FAIL ")+w)
    if not c: fails.append(w)
def run(cmd, img, keys=(), drive=1):
    e=Emu(com,{drive:(img,80,2,18,4)},list(keys),cmdline=cmd); e.run(); return e
img=bytearray(ORIG)
e=run(b' B:', img)
check(b'original (always' in e.out and e.out.count(b'original (always')==2, "status: both original")
e=run(b' B: /P', img, [(ord('y'),0)])
diff=[i for i in range(len(img)) if img[i]!=ORIG[i]]
print("changed bytes:", len(diff), [hex(i) for i in diff[:20]])
check(set(diff) <= set(list(range(0,3))+list(range(0x1D8,0x1E6))+[IO, IO+1]), "only the jump, the 14 message bytes and 2 IO.SYS bytes changed")
check(img[IO:IO+2]==b'\x8A\xC2', "IO.SYS: 8A C2")
e=run(b' B:', img); check(e.out.count(b'patched (uses')==2, "status: both patched")
def boot(img, drive):
    kw={'fd1':img} if drive==1 else {'fd0':img}
    pc=PC(hdd=None, **kw); pc.stop_at_dos=False
    pc.boot_floppy(drive, limit=40_000_000)
    return pc
pc=boot(bytearray(img),1)
check('Enter new date' in pc.tty and set(d for d,o,l in pc.log)=={1}, f"patched disk started from B: (01h): DOS boots, only drive 01h read  [{pc.tty[-40:]!r}]")
pc=boot(bytearray(img),0)
check('Enter new date' in pc.tty and set(d for d,o,l in pc.log)=={0}, "patched disk started from A: (00h): DOS boots, only drive 00h read")
noio=bytearray(img); noio[0x1E6:0x1E8]=b'XX'   # missing system files -> message still prints
pc=boot(noio,1)
check('Replace and press any key' in pc.tty and 'when ready' not in pc.tty, f"error message shortened  [{pc.tty!r}]")
e=run(b' B: /U', img, [(ord('y'),0)])
check(bytes(img)==ORIG, "undo: the floppy is byte for byte the original")
e=run(b' B: /P', img, [(ord('n'),0)])
check(bytes(img)==ORIG and b'Cancelled' in e.out, "N: nothing written")
# on drive A: too
imgA=bytearray(ORIG); e=run(b' A: /P', imgA, [(ord('y'),0)], drive=0)
check(imgA[IO:IO+2]==b'\x8A\xC2', "works on drive A: as well")
# unknown boot sector refused
if args.other:
    d7=bytearray(open(args.other,'rb').read()); b7=bytes(d7)
    e=run(b' B: /P', d7, [(ord('y'),0)])
    check(bytes(d7)==b7 and b'Nothing done' in e.out, "other floppy: not recognised, nothing written")
print("FAILS:",fails)
import sys; sys.exit(1 if fails else 0)
