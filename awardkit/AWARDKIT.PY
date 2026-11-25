#!/usr/bin/env python3
"""AWARDKIT - inspect, patch and rebuild Award 4.51PG BIOS images, and verify them in an emulator.

Bits und Bolts / Claude, 2026.  See README.md for the method and the format notes.

Commands (python3 AWARDKIT.PY <command> ...):
  list     IMG                          modules, CRC16, header sums, both boot-block checksums
  extract  IMG DIR                      decompress every module to DIR (<offset>_<name>)
  find     FILE PATTERN [--seg SEG]     find text "..." or hex bytes (?? = any) in a file, show seg:off
  disasm   FILE START END [--seg SEG]   16-bit disassembly (capstone) of FILE[START:END], hex offsets
  patch    FILE OFFSET PATCH OUT [--sumfix OFFSET]
                                        copy FILE, put PATCH (binary) at OFFSET; --sumfix sets that byte
                                        so the 8-bit sum of the whole file stays as it was
  replace  IMG MODULE NEWFILE OUT       re-compress NEWFILE (LH5) in place of MODULE (name or hex offset),
                                        rebuild header, terminator and boot-block checksum, FF-fill the rest
  verify   IMG                          everything 'list' checks + independent lhafile decode (if installed)
  emu-decompress IMG MODULE             run the BIOS's OWN decompressor (Unicorn) on MODULE, compare
  emu-bootblock  IMG                    run the boot block's OWN checksum test + system BIOS decompression
  diff     A B                          byte ranges that differ between two files
  microcode FILE                        Intel microcode entries in any file (e.g. an extracted cpucode.bin)

Needs: Python 3.8+.  disasm: pip install capstone.  emu-*: pip install unicorn.  verify extra: pip install lhafile.
"""
import argparse
import hashlib
import heapq
import re
import struct
import sys
import zlib

# =====================================================================================================
# LH5 (LHA -lh5-): 8 KB window, static Huffman per block, MSB-first bit stream
# =====================================================================================================
DICBIT = 13
DICSIZ = 1 << DICBIT
MAXMATCH = 256
THRESHOLD = 3
NC = 256 + MAXMATCH - THRESHOLD + 1   # 510 literal/length codes
NP = DICBIT + 1                        # 14 position codes
NT = 19
PBIT, TBIT, CBIT = 4, 5, 9
BLOCK_TOKENS = 16000                   # Award's decoder accepted 16000 (its own encoder used 11688)


class _BitReader:
    def __init__(s, data):
        s.d = data; s.pos = 0; s.buf = 0; s.cnt = 0

    def getbits(s, n):
        while s.cnt < n:
            s.buf = (s.buf << 8) | (s.d[s.pos] if s.pos < len(s.d) else 0)
            s.pos += 1; s.cnt += 8
        s.cnt -= n
        v = (s.buf >> s.cnt) & ((1 << n) - 1)
        s.buf &= (1 << s.cnt) - 1
        return v


def _canon_table(lens):
    tab = {}; code = 0
    for L in range(1, 17):
        for sym, l in enumerate(lens):
            if l == L:
                tab[(L, code)] = sym; code += 1
        code <<= 1
    return tab


def _decode_sym(br, tab):
    code = 0
    for L in range(1, 17):
        code = (code << 1) | br.getbits(1)
        if (L, code) in tab:
            return tab[(L, code)]
    raise ValueError('LH5: bad Huffman code')


def lh5_decode(data, outlen):
    br = _BitReader(data); out = bytearray()

    def read_pt(nn, nbit, ispecial):
        n = br.getbits(nbit)
        if n == 0:
            return None, br.getbits(nbit)
        lens = [0] * nn; i = 0
        while i < n:
            c = br.getbits(3)
            if c == 7:
                while br.getbits(1):
                    c += 1
            lens[i] = c; i += 1
            if i == ispecial:
                for _ in range(br.getbits(2)):
                    lens[i] = 0; i += 1
        return lens, None

    while len(out) < outlen:
        if br.pos > len(data) + 4:
            raise ValueError('LH5: data ends before %d bytes were decoded (corrupt stream)' % outlen)
        blocksize = br.getbits(16)
        if blocksize == 0:
            raise ValueError('LH5: empty block (corrupt stream)')
        tl, tc = read_pt(NT, TBIT, 3)
        tt = _canon_table(tl) if tl else None
        n = br.getbits(CBIT)
        if n == 0:
            cconst = br.getbits(CBIT); ct = None
        else:
            cl = [0] * NC; i = 0
            while i < n:
                c = _decode_sym(br, tt) if tt else tc
                if c <= 2:
                    k = 1 if c == 0 else (br.getbits(4) + 3 if c == 1 else br.getbits(CBIT) + 20)
                    for _ in range(k):
                        cl[i] = 0; i += 1
                else:
                    cl[i] = c - 2; i += 1
            ct = _canon_table(cl); cconst = None
        pl, pc = read_pt(NP, PBIT, -1)
        pt = _canon_table(pl) if pl else None
        for _ in range(blocksize):
            c = _decode_sym(br, ct) if ct else cconst
            if c < 256:
                out.append(c)
            else:
                length = c - 256 + THRESHOLD
                p = _decode_sym(br, pt) if pt else pc
                dist = p if p <= 1 else (1 << (p - 1)) + br.getbits(p - 1)
                start = len(out) - dist - 1
                if start < 0:
                    raise ValueError('LH5: match before start of data (corrupt stream)')
                for j in range(length):
                    out.append(out[start + j])
            if len(out) >= outlen:
                break
    return bytes(out[:outlen])


class _BitWriter:
    def __init__(s):
        s.out = bytearray(); s.acc = 0; s.n = 0

    def put(s, nbits, val):
        for i in range(nbits - 1, -1, -1):
            s.acc = (s.acc << 1) | ((val >> i) & 1); s.n += 1
            if s.n == 8:
                s.out.append(s.acc); s.acc = 0; s.n = 0

    def flush(s):
        if s.n:
            s.out.append(s.acc << (8 - s.n)); s.acc = 0; s.n = 0
        return bytes(s.out)


def _huff_lengths(freq, maxlen=16):
    syms = [i for i, f in enumerate(freq) if f > 0]
    lens = [0] * len(freq)
    if len(syms) < 2:
        return lens
    scale = 0
    while True:
        heap = [((freq[i] >> scale) or 1, i, None) for i in syms]
        heapq.heapify(heap); cnt = len(freq)
        while len(heap) > 1:
            a = heapq.heappop(heap); b = heapq.heappop(heap)
            heapq.heappush(heap, (a[0] + b[0], cnt, (a, b))); cnt += 1
        depth = {}; stack = [(heap[0], 0)]
        while stack:
            node, d = stack.pop()
            if node[2] is None:
                depth[node[1]] = d
            else:
                stack.append((node[2][0], d + 1)); stack.append((node[2][1], d + 1))
        if max(depth.values()) <= maxlen:
            for i, d in depth.items():
                lens[i] = d
            return lens
        scale += 1


def _canon_codes(lens):
    codes = [0] * len(lens); code = 0
    for L in range(1, 17):
        for sym, l in enumerate(lens):
            if l == L:
                codes[sym] = code; code += 1
        code <<= 1
    return codes


def _kraft_ok(lens):
    return sum(1 << (16 - l) for l in lens if l) == (1 << 16)


def _lz_tokens(data):
    """Hash-chain LZSS with one-step lazy matching. Token: int literal or (length, distance-1)."""
    n = len(data); head = {}; prev = [-1] * n; toks = []

    def longest(i):
        best_len = 0; best_d = 0
        if i + THRESHOLD > n:
            return 0, 0
        j = head.get(data[i:i + 3], -1); chain = 0; maxl = min(MAXMATCH, n - i)
        while j >= 0 and i - j <= DICSIZ - 1 and chain < 512:
            if best_len < maxl and data[j + best_len] == data[i + best_len]:
                l = 0
                while l < maxl and data[j + l] == data[i + l]:
                    l += 1
                if l > best_len:
                    best_len = l; best_d = i - j - 1
                    if l == maxl:
                        break
            j = prev[j]; chain += 1
        return best_len, best_d

    def insert(i):
        if i + 3 <= n:
            k = data[i:i + 3]; prev[i] = head.get(k, -1); head[k] = i

    i = 0
    while i < n:
        l, d = longest(i)
        if l >= THRESHOLD and i + 1 < n:
            insert(i)
            l2, d2 = longest(i + 1)
            if l2 > l + 1 or (l2 > l and d2 < d):
                toks.append(data[i]); i += 1
                continue
            toks.append((l, d))
            for k in range(1, l):
                insert(i + k)
            i += l
        elif l >= THRESHOLD:
            toks.append((l, d)); insert(i)
            for k in range(1, l):
                insert(i + k)
            i += l
        else:
            toks.append(data[i]); insert(i); i += 1
    return toks


def _pcode(d):
    return 0 if d == 0 else d.bit_length()


def _write_pt(bw, lens, nn, nbit, ispecial, const=None):
    if const is not None:
        bw.put(nbit, 0); bw.put(nbit, const); return
    n = nn
    while n > 0 and lens[n - 1] == 0:
        n -= 1
    bw.put(nbit, n); i = 0
    while i < n:
        c = lens[i]; i += 1
        if c <= 6:
            bw.put(3, c)
        else:
            bw.put(3, 7)
            for _ in range(c - 7):
                bw.put(1, 1)
            bw.put(1, 0)
        if i == ispecial:
            k = 0
            while k < 3 and i + k < n and lens[i + k] == 0:
                k += 1
            bw.put(2, k); i += k


def _encode_block(bw, toks):
    cfreq = [0] * NC; pfreq = [0] * NP
    for t in toks:
        if isinstance(t, int):
            cfreq[t] += 1
        else:
            cfreq[256 + t[0] - THRESHOLD] += 1; pfreq[_pcode(t[1])] += 1
    clen = _huff_lengths(cfreq)
    cused = [i for i, f in enumerate(cfreq) if f]
    cconst = cused[0] if len(cused) == 1 else None
    tsyms = []
    if cconst is None:
        cn = NC
        while cn > 0 and clen[cn - 1] == 0:
            cn -= 1
        i = 0
        while i < cn:
            if clen[i] == 0:
                k = 0
                while i + k < cn and clen[i + k] == 0:
                    k += 1
                i += k
                while k > 0:
                    if k <= 2:
                        tsyms.append((0, 0, 0)); k -= 1
                    elif k <= 18:
                        tsyms.append((1, 4, k - 3)); k = 0
                    elif k == 19:
                        tsyms.append((0, 0, 0)); tsyms.append((1, 4, 15)); k = 0
                    else:
                        m = min(k, 20 + 511); tsyms.append((2, CBIT, m - 20)); k -= m
            else:
                tsyms.append((clen[i] + 2, 0, 0)); i += 1
    tfreq = [0] * NT
    for s, _, _ in tsyms:
        tfreq[s] += 1
    tused = [i for i, f in enumerate(tfreq) if f]
    tlen = _huff_lengths(tfreq)
    tconst = tused[0] if len(tused) == 1 else (0 if not tused else None)
    plen = _huff_lengths(pfreq)
    pused = [i for i, f in enumerate(pfreq) if f]
    pconst = pused[0] if len(pused) == 1 else (0 if not pused else None)
    if cconst is None: assert _kraft_ok(clen)
    if tconst is None: assert _kraft_ok(tlen)
    if pconst is None: assert _kraft_ok(plen)
    bw.put(16, len(toks))
    _write_pt(bw, tlen, NT, TBIT, 3, tconst)
    if cconst is None:
        bw.put(CBIT, cn); tcodes = _canon_codes(tlen)
        for s, eb, ev in tsyms:
            if tconst is None:
                bw.put(tlen[s], tcodes[s])
            if eb:
                bw.put(eb, ev)
    else:
        bw.put(CBIT, 0); bw.put(CBIT, cconst)
    _write_pt(bw, plen, NP, PBIT, -1, pconst)
    ccodes = _canon_codes(clen); pcodes = _canon_codes(plen)
    for t in toks:
        if isinstance(t, int):
            if cconst is None: bw.put(clen[t], ccodes[t])
        else:
            c = 256 + t[0] - THRESHOLD
            if cconst is None: bw.put(clen[c], ccodes[c])
            p = _pcode(t[1])
            if pconst is None: bw.put(plen[p], pcodes[p])
            if p > 1:
                bw.put(p - 1, t[1] - (1 << (p - 1)))


def lh5_encode(data):
    toks = _lz_tokens(data); bw = _BitWriter()
    for k in range(0, len(toks), BLOCK_TOKENS):
        _encode_block(bw, toks[k:k + BLOCK_TOKENS])
    return bw.flush()


def crc16(data):
    """CRC-16 (poly A001h, init 0) as used in LZH headers."""
    crc = 0
    for b in data:
        crc ^= b
        for _ in range(8):
            crc = (crc >> 1) ^ 0xA001 if crc & 1 else crc >> 1
    return crc


# =====================================================================================================
# Award 4.51PG image structure
# =====================================================================================================
def parse_modules(img):
    """Find LZH (-lh5-/-lh0-) modules. Header (level 1, as Award writes it):
       +0 hs (bytes after +1), +1 sum8 of the hs bytes from +2, +2 '-lh5-', +7 csize, +0B osize,
       +0F dword = module ID / load address (offset word, segment word), +13 attr, +14 level, +15 name length,
       +16 name, CRC16 of the decompressed data, OS id byte, 2-byte next-extension size (0). Data at +2+hs."""
    mods = []; pos = 0
    while pos < len(img) - 32:
        meth = img[pos + 2:pos + 7]
        if meth in (b'-lh5-', b'-lh0-'):
            hs = img[pos]
            if hs >= 20 and (sum(img[pos + 2:pos + 2 + hs]) & 0xFF) == img[pos + 1]:
                csize, osize, ofs, seg = struct.unpack_from('<IIHH', img, pos + 7)
                nlen = img[pos + 21]
                name = img[pos + 22:pos + 22 + nlen].decode('latin1')
                crc = struct.unpack_from('<H', img, pos + 22 + nlen)[0]
                mods.append(dict(pos=pos, hs=hs, csize=csize, osize=osize, ofs=ofs, seg=seg, name=name,
                                 crc=crc, dstart=pos + 2 + hs, end=pos + 2 + hs + csize,
                                 method=meth.decode(), level=img[pos + 20], attr=img[pos + 19],
                                 osid=img[pos + 24 + nlen] if hs > 22 + nlen else None))
                pos = pos + 2 + hs + csize
                continue
        pos += 1
    return mods


def module_data(img, m):
    c = img[m['dstart']:m['end']]
    return lh5_decode(c, m['osize']) if m['method'] == '-lh5-' else bytes(c[:m['osize']])


def build_header(m, csize, osize, crc):
    """Rebuild a header with the fields of module m and new sizes/CRC (byte-identical when unchanged)."""
    nb = m['name'].encode('latin1')
    body = (m['method'].encode() + struct.pack('<IIHH', csize, osize, m['ofs'], m['seg'])
            + bytes([m['attr'], m['level'], len(nb)]) + nb + struct.pack('<H', crc))
    if m['level'] == 1:
        body += bytes([m['osid'] if m['osid'] is not None else 0x20]) + b'\x00\x00'
    return bytes([len(body), sum(body) & 0xFF]) + body


def top128(img):
    return len(img) - 0x20000


def bootblock_checks(img, mods):
    """The two checks the 4.51PG boot block makes before it decompresses the system BIOS
       (seen at F000:EC6C on the ASUS P2B 1014):
       1. the FIRST module in the top 128 KB (the system BIOS): 8-bit sum of its header + data + the 00h
          terminator must equal the byte right after the terminator.
       2. the 4 KB decompression block ('= Award Decompression Bios =', copied to 2600:0000): 8-bit sum of its
          first 0FFFh bytes must equal byte 0FFFh."""
    res = {}
    t = top128(img)
    first = [m for m in mods if m['pos'] >= t]
    if first:
        m = first[0]
        term = m['end']; ck = term + 1
        res['sysbios'] = dict(module=m['name'], pos=m['pos'], term=img[term], at=ck, stored=img[ck],
                              calc=sum(img[m['pos']:ck]) & 0xFF)
    k = img.find(b'= Award Decompression Bios =')
    if k >= 0:
        res['decomp'] = dict(at=k, stored=img[k + 0xFFF], calc=sum(img[k:k + 0xFFF]) & 0xFF)
    return res


def find_module(mods, key):
    if re.fullmatch(r'(0x)?[0-9A-Fa-f]+h?', key) and not any(m['name'] == key for m in mods):
        off = int(key.rstrip('hH'), 16)
        r = [m for m in mods if m['pos'] == off]
    else:
        r = [m for m in mods if m['name'].lower() == key.lower()]
    if not r:
        sys.exit('module %s not found' % key)
    return r[0]


def segoff(off, seg):
    """Offset in a decompressed module -> seg:off. --seg E000 means the file starts at E000:0000."""
    lin = (seg << 4) + off
    return '%04X:%04X' % ((lin >> 4) & 0xF000, lin & 0xFFFF)


# =====================================================================================================
# commands
# =====================================================================================================
def cmd_list(a, verbose_lha=False):
    img = open(a.img, 'rb').read()
    print('%s  %d bytes  MD5 %s  CRC32 %08X' % (a.img, len(img), hashlib.md5(img).hexdigest(), zlib.crc32(img)))
    mods = parse_modules(img); bad = 0
    print(' offset  flash addr  name          ID(seg:ofs)  csize   osize   CRC16  ok')
    for m in mods:
        try:
            ok = crc16(module_data(img, m)) == m['crc']
        except (ValueError, IndexError, KeyError):
            ok = False
        bad += not ok
        print(' %05X   %08X    %-13s %04X:%04X    %6d  %6d  %04X   %s' % (
            m['pos'], 0x100000000 - len(img) + m['pos'], m['name'], m['seg'], m['ofs'], m['csize'], m['osize'],
            m['crc'], 'OK' if ok else 'BAD'))
    bb = bootblock_checks(img, mods)
    if 'sysbios' in bb:
        s = bb['sysbios']; ok = s['stored'] == s['calc'] and s['term'] == 0
        bad += not ok
        print('boot-block check 1: %s at %05X, terminator %02X, checksum byte at %05X = %02X, calculated %02X  %s' % (
            s['module'], s['pos'], s['term'], s['at'], s['stored'], s['calc'], 'OK' if ok else 'BAD'))
    if 'decomp' in bb:
        s = bb['decomp']; ok = s['stored'] == s['calc']
        bad += not ok
        print('boot-block check 2: decompression block at %05X, byte +FFF = %02X, calculated %02X  %s' % (
            s['at'], s['stored'], s['calc'], 'OK' if ok else 'BAD'))
    return bad, img, mods


def cmd_extract(a):
    import os
    img = open(a.img, 'rb').read(); os.makedirs(a.dir, exist_ok=True)
    for m in parse_modules(img):
        d = module_data(img, m)
        fn = os.path.join(a.dir, '%05X_%s' % (m['pos'], m['name'].replace('/', '_')))
        open(fn, 'wb').write(d)
        print('%s  %d bytes  CRC16 %s  loads at %04X:%04X' % (fn, len(d), 'OK' if crc16(d) == m['crc'] else 'BAD',
                                                               m['seg'], m['ofs']))


def _pattern(p):
    if len(p) >= 2 and p[0] == p[-1] and p[0] in '"\'':
        return re.escape(p[1:-1].encode('latin1'))
    parts = p.replace(',', ' ').split()
    if len(parts) == 1 and len(parts[0]) > 2:
        parts = [parts[0][i:i + 2] for i in range(0, len(parts[0]), 2)]
    return b''.join(b'.' if x == '??' else re.escape(bytes([int(x, 16)])) for x in parts)


def cmd_find(a):
    d = open(a.file, 'rb').read(); seg = int(a.seg, 16)
    for m in re.finditer(_pattern(a.pattern), d, re.S):
        o = m.start()
        print('%05X  %s  %s' % (o, segoff(o, seg), d[o:o + 24].hex(' ')))


def cmd_disasm(a):
    import capstone
    d = open(a.file, 'rb').read(); seg = int(a.seg, 16)
    s, e = int(a.start, 16), int(a.end, 16)
    md = capstone.Cs(capstone.CS_ARCH_X86, capstone.CS_MODE_16)
    lin = (seg << 4) + s
    cs = (lin >> 4) & 0xF000                      # 64 KB code segment the bytes sit in (E000, F000 ...)
    for i in md.disasm(d[s:e], lin - (cs << 4)):  # near jump/call targets are then correct offsets in cs
        print('%04X:%04X  %-20s %s %s' % (cs, i.address, i.bytes.hex(), i.mnemonic, i.op_str))


def cmd_patch(a):
    d = bytearray(open(a.file, 'rb').read()); p = open(a.patch, 'rb').read()
    off = int(a.offset, 16); old_sum = sum(d) & 0xFF
    old = bytes(d[off:off + len(p)])
    d[off:off + len(p)] = p
    if a.sumfix:
        f = int(a.sumfix, 16); d[f] = 0
        d[f] = (old_sum - sum(d)) & 0xFF
        assert sum(d) & 0xFF == old_sum
    open(a.out, 'wb').write(d)
    print('patched %d bytes at %X (was %s)' % (len(p), off, old.hex()))
    print('8-bit sum %02X -> %02X%s' % (old_sum, sum(d) & 0xFF, ' (kept via byte at %s = %02X)' % (
        a.sumfix, d[int(a.sumfix, 16)]) if a.sumfix else ''))


def chains(mods):
    """Modules stored back to back (next header right after the previous module's 00h terminator)."""
    out = []
    for m in mods:
        if out and out[-1][-1]['end'] + 1 == m['pos']:
            out[-1].append(m)
        else:
            out.append([m])
    return out


def replace_module(img, m, newdata, mods):
    """Replace module m by newdata (re-compressed). Its chain is re-packed in place: unchanged modules keep
       their compressed bytes, each module is followed by its 00h terminator, the chain keeps its start
       address. The system BIOS (first module in the top 128 KB) also gets its boot-block checksum byte.
       The chain may grow into FFh space only."""
    img = bytearray(img)
    comp = lh5_encode(newdata)
    if lh5_decode(comp, len(newdata)) != newdata:
        raise SystemExit('internal error: LH5 round trip failed')
    t = top128(img)
    sysmod = [x for x in mods if x['pos'] >= t][:1]
    is_sys = sysmod == [m]
    chain = [c for c in chains(mods) if m in c][0]
    if is_sys and len(chain) != 1:
        raise SystemExit('system BIOS shares its chain with other modules: layout not known, not supported')
    start = chain[0]['pos']; oldend = chain[-1]['end'] + 1 + (1 if is_sys else 0)
    limit = oldend
    while limit < len(img) and img[limit] == 0xFF:
        limit += 1
    blob = b''
    for x in chain:
        if x is m:
            blob += build_header(m, len(comp), len(newdata), crc16(newdata)) + comp + b'\x00'
        else:
            blob += img[x['pos']:x['end'] + 1]
    ck = None
    if is_sys:
        ck = start + len(blob)
        blob += bytes([sum(blob) & 0xFF])
    if start + len(blob) > limit:
        raise SystemExit('does not fit: chain needs %d bytes from %05X, space up to %05X' % (len(blob), start, limit))
    for i in range(start, limit):
        img[i] = 0xFF
    img[start:start + len(blob)] = blob
    return bytes(img), len(comp), limit, ck, start + len(blob)


def cmd_replace(a):
    img = open(a.img, 'rb').read(); mods = parse_modules(img)
    m = find_module(mods, a.module)
    new = open(a.newfile, 'rb').read()
    out, csize, limit, ck, used_end = replace_module(img, m, new, mods)
    open(a.out, 'wb').write(out)
    print('%s: %d bytes -> %d compressed (was %d); chain ends at %05X, free FFh space up to %05X (%d bytes left)' % (
        m['name'], len(new), csize, m['csize'], used_end, limit, limit - used_end))
    if ck is not None:
        print('boot-block checksum byte at %05X = %02X' % (ck, out[ck]))
    print('%s  MD5 %s  CRC32 %08X' % (a.out, hashlib.md5(out).hexdigest(), zlib.crc32(out)))
    a.img = a.out
    bad, _, _ = cmd_list(a)
    if bad:
        raise SystemExit('VERIFY FAILED')


def cmd_verify(a):
    bad, img, mods = cmd_list(a)
    try:
        import lhafile, tempfile, os
        for m in mods:
            data = module_data(img, m)
            hdr = bytearray(img[m['pos']:m['dstart']])
            # lhafile wants a valid DOS date in the ID field: patch a copy of the header
            body = bytearray(hdr[2:]); body[13:17] = struct.pack('<I', 0x30210000)
            arc = bytes([hdr[0], sum(body) & 0xFF]) + bytes(body) + img[m['dstart']:m['end']] + b'\x00'
            fn = tempfile.mktemp(suffix='.lzh'); open(fn, 'wb').write(arc)
            ok = lhafile.LhaFile(fn).read(m['name']) == data
            os.remove(fn); bad += not ok
            print('  lhafile (independent decoder) %-13s %s' % (m['name'], 'OK' if ok else 'MISMATCH'))
    except ImportError:
        print('  (pip install lhafile for an independent decoder check)')
    print('RESULT:', 'all checks OK' if not bad else '%d check(s) FAILED' % bad)
    return bad


# ------------------------------------------------------------------ emulation (Unicorn)
def _uc():
    from unicorn import Uc, UC_ARCH_X86, UC_MODE_16
    return Uc(UC_ARCH_X86, UC_MODE_16)


def emu_decompress(img, m):
    """The boot block copies the top 128 KB of the flash to 1000:0000 and far-calls the decompressor
       (decompression block +20h) with EBX = module ID (header dword +0Fh). For an ID other than 50000000h
       the decompressor searches the flash (FFFC0000/FFFD0000/after the first top-128K module) for the
       header, copies it to 1000:0000 and decompresses to the module's load address. CF=1 = failure."""
    from unicorn.x86_const import (UC_X86_REG_SS, UC_X86_REG_SP, UC_X86_REG_EBX, UC_X86_REG_CS,
                                   UC_X86_REG_EFLAGS, UC_X86_INS_IN, UC_X86_INS_OUT)
    from unicorn import UC_HOOK_INSN
    t = top128(img); k = img.find(b'= Award Decompression Bios =')
    if k < t:
        raise SystemExit('decompression block not found in the top 128 KB')
    entry_lin = 0x10000 + (k - t) + 0x20
    mu = _uc(); mu.mem_map(0, 0x110000)
    mu.mem_map(0x100000000 - 0x40000, 0x40000)
    full = img if len(img) == 0x40000 else (b'\xff' * (0x40000 - len(img)) + img)
    mu.mem_write(0x100000000 - 0x40000, bytes(full))
    mu.mem_write(0x10000, bytes(img[t:]))
    mu.hook_add(UC_HOOK_INSN, lambda uc, p, s, u: 0xFF, None, 1, 0, UC_X86_INS_IN)
    mu.hook_add(UC_HOOK_INSN, lambda uc, p, s, v, u: None, None, 1, 0, UC_X86_INS_OUT)
    mu.reg_write(UC_X86_REG_SS, 0); mu.reg_write(UC_X86_REG_SP, 0x7000 - 4)
    mu.mem_write(0x7000 - 4, struct.pack('<HH', 0x0600, 0))
    mu.reg_write(UC_X86_REG_EBX, (m['seg'] << 16) | m['ofs'])
    cs = (entry_lin >> 4) & 0xF000
    mu.reg_write(UC_X86_REG_CS, cs)
    mu.emu_start(entry_lin, 0x0600, timeout=120 * 1000000)
    cf = mu.reg_read(UC_X86_REG_EFLAGS) & 1
    return cf, bytes(mu.mem_read(0, 0x110000)), entry_lin


def cmd_emu_decompress(a):
    img = open(a.img, 'rb').read(); mods = parse_modules(img); m = find_module(mods, a.module)
    t = top128(img); sysmod = [x for x in mods if x['pos'] >= t][:1]
    if (m['seg'], m['ofs']) == (0x5000, 0) and sysmod != [m]:
        print('%s has ID 5000:0000 like the system BIOS: the decompressor\'s ID lookup always takes the system BIOS'
              ' for that ID, so this module is loaded by other code (e.g. the logo loader). Not testable here.' % m['name'])
        return 0
    cf, mem, entry = emu_decompress(img, m)
    ref = module_data(img, m)
    # The system BIOS (ID 50000000h) and modul.tmp land at their ID address; other IDs are identifiers
    # (on the P2B cpucode.bin 4001 -> 4000:0000, small modules -> a work buffer). Initial memory holds only
    # the compressed flash copy and zeros, so the full decompressed module found anywhere = made by the BIOS.
    load = (m['seg'] << 4) + m['ofs']
    where = load if mem[load:load + len(ref)] == ref else mem.find(ref)
    ok = (not cf) and where >= 0
    print('Award decompressor at %04X:%04X, module %s ID %04X:%04X -> CF=%d, %s%s' % (
        (entry >> 4) & 0xF000, entry & 0xFFFF, m['name'], m['seg'], m['ofs'], cf,
        ('exact %d-byte output at linear %05X' % (len(ref), where)) if where >= 0 else 'decompressed data NOT found',
        '' if ok else '  FAILED'))
    return 0 if ok else 1


def emu_bootblock(img):
    """Runs the boot block code from 'mov ax,1000h / mov ds,ax / mov bx,[9] / mov cx,[7]' (start of the
       system-BIOS checksum) to the instruction after 'mov ax,5000h / jae / mov ax,1000h'. AX = 5000h there
       means both checksums passed and the system BIOS was decompressed; 1000h = recovery path."""
    from unicorn.x86_const import UC_X86_REG_SS, UC_X86_REG_SP, UC_X86_REG_CS, UC_X86_REG_AX, UC_X86_INS_IN, UC_X86_INS_OUT
    from unicorn import UC_HOOK_INSN
    t = top128(img); top = img[t:]
    s = top.find(bytes.fromhex('B800108ED88B1E09008B0E0700'))
    e = top.find(bytes.fromhex('B800507303B80010'))
    if s < 0 or e < 0:
        raise SystemExit('boot-block checksum code pattern not found (only the P2B 1014 layout is known)')
    e += 8
    mu = _uc(); mu.mem_map(0, 0x110000); mu.mem_map(0x100000000 - 0x40000, 0x40000)
    full = img if len(img) == 0x40000 else (b'\xff' * (0x40000 - len(img)) + img)
    mu.mem_write(0x100000000 - 0x40000, bytes(full))
    mu.mem_write(0x10000, bytes(top))
    post = []
    mu.hook_add(UC_HOOK_INSN, lambda uc, p, sz, v, u: post.append(v) if p == 0x80 else None, None, 1, 0, UC_X86_INS_OUT)
    mu.hook_add(UC_HOOK_INSN, lambda uc, p, sz, u: 0xFF, None, 1, 0, UC_X86_INS_IN)
    mu.reg_write(UC_X86_REG_SS, 0); mu.reg_write(UC_X86_REG_SP, 0x7000)
    mu.reg_write(UC_X86_REG_CS, ((0x10000 + s) >> 4) & 0xF000)
    mu.emu_start(0x10000 + s, 0x10000 + e, timeout=60 * 1000000)
    ax = mu.reg_read(UC_X86_REG_AX)
    return ax, post, bytes(mu.mem_read(0x50000, 0x20000)), s, e


def cmd_emu_bootblock(a):
    img = open(a.img, 'rb').read(); mods = parse_modules(img)
    ax, post, out, s, e = emu_bootblock(img)
    t = top128(img); first = [m for m in mods if m['pos'] >= t][0]
    try:
        ref = module_data(img, first)
    except ValueError:
        ref = None
    ok = ax == 0x5000 and ref is not None and out[:len(ref)] == ref
    print('boot block code at top-128K +%05X..+%05X (runs at %04X:%04X): POST codes %s, AX=%04X -> %s' % (
        s, e, ((0x10000 + s) >> 4) & 0xF000, (0x10000 + s) & 0xFFFF, ' '.join('%02X' % p for p in post), ax,
        'checksums OK, system BIOS decompressed to 5000:0000' if ax == 0x5000 else 'CHECKSUM FAIL (recovery)'))
    if ax == 0x5000:
        print('decompressed system BIOS %s module %s from our decoder' % (
            '==' if ref is not None and out[:len(ref)] == ref else '!=', first['name']))
    return 0 if ok else 1


def cmd_microcode(a):
    d = open(a.file, 'rb').read(); n = 0
    print(' offset  signature  rev   date        pf (platform mask)  checksum')
    for i in range(0, len(d) - 48, 2):
        hv, rev, date, sig, cks, ldr, pf = struct.unpack_from('<IIIIIII', d, i)
        if hv == 1 and ldr == 1 and 0x600 <= sig < 0x1000 and i + 2048 <= len(d):
            ok = sum(struct.unpack_from('<512I', d, i)) & 0xFFFFFFFF == 0
            print(' %05X   %05X      %02X    %02X/%02X/%04X  %02X                  %s' % (
                i, sig, rev, (date >> 24) & 0xFF, (date >> 16) & 0xFF, date & 0xFFFF, pf, 'OK' if ok else 'BAD'))
            n += 1
    print('%d entries (2048 bytes each; the BIOS loads the one whose signature = CPUID and pf has bit (1 << platform ID))' % n)


def cmd_diff(a):
    x = open(a.a, 'rb').read(); y = open(a.b, 'rb').read()
    n = min(len(x), len(y)); d = [i for i in range(n) if x[i] != y[i]]
    if len(x) != len(y):
        print('sizes differ: %d / %d' % (len(x), len(y)))
    if not d:
        print('identical' if len(x) == len(y) else 'identical over %d bytes' % n); return
    r = []; s = p = d[0]
    for i in d[1:]:
        if i != p + 1:
            r.append((s, p)); s = i
        p = i
    r.append((s, p))
    print('%d bytes differ in %d range(s):' % (len(d), len(r)))
    for s, e in r[:200]:
        print('  %05X-%05X (%d)' % (s, e, e - s + 1))


def main():
    import signal
    if hasattr(signal, 'SIGPIPE'):
        signal.signal(signal.SIGPIPE, signal.SIG_DFL)   # quiet when piped into head/more
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sp = ap.add_subparsers(dest='cmd', required=True)
    p = sp.add_parser('list'); p.add_argument('img')
    p = sp.add_parser('extract'); p.add_argument('img'); p.add_argument('dir')
    p = sp.add_parser('find'); p.add_argument('file'); p.add_argument('pattern'); p.add_argument('--seg', default='0')
    p = sp.add_parser('disasm'); p.add_argument('file'); p.add_argument('start'); p.add_argument('end'); p.add_argument('--seg', default='0')
    p = sp.add_parser('patch'); p.add_argument('file'); p.add_argument('offset'); p.add_argument('patch'); p.add_argument('out'); p.add_argument('--sumfix')
    p = sp.add_parser('replace'); p.add_argument('img'); p.add_argument('module'); p.add_argument('newfile'); p.add_argument('out')
    p = sp.add_parser('verify'); p.add_argument('img')
    p = sp.add_parser('emu-decompress'); p.add_argument('img'); p.add_argument('module')
    p = sp.add_parser('emu-bootblock'); p.add_argument('img')
    p = sp.add_parser('diff'); p.add_argument('a'); p.add_argument('b')
    p = sp.add_parser('microcode'); p.add_argument('file')
    a = ap.parse_args()
    rc = 0
    if a.cmd == 'list': rc = 1 if cmd_list(a)[0] else 0
    elif a.cmd == 'extract': cmd_extract(a)
    elif a.cmd == 'find': cmd_find(a)
    elif a.cmd == 'disasm': cmd_disasm(a)
    elif a.cmd == 'patch': cmd_patch(a)
    elif a.cmd == 'replace': cmd_replace(a)
    elif a.cmd == 'verify': rc = 1 if cmd_verify(a) else 0
    elif a.cmd == 'emu-decompress': rc = cmd_emu_decompress(a)
    elif a.cmd == 'emu-bootblock': rc = cmd_emu_bootblock(a)
    elif a.cmd == 'diff': cmd_diff(a)
    elif a.cmd == 'microcode': cmd_microcode(a)
    sys.exit(rc)


if __name__ == '__main__':
    main()
