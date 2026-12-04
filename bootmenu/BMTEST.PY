#!/usr/bin/env python3
"""BMTEST.PY - tests for BOOTMENU.COM: the installer under a fake DOS, and real boots of the
installed loader and menu on a small PC emulator (unicorn) whose BIOS interrupts go through
the interrupt vector table, so the 1 KB INT 13h swap hook really runs.

    pip install unicorn
    python BMTEST.PY [path\\to\\BOOTMENU.COM] [--dos BOOT.IMG]

--dos takes a real DOS boot floppy image (e.g. made with FLOPIMG /read) and also runs its boot
code from the menu. Without it, the test floppy has a made-up boot sector (no DOS code).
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

# ---------------------------------------------------------------- the PC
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

# ---------------------------------------------------------------- test disks
ORIG_CODE = bytes.fromhex("fa31c08ed08ed88ec0bc007cfbfcbe007cbf0006b90001f3a5ea1e06000088d3be4d06ac08c07406b40ecd10ebf588d8b104d2e8e8090088d8240fe80200cd1804303c3976020407b40ecd10c34f524947494e414c204d42522052414e2c20444c3d")      # a test MBR (ours): relocates, prints "ORIGINAL MBR RAN, DL=xx", INT 18h

def dirent(name, attr, clus, size):
    return name.encode().ljust(11)[:11] + bytes([attr]) + bytes(10) + struct.pack('<HHHI', 0, 0, clus, size)

def synth_floppy(drive_byte=0):
    """1.44 MB floppy with an MS-DOS-like BPB; the boot code is a stub (no real DOS code)."""
    img = bytearray(1474560)
    b = bytearray(512)
    b[0:3] = b'\xEB\x3C\x90'; b[3:11] = b'MSDOS5.0'
    struct.pack_into('<HBHBHHBHHHI', b, 0x0B, 512, 1, 1, 2, 224, 2880, 0xF0, 9, 18, 2, 0)
    b[0x24] = drive_byte; b[0x26] = 0x29
    code = b'\xFA\x33\xC0\x8E\xD0\xBC\x00\x7C\xCD\x13\x8A\x16\x24\x7C\xCD\x18'
    b[0x3E:0x3E + len(code)] = code
    b[0x1E6:0x1FC] = b'IO      SYSMSDOS   SYS'; b[0x1FE:0x200] = b'\x55\xAA'
    img[0:512] = b
    return img

def synth_hdd(cyl=615, heads=4, spt=17):
    img = bytearray(cyl * heads * spt * 512)
    mbr = bytearray(512)
    mbr[0:len(ORIG_CODE)] = ORIG_CODE
    count = cyl * heads * spt - spt
    mbr[0x1BE:0x1CE] = struct.pack('<B3sB3sII', 0x80, b'\x01\x01\x00', 0x06, b'\x03\xD0\xFF', spt, count)
    mbr[0x1B8:0x1BC] = b'\x12\x34\x56\x78'
    mbr[0x1FE:0x200] = b'\x55\xAA'
    img[0:512] = mbr
    return img, cyl, heads, spt

# ---------------------------------------------------------------- tests
import os, sys, argparse
HERE = os.path.dirname(os.path.abspath(__file__))
ap = argparse.ArgumentParser()
ap.add_argument('com', nargs='?', default=os.path.join(HERE, 'bin', 'BOOTMENU.COM'))
ap.add_argument('--dos', help='a real DOS 4-6.22 boot floppy image (FLOPIMG /read) for full boot tests')
args = ap.parse_args()
com = open(args.com, 'rb').read()
fails = []
def check(c, what):
    print(("PASS " if c else "FAIL ") + what)
    if not c: fails.append(what)
Y = (ord('y'), 0x15); N = (ord('n'), 0x31); ESC = (27, 1)
def K(c): return (ord(c), 0)

hd, C, H, S = synth_hdd()
orig0 = bytes(hd[:512])
def dos(cmd, img, keys=(), files=None, geo=(C, H, S)):
    e = Emu(com, {0x80: (img, geo[0], geo[1], geo[2], 0)}, list(keys), cmdline=cmd,
            files=files if files is not None else {})
    e.run()
    return e

e = dos(b'', hd)
check(b'not installed' in e.out, "status: not installed")
files = {}
e = dos(b' /I', hd, [Y], files)
check(b'Done.' in e.out, "install")
check(bytes(files.get('BOOTMENU.MBR', b'')) == orig0, "BOOTMENU.MBR = original sector 0")
check(bytes(hd[512:1024]) == orig0, "sector 1 = original sector 0")
check(hd[430:440] == b'BOOTMENU10' and hd[440:512] == orig0[440:512], "sector 0: loader, disk signature and partition table kept")
check(b'INSTALLED' in dos(b'', hd).out, "status: installed")
installed = bytes(hd)

def boot(fd1=None, fd0=None, shift=False, keys=(), floppy_stop=True):
    pc = PC(hdd=(bytearray(installed), C, H, S), fd0=fd0, fd1=fd1, shift=shift, keys=list(keys))
    pc.stop_at_floppy_boot = floppy_stop
    return pc.boot()

pc = boot(fd1=synth_floppy())
check('ORIGINAL MBR RAN, DL=80' in pc.tty and not any(d < 0x80 for d, _, _ in pc.log), "no Shift: the original MBR runs, floppies untouched")
pc = boot(fd1=synth_floppy(), shift=True, keys=[K('c')])
check('ORIGINAL MBR RAN, DL=80' in pc.tty, "menu C: the original MBR runs")
check(any('Press C, A, B or S' in s for s in pc.screens), "the menu is shown with Shift")
pc = boot(fd1=synth_floppy(0), shift=True, keys=[K('b'), K(' ')])
scr = pc.screens[1]
check(pc.stop_reason == 'floppy boot sector started' and pc.dl_at_stop == 1, "menu B: B: boot sector started with DL=01h")
check('A: (00h)' in scr and 'DL is ignored' in scr and 'look for DOS on A: (00h)' in scr, "menu B: explains the drive byte A: (00h)")
pc = boot(fd1=synth_floppy(1), shift=True, keys=[K('b'), K(' ')])
check('it should boot' in pc.screens[1], "menu B with byte 01h: 'it should boot'")
pc = boot(fd1=synth_floppy(0), shift=True, keys=[K('s'), K(' ')])
mem = struct.unpack('<H', pc.mu.mem_read(0x413, 2))[0]
check(pc.dl_at_stop == 0 and (1, 'R', 0) in pc.log and mem == 639, "menu S: swap hook, read as 00h from the physical B: drive, 639 KB")
check('it should boot' in pc.screens[1], "menu S: 'it should boot'")
pc = boot(fd1=synth_floppy(), shift=True, keys=[K('a'), K(' ')])
check('BIOS error 80h' in pc.screens[1], "menu A without drive A: BIOS error 80h, back to the menu")
pc = boot(fd1=synth_floppy(), shift=True, keys=[K('b'), ESC, K('c')])
check('ORIGINAL MBR RAN' in pc.tty, "Esc goes back to the menu")

hd2 = bytearray(installed)
e = dos(b' /I', hd2, [Y])
check(b'Done.' in e.out and bytes(hd2) == installed, "update over itself")
e = dos(b' /U', hd2, [Y])
check(bytes(hd2[:512]) == orig0 and bytes(hd2[512:10 * 512]) == bytes(9 * 512), "remove: original sector 0 back, sectors 1-9 cleared")
hd3 = bytearray(synth_hdd()[0]); hd3[5 * 512 + 7] = 0x42; before = bytes(hd3)
e = dos(b' /I', hd3, [Y])
check(b'in use' in e.out and bytes(hd3) == before, "gap in use: refused, nothing written")
hd4 = bytearray(synth_hdd()[0]); before = bytes(hd4)
e = dos(b' /I', hd4, [N])
check(bytes(hd4) == before and b'Cancelled' in e.out, "N: nothing written")
hd5 = bytearray(synth_hdd()[0]); before = bytes(hd5)
e = dos(b' /I', hd5, [Y], {'BOOTMENU.MBR': bytearray(512)})
check(bytes(hd5) == before and b'different' in e.out, "a different BOOTMENU.MBR: refused")
hd6, c6, h6, s6 = synth_hdd(cyl=20, heads=16, spt=8); before = bytes(hd6)
e = dos(b' /I', hd6, [Y], geo=(c6, h6, s6))
check(bytes(hd6) == before and b'Not enough room' in e.out, "only 8 sectors per track: refused")

if args.dos:
    F = bytearray(open(args.dos, 'rb').read())
    F1 = bytearray(F); F1[0x24] = 1
    pc = boot(fd1=bytearray(F), shift=True, keys=[K('b'), K(' ')], floppy_stop=False)
    check('Non-System disk' in pc.tty or 'Disk I/O error' in pc.tty, "real DOS, menu B, byte 00h: the boot code fails")
    pc = boot(fd1=F1, shift=True, keys=[K('b'), K(' ')], floppy_stop=False)
    check(pc.stop_reason.startswith('DOS loaded') and all(d in (0x80, 1) for d, _, _ in pc.log),
          "real DOS, menu B, byte 01h: IO.SYS loaded from drive 01h and started")
    pc = boot(fd1=bytearray(F), shift=True, keys=[K('s'), K(' ')], floppy_stop=False)
    check(pc.stop_reason.startswith('DOS loaded') and pc.dl_at_stop == 0, "real DOS, menu S: IO.SYS started with DL=00h")

print("FAILS:", fails)
sys.exit(1 if fails else 0)
