#!/usr/bin/env python3
"""lpsuper.py - read and write Android dynamic-partition (liblp) super metadata, no AOSP lpmake needed.

  lpsuper.py dump <super_empty.img | super.img>
      print geometry, block device, groups and partitions
  lpsuper.py make <template super_empty.img> <slot a|b> <out_meta.img> name=image [name=image ...]
      write the metadata region of a super image (everything before the first partition, normally 1 MiB) that holds
      the given partitions for one slot, using the size, groups, alignment and flags of the template (the device's own
      super_empty.img). Each partition gets one linear extent, 1 MiB aligned, in the order given. A layout file
      <out_meta.img>.layout is written next to it: "name offset_bytes size_bytes image" per line, where offset is the
      byte position in the super block device. Flashing = metadata region at 0 + each image at its offset.
      Partition sizes are rounded up to the alignment (1 MiB); the flasher pads each image with zeros to that size.
      An image of "-" makes an empty (0-byte) partition.
Format: system/core/fs_mgr/liblp/include/liblp/metadata_format.h (header 10.0 / 10.2)."""
import hashlib, os, struct, sys

GEO_MAGIC, HDR_MAGIC = 0x616C4467, 0x414C5030
RESERVED, GEO_SIZE, SECTOR = 4096, 4096, 512
ATTR_READONLY = 1

def parse(path, slot=0):
    """path: a super image / the first MiB of a super block device (metadata copy `slot` is read), or an lpmake
    super_empty.img (geometry at 0, one metadata copy after it)."""
    f = open(path, "rb")
    g = f.read(GEO_SIZE)
    if struct.unpack_from("<I", g)[0] == GEO_MAGIC: base = GEO_SIZE; slot = 0            # super_empty.img
    else:
        f.seek(RESERVED); g = f.read(GEO_SIZE); base = None
    magic, ssize = struct.unpack_from("<II", g)
    assert magic == GEO_MAGIC, "no liblp geometry (sparse image? convert with simg2img first)"
    max_size, slots, lbs = struct.unpack_from("<III", g, 40)
    if base is None: base = RESERVED + 2 * GEO_SIZE + slot * max_size
    f.seek(base); m = f.read(max_size)
    magic, major, minor, hsize = struct.unpack_from("<IHHI", m)
    assert magic == HDR_MAGIC
    tsize = struct.unpack_from("<I", m, 44)[0]
    desc = [struct.unpack_from("<III", m, 80 + 12 * i) for i in range(4)]
    flags = struct.unpack_from("<I", m, 128)[0] if hsize >= 132 else 0
    t = m[hsize:hsize + tsize]
    # checksums (liblp rejects metadata whose sha256 values do not match)
    gz = bytearray(g[:ssize]); gz[8:40] = b"\0" * 32
    assert hashlib.sha256(gz).digest() == g[8:40], "geometry checksum mismatch"
    hz = bytearray(m[:hsize]); hz[12:44] = b"\0" * 32
    assert hashlib.sha256(hz).digest() == m[12:44], "header checksum mismatch"
    assert hashlib.sha256(t).digest() == m[48:80], "tables checksum mismatch"
    def table(i, fmt):
        off, n, es = desc[i]
        return [struct.unpack_from(fmt, t, off + k * es) for k in range(n)]
    parts = table(0, "<36sIIII"); exts = table(1, "<QIQI"); groups = table(2, "<36sIQ"); bdevs = table(3, "<QII Q36sI".replace(" ", ""))
    s = lambda b: b.rstrip(b"\0").decode()
    return dict(max_size=max_size, slots=slots, lbs=lbs, major=major, minor=minor, hsize=hsize, flags=flags,
                parts=[(s(p[0]), p[1], p[2], p[3], p[4]) for p in parts], exts=exts,
                groups=[(s(g[0]), g[1], g[2]) for g in groups],
                bdevs=[(b[0], b[1], b[2], b[3], s(b[4]), b[5]) for b in bdevs])

def dump(path):
    d = parse(path)
    print("geometry: metadata_max_size %d, slots %d, logical_block_size %d; header %d.%d (%d bytes), flags 0x%x"
          % (d["max_size"], d["slots"], d["lbs"], d["major"], d["minor"], d["hsize"], d["flags"]))
    for b in d["bdevs"]:
        print("block device %s: size %d (%.2f GiB), first_logical_sector %d, alignment %d, alignment_offset %d, flags 0x%x"
              % (b[4], b[3], b[3] / 2**30, b[0], b[1], b[2], b[5]))
    for g in d["groups"]:
        print("group %-36s flags 0x%x max_size %d (%.2f GiB)" % (g[0], g[1], g[2], g[2] / 2**30))
    for p in d["parts"]:
        sec = sum(d["exts"][p[2] + i][0] for i in range(p[3]))
        print("partition %-24s attrs 0x%x group %s size %d" % (p[0], p[1], d["groups"][p[4]][0], sec * SECTOR))
    return d

def make(template, slot, out, specs):
    d = parse(template, "ab".index(slot))
    bdev = d["bdevs"][0]
    size, first_sec, align = bdev[3], bdev[0], bdev[1] or 1048576
    # 1 MiB at least: the flashable zip copies whole MiB (dd bs=1M); the Pixel 8 super says 512 KiB, a divisor of it
    align = 1048576 if 1048576 % align == 0 else (1048576 + align - 1) // align * align
    # groups: all of the template's groups (default, <name>_a, <name>_b); the partitions go into the one for this slot
    groups = d["groups"]
    gi = [i for i, g in enumerate(groups) if g[0].endswith("_" + slot)]
    assert gi, "template has no group for slot %s: %s" % (slot, [g[0] for g in groups])
    gi = gi[0]; gname = [groups[gi]]
    gmax = groups[gi][2] or size
    parts, exts, layout = [], [], []
    pos = first_sec * SECTOR
    for spec in specs:
        name, img = spec.split("=", 1)
        n = 0 if img == "-" else os.path.getsize(img)
        n = (n + align - 1) // align * align
        pos = (pos + align - 1) // align * align
        if n:
            exts.append((n // SECTOR, 0, pos // SECTOR, 0))
            parts.append((name + "_" + slot, ATTR_READONLY, len(exts) - 1, 1, gi))
        else:
            parts.append((name + "_" + slot, ATTR_READONLY, len(exts), 0, gi))
        layout.append((name + "_" + slot, pos, n, img))
        pos += n
    used = sum(l[2] for l in layout)
    assert pos <= size, "partitions need %d bytes, super is %d (%.0f MiB short)" % (pos, size, (pos - size) / 2**20)
    assert used <= gmax, "partitions need %d bytes, group %s allows %d" % (used, gname[0][0], gmax)
    b = lambda s, n: s.encode().ljust(n, b"\0")
    tp = b"".join(struct.pack("<36sIIII", b(p[0], 36), *p[1:]) for p in parts)
    te = b"".join(struct.pack("<QIQI", *e) for e in exts)
    tg = b"".join(struct.pack("<36sIQ", b(g[0], 36), g[1], g[2]) for g in groups)
    tb = struct.pack("<QIIQ36sI", bdev[0], bdev[1], bdev[2], bdev[3], b(bdev[4], 36), bdev[5])
    tables = tp + te + tg + tb
    offs = [0, len(tp), len(tp) + len(te), len(tp) + len(te) + len(tg)]
    hsize = 256 if d["minor"] >= 2 else 128
    def header(cks):
        h = struct.pack("<IHHI32sI32s", HDR_MAGIC, 10, d["minor"], hsize, cks, len(tables), hashlib.sha256(tables).digest())
        h += struct.pack("<III", offs[0], len(parts), 52) + struct.pack("<III", offs[1], len(exts), 24)
        h += struct.pack("<III", offs[2], len(groups), 48) + struct.pack("<III", offs[3], 1, 64)
        if hsize == 256: h += struct.pack("<I", d["flags"]) + b"\0" * 124
        return h
    hdr = header(hashlib.sha256(header(b"\0" * 32)).digest())
    meta = (hdr + tables).ljust(d["max_size"], b"\0")
    assert len(hdr + tables) <= d["max_size"]
    def geo(cks):
        return struct.pack("<II32sIII", GEO_MAGIC, 52, cks, d["max_size"], d["slots"], d["lbs"])
    g = geo(hashlib.sha256(geo(b"\0" * 32)).digest()).ljust(GEO_SIZE, b"\0")
    region = b"\0" * RESERVED + g + g + meta * d["slots"] + meta * d["slots"]   # primary + backup copies
    assert len(region) <= first_sec * SECTOR, "metadata does not fit before the first logical sector"
    region = region.ljust(first_sec * SECTOR, b"\0")
    open(out, "wb").write(region)
    with open(out + ".layout", "w") as f:
        for l in layout: f.write("%s %d %d %s\n" % l)
    print("super metadata for slot %s: %s (%d bytes); %d of %d MiB used, %d MiB free"
          % (slot, out, len(region), pos // 2**20, size // 2**20, (size - pos) // 2**20))
    for l in layout: print("  %-20s at %12d  %6d MiB  %s" % (l[0], l[1], l[2] // 2**20, l[3]))
    return layout

if __name__ == "__main__":
    if len(sys.argv) >= 3 and sys.argv[1] == "dump": dump(sys.argv[2])
    elif len(sys.argv) >= 6 and sys.argv[1] == "make": make(sys.argv[2], sys.argv[3], sys.argv[4], sys.argv[5:])
    else: sys.exit(__doc__)
