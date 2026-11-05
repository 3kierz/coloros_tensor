#!/usr/bin/env python3
"""dexpatch.py - same-size, in-place byte patches of dex code inside ColorOS jars/APKs (v20).

usage: dexpatch.py <set> <in.apk|jar> <out> [option=value ...]
       exit 0 = patched, 3 = already patched, 1 = pattern not found (different ColorOS build?)
       option revert=1 puts the original bytes back (exit 3 = nothing to revert)

Every patch names the exact original bytes (whole instructions, unique in the dex) and their replacement
of the same length. The dex SHA-1/Adler-32 and the zip CRC-32s are fixed; the zip layout and the APK
signing block are left untouched (system apps on a read-only partition are not re-verified).
Only stored (uncompressed) dex entries can be patched - ColorOS stores all of them.

Sets
  batterystats services.jar      v13 random restarts (battery stats modem NPE), see batterystats() below
  charger     oplus-services.jar  v13 false charging warnings, see charger() below
  brightness  oplus-services.jar  DisplayManagerServiceExtImpl.onSystemReady() hands OPPO's brightness engine
              SensorManager.getDefaultSensor(5) = the Pixel's raw under-display TMD3719 light sensor, which
              reads ~2.6 lux in a lit room (Google corrects it in the sensor hub) -> screen goes dim and every
              slider drag is rejected ("drag is abnormal(DragOpt)"). Ask for the corrected
              com.google.sensor.auto_brightness sensor instead (option sensor_type=<number>, 131088 on the
              Pixel 8). Room for the 3-unit 'const' comes from two redundant reloads of mContext (v1 still
              holds it), so the method keeps its size. No try blocks in this method.
  battery     Settings.apk  DeviceInfoUtils.getBatteryCapacity(): only "confidential" builds read
              ro.product.batterycapacity, others read PowerProfile (AOSP default 1000 mAh with no OPPO
              power_profile). Always use the property (fix_boot.sh sets it per device).
  fpring      SystemUI.apk  BaseFpControl.isFpClientStop() is true when OplusFingerprintManager
              .getAuthRegisteredResult() == -1, and that is always -1 on a Pixel (OPPO's provider ext has no
              current client: "current client is null.") -> OplusBiometricAuthController.showUdfpsOverlay(4)
              returns before fpIconShow() -> OPPO's ring/icon window is never created ("fpIcon is null").
              Return false ("client running").
"""
import hashlib, re, struct, sys, zlib

H = bytes.fromhex
ANY4 = None   # marks 4 wildcard bytes inside an "accepted old" pattern

def pat(*parts):
    """regex (bytes) from hex strings / ANY4 wildcards"""
    return re.compile(b"".join(b"(?s:.{4})" if p is ANY4 else re.escape(H(p) if isinstance(p, str) else p)
                               for p in parts))

BRIGHT_HEAD = "22006b155421554a7020fa9a10006300464a380007002200e11f7010c9de0000"   # 0x00-0x0f, unchanged
BRIGHT_MID = ("22008913"        # new-instance v0, OplusDisplayFeatureUpdateHelper
              "7020698b1000"    # invoke-direct {v0, v1} <init>(Context)         (v1 still = mContext)
              "5420624a"        # iget-object v0, v2, mMultiDisplayRefreshRateManager
              "7220806f1000"    # invoke-interface {v0, v1} init(Context)
              "5420634a"        # iget-object v0, v2, mOplusBrightnessAmbientAdapter
              "1401")           # const v1, <sensor type>
BRIGHT_TAIL = ("6e20e4041300"   # invoke-virtual {v3, v1} getDefaultSensor(I)
               "0c01"           # move-result-object v1
               "6e3038813001"   # invoke-virtual {v0, v3, v1} setSensorManager(SensorManager, Sensor)
               "0e0000000000")  # return-void ; nop ; nop

# each patch: (dex entry, description, original bytes, [other accepted patched forms], new bytes)
def brightness(opt):
    t = int(opt.get("sensor_type", "131088"))
    orig = H(BRIGHT_HEAD + "220089135421554a7020698b10005420624a5421554a7220806f10005420634a"
                           "12516e20e40413000c016e30388130010e00")
    other = pat(BRIGHT_HEAD, BRIGHT_MID, ANY4, BRIGHT_TAIL)          # patched before for another device
    new = H(BRIGHT_HEAD + BRIGHT_MID) + struct.pack("<i", t) + H(BRIGHT_TAIL)
    assert len(orig) == len(new) == 82
    return [("classes.dex", "OPPO auto-brightness uses sensor type %d instead of TYPE_LIGHT" % t, orig, [other], new)]

def battery(opt):
    orig = H("7100e7cf00000a00380017001b02ad48010071101eb20200")
    new = H("7100e7cf00000a00000000001b02ad48010071101eb20200")        # if-eqz v0 -> 2 x nop
    return [("classes.dex", "About phone battery capacity from ro.product.batterycapacity", orig, [], new)]

def fpring(opt):
    pre = "12f05422d8666e10950502000a0228091a02c5201a0184b87120cef41200010233020400"
    orig = H(pre + "1212280212020f02")
    new = H(pre + "1202280212020f02")                                  # const/4 v2, 1 -> const/4 v2, 0
    return [("classes3.dex", "fingerprint ring: isFpClientStop() = false", orig, [], new)]

def batterystats(opt):   # v13 fix, was a full replacement classes3.dex (services_classes3.dex)
    # MobileRadioPowerStatsCollector.collectModemActivityInfo walks stateStats by index but reads entries
    # with SparseArray.get(i) (a key lookup) -> null with the Pixel modem's per-RAT report -> NPE -> system
    # restart. invoke-virtual SparseArray.get(I) (method 0x18e9) -> SparseArray.valueAt(I) (0x18f8).
    orig = H("35811c006e20e91819000c08")
    new = H("35811c006e20f81819000c08")
    return [("classes3.dex", "battery stats modem crash (SparseArray.get -> valueAt)", orig, [], new)]

def charger(opt):        # v13 fix, was a full replacement classes.dex (oplus-services_classes.dex)
    # OplusBatteryServiceFeature.getPsyBatteryNotify() returns -1 without OPPO's ICharger HAL; ColorOS reads
    # the code as warning bits -> every warning (over-voltage, "not charging"). Return 0 instead.
    orig = H("390009001a00c7fa7120e90c010012f00f0012f05452a206721098e4")
    new = H("390009001a00c7fa7120e90c010012000f0012f05452a206721098e4")   # const/4 v0, -1 -> 0
    return [("classes.dex", "charger notify code -1 -> 0 without OPPO charger HAL", orig, [], new)]

SETS = {"brightness": brightness, "battery": battery, "fpring": fpring, "batterystats": batterystats, "charger": charger}

def entries(apk):
    eocd = apk.rfind(b"PK\x05\x06")
    if eocd < 0: sys.exit("no zip EOCD")
    n_ent, cd_size, cd_off = struct.unpack_from("<HII", apk, eocd + 10)
    p = cd_off; out = {}
    for _ in range(n_ent):
        if apk[p:p + 4] != b"PK\x01\x02": sys.exit("bad central directory")
        flags, method = struct.unpack_from("<HH", apk, p + 8)
        csize, usize = struct.unpack_from("<II", apk, p + 20)
        nlen, xlen, clen = struct.unpack_from("<HHH", apk, p + 28)
        lho = struct.unpack_from("<I", apk, p + 42)[0]
        out[bytes(apk[p + 46:p + 46 + nlen])] = (p, flags, method, csize, usize, lho)
        p += 46 + nlen + xlen + clen
    return out

def main():
    if len(sys.argv) < 4 or sys.argv[1] not in SETS: sys.exit(__doc__)
    opt = dict(a.split("=", 1) for a in sys.argv[4:])
    revert = opt.get("revert") == "1"
    patches = []
    for ent, what, orig, others, new in SETS[sys.argv[1]](opt):
        if revert:   # any patched form -> original
            patches.append((ent, "revert: " + what, [re.compile(re.escape(new))] + others, orig))
        else:
            patches.append((ent, what, [re.compile(re.escape(orig))] + others, new))
    apk = bytearray(open(sys.argv[2], "rb").read())
    ents = entries(apk); done = 0
    for name in dict.fromkeys(e.encode() for e, *_ in patches):
        if name not in ents: print(f"  {name.decode()} not in {sys.argv[2]}"); sys.exit(1)
        p, flags, method, csize, usize, lho = ents[name]
        if method != 0 or csize != usize: print(f"  {name.decode()} is compressed - cannot patch in place"); sys.exit(1)
        lnlen, lxlen = struct.unpack_from("<HH", apk, lho + 26)
        data = lho + 30 + lnlen + lxlen
        dex = bytearray(apk[data:data + usize])
        if dex[:4] != b"dex\n": sys.exit(f"{name.decode()} has no dex header")
        changed = False
        for ent, what, olds, new in patches:
            if ent.encode() != name: continue
            if dex.count(new) == 1: print(f"  already: {what}"); continue
            hits = [m for o in olds for m in [list(o.finditer(dex))] if len(m) == 1]
            if len(hits) != 1:
                print(f"  pattern for '{what}' not found - different ColorOS build?"); sys.exit(1)
            m = hits[0][0]; i = m.start(); assert m.end() - i == len(new)
            dex[i:i + len(new)] = new; changed = True; done += 1
            print(f"  patched {what} ({name.decode()}+0x{i:x})")
        if not changed: continue
        dex[12:32] = hashlib.sha1(dex[32:]).digest()
        dex[8:12] = struct.pack("<I", zlib.adler32(bytes(dex[12:])) & 0xffffffff)
        crc = zlib.crc32(dex) & 0xffffffff
        apk[data:data + usize] = dex
        struct.pack_into("<I", apk, lho + 14, crc)
        struct.pack_into("<I", apk, p + 16, crc)
        if flags & 8:
            q = data + usize
            struct.pack_into("<I", apk, q + 4 if apk[q:q + 4] == b"PK\x07\x08" else q, crc)
    if done == 0: sys.exit(3)
    open(sys.argv[3], "wb").write(apk)

if __name__ == "__main__":
    main()
