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
  panoaod     SystemUI.apk  v41 panoramic ("ambient") AOD: SmoothTransitionController asks OPPO's absent display
              panel HAL for feature 217 and hides panoramic AOD without it. Answer 217 with option value=<bits>
              (default 12: panoramic + all day), see panoaod() below.
  camroot     OplusCamera.apk  v41 algorithm data root /odm -> /etc/camera/ (Find X9 filters in /system), camroot()
  camsdkroot  camera unit SDK  v41 model root /odm -> /etc/camera (Find X9 filters for the Meishe engine)
  cameis      camera unit SDK  v41 video stabilization by the Pixel's EIS, see cameis() below
  blurtint    oplus-framework.jar  v42 no dark blue-grey tint over ColorOS's blur surfaces, blurtint()
  colormode   oplus-services.jar  v42 screen colour modes -> Pixel colour modes (no Find X9 vendor mode 301), colormode()
  udfpsbouncer SystemUI.apk  v42 fingerprint works on the bouncer (UDFPS touch overlay keeps handling touches)
  esimlimit   TeleService.apk  v42 "Add eSIM" not refused at 2 profiles (ColorOS CN limit), esimlimit()
  island      SystemUIPlugin.apk  v42 Dynamic Island capsule fitted to the Pixel 8 hole (teozazaa's patch), island()
  mtkims      mediatek-ims-common.jar  v41 VoLTE: ColorOS's MtkImsManager refuses to work without MediaTek's own
              IMS service (removed in v40), so telephony never enabled VoLTE in Shannon IMS. See mtkims() below.
"""
import hashlib, re, struct, sys, zlib

H = bytes.fromhex
ANY4 = None   # marks 4 wildcard bytes inside an "accepted old" pattern

class Bulk:
    """patch every match of a regex (bytes) - for call-site rewrites; no revert"""
    def __init__(self, rx, repl, done_rx): self.rx, self.repl, self.done_rx = re.compile(rx, re.S), repl, re.compile(done_rx, re.S)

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

def mtkims(opt):         # v41, mediatek-ims-common.jar classes.dex MtkImsManager (the ImsManager ColorOS uses)
    # VoLTE: ColorOS's ImsManager is MediaTek's MtkImsManager. Its getOrThrowExceptionIfServiceUnavailable() also
    # demands MediaTek's own IMS binder (IMtkImsService "mtkIms", from com.mediatek.ims, removed in v40 because it is
    # useless on the Shannon modem). Without it every ImsManager call throws "MtkImsService is unavailable" (106):
    # ImsPhoneCallTracker.startListeningForCalls() fails, telephony never enables MMTEL capabilities in Shannon IMS,
    # and Shannon never registers (Capability History empty, APN_IMS feature tag 0). Android's own paths only need
    # the MmTelFeature connection (Shannon). So: no MediaTek service is required, and every MediaTek-only use of it
    # takes the path MediaTek itself takes when its service has nothing to offer.
    I = lambda reg, this: "54%d%d7000" % (this, reg)          # iget-object vReg, vThis, mMtkImsService (byte = this<<4 | reg)
    THROW = "6e107d01%02x00"                                  # invoke-virtual {vThis} getOrThrowExceptionIfServiceUnavailable
    n = lambda units: "0000" * units
    P = []
    def p(what, orig, new):
        assert len(H(orig)) == len(H(new)), what; P.append(("classes.dex", what, H(orig), [], H(new)))
    # getOrThrowExceptionIfServiceUnavailable: if-eqz (no MediaTek service) -> goto return-object v0 (the connection)
    p("getOrThrow: MediaTek IMS service not required", "702064012400" + I(2, 4) + "38020300" + "2809",
      "702064012400" + I(2, 4) + "280b" + n(1) + "2809")
    # isServiceAvailable(): Android's answer (super), not 'MediaTek service bound'
    p("isServiceAvailable = ImsManager.isServiceAvailable()",
      I(1, 3) + "1212" "39010500" "702064012300" + I(1, 3) + "38010300" "2802" "1202",
      "6f106e000300" "0a02" "280a" + n(9))
    # createCallSession(profile) / createCallSession(II): return Shannon's session (MediaTek only wraps it)
    p("createCallSession(profile) returns the ImsService session",
      "7020ac011500" + I(1, 5) + "52527400" "6e1044000000", "7020ac011500" "1100" + n(1) + "52527400" "6e1044000000")
    p("createCallSession(II) returns the ImsService session",
      "7020ac012600" + I(2, 6) + "52637400" "6e1044000100", "7020ac012600" "1101" + n(1) + "52637400" "6e1044000100")
    # takeCall(): incoming call -> 'mtkSession is null, invoke original AOSP's takeCall()'
    p("takeCall uses ImsManager.takeCall", I(3, 7) + "52747400" "7230f4004302", "280a" + n(1) + "52747400" "7230f4004302")
    # MediaTek-only calls with nothing to talk to: return (as getPendingMtkCallSession: no session)
    p("fallBackAospMTFlow: no-op", THROW % 4 + I(0, 4) + "52417400" "7220ee001000",
      THROW % 4 + "0e00" + n(1) + "52417400" "7220ee001000")
    p("setMTRedirect: no-op", THROW % 4 + I(0, 4) + "52417400" "7230fa001005",
      THROW % 4 + "0e00" + n(1) + "52417400" "7230fa001005")
    p("hangupAllCall: no-op", THROW % 4 + I(0, 4) + "7220f6005000", THROW % 4 + "0e00" + n(1) + "7220f6005000")
    p("setSipHeader: no-op", THROW % 4 + I(0, 4) + "52417400" "7240fb001065",
      THROW % 4 + "0e00" + n(1) + "52417400" "7240fb001065")
    p("setCallIndication(String...): no-op", THROW % 9 + I(1, 9) + "12f8", THROW % 9 + "0e00" + n(1) + "12f8")
    p("setCallIndication(Intent...): no-op", "54b37000" "01c4" "01e9" "01fa" "7808f8000300",
      "0e00" + n(1) + "01c4" "01e9" "01fa" "7808f8000300")
    p("setImsPreCallInfo: no-op", THROW % 8 + I(1, 8) + "52827400", THROW % 8 + "0e00" + n(1) + "52827400")
    p("getPendingMtkCallSession = null", THROW % 4 + I(0, 4) + "52417400" "7230f4001005",
      THROW % 4 + "1200" "1100" "52417400" "7230f4001005")
    # MediaTek config / UT objects: 'service returned null' path (ImsException, as before v41)
    p("getConfigInterfaceEx: MediaTek config unavailable", I(1, 4) + "52427400" "7220ef002100" "0c01" "38010c00",
      "1201" "2807" + n(6) + "38010c00")
    # Call settings (UT/XCAP): MediaTek's MtkImsUt needs its service and threw ImsException(801) out of
    # ImsPhoneCallTracker.startListeningForCalls() (-> stopListeningForCalls). Return null: the tracker skips a null
    # UT interface. (ColorOS's ImsManager has no getSupplementaryServiceConfiguration to fall back to - an
    # invoke-super crashed com.android.phone with NoSuchMethodError - and this dex has no createOrGet... reference.)
    p("getSupplementaryServiceConfiguration = null (no MediaTek UT)",
      "54507100" "38000a00" "54507100" "6e10d5000000", "1200" "1100" "38000a00" "54507100" "6e10d5000000")
    return P

def cameis(opt):         # v41, com.oplus.camera.unit.sdk.jar classes.dex VideoMode.updateStageParameterBuilder()
    # Video stabilization on the Pixel: OPPO's EIS runs in its image processor (APS), which the port does not have,
    # so the Find X9 EIS keys are left out. The SDK sets Android's CONTROL_VIDEO_STABILIZATION_MODE only when
    # com.oplus.feature.video.super.eis.only.wide.support is on: ON (v10) for OPPO's "super_stabilization", OFF (v13)
    # otherwise - and the Pixel's record template is OFF too. Ask the Pixel HAL for its EIS (ON) in both other cases.
    S = "62023e00"                                   # sget-object v2, CONTROL_VIDEO_STABILIZATION_MODE
    return [("classes.dex", "video: Pixel EIS on (CONTROL_VIDEO_STABILIZATION_MODE = ON)",
             H(S + "6e30c778210a" "280c" + S + "6e30c778210d" "2806" + S + "6e30c778210d"), [],
             H(S + "6e30c778210a" "280c" + S + "6e30c778210a" "2806" + S + "6e30c778210a"))]

def camsdkroot(opt):     # v41, com.oplus.camera.unit.sdk.jar classes.dex ApsUtils.getModelJsonDirectory()
    # The camera SDK's filter engine (Meishe) and filter lists read <model root>/etc/camera/{meishe_lut,filters_lut,
    # filters_res}/; the model root is the camera APS model APEX if mounted, else "/odm" (the Pixel's). Use the existing
    # string "/etc/camera" -> /system/etc/camera/etc/camera/..., the same isolated folder as OPPO Camera (camroot).
    return [("classes.dex", "camera SDK model root /odm -> /etc/camera (Find X9 filters in /system)",
             H("1a01f1077020c18b10006e10cc8b00000a01380107006e10c78b00000c001100" "1a000008" "1100"), [],
             H("1a01f1077020c18b10006e10cc8b00000a01380107006e10c78b00000c001100" "1a00f307" "1100"))]

def camroot(opt):        # v41, OplusCamera.apk classes30.dex ModelStorage.getAlgoModelPartitionRoot()
    # OPPO Camera finds its algorithm data (filter LUTs, film looks, ...) under a partition root: the camera APS
    # APEXes if mounted, else "/odm" - on a Pixel the Pixel's own odm, so every Find X9 filter is missing. Use the
    # existing string "/etc/camera/" instead: root + "/etc/camera/filters_lut/" -> /system/etc/camera/etc/camera/...,
    # an isolated folder that holds only what fix_boot.sh copies there from the Find X9 odm.
    return [("classes30.dex", "algorithm data root /odm -> /etc/camera/ (Find X9 filters in /system)",
             H("1a01e305" "69019a00" "1a014e4b"), [], H("1a01e005" "69019a00" "1a014e4b"))]

def panoaod(opt):        # v41, SystemUI.apk classes3.dex SmoothTransitionController.getDisplayPanelFeature(I[I)
    # Panoramic ("ambient") AOD: initSmoothTransitionState() asks OPPO's display panel HAL
    # (vendor.oplus.hardware.displaypanelfeature, absent on a Pixel) for feature 217 and only offers panoramic AOD
    # when bit 4 (panoramic) is set; bit 8 = all day, bit 2 = smooth transition, bit 1 clear = doze with display off.
    # No HAL -> "displayPanelFeature is null or empty!" -> oplus_keyguard_panoramic_aod_support=0, option hidden.
    # For id 217 return {value} without asking the HAL (default 12 = panoramic + all day, smooth transition off,
    # doze as now); other ids (initPwmPulseSupport) keep the HIDL path at 000c.
    v = int(opt.get("value", "12"))
    assert 0 <= v < 0x8000
    orig = H("6200d957" "6e1022b20000" "0c00" "38000600" "723036fd3004" "1104" "711050c50300")
    new = H("1300d900"           # const/16 v0, 217
            "33030a00"           # if-ne v3, v0, -> 000c (HIDL path, as before)
            "1203"               # const/4 v3, 0
            "1300") + struct.pack("<H", v) + H(   # const/16 v0, value
            "4b000403"           # aput v0, v4, v3
            "1104"               # return-object v4
            "00000000"           # nop ; nop
            "711050c50300")      # invoke-static getDisplayPanelFeatureHidl (unchanged)
    assert len(orig) == len(new)
    other = pat("1300d90033030a001203", ANY4, "4b000403110400000000711050c50300")   # another value= earlier
    return [("classes3.dex", "panel feature 217 = %d (panoramic AOD offered)" % v, orig, [other], new)]

def cpuname(opt):        # v21, Settings.apk classes2.dex OplusDeviceInfoUtils.getCpuInfo(Context)
    # name = getCpuName() (= ro.product.cpuinfo); if OPPO's processor table has no entry for it and the SoC is
    # not Qualcomm/MediaTek, the About card shows getNumCores() instead - which only knows 1/2/4/8 cores, so a
    # 9-core Tensor G3 is "single-core". Show the name: 'invoke isBasedOnQcom' -> move-object v2, v1 ; goto end.
    pre = "7110ec0302000a0338032000"                     # isEmpty(table name) ; if-eqz -> 004c
    orig = H(pre + "7110d82e0500")                        # invoke-static isBasedOnQcom(ctx)
    new = H(pre + "0712281d0000")                         # move-object v2, v1 ; goto 004c ; nop
    return [("classes2.dex", "About phone processor shows ro.product.cpuinfo", orig, [], new)]

def tapwake_fw(opt):     # v21, framework.jar classes2.dex SensorManager.getDefaultSensor(int)
    # getDefaultSensor(type) returns a wake-up sensor only for a fixed list of types; for any other type it
    # skips wake-up sensors. The Pixel tap sensor (com.google.sensor.single_touch) is wake-up only. OPPO added
    # its own wake-up types to the list (0x1FA26xx, OPPO sensor hub only); 33171026 becomes the tap sensor type.
    t = int(opt.get("sensor_type", "131083"))
    pre, post = "14023d26fa0132263a001403", "3236350014034c000100"
    orig = H(pre + "5226fa01" + post)
    new = H(pre) + struct.pack("<i", t) + H(post)
    return [("classes2.dex", "getDefaultSensor(%d) returns the wake-up tap sensor" % t, orig, [pat(pre, ANY4, post)], new)]

def tapwake(opt):        # v21, services.jar classes3.dex WakeGestureListener.<init>
    # PhoneWindowManager wakes the screen when WakeGestureListener's one-shot wake-up sensor fires (setting
    # wake_gesture_enabled). It asks for TYPE_WAKE_GESTURE (23), which no Pixel has; OPPO's own screen-off
    # tap needs OPPO touch firmware. Ask for the Pixel's proximity-gated tap sensor instead (one-shot,
    # wake-up). 'iget-object v0, mSensorManager' is redundant (v0 still holds it) -> room for 'const'.
    t = int(opt.get("sensor_type", "131083"))
    pre, post = "5b201b275b241727", "00006e205d0a10000c005b201a27"
    orig = H(pre + "54201b2713011700" + "6e205d0a10000c005b201a27")
    new = H(pre + "1401") + struct.pack("<i", t) + H(post)
    assert len(orig) == len(new)
    # v22: the v21 capture showed the sensor found but mWakeGestureEnabledSetting=false although the secure
    # setting read 1 (ColorOS keeps that key away from PhoneWindowManager). PhoneWindowManager's settings
    # read + observer use 'double_tap_to_wake' (ColorOS's double-tap-to-wake switch, string 0xd93a) instead.
    k_old, k_new = "1b%sb17b0100", "1b%s3ad90000"
    return [("classes3.dex", "wake gesture = Pixel tap sensor (type %d)" % t, orig, [pat(pre + "1401", ANY4, post)], new),
            ("classes3.dex", "wake gesture setting read from double_tap_to_wake",
             H(k_old % "00" + "71404c150278"), [], H(k_new % "00" + "71404c150278")),
            ("classes3.dex", "wake gesture setting observer on double_tap_to_wake",
             H(k_old % "01" + "71104e150100"), [], H(k_new % "01" + "71104e150100"))]

def torch(opt):          # v21, SystemUI.apk classes7.dex FlashlightControllerImpl$$ExternalSyntheticLambda1.run (case 0)
    # ColorOS's flashlight slider has 4 levels and setLevel() passes them straight to
    # CameraManager.turnOnTorchWithStrengthLevel(). The Pixel's torch scale is 1..45 (default 21), so the
    # light turned on at the default and then dropped to 4/45 (~10 mA): dim, with a bright-dim flicker.
    # The log call before it becomes: level = min(level * 11 + 1, max)  -> 12, 23, 34, 45.
    mx = int(opt.get("torch_max", "45")); k = max(1, (mx - 1) // 4)
    pre, post = "1d00", "540309ab540408ab"
    orig = H(pre + "1a03767a1a04d4171a05adf971305ffa4305" + post)
    new = H(pre + "da0b0b%02x" % k + "d80b0b01" + "1303") + struct.pack("<H", mx) + H("373b0300" + "013b" + post)
    assert len(orig) == len(new)
    return [("classes7.dex", "flashlight levels scaled to the Pixel torch (max %d)" % mx, orig, [], new)]

def torchlevel(opt):     # v22, SystemUI.apk: the slider path (the v21 'torch' set only covers turn-on)
    # FlashlightControllerImpl$$ExternalSyntheticLambda1.run case 1 (setLevel): OPPO maps its slider levels
    # 1..4 to torch strengths only when mStrengthMaxLevel > 4, but nothing ever sets that field (stays 0), so
    # the raw level 1..4 reached the Pixel torch (scale 1..45): 10 mA at level 4 -> dim + flicker after the
    # torch came on at the Pixel default. Forward: strength = min(level * k + 1, max)  (k = (max-1)/4).
    # FlashlightControllerImpl$2.onTorchStrengthLevelChanged: the strength the camera reports back went
    # straight into mFlashlightLevel (slider). Reverse: level = max(1, (strength + k - 2) / k).
    mx = int(opt.get("torch_max", "45")); k = max(1, (mx - 1) // 4)
    fo = H("6e1080fc0500" "0a05" "1246" "37652500" "322b2200" "1265" "1227" "327b1c00" "13081000" "1239"
           "329b1500" "130a1a00" "326b0f00" "325b0b00" "328b0700" "32ab0300" "280e" "016b" "280c" "019b"
           "280a" "017b" "2808" "01ab" "2806" "018b" "2804" "015b" "2802" "012b" "6e30ad05430b")
    fn = (H("da0b0b%02x" % k + "d80b0b01" + "1305") + struct.pack("<H", mx) + H("375b0300" "015b"))
    fn = fn + b"\x00\x00" * ((len(fo) - 6 - len(fn)) // 2) + H("6e30ad05430b")
    ro = H("6204f198" "6e10bde30400" "710087e20000" "0a04" "5433ba76" "38040800"
           "dd040507" "7120e5b44300" "0e00" "7120e5b45300")
    rn = H("5433ba76" "d80405%02x" % (k - 2) + "db0404%02x" % k + "3c040300" "1214" "7120e5b44300" "0e00")
    rn = rn + b"\x00\x00" * ((len(ro) - len(rn)) // 2)
    assert len(fo) == len(fn) and len(ro) == len(rn), (len(fo), len(fn), len(ro), len(rn))
    return [("classes7.dex", "flashlight slider levels scaled to the Pixel torch (max %d)" % mx, fo, [], fn),
            ("classes2.dex", "flashlight slider follows the Pixel torch strength", ro, [], rn)]

def lhbm(opt):           # v21, SystemUI.apk classes4.dex KeyguardFeatureOption lambda (isLocalHBM)
    # isLocalHBM = OPPO display-panel HAL feature 211 has bit 16. That HAL is absent on a Pixel (-1), so OPPO
    # treats the panel as one without local HBM and puts its black "OnScreenFingerprintDimLayer" over the
    # screen while the fingerprint UI is up (half-dim lock screen at power-on, dim screen during enrolment).
    # The Pixel panel has local HBM (the fingerprint HAL turns it on itself: LhbmOn=1). Boolean.valueOf(v4)
    # -> valueOf(v6) (v6 = true).
    pre = "6e10d4e107000a07332703002806dd070710380703000164711009ea"
    orig = H(pre + "0400" + "0c071107")
    new = H(pre + "0600" + "0c071107")
    return [("classes4.dex", "OPPO treats the Pixel panel as local-HBM (no fingerprint dim layer)", orig, [], new)]

def enrollprogress(opt): # v21, Settings.apk classes11.dex FingerprintEnrollProcessor.onEnrollProgress(I)
    # OPPO's enrolment animation has 20 steps and rejects remaining > 20 ("remaining invalid") - the Pixel
    # sensor counts 38, 36, ... 0, so no progress was ever shown. The debug-log preamble becomes
    # 'remaining /= 2' (19 .. 0); the log tag register (v1) the rejection path uses is kept.
    orig = H("2200cd067010b91b00001b01c93a00006e20c01b10006e20bd1b30006e10c21b00000c00"
             "1a01ec087120cf1a0100" + "702088153200")
    new = H("db030302" + "1a01ec08") + b"\x00\x00" * 19 + H("702088153200")
    assert len(orig) == len(new), (len(orig), len(new))
    # v24: OPPO's total step count comes from OPPO's fingerprint service ("startEnrollment total 0" on a Pixel),
    # so every update had remain >= total and counted as a finger offset, never as progress. The fallback
    # 'steps = first remaining + 1' only ran for steps == -1: if-ne v0, -1 -> if-gtz v0 (runs for steps <= 0).
    so = H("5220c4fc" "12f1" "33100600" "d8000301" "5920c4fc")
    sn = H("5220c4fc" "12f1" "3c000600" "d8000301" "5920c4fc")
    return [("classes11.dex", "fingerprint enrolment progress (Pixel remaining / 2)", orig, [], new),
            ("classes11.dex", "fingerprint enrolment total from the first count", so, [], sn)]

def faceprev(opt):       # v22, Settings.apk classes11.dex FaceEnrollNewActivity.addSurfaceView()
    # The OPPO enrolment preview SurfaceView takes its buffer size from the layout (840x840 px on the Pixel 8).
    # The Pixel front camera has no 840x840 output ("None of the available stream configurations matched
    # stream: format: 4, width: 840" -> -10009 -> face HAL abort). Google's own enrolment uses 1080x1080,
    # which the camera offers. The debug log after addCallback becomes holder.setFixedSize(1080, 1080),
    # as OPPO's FaceEnrollOldActivity does for its 3D-face path (v0 = holder, v1 free).
    orig = H("72206a021000" "1a00c508" "1a010b20" "7120cf1a1000")
    new = H("72206a021000" "13013804" "72306c021001" "0000" "0000")
    assert len(orig) == len(new)
    return [("classes11.dex", "face enrolment preview 1080x1080 (camera-supported size)", orig, [], new)]

def singleface(opt):     # v23, Settings.apk classes.dex MultiFaceUtil.isSupportMultipleFaces()
    # The Pixel face HAL keeps one face per user: enrolling a "backup face" aborts it ("Check failed:
    # !IsEnrolled()" -> "failed to add face data"). In multi-face mode "clear all face data" first sends OPPO's
    # DeleteAllMultipleFace command (OPPO face HAL) and never reached FaceManager.remove(). Report no multi-face
    # support: the backup-face option goes away and clearing uses plain FaceManager.remove().
    orig = H("71000fcf0000" "0a00" "1201" "39000300" "0f01" "7100fdc50000")
    new = H("1201" "0f01" "0000" "0a00" "1201" "39000300" "0f01" "7100fdc50000")
    # v24: "clear face data" goes through FaceUtils.deleteMainUserFaces(), which only removes faces listed in
    # OPPO's study-space face records (StudyFaceUtils.isFidExistInMain). Faces enrolled on the Pixel HAL have no
    # record ("records is empty"), so nothing was removed. Every face belongs to the main user here.
    fo = H("1200" "712028c60200" "0c02" "7210e9d50200")
    fn = H("1210" "0f00" "0000" "0000" "0c02" "7210e9d50200")
    return [("classes.dex", "single face (Pixel face HAL keeps one face)", orig, [], new),
            ("classes.dex", "face removal: every face belongs to the main user", fo, [], fn),
            # v25: in single-face mode Settings still offers OPPO's "alternate face" (backup face) when
            # FaceUtils.isSupportAlternateFace() is true; the Pixel HAL rejects a second face -> "failed to save data".
            ("classes.dex", "no backup (alternate) face", H("7100cdd00000" "0a00" "0f00"), [], H("1200" "0000" "0000" "0000" "0f00"))]

def camconfig(opt):      # v23, com.oplus.camera.unit.sdk.jar ApsUtils.getConfigJsonDirectory()
    # OPPO Camera's Camera Unit SDK refuses to start ("checkAuthenticationPermission, config file not exist")
    # without <dir>/etc/camera/config/camera_unit_config, <dir> = /apex/com.oplus.camera.aps or /odm. On a
    # Pixel /odm is the Pixel's. fix_boot.sh copies the Find X9 odm camera config to /system/etc/camera/config;
    # the fallback '/odm' becomes '/' (string 0x7ec) -> "//etc/camera/config/..." = /system/etc/camera/config.
    pre = "1a01ef07" "7020c18b1000" "6e10cc8b0000" "0a01" "38010700" "6e10c78b0000" "0c00" "1100"
    return [("classes.dex", "OPPO camera SDK config read from /system/etc/camera/config",
             H(pre + "1a000008" "1100"), [], H(pre + "1a00ec07" "1100")),
            # v27 stage 2: CameraCharacteristicsHelper.initialize() takes each camera's role from the HAL tag
            # com.oplus.supported.cameraid.type (int[0]); without it the id is -1 ("cameraIdType is not configure",
            # "get CameraIdType failed"). OPPO's ids 0 = rear_main and 1 = front_main match the Pixel camera ids
            # "0" (rear) and "1" (front), so the role id becomes Integer.parseInt(cameraId).
            ("classes.dex", "OPPO camera roles from the Pixel camera ids (0 = rear_main, 1 = front_main)",
             # v28: the Pixel shows OPPO Camera six ids (0-5); 4 and 5 map to no role (null type -> app NPE in
             # its camera-type loop) and 2/3 are not a wide/front-wide camera. Only ids 0 and 1 get a role:
             # 'const/4 v11, -1' -> 1 and the "configured?" test 'if-le v10, v11' -> 'if-gt v10, v11'.
             H("1f0ac20f" "12fb" "380a0500" "440a0a03" "2802" "01ba" "620cc979" "6e200a81c800" "0c0c" "1f0cc20f" "37ba5e00"),
             [pat("1f0ac20f" "12fb" "71107d8c0700" "0a0a" "0000" "0000" "620cc979" "6e200a81c800" "0c0c" "1f0cc20f" "37ba5e00")],
             H("1f0ac20f" "121b" "71107d8c0700" "0a0a" "0000" "0000" "620cc979" "6e200a81c800" "0c0c" "1f0cc20f" "36ba5e00")),
            # v32: the SDK sends its log through OPPO's APS logger (libalog.so, which only exists on the Find X9's
            # odm) once libAPSClient-alog-jni.so loads -> every CameraUnit line vanished. ALog.isEnable() = false
            # puts them back in logcat.
            # (v32 tried BaseMode.isPreviewProcessByAps=false / isReuseAppSurface=true to bypass APS; OPPO Camera then
            # passes no preview surface at all - photo preview is drawn only by APS - so it was dropped again. Pattern
            # kept in camconfig_apsbypass() for reverting jars patched by that test.)
            ("classes.dex", "OPPO camera SDK logs to logcat (APS logger absent)",
             H("3b6610030e00000001000000000000006e5c320003000000" "6300d444" "0f00"), [],
             H("3b6610030e00000001000000000000006e5c320003000000" "1200" "0000" "0f00")),
            # v33: APS mode comes from oplus_camera_algo_switch_config, which is encrypted and fails to parse here ->
            # NoneApsImpl (draws no preview). AlgoSwitchConfig.getApsMode() = 1 (FullApsImpl -> APSClient natives,
            # implemented by the port's own libAPSClient-jni.so, native/apsclient/apsclient.c).
            ("classes.dex", "OPPO camera APS mode 1 (port's APS replacement)",
             H("0100000000000000d4c4300003000000" "6000e651" "0f00"), [],
             H("0100000000000000d4c4300003000000" "1210" "0000" "0f00")),
            # v33: the APS preview adapter drops every frame unless FullApsImpl.isApsPreviewInit(); preview init needs
            # the (encrypted, unreadable) preview config. The port's APS replacement needs no init -> true.
            ("classes.dex", "OPPO camera APS preview counts as initialised",
             H("0100010000000000541f320003000000" "55009a51" "0f00"), [],
             H("0100010000000000541f320003000000" "1210" "0000" "0f00")),
            # v34: OPPO Camera draws the APS preview result buffers itself (native PreviewShow) only for APS version
            # >= 3; with version 2 (the default when the encrypted algo switch config fails to parse) it waits for APS
            # to render into its SurfaceTexture -> black preview. AlgoSwitchConfig.getApsVersion() = 3.
            ("classes.dex", "OPPO camera APS version 3 (app draws the preview buffers)",
             H("0100000000000000feb7300003000000" "6000e751" "0f00"), [],
             H("0100000000000000feb7300003000000" "1230" "0000" "0f00")),
            # v35: switching modes, Camera2Impl.closeOldSession() calls CameraCaptureSession.close(), which makes the
            # framework reconfigure the device with no streams; ColorOS's cameraserver passes the empty configuration
            # to the Pixel HAL, and the HAL crashes in BuildPipelines ("configuration has: 0" cameras, SIGSEGV) ->
            # OPPO Camera crashes. Skip the close(): the next createCaptureSession() replaces the session anyway, and
            # closing the camera device ends it.
            ("classes.dex", "OPPO camera: no empty stream configuration on mode switch",
             H("54721c78" "38020700" "6e10d6000200" "5b711c78"), [],
             H("54721c78" "38020700" "0000" "0000" "0000" "5b711c78")),
            # v35: ApsAdapterImpl.init() marks the APS capture algorithms as "initialising" (module 3) until APS
            # reports them ready; the port's APS replacement has nothing to initialise and never reports. While the
            # flag is set every preview result loses its decision ("aps capture algo is initing, reset mDecisionResult")
            # and OPPO Camera refuses to shoot ("capture, decisionResult is null"). Never set it.
            ("classes.dex", "OPPO camera: APS capture algorithms ready at once",
             H("1230" "5241874b" "1212" "33100700" "5430574a"), [],
             H("1230" "5241874b" "1212" "2807" "0000" "5430574a")),
            # v36: ...and the flag starts out true (ApsAdapterImpl constructor: new AtomicBoolean(true)) -> false
            ("classes.dex", "OPPO camera: APS capture algorithms not initialising from the start",
             H("22018e0f" "1212" "7020408f2100" "5b31574a"), [],
             H("22018e0f" "1202" "7020408f2100" "5b31574a")),
            # v36: AlgoSwitchConfig.getSupportApsPreview() reads the raw config fields (version 2 / mode 0 here), not
            # the patched getters -> false: the session gets mbNeedPreviewMetadata=false, preview capture results never
            # reach APS, the app gets no preview decision and cannot shoot ("capture, decisionResult is null"). -> true
            ("classes.dex", "OPPO camera: APS preview supported (preview metadata to APS)",
             H("6000e751" "1231" "34100a00" "6000e651" "1212" "32200600" "33100300" "2802" "1202" "0f02"), [],
             H("1212" "0f02" "0000" "0000" "0000" "0000" "0000" "0000" "0000" "0000" "0000" "0000" "0000" "0000" "0000")),
            # v36: BaseMode.checkMemoryState() ends in checkRuntimeState(), which compares the capture's memory need
            # with APS's runtime memory info; the port's APS replacement has none (getRuntimeInfo -> null) ->
            # "MEMORY_NOT_ENOUGH" (CF_MEMORY_IS_NOT_ENOUGH) on every shot. Always enough.
            ("classes.dex", "OPPO camera: capture memory check passes (no APS memory budget)",
             H("70203683cb00" "0a06" "6e203583cb00"), [],
             H("1210" "0f00" "0000" "0a06" "6e203583cb00")),
            # v36: with the debug log on (persist.sys.assert.panic=true, set by the port) onCaptureCompleted's log
            # line reads OPPO's upscale tags, which the Pixel HAL lacks -> IllegalArgumentException "Could not find tag
            # for key 'com.oplus.upscale.input.size'" -> OPPO Camera crashes on every shot. Log only the timestamp.
            ("classes.dex", "OPPO camera: capture log without OPPO-only upscale tags",
             H("1a016400" "6e20078d1000" "62019149"), [],
             H("2828" "0000" "6e20078d1000" "62019149")),
            # v36: in general, OplusCaptureResultImpl.get(key) throws for every OPPO vendor tag the Pixel HAL does not
            # know (IllegalArgumentException "Could not find tag for key ..." - next one: com.oplus.aps.sat.snapshot.
            # sensors.mask) and OPPO Camera crashes. Route it through Util.getCaptureResultValue(result, key), which
            # wraps CaptureResult.get() in a try block (method 0x5c27) -> unknown tags read as null.
            ("classes.dex", "OPPO camera: unknown OPPO result tags read as null",
             H("54336e75" "6e2005014300" "0c03" "1103"), [],
             H("54336e75" "7120275c4300" "0c03" "1103"))]

def camresult(opt):      # v36, com.oplus.camera.unit.sdk.jar classes.dex
    # OPPO's camera SDK reads OPPO vendor result tags with plain CaptureResult.get() / TotalCaptureResult.get(),
    # which throw IllegalArgumentException ("Could not find tag for key 'com.oplus...'") for every tag the Pixel HAL
    # does not define -> OPPO Camera crashes when taking a picture (ApsCaptureResult, ApsTotalResult, ...).
    # Rewrite every such call (invoke-virtual {result, key}, methods 0x0105 CaptureResult.get and 0x0118
    # TotalCaptureResult.get) to invoke-static Util.getCaptureResultValue(result, key) (0x5c27), which wraps the
    # get in a try block -> unknown tags read as null. The call inside Util.getCaptureResultValue itself (preceded
    # by "if-nez v2 / goto") is left alone. No revert.
    rx = rb"(?<!\x39\x02\x03\x00\x28\x06)\x6e\x20(?:\x05\x01|\x18\x01)(.)\x00"
    return [("classes.dex", "OPPO camera: OPPO result tags missing on the Pixel read as null (all call sites)",
             Bulk(rx, lambda m: b"\x71\x20\x27\x5c" + m.group(1) + b"\x00", rb"\x71\x20\x27\x5c.\x00"), [], None)]

def camuw(opt):          # v38/v39, OplusCamera.apk (my_product): 0.6x ultra-wide on the Pixel's logical rear camera
    # The Pixel's logical rear camera "0" takes zoom ratios 0.549 .. 8 and switches to its ultra-wide sensor by itself
    # below 1, so OPPO Camera only has to treat it as one camera with a 0.6 minimum zoom.
    # 1) classes.dex bb/h1.w(cb/b) = minimum zoom of the rear camera: OPPO returns 0.6 only for its ultra-wide / SAT
    #    configurations, 1.0 otherwise. Last 'return v1' (1.0) -> 'return v2' (v2 = 0.6, set before the branches).
    #    v38 used OPPO's "none SAT ultra-wide" mode instead (BaseMode.D7 check passed): that mode is a separate camera
    #    for OPPO - every 1x <-> 0.6x step rebuilt the capture session behind a blur, and the slider stopped at 1.0.
    # 2) classes12.dex hl/h.g(F)F = ZoomMode.getRealZoomRatio(): outside SAT / special lens modes the app sends
    #    CONTROL_ZOOM_RATIO 1.0 for anything that is not 1.x (0.6 -> 1.0), because on the Find X9 another physical
    #    camera takes over. Send the UI value: 'if-eqz v0 (mZoomConfigure.m()), -> 0015' -> nop, then 'return v8'.
    return [("classes.dex", "OPPO Camera rear minimum zoom 0.6 (Pixel ultra-wide)",
             H("1504f042" "5250a815" "2d040400" "39040500" "5254ae15" "0f04" "0f01"), [],
             H("1504f042" "5250a815" "2d040400" "39040500" "5254ae15" "0f04" "0f02")),
            # v39: ... and the zoom buttons animate: the new code is 'return new dz(-ui, false).get()' (patches/
            #    zoomease_dex.py adds class dz as an extra classesN.dex; see 5). dz returns the UI value, except for a
            #    tapped zoom button: then it animates from the last zoom over 300 ms. The original code after the
            #    18 new units is left in place, unreachable.
            ("classes12.dex", "OPPO Camera sends the selected zoom as the zoom ratio (0.6x = Pixel ultra-wide), animated after a zoom button tap",
             H("5470fee9" "1a011823" "39000800" "1a07d250" "71201e007100" "0f08" "5470fee9" "6e1027080000" "0a00" "38000300" "0f08"), [],
             H("7f80"            # neg-float v0, v8
               "1201"            # const/4 v1, 0
               "22024905"        # new-instance v2, d1 (= dz after 5)
               "7030b5100201"    # invoke-direct {v2, v0, v1}, d1.<init>(FZ)V
               "7210e3350200"    # invoke-interface {v2}, Supplier.get()
               "0c02"            # move-result-object v2
               "1f02e20c"        # check-cast v2, Float
               "6e10e6330200"    # invoke-virtual {v2}, Float.floatValue()
               "0a00" "0f00"     # move-result v0; return v0
               "38000300" "0f08")),
            # 3) classes12.dex ZoomUIManager.onZoomClick (r2.Y): a click on the ultra-wide point (0.6) only sets the
            #    "wide angle" flag (hl/c.m = TRUE) and returns; the zoom changes in that flag's listener, i.e. only when
            #    the flag changes (0.6 -> 1x -> 0.6 did nothing the second time). Go on to changeZoom() like every
            #    other point: 'goto/16 -> 027f' -> 'goto/16 -> 0275' (r2.n(F,F)).
            # 4) classes12.dex ZoomPresenter.a3() (il/g0) = minimum zoom of the current camera: with
            #    com.oplus.feature.high.definition.support it asks the camera info (bb/h1.w(), patch 1), but falls back
            #    to 1.0 when that is not ready yet - a race at start-up (live test: one launch in a few came up with
            #    1x/2 only). Fallback 0.598 (const/high16 0x3f19, shown as 0.6) instead of 1.0. The feature switch itself
            #    is read too early on some launches as well (log: mCameraMinZoomValue 1.0), so always take the camera
            #    info path: 'if-nez v0 (high.definition.support), -> 0027' -> 'goto -> 0027'.
            ("classes12.dex", "OPPO Camera minimum zoom from the camera info on every launch (0.6 fallback)",
             H("1a00f833" "7110190b0000" "0a00" "1501803f" "39001f00"), [],
             H("1a00f833" "7110190b0000" "0a00" "1501193f" "281f0000")),
            # 6) classes12.dex BaseMode.D7(): cb/b.m ("none SAT" ultra-wide: a separate camera for OPPO) is also
            #    set when Tc() && com.oplus.feature.ultra.wide.angle.support - Tc() differs between launches, so in
            #    some launches OPPO's ultra-wide mode came back (slider stops at 1x: ZoomUIManager.y0 sets the minimum to
            #    1.0, blur + session rebuild at 0.6). Always false: 'move v1, v4 (true)' -> 'move v1, v3 (false)'.
            ("classes12.dex", "OPPO Camera never switches to its separate ultra-wide camera mode",
             H("1a018434" "7130160b4103" "0a01" "38010400" "0141" "2802" "0131" "5c01d102"), [],
             H("1a018434" "7130160b4103" "0a01" "38010400" "0131" "2802" "0131" "5c01d102")),
            ("classes12.dex", "OPPO Camera 0.6x zoom point changes the zoom every time",
             H("62023aeb" "6e406f0b1082" "29008200" "54a0b5cd" "5500d102"), [],
             H("62023aeb" "6e406f0b1082" "29007800" "54a0b5cd" "5500d102")),
            # 5) classes12.dex string "Lcom/oplus/camera/feature/zoom/ui/d1;" -> ".../dz;" (same length, still sorted
            #    between ".../c1;" and ".../e0;"; d1 is defined in classes24.dex, classes12 only creates it in
            #    ZoomUIManager.onZoomClick as a log Supplier). classes12's d1 references now load dz from the extra dex.
            ("classes12.dex", "OPPO Camera zoom button taps reach the zoom animation (d1 -> dz)",
             H("25") + b"Lcom/oplus/camera/feature/zoom/ui/d1;\0", [],
             H("25") + b"Lcom/oplus/camera/feature/zoom/ui/dz;\0")]

def camxpan(opt):        # v40, OplusCamera.apk (my_product): XPAN mode preview on the Pixel
    # classes12.dex gm/z3 (XPAN mode) <clinit>: the preview size J2 is a constant 1920x864, which the Pixel's rear
    # camera has not (HAL "The stream is not available ... 1920x864", session fails). Use 1920x960 (2:1, offered
    # by the Pixel): 'const/16 v2, 0x360' -> 'const/16 v2, 0x3c0'.
    return [("classes12.dex", "OPPO Camera XPAN preview 1920x960 (a size the Pixel supports)",
             H("22002701" "13018007" "13026003" "703065041002" "690069e9"), [],
             H("22002701" "13018007" "1302c003" "703065041002" "690069e9"))]

def _dp(d):                # Res_value TYPE_DIMENSION data -> dp (complex unit 1)
    return (d >> 8) * [1.0, 1 / 128, 1 / 32768, 1 / 8388608][(d >> 4) & 3]

def _dpdata(v):           # dp -> TYPE_DIMENSION data, radix 16p7 (1/128 dp steps)
    return (round(v * 128) << 8) | (1 << 4) | 1

def camzoombar(opt):      # v39, OplusCamera.apk resources.arsc dimen/zoom_arc_seekbar_focus_circle_center_y
    # The zoom bar (0.6 / 1x / 2) is drawn this far below the top of its container (portrait: container from
    # y 1207 on the Pixel 8, bar at 86.7dp = y 1435, the 4:3 preview ends at y 1728). Lower it by 60dp
    # (opt dp=...) in every screen configuration. Entry = ResTable_entry {size 8, flags 0, key} + Res_value
    # {size 8, 0, TYPE_DIMENSION 5, data}; key 15868 is the dimen's name in this resources.arsc.
    add = float(opt.get("dp", "60"))
    head = struct.pack("<HHI", 8, 0, 15868) + struct.pack("<HBB", 8, 0, 5)
    orig = [0x2b599921, 0x00005501, 0x2d199921, 0x2883d721, 0x1cd99921, 0x00003e01, 0x1e83d721]
    rx = re.escape(head) + b"(" + b"|".join(re.escape(struct.pack("<I", v)) for v in orig) + b")"
    def repl(m):
        d = struct.unpack("<I", m.group(1))[0]
        return head + struct.pack("<I", _dpdata(_dp(d) + add))
    return [("resources.arsc", "OPPO Camera zoom bar %gdp lower" % add,
             Bulk(rx, repl, re.escape(head + struct.pack("<I", _dpdata(86.7 + add)))), [], None)]

def luxthrottle(opt):    # v24, services.jar classes2.dex DisplayDeviceConfig.loadLuxThrottling()
    # The Pixel display config limits brightness below 1000 lux to 0.3437892 (Android's 0..1 float scale).
    # ColorOS feeds its brightness clamper OPPO's 0..8191 integer scale, so the cap clamped auto-brightness
    # (3767) to the minimum (222): "brtRange=[0.0, 0.3437892]", screen stuck dim in any light. Skip the
    # <luxThrottling> entry (if-eqz -> goto): the map stays empty, as on phones without one.
    pre = "740117" "6d1400" "0c01"
    return [("classes2.dex", "no Pixel lux-throttling cap (float cap on OPPO's integer brightness)",
             H(pre + "38013d01" "7401146d1400"), [], H(pre + "29003d01" "7401146d1400"))]

def rtxstate(opt):       # v25, oplus-services.jar classes.dex OplusBatteryServiceFeature.getWirelessTXEnable()
    # ColorOS shows reverse wireless charging (status bar, battery UI) from getWirelessTXEnable(), which asks
    # OPPO's charger HAL ("charging" / "enable" / "disable"); without it: "wirelessEnable is null". Read the
    # property wireless_reverse_chg_type instead (existing string 0x1d500), which colorport_rtx.sh sets.
    orig = H("70100f120500" "0a00" "1a01289c" "39000900" "1a00c7fa" "7120e90c0100" "1200" "1100" "1200"
             "5452a206" "7210a7e40200" "0c02" "0720" "2818")
    new = (H("1b0000d50100" "71100a090000" "0c00" "1a01289c" "2826") + b"\x00\x00" * 14)
    assert len(orig) == len(new), (len(orig), len(new))
    return [("classes.dex", "reverse wireless charging state from wireless_reverse_chg_type", orig, [], new)]

def blurtint(opt):        # v42, oplus-framework.jar classes.dex ViewSeamlessSpringConfigFactory.<clinit>()
    # BLUR_BLEND_COLOR = {0.1098, 0.149, 0.2039, 0.3}: RGB 28/38/52 at 30% blended over ColorOS's blur
    # surfaces. On the Pixel 8 it shows as a dark blue tint on the home screen, lock screen and the Style
    # page in Settings. Zero it (fully transparent), as teozazaa's "Pixel 8 ColorOS 17 Native Engine" module
    # does (the patched jar is byte-identical to his). fill-array-data payload: ident 0x0300, width 4, size 4.
    return [("classes.dex", "blur blend colour (28,38,52 @ 30%) -> transparent",
             H("0003" "0400" "04000000" "e1e0e03d" "9998183e" "d1d0503e" "9a99993e"), [],
             H("0003" "0400" "04000000" + "00" * 16))]

def colormode(opt):       # v42, oplus-services.jar classes.dex OplusFeatureColorMode.<clinit>() (QCOM colour-mode table)
    # ColorOS maps its screen colour modes Vivid (10), Natural (11) and Pro (12) to the Find X9 vendor modes
    # 301/303/307 and passes them to ColorDisplayService -> persist.sys.sf.native_mode + SurfaceFlinger. The
    # Pixel HWC only knows NATIVE/SRGB/DISPLAY_P3 with the standard intents, so SurfaceFlinger logs
    # "map unknown ... (Unknown RenderIntent) to default color mode" every frame and shows native (unmanaged)
    # colours - while before ColorOS applies its mode (boot, screen on, user switch) the build.prop value 2
    # (Pixel "Adaptive") is in effect: the colours change now and then. Map them to the Pixel's own modes:
    # Vivid -> 3 (Adaptive, native_mode 2), Natural and Pro -> 0 (Natural, colour-managed sRGB/P3).
    def tbl(vivid, natural, pro):
        return H("1304" + vivid + "703034764300" "13000a00" "71206a763000" "22009510"
                 "1303" + natural + "703034763001" "13010b00" "71206a760100" "22009510"
                 "1301" + pro + "703034761002" "13010c00")
    return [("classes.dex", "colour modes Vivid/Natural/Pro -> Pixel Adaptive/Natural/Natural",
             tbl("2d01", "2f01", "3301"), [], tbl("0300", "0000", "0000"))]

def camconfig_apsbypass(opt):  # v32 test only (see camconfig); run with revert=1 to undo it in a jar
    return [("classes.dex", "OPPO camera preview without APS (app surface reused)",
             H("02000000" "12100f00" "0400040000000000000000000200000012000f00"), [],
             H("02000000" "12000f00" "0400040000000000000000000200000012100f00"))]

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

def island(opt):          # v42, SystemUIPlugin.apk: Dynamic Island (OPPO "seedling capsule") fitted to the Pixel hole
    # From teozazaa's "Pixel 8 ColorOS 17 Native Engine" v7.0 module (only its island changes; credit to Teo).
    # ColorOS lays the capsule out for the Find X9's hole (591,46:665,120, a 20dp hole in a 30dp-high pill); around
    # the Pixel 8's larger, higher hole (503,28:577,101, see SCREENHOLE in fix_boot.sh) the pill was too thin and its
    # content sat off-centre.
    #  classes.dex  capsule.h.f(int, Rect, Rect): the capsule container's setPadding(l, top, r, bottom) got the top
    #               and bottom paddings the wrong way round -> swap them (v4 <-> v13 in the invoke).
    #  resources.arsc  capsule heights 30/33/26dp -> 36/38/34dp, default_hole_width 20 -> 26dp.
    # Entry = ResTable_entry {size 8, flags 0, key} + Res_value {size 8, 0, TYPE_DIMENSION 5, data}.
    out = [("classes.dex", "island capsule padding (top/bottom swapped back)",
            H("54c0cd1b" "6e5dd3053034" "6e105a320c00"), [], H("54c0cd1b" "6e54d305303d" "6e105a320c00"))]
    for key, name, old, new in ((0x7d7, "capsule_height", 30, 36), (0x7da, "capsule_layout_max_height", 30, 36),
                                (0x7db, "capsule_layout_max_height_high", 33, 38),
                                (0x7dc, "capsule_layout_max_height_small", 26, 34),
                                (0x7de, "capsule_max_height_size", 30, 36), (0x7df, "capsule_max_height_size_high", 33, 38),
                                (0x8ac, "default_hole_width", 20, 26)):
        head = struct.pack("<HHI", 8, 0, key) + struct.pack("<HBB", 8, 0, 5)
        dim = lambda dp: struct.pack("<I", (dp << 8) | 1)      # TYPE_DIMENSION, radix 23p0, unit dp
        out.append(("resources.arsc", "island %s %ddp -> %ddp" % (name, old, new), head + dim(old), [], head + dim(new)))
    return out

def udfpsbouncer(opt):      # v42, SystemUI.apk classes7.dex UdfpsTouchOverlayBinder$bind$1$1$1$1.emit(Object, Continuation)
    # Fingerprint on the bouncer (lock screen swiped up): ColorOS starts fingerprint auth there in its biometric bouncer
    # state, but AOSP's DeviceEntryUdfpsTouchOverlayViewModel says shouldHandleTouches=false while the primary bouncer
    # shows (AOSP leaves the bouncer to the OEM's own icon path, which the port bypasses since v19) -> the touch
    # overlay goes INVISIBLE, UdfpsOverlayInteractor.setHandleTouches(false), finger-down never reaches the HAL.
    # Use true instead of the flow's value: the overlay only exists while fingerprint auth runs (ColorOS cancels it on
    # the plain PIN bouncer), and it is a spy window, so touches outside the sensor still reach the bouncer.
    orig = H("1f049257" "6e109dfa0400" "0a04" "54351808" "54331908")   # check-cast; booleanValue(); move-result v4
    new = H("1f049257" "1214" "000000000000" "54351808" "54331908")       # check-cast; const/4 v4, 1; nop x3
    return [("classes7.dex", "UDFPS touches handled on the bouncer (shouldHandleTouches = true)", orig, [], new)]

def esimlimit(opt):         # v42, TeleService.apk classes3.dex EsimSettingsActivity$a (Add eSIM click)
    # ColorOS refuses "Add eSIM" with "eSIM limit reached" when the count of eSIM profiles equals its limit: 10 on
    # export builds (OplusFeatureOption.FEATURE_REGION_EXP), 2 on this CN build. The Pixel's eSIM chip holds more and
    # Google's eSIM manager reports a full chip itself. if-ne count, limit -> goto/16 (same offset): never the dialog.
    orig = H("13010a00" "2802" "1221" "1a02a316" "1a057205" "71530afc1752" "33174b00")   # ... if-ne p1, v1, :cond
    new = H("13010a00" "2802" "1221" "1a02a316" "1a057205" "71530afc1752" "29004b00")    # ... goto/16 :cond
    return [("classes3.dex", "no ColorOS eSIM profile limit (Add eSIM)", orig, [], new)]

SETS = {"brightness": brightness, "battery": battery, "cpuname": cpuname, "tapwake_fw": tapwake_fw, "tapwake": tapwake, "torch": torch, "torchlevel": torchlevel, "lhbm": lhbm, "enrollprogress": enrollprogress, "faceprev": faceprev, "singleface": singleface, "camconfig": camconfig, "camresult": camresult, "camuw": camuw, "camzoombar": camzoombar, "camxpan": camxpan, "camconfig_apsbypass": camconfig_apsbypass, "fpring": fpring, "panoaod": panoaod, "camroot": camroot, "camsdkroot": camsdkroot, "cameis": cameis, "mtkims": mtkims, "luxthrottle": luxthrottle, "batterystats": batterystats, "charger": charger, "rtxstate": rtxstate, "blurtint": blurtint, "colormode": colormode, "island": island, "udfpsbouncer": udfpsbouncer, "esimlimit": esimlimit}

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
        if isinstance(orig, Bulk):
            if revert: print(f"  {what}: no revert (rebuild from the original jar)"); continue
            patches.append((ent, what, orig, None)); continue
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
        isdex = name.endswith(b".dex")
        if isdex and dex[:4] != b"dex\n": sys.exit(f"{name.decode()} has no dex header")
        changed = False
        for ent, what, olds, new in patches:
            if ent.encode() != name: continue
            if isinstance(olds, Bulk):
                ms = list(olds.rx.finditer(dex))
                if not ms:
                    if olds.done_rx.search(dex): print(f"  already: {what}"); continue
                    print(f"  pattern for '{what}' not found - different ColorOS build?"); sys.exit(1)
                for m in ms:
                    r = olds.repl(m); assert len(r) == m.end() - m.start(); dex[m.start():m.end()] = r
                changed = True; done += 1
                print(f"  patched {what} ({name.decode()}, {len(ms)} sites)"); continue
            if dex.count(new) == 1: print(f"  already: {what}"); continue
            hits = [m for o in olds for m in [list(o.finditer(dex))] if len(m) == 1]
            if not hits:
                print(f"  pattern for '{what}' not found - different ColorOS build?"); sys.exit(1)
            m = hits[0][0]; i = m.start(); assert m.end() - i == len(new)
            dex[i:i + len(new)] = new; changed = True; done += 1
            print(f"  patched {what} ({name.decode()}+0x{i:x})")
        if not changed: continue
        if isdex:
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
