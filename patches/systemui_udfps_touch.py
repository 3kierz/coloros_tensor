#!/usr/bin/env python3
"""systemui_udfps_touch.py - ColorOS SystemUI on a Pixel: UDFPS touches reach the fingerprint HAL,
and OPPO's fingerprint ring is still shown/hidden.

ColorOS routes IUdfpsOverlayController.showUdfpsOverlay()/hideUdfpsOverlay() to OPPO's own on-screen
fingerprint UI (OplusBiometricAuthControllerEx) whenever UdfpsController.mControl != null (always) and
returns. OPPO's UI never calls FingerprintManager.onPointerDown() (OPPO's HAL reads the touch panel itself);
Pixel's goodix HAL waits for onPointerDown/onUiReady from the stock AOSP UdfpsControllerOverlay.

classes.dex (v19): both methods call OPPO first (ring, icon, hide) and then fall through into the stock AOSP
code (touch window -> onPointerDown/onPointerUp/onUiReady). Same-size rewrite: the OPPO branch becomes
'invoke-virtual {v0[,v5]} OplusBiometricAuthControllerEx.show/hideUdfpsOverlay' + nops; the registers the
AOSP block needs (this, this$0, requestId, reason, callback) are left untouched. (v18 skipped OPPO entirely,
so OPPO's ring never got 'hide' and stayed on screen.)
v19d: OPPO's controller is looked up on every call (DependencyEx -> OplusKeyguardDependencyEx ->
getOplusBiometricAuthController()) instead of the mControl field cached in UdfpsController.<init>, which can
be null / the no-op base class when SystemUI starts before OPPO's controller exists (ring then never shows).
classes3.dex (v19b): OnScreenFingerprintUiMech.setPressedIconTouchable() makes OPPO's
"OnScreenFingerprintPressedIcon" window touchable while the ring is visible; it sits over the sensor and
swallows the touch before the AOSP overlay. 'const/4 v3, 1' -> 'const/4 v3, 0': the window keeps the
FLAG_NOT_TOUCHABLE it is created with, the ring is still drawn.

Accepts the original ColorOS SystemUI.apk or one patched by an earlier version. Same-size in-place edits of
stored dex entries; dex checksum/SHA-1 and zip CRC32s are fixed, the APK signing block is left as is.
usage: systemui_udfps_touch.py SystemUI.apk out.apk      exit 0 = patched, 3 = already patched, 1 = not found
"""
import sys, struct, hashlib, zlib

H = bytes.fromhex
HIDE_HEAD = H("5423e6475430f447")      # iget-object v3,v2,this$0 ; iget-object v0,v3,mControl
HIDE_TAIL_ORIG = H("1a03db5e1a00c3a17120c00b03005422e6475422f4476e109c9e02000e00")
HIDE_V19_TAIL = H("6e109c9e0000") + b"\x00\x00" * 12                 # v19: invoke-virtual {v0} hide ; 12 x nop
SHOW_HEAD = H("5414e6475440f447")      # iget-object v4,v1,this$0 ; iget-object v0,v4,mControl
SHOW_TAIL_ORIG = H("6302e74739021800544202486e1071e202006203ee006e20e28432000a0239020b00130208003225060013020900"
                   "332503000e001a02db5e1b03e3df00007120c00b32005411e6475411f4476e20c69e51000e00")
SHOW_V19_TAIL = H("6e20c69e5000") + b"\x00\x00" * 39                 # v19: invoke-virtual {v0,v5} show(I) ; 39 x nop
IFEQZ = {"hide": (H("38001100"), H("29001100")), "show": (H("38002c00"), H("29002c00"))}
# v19d: mControl is read once in UdfpsController.<init>; if OPPO's controller isn't ready yet it is null/the
# no-op base class and the ring never shows. Look it up on every call instead (same code as <init>):
#   sget-object v0, DependencyEx.sDependency ; const-class vX, OplusKeyguardDependencyEx
#   invoke-virtual {v0,vX} getDependency ; move-result-object v0 ; check-cast v0, OplusKeyguardDependencyEx
#   invoke-virtual {v0} getOplusBiometricAuthController ; move-result-object v0 ; if-eqz v0 -> skip
#   invoke-virtual OPPO show/hide ; (show: iget-object v4,v1,this$0 to restore this$0) ; fall into AOSP code
LOOKUP = lambda r: H("6200e03c") + H("1c%02xc318" % r) + H("6e208e90%02x00" % (r << 4)) + H("0c00") + H("1f00c318") + H("6e1086850000") + H("0c00")
HIDE_NEW = H("5423e647") + LOOKUP(1) + H("38000500") + H("6e109c9e0000")                        # 2+17+2+3 = 21+... units
SHOW_NEW = H("5414e647") + LOOKUP(4) + H("38000500") + H("6e20c69e5000") + H("5414e647")
SHOW_NEW += b"\x00\x00" * ((96 - len(SHOW_NEW)) // 2)
TOUCH_CTX, TOUCH_SUF = H("6e104d0e03000a0339030400"), H("2802120355204a68")
PATCHES = [  # dex entry, name, [accepted old byte strings], new byte string
    (b"classes.dex", "hideUdfpsOverlay: OPPO hide (looked up per call) + AOSP hide",
     [HIDE_HEAD + IFEQZ["hide"][0] + HIDE_TAIL_ORIG, HIDE_HEAD + IFEQZ["hide"][1] + HIDE_TAIL_ORIG,
      HIDE_HEAD + IFEQZ["hide"][0] + HIDE_V19_TAIL], HIDE_NEW),
    (b"classes.dex", "showUdfpsOverlay: OPPO show (looked up per call) + AOSP touch overlay",
     [SHOW_HEAD + IFEQZ["show"][0] + SHOW_TAIL_ORIG, SHOW_HEAD + IFEQZ["show"][1] + SHOW_TAIL_ORIG,
      SHOW_HEAD + IFEQZ["show"][0] + SHOW_V19_TAIL], SHOW_NEW),
    (b"classes3.dex", "OPPO pressed-icon window never touchable",
     [TOUCH_CTX + H("1213") + TOUCH_SUF], TOUCH_CTX + H("1203") + TOUCH_SUF),
]
assert len(HIDE_NEW) == 42 and len(SHOW_NEW) == 96, (len(HIDE_NEW), len(SHOW_NEW))

def entries(apk):
    eocd = apk.rfind(b"PK\x05\x06")
    if eocd < 0: sys.exit("no zip EOCD")
    n_ent, cd_size, cd_off = struct.unpack_from("<HII", apk, eocd + 10)
    p = cd_off; out = {}
    for _ in range(n_ent):
        if apk[p:p+4] != b"PK\x01\x02": sys.exit("bad central directory")
        flags, method = struct.unpack_from("<HH", apk, p + 8)
        csize, usize = struct.unpack_from("<II", apk, p + 20)
        nlen, xlen, clen = struct.unpack_from("<HHH", apk, p + 28)
        lho = struct.unpack_from("<I", apk, p + 42)[0]
        out[bytes(apk[p+46:p+46+nlen])] = (p, flags, method, csize, usize, lho)
        p += 46 + nlen + xlen + clen
    return out

def main(src, dst):
    apk = bytearray(open(src, "rb").read())
    ents = entries(apk); done = 0
    for name in dict.fromkeys(e for e, *_ in PATCHES):
        if name not in ents: sys.exit(f"{name.decode()} not in APK")
        p, flags, method, csize, usize, lho = ents[name]
        if method != 0 or csize != usize: sys.exit(f"{name.decode()} is compressed - cannot patch in place")
        lnlen, lxlen = struct.unpack_from("<HH", apk, lho + 26)
        data = lho + 30 + lnlen + lxlen
        dex = bytearray(apk[data:data+usize])
        if dex[:4] != b"dex\n": sys.exit(f"{name.decode()} has no dex header")
        changed = False
        for ent, what, olds, new in PATCHES:
            if ent != name: continue
            if dex.count(new) == 1: continue
            hits = [o for o in olds if dex.count(o) == 1]
            if len(hits) != 1:
                print(f"pattern for {what} not found - different ColorOS SystemUI build?"); sys.exit(1)
            i = dex.find(hits[0]); assert len(hits[0]) == len(new)
            dex[i:i+len(new)] = new; changed = True; done += 1
            print(f"  patched {what} ({name.decode()}+0x{i:x})")
        if not changed: continue
        assert len(dex) == usize
        dex[12:32] = hashlib.sha1(dex[32:]).digest()
        dex[8:12] = struct.pack("<I", zlib.adler32(bytes(dex[12:])) & 0xffffffff)
        crc = zlib.crc32(dex) & 0xffffffff
        apk[data:data+usize] = dex
        struct.pack_into("<I", apk, lho + 14, crc)
        struct.pack_into("<I", apk, p + 16, crc)
        if flags & 8:
            q = data + usize
            struct.pack_into("<I", apk, q + 4 if apk[q:q+4] == b"PK\x07\x08" else q, crc)
    if done == 0: sys.exit(3)
    open(dst, "wb").write(apk)

if __name__ == "__main__":
    if len(sys.argv) != 3: sys.exit(__doc__)
    main(sys.argv[1], sys.argv[2])
