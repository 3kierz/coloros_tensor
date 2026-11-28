#!/usr/bin/env python3
"""flashzip.py - pack a recovery-flashable zip (TWRP / OrangeFox) that writes a whole super partition.

usage: flashzip.py <out.zip> <update-binary template> <info file> <meta_a.img> <meta_b.img> <layout> [name=path ...]
  layout: lines "name_a offset size image" from lpsuper.py make (slot a; slot b uses the same offsets)
  name=path: extra small files stored at the top of the zip (README.txt for the people flashing it)
  boot:name=path: a partition image outside super (boot, vendor_boot, vbmeta ...), stored aligned like the super
     images under boot/<name>.img; the update-binary gets "name zip_MiB bytes" lines (@BTABLE@) and writes it with
     dd bs=4096 skip=<zip MiB * 256> count=<bytes / 4096>
  fw:name=path: the same for a firmware partition (bootloader parts, modem), under firmware/<name>.img and in its own
     table (@FTABLE@): the installer writes those only when the phone's bootloader is older than the zip's
The partition images and the two metadata regions are stored uncompressed (EROFS/ext4 images barely compress, and
stored data can be copied with plain dd), each padded with zeros to its partition size and starting on a 1 MiB
boundary inside the zip (small pad/NNNN filler entries in between), so the installer copies them with
    dd if=<zip> of=<super> bs=1048576 skip=<zip MiB> seek=<super MiB> count=<MiB>
The update-binary gets a table of those numbers (@TABLE@) and the info file (@INFO@). It is written last: recoveries
find META-INF/com/google/android/update-binary through the central directory, so the order of entries does not matter.
Zip64 is used for the big entries (recoveries based on Android 11+ read zip64)."""
import os, struct, sys, zipfile, zlib

MIB = 1 << 20
FILLERS = 0

def add_aligned(z, name, path, size):
    """store `path` padded with zeros to `size` bytes; the data starts on a 1 MiB boundary. Returns the data offset."""
    zip64 = size >= 0xFFFFFFFF - MIB
    hdr = 30 + len(name.encode()) + (20 if zip64 else 0)                # local header + zip64 extra
    pad = (-(z.fp.tell() + hdr)) % MIB
    if pad:     # a small stored filler entry in front moves the data onto the boundary
        global FILLERS
        FILLERS += 1; fname = "pad/%04d" % FILLERS
        fill = pad - 30 - len(fname)
        if fill < 0: fill += MIB
        fi = zipfile.ZipInfo(fname, date_time=(2026, 1, 1, 0, 0, 0)); fi.compress_type = zipfile.ZIP_STORED
        z.writestr(fi, b"\0" * fill)
    off = z.fp.tell()
    zi = zipfile.ZipInfo(name, date_time=(2026, 1, 1, 0, 0, 0))
    zi.compress_type = zipfile.ZIP_STORED; zi.create_system = 3; zi.external_attr = 0o644 << 16
    zi.file_size = size
    left = size
    with z.open(zi, "w", force_zip64=zip64) as w:
        if path != "-":
            with open(path, "rb") as f:
                while True:
                    b = f.read(16 * MIB)
                    if not b: break
                    w.write(b); left -= len(b)
        assert left >= 0, "%s is larger than its partition" % path
        zero = b"\0" * MIB
        while left: n = min(left, MIB); w.write(zero[:n]); left -= n
    # check where the data really starts
    z.fp.seek(off); h = z.fp.read(30); z.fp.seek(0, 2)
    assert h[:4] == b"PK\3\4"
    data = off + 30 + struct.unpack_from("<H", h, 26)[0] + struct.unpack_from("<H", h, 28)[0]
    assert data % MIB == 0, "%s: data at %d is not 1 MiB aligned" % (name, data)
    print("  %-28s %6d MiB at zip offset %d MiB" % (name, size // MIB, data // MIB), flush=True)
    return data

def main():
    out, tmpl, info, meta_a, meta_b, layout = sys.argv[1:7]
    rows = [l.rstrip("\n").split(None, 3) for l in open(layout) if l.strip()]
    if os.path.exists(out): os.remove(out)
    table = []
    with zipfile.ZipFile(out, "w", allowZip64=True) as z:
        for slot, meta in (("a", meta_a), ("b", meta_b)):
            d = add_aligned(z, "super/metadata_%s.img" % slot, meta, os.path.getsize(meta))
            table.append("meta_%s %d 0 %d" % (slot, d // MIB, os.path.getsize(meta) // MIB))
        for name, off, size, img in rows:
            base = name.rsplit("_", 1)[0]
            off, size = int(off), int(size)
            if not size: continue
            assert off % MIB == 0 and size % MIB == 0
            d = add_aligned(z, "super/%s.img" % base, img, size)
            table.append("%s %d %d %d" % (base, d // MIB, off // MIB, size // MIB))
        btable, ftable = [], []
        for a in sys.argv[7:]:
            kind = a.split(":", 1)[0]
            if kind not in ("boot", "fw") or ":" not in a: continue
            name, path = a.split(":", 1)[1].split("=", 1); size = os.path.getsize(path)
            assert size % 4096 == 0, "%s: size not a multiple of 4096" % path
            d = add_aligned(z, "%s/%s.img" % ("boot" if kind == "boot" else "firmware", name), path, size)
            (btable if kind == "boot" else ftable).append("%s %d %d" % (name, d // MIB, size))
        script = open(tmpl).read().replace("@TABLE@", "\n".join(table)).replace("@BTABLE@", "\n".join(btable)) \
            .replace("@FTABLE@", "\n".join(ftable)).replace("@INFO@", open(info).read().strip())
        for name, data, mode in (("META-INF/com/google/android/update-binary", script, 0o755),
                                 ("META-INF/com/google/android/updater-script", "#ColorOS port - see update-binary\n", 0o644),
                                 ("colorport.prop", open(info).read(), 0o644)) + tuple(
                                 (a.split("=", 1)[0], open(a.split("=", 1)[1]).read(), 0o644) for a in sys.argv[7:] if not a.startswith(("boot:", "fw:"))):
            zi = zipfile.ZipInfo(name, date_time=(2026, 1, 1, 0, 0, 0))
            zi.compress_type = zipfile.ZIP_DEFLATED; zi.create_system = 3; zi.external_attr = mode << 16
            z.writestr(zi, data)
    print("zip: %s (%.2f GiB)" % (out, os.path.getsize(out) / 2**30))

if __name__ == "__main__":
    main()
