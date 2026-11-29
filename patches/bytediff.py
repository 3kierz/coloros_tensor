#!/usr/bin/env python3
"""bytediff.py - same-size, in-place byte patches of APK/jar entries, recorded from someone else's modified copy (v44).

usage: bytediff.py make  <stock.apk|jar> <modified.apk|jar> <out.bdiff> [label]
       bytediff.py apply <in.apk|jar> <patch.bdiff> <out> [revert=1]
       apply: exit 0 = patched, 3 = already patched (or nothing to revert), 1 = does not fit (other ColorOS build,
       or a byte run that another patch changed - the run is named and nothing is written)

A .bdiff lists, per stored zip entry, every run of changed bytes with its offset, the stock bytes and the new
bytes. Applying checks every run first: stock bytes -> patched, new bytes -> already patched, anything else ->
refused. The dex SHA-1/Adler-32 and the zip CRC-32s are fixed afterwards, as dexpatch.py does; the zip layout and
the APK signing block stay untouched (system apps on a read-only partition are not re-verified).
'make' leaves out entries whose CRC in the modified file is wrong (bytes changed without fixing the zip: on
teozazaa's SystemUI.apk that is one drawable, a stray hit of his byte search, not a meant change).
"""
import hashlib, struct, sys, zlib

def entries(apk):
    """name -> (central dir offset, flags, method, csize, usize, local header offset)"""
    e = apk.rfind(b"PK\x05\x06"); n, cd = struct.unpack_from("<H", apk, e + 10)[0], struct.unpack_from("<I", apk, e + 16)[0]
    out = {}; p = cd
    for _ in range(n):
        flags, method = struct.unpack_from("<HH", apk, p + 8); csize, usize = struct.unpack_from("<II", apk, p + 20)
        nl, xl, cl = struct.unpack_from("<HHH", apk, p + 28); lho = struct.unpack_from("<I", apk, p + 42)[0]
        out[bytes(apk[p + 46:p + 46 + nl])] = (p, flags, method, csize, usize, lho, struct.unpack_from("<I", apk, p + 16)[0])
        p += 46 + nl + xl + cl
    return out

def span(apk, ent):
    p, flags, method, csize, usize, lho, crc = ent
    nl, xl = struct.unpack_from("<HH", apk, lho + 26); d = lho + 30 + nl + xl
    return d, csize, usize, method

def make(stock, mod, out, label):
    a, b = open(stock, "rb").read(), open(mod, "rb").read()
    ea, eb = entries(a), entries(b); lines = [f"# bytediff {label}", f"# stock sha256 {hashlib.sha256(a).hexdigest()}",
                                             f"# modified sha256 {hashlib.sha256(b).hexdigest()}"]
    total = 0
    for name, ent in ea.items():
        if name not in eb: sys.exit(f"{name.decode()} missing in the modified file")
        da, ca, ua, ma = span(a, ent); db, cb, ub, mb = span(b, eb[name])
        x, y = a[da:da + ca], b[db:db + cb]
        if ma == 8: x = zlib.decompress(x, -15)
        if mb == 8: y = zlib.decompress(y, -15)   # the modified copy may be recompressed: compare contents
        if x == y: continue
        if ma != 0 or len(x) != len(y): sys.exit(f"{name.decode()}: compressed in the stock file or resized - not a same-size patch")
        if zlib.crc32(y) & 0xffffffff != eb[name][6]:
            print(f"  left out {name.decode()} (CRC not fixed in the modified file)"); continue
        isdex = name.endswith(b".dex")
        diff = [i for i in range(len(x)) if x[i] != y[i] and not (isdex and 8 <= i < 32)]
        runs = []
        for i in diff:
            if runs and i - runs[-1][1] <= 4: runs[-1][1] = i + 1
            else: runs.append([i, i + 1])
        for s, e in runs:
            lines.append(f"{name.decode()}\t{s:x}\t{x[s:e].hex()}\t{y[s:e].hex()}"); total += 1
    open(out, "w").write("\n".join(lines) + "\n")
    print(f"  {total} byte runs -> {out}")

def apply(src, bd, out, revert):
    apk = bytearray(open(src, "rb").read()); ents = entries(apk)
    runs = {}
    for ln in open(bd):
        if ln.startswith("#") or not ln.strip(): continue
        name, off, old, new = ln.rstrip("\n").split("\t")
        old, new = bytes.fromhex(old), bytes.fromhex(new)
        if revert: old, new = new, old
        runs.setdefault(name.encode(), []).append((int(off, 16), old, new))
    todo, bad, have = [], [], 0
    for name, rs in runs.items():
        if name not in ents: print(f"  {name.decode()} not in {src}"); sys.exit(1)
        d, c, u, m = span(apk, ents[name])
        if m != 0 or c != u: print(f"  {name.decode()} is compressed - cannot patch in place"); sys.exit(1)
        for off, old, new in rs:
            cur = bytes(apk[d + off:d + off + len(old)])
            if cur == new: have += 1
            elif cur == old: todo.append((name, off, new))
            else: bad.append(f"{name.decode()}+0x{off:x}")
    if bad:
        print(f"  {len(bad)} byte runs differ from both the stock and the patched bytes: {', '.join(bad[:8])}"
              f"{' ...' if len(bad) > 8 else ''}"); sys.exit(1)
    if not todo: sys.exit(3)
    if have: print(f"  {have} runs already in place, {len(todo)} applied")
    for name in dict.fromkeys(n for n, *_ in todo):
        p, flags, method, csize, usize, lho, _ = ents[name]; d = span(apk, ents[name])[0]
        blob = bytearray(apk[d:d + usize])
        for n, off, new in todo:
            if n == name: blob[off:off + len(new)] = new
        if name.endswith(b".dex"):
            blob[12:32] = hashlib.sha1(blob[32:]).digest()
            blob[8:12] = struct.pack("<I", zlib.adler32(bytes(blob[12:])) & 0xffffffff)
        crc = zlib.crc32(blob) & 0xffffffff
        apk[d:d + usize] = blob
        struct.pack_into("<I", apk, lho + 14, crc); struct.pack_into("<I", apk, p + 16, crc)
        if flags & 8:
            q = d + usize
            struct.pack_into("<I", apk, q + 4 if apk[q:q + 4] == b"PK\x07\x08" else q, crc)
    open(out, "wb").write(apk)

if __name__ == "__main__":
    a = sys.argv
    if len(a) >= 5 and a[1] == "make": make(a[2], a[3], a[4], a[5] if len(a) > 5 else "")
    elif len(a) >= 5 and a[1] == "apply": apply(a[2], a[3], a[4], "revert=1" in a[5:])
    else: sys.exit(__doc__)
