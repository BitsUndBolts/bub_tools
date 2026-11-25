#!/usr/bin/env python3
"""P2BTEST - run the ASUS P2B BIOS's own hardware-monitor code (Unicorn) on an original and a patched image.

  python3 P2BTEST.PY ORIGINAL.BIN PATCHED.BIN

Tests, with CPUID faked per CPU type and the W83781D answering with the values read live on Alex's board:
  1. E000:96EA (Vcore window per CPU)      -> BX = high:low limit
  2. E000:93CF (the POST check)            -> CF=1 means "Hardware Monitor found an error"
  3. which raw Vcore readings pass for CPU 06B4 (original and patched)
Exit code 0 only when: original reports the error for 06B4, patched does not, every non-Tualatin CPU gets the
same window as before, patched 06B4 accepts exactly 51h..6Ah.
Needs: pip install unicorn.  Uses ../awardkit/AWARDKIT.PY to unpack the system BIOS.
"""
import importlib.machinery, importlib.util, os, sys
from unicorn import Uc, UC_ARCH_X86, UC_MODE_16, UC_HOOK_CODE, UC_HOOK_INSN
from unicorn.x86_const import *

HERE = os.path.dirname(os.path.abspath(__file__))
_ld = importlib.machinery.SourceFileLoader('awardkit', os.path.join(HERE, '..', 'awardkit', 'AWARDKIT.PY'))
_sp = importlib.util.spec_from_loader('awardkit', _ld); ak = importlib.util.module_from_spec(_sp); _ld.exec_module(ak)

# W83781D registers read live on the P2B (2026-11-25, Celeron 1200 at 1.52 V, no chassis fan)
LIVE = {0x20: 0x5F, 0x21: 0x5F, 0x22: 0xDA, 0x23: 0xB4, 0x24: 0xC9, 0x25: 0xDE, 0x26: 0x01, 0x27: 0x1E,
        0x28: 0xFF, 0x29: 0x41, 0x2A: 0xFF, 0x47: 0xA0}
# setup items set to "Ignore" on that board: -5V (item 68A3h) and Power Fan (67A9h)
IGNORE = {0x68A3, 0x67A9}
SENTINEL = 0xE522        # zero bytes in E000, used as return address
CPUS = [(0x0634, 'Klamath PII'), (0x0652, 'Deschutes PII'), (0x0665, 'Mendocino Celeron'), (0x0672, 'Katmai PIII'),
        (0x0683, 'Coppermine PIII'), (0x06A1, 'PIII Xeon Cascades'), (0x06B1, 'Tualatin tA1'), (0x06B4, 'Tualatin tB1')]


def system_bios(path):
    img = open(path, 'rb').read(); mods = ak.parse_modules(img)
    m = [x for x in mods if x['pos'] >= ak.top128(img)][0]
    return ak.module_data(img, m)


def run(stn, entry, sig, over=None, ignore=IGNORE):
    regs = dict(LIVE); regs.update(over or {}); st = {'idx': 0}
    mu = Uc(UC_ARCH_X86, UC_MODE_16); mu.mem_map(0, 0x100000); mu.mem_write(0xE0000, stn)

    def ret(uc):
        sp = uc.reg_read(UC_X86_REG_SP)
        uc.reg_write(UC_X86_REG_IP, int.from_bytes(uc.mem_read(sp, 2), 'little')); uc.reg_write(UC_X86_REG_SP, sp + 2)

    def code(uc, addr, size, u):
        ip = addr - 0xE0000
        if ip == 0xAB6B:                     # get W83781D base port -> DX
            uc.reg_write(UC_X86_REG_DX, 0x295); ret(uc)
        elif ip == 0xE516:                   # read setup item SI -> AL (0 = Ignore)
            uc.reg_write(UC_X86_REG_AL, 0 if uc.reg_read(UC_X86_REG_SI) in ignore else 1); ret(uc)
        elif uc.mem_read(addr, 2) == b'\x0f\xa2':   # cpuid
            uc.reg_write(UC_X86_REG_EAX, sig); uc.reg_write(UC_X86_REG_EBX, 0); uc.reg_write(UC_X86_REG_ECX, 0)
            uc.reg_write(UC_X86_REG_EDX, 0x0383F9FF); uc.reg_write(UC_X86_REG_IP, ip + 2)

    mu.hook_add(UC_HOOK_CODE, code, begin=0xE0000, end=0xFFFFF)
    mu.hook_add(UC_HOOK_INSN, lambda uc, p, s, u: regs.get(st['idx'], 0xFF) if p == 0x296 else 0xFF, None, 1, 0, UC_X86_INS_IN)
    mu.hook_add(UC_HOOK_INSN, lambda uc, p, s, v, u: st.__setitem__('idx', v) if p == 0x295 else None, None, 1, 0, UC_X86_INS_OUT)
    mu.reg_write(UC_X86_REG_CS, 0xE000); mu.reg_write(UC_X86_REG_SS, 0); mu.reg_write(UC_X86_REG_DS, 0x40)
    mu.mem_write(0x7000 - 2, SENTINEL.to_bytes(2, 'little')); mu.reg_write(UC_X86_REG_SP, 0x7000 - 2)
    mu.reg_write(UC_X86_REG_EAX, 0x12345678)
    mu.emu_start(0xE0000 + entry, 0xE0000 + SENTINEL, count=200000)
    return dict(cf=mu.reg_read(UC_X86_REG_EFLAGS) & 1, bx=mu.reg_read(UC_X86_REG_BX), eax=mu.reg_read(UC_X86_REG_EAX))


def window(bx):
    return '%04X %.3f-%.3f V' % (bx, ((bx & 0xFF) + 1) * 0.016, ((bx >> 8) - 1) * 0.016)


def accepted(stn, sig):
    acc = [v for v in range(256) if not run(stn, 0x93CF, sig, {0x20: v})['cf']]
    return acc


def main():
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    o, p = system_bios(sys.argv[1]), system_bios(sys.argv[2]); fails = []
    print('1) Vcore window E000:96EA (BX high:low in 16 mV counts; error if reading >= high or <= low)')
    for sig, name in CPUS:
        a, b = run(o, 0x96EA, sig), run(p, 0x96EA, sig)
        print('   %04X %-20s original %s   patched %s%s' % (sig, name, window(a['bx']), window(b['bx']),
              '' if b['eax'] == 0x12345678 else '  EAX CLOBBERED'))
        if b['eax'] != 0x12345678: fails.append('EAX clobbered %04X' % sig)
        if (sig >> 4) != 0x6B and a['bx'] != b['bx']: fails.append('window changed for %04X' % sig)
    print('2) POST check E000:93CF with the live register values (Vcore 5Fh = 1.52 V)')
    for sig, name in CPUS:
        a, b = run(o, 0x93CF, sig), run(p, 0x93CF, sig)
        print('   %04X %-20s original %-6s patched %s' % (sig, name, 'ERROR' if a['cf'] else 'ok', 'ERROR' if b['cf'] else 'ok'))
        if sig == 0x06B4 and not (a['cf'] == 1 and b['cf'] == 0): fails.append('06B4 POST result')
    print('3) raw Vcore values that pass for 06B4')
    for label, stn in (('original', o), ('patched', p)):
        acc = accepted(stn, 0x06B4)
        print('   %-8s %02Xh..%02Xh = %.3f..%.3f V (%d values)' % (label, acc[0], acc[-1], acc[0] * 0.016, acc[-1] * 0.016, len(acc)))
        if label == 'patched' and acc != list(range(0x51, 0x6B)): fails.append('patched range')
    print('4) chassis fan FFh (none) is skipped by the POST check:', 'yes' if not run(p, 0x93CF, 0x06B4)['cf'] else 'NO')
    print('RESULT:', 'PASS' if not fails else 'FAIL ' + ', '.join(fails))
    sys.exit(1 if fails else 0)


if __name__ == '__main__':
    main()
