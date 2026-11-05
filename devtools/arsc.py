#!/usr/bin/env python3
"""arsc.py - minimal resources.arsc dumper (no aapt needed): prints "package type/name = value" for every
entry and config of an APK (overlay APKs, framework-res).   usage: arsc.py file.apk [filter-regex]"""
import struct, sys, zipfile, re

def strpool(b, off):
    _, hsz, sz, cnt, scnt, flags, sstart, _ = struct.unpack_from('<HHIIIIII', b, off)
    utf8 = flags & 0x100
    offs = struct.unpack_from('<%dI' % cnt, b, off + hsz)
    base = off + sstart
    out = []
    for o in offs:
        p = base + o
        if utf8:
            n = b[p]; p += 1
            if n & 0x80: p += 1
            n = b[p]; p += 1
            if n & 0x80: n = ((n & 0x7f) << 8) | b[p]; p += 1
            out.append(b[p:p + n].decode('utf-8', 'replace'))
        else:
            n = struct.unpack_from('<H', b, p)[0]; p += 2
            if n & 0x8000: n = ((n & 0x7fff) << 16) | struct.unpack_from('<H', b, p)[0]; p += 2
            out.append(b[p:p + n * 2].decode('utf-16le', 'replace'))
    return out, off + sz

def val(t, d, gs):
    if t == 0x03: return repr(gs[d]) if d < len(gs) else 'str#%d' % d
    if t == 0x12: return 'true' if d else 'false'
    if t in (0x10,): return str(struct.unpack('<i', struct.pack('<I', d))[0])
    if t == 0x11: return hex(d)
    if t == 0x01: return '@0x%08x' % d
    if t == 0x04: return str(struct.unpack('<f', struct.pack('<I', d))[0])
    if t == 0x05:
        units = ['px', 'dp', 'sp', 'pt', 'in', 'mm']
        mant = (d >> 8); rad = (d >> 4) & 3
        v = mant * [1.0, 1 / 128, 1 / 32768, 1 / 8388608][rad]
        return '%g%s' % (v, units[d & 0xf] if (d & 0xf) < 6 else '?')
    if t >= 0x1c: return '#%08x' % d
    return 't%x:%x' % (t, d)

def dump(b, flt):
    _, hsz, size, npk = struct.unpack_from('<HHII', b, 0)
    gs, p = strpool(b, hsz)
    while p < len(b):
        ctype, chs, csz = struct.unpack_from('<HHI', b, p)
        if ctype == 0x200:
            pkg = b[p + 12:p + 12 + 256].decode('utf-16le').split('\0')[0]
            tstr_off, _, kstr_off = struct.unpack_from('<III', b, p + 268)
            types, _ = strpool(b, p + tstr_off)
            keys, _ = strpool(b, p + kstr_off)
            q = p + chs
            while q < p + csz:
                t2, h2, s2 = struct.unpack_from('<HHI', b, q)
                if t2 == 0x201:
                    tid = b[q + 8]; flags = b[q + 9]
                    cnt, estart = struct.unpack_from('<II', b, q + 12)
                    cfgsz = struct.unpack_from('<I', b, q + 20)[0]
                    cfg = b[q + 20:q + 20 + cfgsz]
                    sparse = flags & 1; off16 = flags & 2
                    tname = types[tid - 1]
                    ent = []
                    if sparse:
                        for i in range(cnt):
                            idx, o = struct.unpack_from('<HH', b, q + h2 + i * 4); ent.append((idx, o * 4))
                    elif off16:
                        for i in range(cnt):
                            o = struct.unpack_from('<H', b, q + h2 + i * 2)[0]
                            if o != 0xffff: ent.append((i, o * 4))
                    else:
                        for i in range(cnt):
                            o = struct.unpack_from('<I', b, q + h2 + i * 4)[0]
                            if o != 0xffffffff: ent.append((i, o))
                    cfgs = '' if not any(cfg[4:]) else ' [cfg %s]' % cfg[4:cfgsz].hex().rstrip('0')
                    for idx, o in ent:
                        e = q + estart + o
                        esz, eflags, key = struct.unpack_from('<HHI', b, e)
                        if eflags & 8:
                            name = keys[esz] if esz < len(keys) else '#%d' % esz
                            s = val(eflags >> 8, key, gs)
                            line = '%s %s/%s = %s%s' % (pkg, tname, name, s, cfgs)
                            if not flt or re.search(flt, line): print(line)
                            continue
                        name = keys[key] if key < len(keys) else '#%d' % key
                        if eflags & 1:
                            parent, n = struct.unpack_from('<II', b, e + 8)
                            items = []
                            m = e + esz
                            for _ in range(n):
                                nm, vs, _, vt, vd = struct.unpack_from('<IHBBI', b, m); m += 12
                                items.append(val(vt, vd, gs))
                            s = '[' + ', '.join(items) + ']'
                        else:
                            vs, _, vt, vd = struct.unpack_from('<HBBI', b, e + esz)
                            s = val(vt, vd, gs)
                        line = '%s %s/%s = %s%s' % (pkg, tname, name, s, cfgs)
                        if not flt or re.search(flt, line): print(line)
                q += s2
        p += csz

for path in sys.argv[1:2]:
    data = zipfile.ZipFile(path).read('resources.arsc') if path.endswith('.apk') else open(path, 'rb').read()
    dump(data, sys.argv[2] if len(sys.argv) > 2 else None)
