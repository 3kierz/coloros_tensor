#!/usr/bin/env python3
# payload_part.py <ota.zip> <outdir> [partition ...]   - extract partitions from a full-OTA payload.bin inside a zip
# (payload.bin must be stored uncompressed in the zip, as in all A/B OTAs). Without partition names: list them.
import bz2, lzma, os, struct, sys, time, zipfile
BUDGET = float(os.environ.get('BUDGET', '0'))   # seconds; >0 = stop and resume later (progress in <part>.img.progress)
T0 = time.time()

def varint(b, i):
    r = s = 0
    while True:
        c = b[i]; i += 1; r |= (c & 0x7f) << s; s += 7
        if c < 0x80: return r, i

def fields(b):
    i, out = 0, []
    while i < len(b):
        k, i = varint(b, i); f, t = k >> 3, k & 7
        if t == 0: v, i = varint(b, i)
        elif t == 1: v = b[i:i+8]; i += 8
        elif t == 2: n, i = varint(b, i); v = b[i:i+n]; i += n
        elif t == 5: v = b[i:i+4]; i += 4
        else: raise ValueError('wire type %d' % t)
        out.append((f, v))
    return out

zpath, outdir = sys.argv[1], sys.argv[2]
want = sys.argv[3:]
z = zipfile.ZipFile(zpath)
info = z.getinfo('payload.bin')
assert info.compress_type == 0, 'payload.bin is compressed'
fh = open(zpath, 'rb')
fh.seek(info.header_offset); lh = fh.read(30)
base = info.header_offset + 30 + struct.unpack('<H', lh[26:28])[0] + struct.unpack('<H', lh[28:30])[0]
fh.seek(base); hdr = fh.read(24)
assert hdr[:4] == b'CrAU', 'not a payload'
ver, msize = struct.unpack('>QQ', hdr[4:20]); ssize = struct.unpack('>I', hdr[20:24])[0]
man = fh.read(msize)
data_off = base + 24 + msize + ssize
bs = 4096
parts = {}
for f, v in fields(man):
    if f == 3: bs = v
    if f == 13:
        name, ops, size = None, [], 0
        for g, w in fields(v):
            if g == 1: name = w.decode()
            elif g == 8: ops.append(w)
            elif g == 7:
                for h, x in fields(w):
                    if h == 1: size = x
        parts[name] = (ops, size)
if not want:
    for n, (o, s) in sorted(parts.items()): print('%-24s %10.1f MB' % (n, s / 1e6))
    sys.exit(0)
try:
    import zstandard
except ImportError:
    zstandard = None
os.makedirs(outdir, exist_ok=True)
for n in want:
    ops, size = parts[n]
    img = os.path.join(outdir, n + '.img'); prog = img + '.progress'
    first = int(open(prog).read()) if os.path.exists(prog) and os.path.exists(img) else 0
    if first >= len(ops): print('%s: already done' % n); continue
    out = open(img, 'r+b' if first else 'wb')
    if not first: out.truncate(size)
    for k, op in enumerate(ops):
        if k < first: continue
        if BUDGET and time.time() - T0 > BUDGET:
            out.close(); open(prog, 'w').write(str(k)); print('%s: %d/%d ops, run again to continue' % (n, k, len(ops))); sys.exit(4)
        typ, doff, dlen, dst = 0, 0, 0, []
        for g, w in fields(op):
            if g == 1: typ = w
            elif g == 2: doff = w
            elif g == 3: dlen = w
            elif g == 6:
                e = dict(fields(w)); dst.append((e.get(1, 0), e.get(2, 0)))
        if typ in (6, 7): continue
        fh.seek(data_off + doff); d = fh.read(dlen)
        if typ == 0: pass
        elif typ == 1: d = bz2.decompress(d)
        elif typ == 8: d = lzma.decompress(d)
        elif typ == 14: d = zstandard.ZstdDecompressor().decompressobj().decompress(d)
        else: raise SystemExit('%s: unsupported op type %d (not a full OTA?)' % (n, typ))
        p = 0
        for start, num in dst:
            out.seek(start * bs); out.write(d[p:p + num * bs]); p += num * bs
    out.close(); open(prog, 'w').write(str(len(ops))); print('%s: %d bytes' % (n, size))
