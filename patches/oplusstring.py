#!/usr/bin/env python3
"""oplusstring.py - let OPPO's libOplusStringJNI.so find its decoder on a Pixel.
usage: oplusstring.py <libOplusStringJNI.so> <out>

The Camera Unit SDK decrypts OPPO's camera configs (oplus_camera_config, oplus_camera_algo_switch_config, ...)
through libOplusStringJNI.so, which loads the real decoder libOplusSecurity.so with android_load_sphal_library(),
i.e. from the vendor/odm partitions - the Pixel's ("load library failed"). android_load_sphal_library(name, flag)
and dlopen(name, flag) take the same arguments: the import is renamed to dlopen (dynstr, same slot, NUL-padded)
and its symbol version set to libdl's (as dlsym's). dlopen then searches the caller's linker namespace, the
product class loader namespace, where fix_boot.sh puts libOplusSecurity.so (from the Find X9's odm)."""
import struct, sys

d = bytearray(open(sys.argv[1], "rb").read())
if d[:4] != b"\x7fELF" or d[4] != 2: sys.exit("not a 64-bit ELF")
shoff, = struct.unpack_from("<Q", d, 0x28); shentsize, shnum, shstrndx = struct.unpack_from("<HHH", d, 0x3a)
secs = [struct.unpack_from("<IIQQQQIIQQ", d, shoff + i * shentsize) for i in range(shnum)]
names_off = secs[shstrndx][4]
def sname(s): o = names_off + s[0]; return bytes(d[o:d.index(b"\0", o)])
sec = {sname(s): s for s in secs}
dynsym, dynstr, versym = sec[b".dynsym"], sec[b".dynstr"], sec[b".gnu.version"]
old, new = b"android_load_sphal_library", b"dlopen"
done = False
for i in range(dynsym[5] // 24):
    st_name, = struct.unpack_from("<I", d, dynsym[4] + i * 24)
    o = dynstr[4] + st_name; nm = bytes(d[o:d.index(b"\0", o)])
    if nm == new and done is False:
        # already patched?
        pass
    if nm != old: continue
    d[o:o + len(old)] = new + b"\0" * (len(old) - len(new))
    # version index of dlsym (libdl LIBC)
    vs = None
    for j in range(dynsym[5] // 24):
        n2, = struct.unpack_from("<I", d, dynsym[4] + j * 24); o2 = dynstr[4] + n2
        if bytes(d[o2:d.index(b"\0", o2)]) == b"dlsym": vs, = struct.unpack_from("<H", d, versym[4] + j * 2)
    if vs is None: sys.exit("dlsym not found")
    struct.pack_into("<H", d, versym[4] + i * 2, vs); done = True
    print(f"  libOplusStringJNI.so: android_load_sphal_library -> dlopen (symbol {i}, version {vs})")
if not done:
    if b"android_load_sphal_library" not in d: print("  libOplusStringJNI.so: already patched"); sys.exit(3)
    sys.exit("import not found")
open(sys.argv[2], "wb").write(d)
