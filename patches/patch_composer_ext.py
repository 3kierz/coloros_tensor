#!/usr/bin/env python3
# patch_composer_ext.py <libcomposer_ext.so> [<out>]
# ColorOS's surfaceflinger looks for MediaTek's display extension (vendor.mediatek.hardware.composer_ext) every
# time the screen turns on: ComposerExt::ClientImpl::Init retries tryGetService() up to count+1 = 21 times with
# usleep(100000) -> ~2.1 s blocked in setPowerMode -> the Pixel's screen wakes ~2.4 s after the power key.
# The service never exists on a Pixel, so: one attempt, no sleep (HIDL and AIDL variants).
# Checks every original instruction first; exit 3 = already patched, exit 2 = unknown file.
import hashlib, struct, sys
src = sys.argv[1]; dst = sys.argv[2] if len(sys.argv) > 2 else src
b = bytearray(open(src, 'rb').read())
MOVZ_W0_0, NOP = 0x52800000, 0xD503201F
PATCHES = [  # vaddr == file offset in this library (checked below via PT_LOAD)
    (0x189ec, 0x1100067c, 0x5280003C, 'HIDL Init: add w28,w19,#1 -> mov w28,#1 (one attempt)'),
    (0x18a28, 0x5290d400, MOVZ_W0_0,  'HIDL Init: usleep(100000) -> usleep(0)'),
    (0x18a2c, 0x72a00020, NOP,        ''),
    (0x26744, 0x11000696, 0x52800036, 'AIDL Init: add w22,w20,#1 -> mov w22,#1 (one attempt)'),
    (0x269e0, 0x5290d400, MOVZ_W0_0,  'AIDL Init: usleep(100000) -> usleep(0)'),
    (0x269e4, 0x72a00020, NOP,        ''),
    (0x26a8c, 0x5290d400, MOVZ_W0_0,  'AIDL Init: usleep(100000) -> usleep(0)'),
    (0x26a90, 0x72a00020, NOP,        ''),
    (0x26b78, 0x5290d400, MOVZ_W0_0,  'AIDL Init: usleep(100000) -> usleep(0)'),
    (0x26b7c, 0x72a00020, NOP,        ''),
]
# vaddr -> file offset via the executable PT_LOAD
assert b[:4] == b'\x7fELF' and b[4] == 2, 'not a 64-bit ELF'
phoff = struct.unpack_from('<Q', b, 0x20)[0]; phnum = struct.unpack_from('<H', b, 0x38)[0]
def off(va):
    for i in range(phnum):
        p = phoff + 56 * i
        typ, flags, o, v, _, fsz = struct.unpack_from('<IIQQQQ', b, p)
        if typ == 1 and v <= va < v + fsz: return o + (va - v)
    raise SystemExit('vaddr 0x%x not mapped' % va)
cur = [struct.unpack_from('<I', b, off(va))[0] for va, _, _, _ in PATCHES]
if all(c == new for c, (_, _, new, _) in zip(cur, PATCHES)):
    print('ALREADY_PATCHED'); sys.exit(3)
for c, (va, old, new, _) in zip(cur, PATCHES):
    if c != old:
        print('MISMATCH at 0x%x: 0x%08x (expected 0x%08x) - different libcomposer_ext.so' % (va, c, old)); sys.exit(2)
for va, old, new, why in PATCHES:
    struct.pack_into('<I', b, off(va), new)
    if why: print('  0x%x  %s' % (va, why))
open(dst, 'wb').write(b)
print('OK sha256 %s' % hashlib.sha256(b).hexdigest())
