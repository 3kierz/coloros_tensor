#!/usr/bin/env python3
"""bootimg.py - put a new kernel / dtb into Pixel (GKI, header v4) boot images, the way AnyKernel3 does for the
Sultan kernel (SULTAN17: Image.lz4 -> boot, dtb -> vendor_kernel_boot). No magiskboot needed.

  bootimg.py kernel <boot.img> <Image.lz4> <out.img>          boot header v3/v4: replace the kernel
  bootimg.py dtb <vendor_kernel_boot.img> <dtb> <out.img>     vendor boot header v3/v4: replace the dtb
  bootimg.py info <img>                                       print the layout

The output has the size of the input (the partition size). Everything else (ramdisks, ramdisk table, bootconfig,
header fields) is copied. An AVB footer (and its vbmeta blob) stays where it was, with its now stale hash, as
magiskboot/AnyKernel3 leave it; the flashable zip turns AVB verification off in vbmeta. Layouts follow
source.android.com/docs/core/architecture/bootloader/boot-image-header."""
import struct, sys

def up(x, a): return (x + a - 1) // a * a

def boot_layout(b):
    if b[:8] != b'ANDROID!': sys.exit("not a boot image (no ANDROID! magic)")
    ks, rs, osv, hs = struct.unpack_from('<4I', b, 8)
    ver = struct.unpack_from('<I', b, 40)[0]
    if ver not in (3, 4): sys.exit(f"boot header v{ver}: only v3/v4 (GKI) handled")
    sig = struct.unpack_from('<I', b, 1580)[0] if ver == 4 else 0
    page = 4096
    k0 = page; r0 = k0 + up(ks, page); s0 = r0 + up(rs, page); end = s0 + up(sig, page)
    return dict(ver=ver, page=page, ks=ks, rs=rs, sig=sig, hs=hs, k0=k0, r0=r0, s0=s0, end=end)

def vboot_layout(b):
    if b[:8] != b'VNDRBOOT': sys.exit("not a vendor boot image (no VNDRBOOT magic)")
    ver, page, _, _, rdsz = struct.unpack_from('<5I', b, 8)
    hsz, dtbsz = struct.unpack_from('<II', b, 8 + 20 + 2048 + 4 + 16)
    if ver == 4: tsz, tnum, tesz, bcsz = struct.unpack_from('<4I', b, 2112)
    else: tsz = tnum = tesz = bcsz = 0
    rd0 = up(hsz, page); dtb0 = rd0 + up(rdsz, page); tab0 = dtb0 + up(dtbsz, page); bc0 = tab0 + up(tsz, page)
    end = bc0 + up(bcsz, page)
    return dict(ver=ver, page=page, hsz=hsz, rdsz=rdsz, dtbsz=dtbsz, tsz=tsz, tnum=tnum, bcsz=bcsz,
                rd0=rd0, dtb0=dtb0, tab0=tab0, bc0=bc0, end=end, dtb_off=8 + 20 + 2048 + 4 + 16 + 4)

def finish(img, out, src):
    size = len(src); res = bytearray(size)
    if src[-64:-60] == b'AVBf':
        # AVB footer (last 64 bytes, big endian): 'AVBf', version 2x u32, original_image_size u64 @12,
        # vbmeta_offset u64 @20, vbmeta_size u64 @28. Like magiskboot: the vbmeta blob goes right after the
        # (4 KiB aligned) new data, the footer stays at the end with the new offsets. Unchanged data -> same bytes.
        foot = bytearray(src[-64:])
        osz, vo, vsz = struct.unpack_from('>QQQ', foot, 12)
        if vo + vsz > size - 64: sys.exit("AVB footer points outside the image")
        nvo = max(up(len(out), 4096), vo if len(out) <= osz else 0)
        if nvo + vsz > size - 64: sys.exit(f"new image ({len(out)} bytes) + AVB data do not fit the partition ({size})")
        struct.pack_into('>QQ', foot, 12, max(len(out), osz) if nvo == vo else len(out), nvo)
        res[nvo:nvo + vsz] = src[vo:vo + vsz]; res[-64:] = foot
        if len(out) > nvo: sys.exit("internal: data overlaps AVB blob")
    elif len(out) > size: sys.exit(f"new image ({len(out)} bytes) is larger than the partition ({size})")
    res[:len(out)] = out
    open(img, 'wb').write(res)
    print(f"wrote {img}: {len(out)} bytes used of {size}")

def main():
    if len(sys.argv) < 3: sys.exit(__doc__)
    cmd, src = sys.argv[1], sys.argv[2]
    b = open(src, 'rb').read()
    pad = lambda x, page: x + b'\0' * (up(len(x), page) - len(x))
    if cmd == 'info':
        L = boot_layout(b) if b[:8] == b'ANDROID!' else vboot_layout(b)
        print(L, 'AVB footer' if b[-64:-60] == b'AVBf' else 'no AVB footer'); return
    if len(sys.argv) != 5: sys.exit(__doc__)
    new = open(sys.argv[3], 'rb').read(); out_path = sys.argv[4]
    if cmd == 'kernel':
        L = boot_layout(b)
        if new[:4] != b'\x02\x21\x4c\x18' and new[:2] != b'\x1f\x8b' and new[0x38:0x3c] != b'ARMd':
            sys.exit("the new kernel is not lz4-legacy, gzip or a raw arm64 Image")
        hdr = bytearray(b[:L['hs']]); struct.pack_into('<I', hdr, 8, len(new))
        out = pad(bytes(hdr), L['page']) + pad(new, L['page']) + pad(b[L['r0']:L['r0'] + L['rs']], L['page']) \
            + pad(b[L['s0']:L['s0'] + L['sig']], L['page'])
        if L['sig']: print("note: the boot signature section is kept as it was (not checked with AVB off)")
    elif cmd == 'dtb':
        L = vboot_layout(b)
        if new[:4] != b'\xd0\x0d\xfe\xed': sys.exit("the new dtb has no FDT magic")
        hdr = bytearray(b[:L['hsz']]); struct.pack_into('<I', hdr, L['dtb_off'], len(new))
        P = L['page']
        out = pad(bytes(hdr), P) + pad(b[L['rd0']:L['rd0'] + L['rdsz']], P) + pad(new, P)
        if L['ver'] == 4:
            out += pad(b[L['tab0']:L['tab0'] + L['tsz']], P) + pad(b[L['bc0']:L['bc0'] + L['bcsz']], P)
    else: sys.exit(__doc__)
    finish(out_path, out, b)

if __name__ == '__main__':
    main()
