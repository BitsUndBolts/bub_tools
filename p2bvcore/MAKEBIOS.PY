#!/usr/bin/env python3
"""MAKEBIOS - build the patched ASUS P2B image from a dump and check it.

  python3 MAKEBIOS.PY DUMP.BIN OUT.BIN

Steps (the same as the awardkit commands in README.md):
  1. the dump must be the known one (MD5 39aae07d...) or at least hold the same system BIOS (CRC16 C633h,
     original bytes at E000:96EA); otherwise stop
  2. unpack the system BIOS (first module of the top 128 KB, stn.bin, 5000:0000)
  3. put bin/VCORE.BIN at offset 96EA, keep the 8-bit sum with byte 9711
  4. re-compress it in place (awardkit replace: header, CRC16, 00h terminator, boot-block checksum, FFh fill)
  5. checks: list/verify, diff (only 20000-35FFF may change), decompressed diff (only 96EA-9711),
     boot block + decompressor emulation
For the known dump the result must have MD5 8e68b78a2989f2977e2ca1bf29608880.
"""
import hashlib, importlib.machinery, importlib.util, os, sys

HERE = os.path.dirname(os.path.abspath(__file__))
_ld = importlib.machinery.SourceFileLoader('awardkit', os.path.join(HERE, '..', 'awardkit', 'AWARDKIT.PY'))
_sp = importlib.util.spec_from_loader('awardkit', _ld); ak = importlib.util.module_from_spec(_sp); _ld.exec_module(ak)

ORIG_MD5 = '39aae07d0c433df045406ad1c437d6fc'
PATCHED_MD5 = '8e68b78a2989f2977e2ca1bf29608880'
OFS, SUMFIX = 0x96EA, 0x9711
ORIG_CODE = bytes.fromhex('e861377504bb7089c3e87f377504bb7089c3e888377504bb7089c3e891377504bb5473c3bba2bbc3')


def main():
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    img = open(sys.argv[1], 'rb').read()
    md5 = hashlib.md5(img).hexdigest()
    print('dump %s  %d bytes  MD5 %s %s' % (sys.argv[1], len(img), md5, '(known P2B dump)' if md5 == ORIG_MD5 else '(NOT the known dump)'))
    if len(img) != 0x40000:
        sys.exit('STOP: 256 KB image expected')
    mods = ak.parse_modules(img)
    sysm = [m for m in mods if m['pos'] >= ak.top128(img)][0]
    stn = bytearray(ak.module_data(img, sysm))
    if sysm['name'] != 'stn.bin' or sysm['crc'] != 0xC633 or bytes(stn[OFS:OFS + 40]) != ORIG_CODE:
        sys.exit('STOP: system BIOS is not the analysed one (name %s CRC16 %04X) - analyse again' % (sysm['name'], sysm['crc']))
    patch = open(os.path.join(HERE, 'bin', 'VCORE.BIN'), 'rb').read()
    assert len(patch) == 40
    old_sum = sum(stn) & 0xFF
    stn[OFS:OFS + 40] = patch
    stn[SUMFIX] = 0; stn[SUMFIX] = (old_sum - sum(stn)) & 0xFF
    assert sum(stn) & 0xFF == old_sum
    out, csize, limit, ck, used_end = ak.replace_module(img, sysm, bytes(stn), mods)
    open(sys.argv[2], 'wb').write(out)
    omd5 = hashlib.md5(out).hexdigest()
    print('system BIOS re-compressed: %d bytes (Award: %d), ends %05X, %d bytes free before %05X, checksum %02X at %05X' % (
        csize, sysm['csize'], used_end, limit - used_end, limit, out[ck], ck))
    print('out  %s  MD5 %s %s' % (sys.argv[2], omd5, '(matches the verified image)' if omd5 == PATCHED_MD5 else ''))
    fails = []
    if md5 == ORIG_MD5 and omd5 != PATCHED_MD5:
        fails.append('MD5 differs from the verified image')
    d = [i for i in range(len(img)) if img[i] != out[i]]
    if not all(0x20000 <= i < 0x36000 for i in d):
        fails.append('bytes outside 20000-35FFF changed')
    newmods = ak.parse_modules(out)
    for m in newmods:
        try:
            ok = ak.crc16(ak.module_data(out, m)) == m['crc']
        except ValueError:
            ok = False
        if not ok: fails.append('CRC ' + m['name'])
    bb = ak.bootblock_checks(out, newmods)
    if bb['sysbios']['stored'] != bb['sysbios']['calc']: fails.append('boot-block check 1')
    if bb['decomp']['stored'] != bb['decomp']['calc']: fails.append('boot-block check 2')
    unp = ak.module_data(out, [m for m in newmods if m['pos'] >= ak.top128(out)][0])
    orig_unp = ak.module_data(img, sysm)
    dd = [i for i in range(len(unp)) if unp[i] != orig_unp[i]]
    print('decompressed system BIOS: %d bytes differ, E000:%04X-E000:%04X' % (len(dd), dd[0], dd[-1]))
    if not all(OFS <= i <= SUMFIX for i in dd): fails.append('decompressed diff outside 96EA-9711')
    try:
        ax, post, mem, s, e = ak.emu_bootblock(out)
        print('emulated boot block: AX=%04X POST %s -> %s' % (ax, ' '.join('%02X' % p for p in post),
              'OK' if ax == 0x5000 and mem[:len(unp)] == unp else 'FAIL'))
        if not (ax == 0x5000 and mem[:len(unp)] == unp): fails.append('boot block emulation')
    except ImportError:
        print('(pip install unicorn for the emulation checks)')
    print('RESULT:', 'PASS' if not fails else 'FAIL: ' + ', '.join(fails))
    sys.exit(1 if fails else 0)


if __name__ == '__main__':
    main()
