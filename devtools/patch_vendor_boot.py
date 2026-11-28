#!/usr/bin/env python3
"""patch_vendor_boot.py IN.img OUT.img [--check]

Adds an EROFS line for /system to the first-stage fstab inside a vendor_boot (or vendor_kernel_boot) image, so that
Android's first-stage init can mount the ColorOS EROFS system. In a vendor_boot with OrangeFox/TWRP it also adds the
erofs line to the recovery's recovery.fstab.* and sets /system to erofs in its twrp.flags.*, so the recovery can mount
the system too (otherwise: "No OS installed"). Everything else in the image is copied unchanged.
Needs: python3, and the `lz4` command (sudo apt install lz4) if the ramdisk is lz4-compressed.
--check only reports what is inside, it writes nothing."""
import sys, struct, subprocess, gzip, re, shutil

def up(x, a): return (x + a - 1) // a * a

def run(cmd, data):
    if shutil.which(cmd[0]) is None: sys.exit(f"'{cmd[0]}' not found - install it (sudo apt install {cmd[0]})")
    r = subprocess.run(cmd, input=data, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    if r.returncode: sys.exit(f"{' '.join(cmd)} failed: {r.stderr.decode(errors='replace')[:300]}")
    return r.stdout

def decomp(b):
    if b[:2] == b'\x1f\x8b': return 'gzip', gzip.decompress(b)
    if b[:4] == b'\x02\x21\x4c\x18': return 'lz4', run(['lz4', '-d', '-c'], b)
    if b[:6] == b'070701': return 'raw', b
    sys.exit(f"unknown ramdisk compression (first bytes {b[:6].hex()})")

def comp(kind, b):
    if kind == 'gzip': return gzip.compress(b, 9, mtime=0)
    if kind == 'lz4': return run(['lz4', '-l', '-9', '-c'], b)
    return b

def cpio_parse(d):
    ents = []; p = 0
    while True:
        assert d[p:p+6] == b'070701', f"bad cpio magic at {p}"
        f = [int(d[p+6+8*i:p+14+8*i], 16) for i in range(13)]
        ns, fs = f[11], f[6]
        name = d[p+110:p+110+ns-1]; q = up(p + 110 + ns, 4)
        data = d[q:q+fs]; p = up(q + fs, 4)
        ents.append([f, name, data])
        if name == b'TRAILER!!!': break
    return ents, d[p:]

def cpio_write(ents, tail):
    o = bytearray()
    for f, name, data in ents:
        f = list(f); f[6] = len(data); f[11] = len(name) + 1
        o += b'070701' + b''.join(b'%08X' % v for v in f) + name + b'\0'
        o += b'\0' * (up(len(o), 4) - len(o)); o += data; o += b'\0' * (up(len(o), 4) - len(o))
    return bytes(o) + tail

SYS = re.compile(rb'^(\s*system\s+/system\s+)ext4(\s+.*)$', re.M)
ERO = re.compile(rb'^\s*system\s+/system\s+erofs\s', re.M)

def patch_fstab(txt):
    if ERO.search(txt): return None, 'already has an erofs /system line'
    m = SYS.search(txt)
    if not m: return None, 'no ext4 /system line'
    new = m.group(1) + b'erofs' + m.group(2)
    return txt[:m.start()] + new + b'\n' + txt[m.start():], 'added: ' + new.decode().strip()

# OrangeFox / TWRP: system/etc/twrp.flags[.<family>] in the recovery fragment, one line per mount point
# ("/system  ext4  /dev/block/mapper/system  flags=...") - it names one file system only. With /system as ext4 the
# recovery cannot mount ColorOS's EROFS system ("No OS installed" on reboot, System not mountable/backup-able).
TWS = re.compile(rb'^(\s*/system\s+)ext4(\s.*)$', re.M)
TWE = re.compile(rb'^\s*/system\s+erofs\s', re.M)

def patch_twrp_flags(txt):
    if TWE.search(txt): return None, 'already has /system as erofs'
    m = TWS.search(txt)
    if not m: return None, 'no ext4 /system line'
    new = m.group(1) + b'erofs' + m.group(2)
    return txt[:m.start()] + new + txt[m.end():], 'set: ' + re.sub(rb'\s+', b' ', new).decode().strip()

def patcher(name):
    """first-stage fstab.<board>, recovery's recovery.fstab[.<family>] (erofs line in front of ext4, as AOSP does
    for EROFS devices), recovery's twrp.flags[.<family>] (/system -> erofs)"""
    base = name.rsplit(b'/', 1)[-1]
    if re.fullmatch(rb'(recovery\.)?fstab(\.[^/]+)?', base) and base != b'fstab': return patch_fstab
    if re.fullmatch(rb'twrp\.flags(\.[^/]+)?', base): return patch_twrp_flags
    return None

def main():
    a = [x for x in sys.argv[1:] if not x.startswith('--')]; check = '--check' in sys.argv
    if len(a) < 1 or (not check and len(a) != 2): sys.exit(__doc__)
    img = open(a[0], 'rb').read()
    if img[:8] != b'VNDRBOOT': sys.exit("not a vendor_boot / vendor_kernel_boot image (no VNDRBOOT magic)")
    ver, page, _, _, rdsz = struct.unpack_from('<5I', img, 8)
    hsz, dtbsz = struct.unpack_from('<II', img, 8 + 20 + 2048 + 4 + 16)
    if ver not in (3, 4) or hsz != (2112 if ver == 3 else 2128): sys.exit(f"unexpected header (version {ver}, header_size {hsz})")
    if ver == 4: tsz, tnum, tesz, bcsz = struct.unpack_from('<4I', img, 2112)
    else: tsz = tnum = tesz = bcsz = 0
    rd0 = up(hsz, page); dtb0 = rd0 + up(rdsz, page); tab0 = dtb0 + up(dtbsz, page); bc0 = tab0 + up(tsz, page)
    end = bc0 + up(bcsz, page)
    if end > len(img): sys.exit("image is shorter than its header says - is it a complete dump?")
    if ver == 4:
        if tesz != 108: sys.exit(f"unexpected ramdisk table entry size {tesz}")
        frags = []
        for i in range(tnum):
            sz, off, typ, nm = struct.unpack_from('<III32s', img, tab0 + i * tesz)
            frags.append([sz, off, typ, nm.rstrip(b'\0').decode(errors='replace')])
    else: frags = [[rdsz, 0, 1, 'ramdisk']]
    print(f"vendor_boot v{ver}, page {page}, {len(img)//1048576} MiB, {len(frags)} ramdisk fragment(s)")
    newfr = []; hit = False
    for i, (sz, off, typ, nm) in enumerate(frags):
        raw = img[rd0 + off: rd0 + off + sz]
        kind, cp = decomp(raw); ents, tail = cpio_parse(cp); done = False
        print(f"  [{i}] type {typ} '{nm}': {kind}, {len(raw)//1024} KiB packed, {len(ents)-1} files")
        for e in ents:
            fn = patcher(e[1])
            if fn and b'/system' in e[2]:
                new, msg = fn(e[2])
                print(f"      {e[1].decode()}: {msg}")
                if new is not None: e[2] = new; done = True
        if done: hit = True; raw = comp(kind, cpio_write(ents, tail))
        newfr.append(raw)
    if not hit:
        print("nothing to patch in this image" if check else "NOT PATCHED: no fragment needed a change - no output written"); sys.exit(0 if check else 2)
    if check: print("would patch (dry run)"); return
    ram = b''.join(newfr)
    tab = bytearray(img[tab0:tab0 + tsz]); off = 0
    for i, r in enumerate(newfr): struct.pack_into('<II', tab, i * 108, len(r), off); off += len(r)
    hdr = bytearray(img[:hsz]); struct.pack_into('<I', hdr, 8 + 16, len(ram))
    pad = lambda b: b + b'\0' * (up(len(b), page) - len(b))
    out = pad(bytes(hdr)) + pad(ram) + pad(img[dtb0:dtb0 + dtbsz]) + (pad(bytes(tab)) if ver == 4 else b'') + pad(img[bc0:bc0 + bcsz])
    lim = len(img)
    if img[-64:-60] == b'AVBf':                      # keep the AVB blob + footer where they were
        vo = struct.unpack_from('>Q', img, len(img) - 64 + 20)[0]
        if vo >= end: lim = vo
        else:                                       # stale footer (e.g. a recovery was flashed over it): only protect the last 4 KiB
            lim = len(img) - 4096
            print(f"note: AVB footer is stale (vbmeta offset {vo} is inside the image data); keeping the last 4 KiB as it is")
    if len(out) > lim: sys.exit(f"patched content ({len(out)}) does not fit before the AVB data / partition end ({lim})")
    res = bytearray(img); res[:len(out)] = out
    if len(out) < end: res[len(out):end] = b'\0' * (end - len(out))
    open(a[1], 'wb').write(res)
    print(f"wrote {a[1]} ({len(res)} bytes, same size as the input)")
main()
