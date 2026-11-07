# OPPO Camera on the Pixel: ultra-wide, zoom animation, 60 fps video (findings, v36)

## What the Pixel 8 offers (dumpsys media.camera)
- Logical rear camera "0": physical ids [2 4 3], `android.control.zoomRatioRange` = 0.549 .. 8.0, fps ranges up to [60 60].
  The HAL switches to the ultra-wide by itself when the zoom ratio is below 1.
- Physical "3": the ultra-wide (focal length 1.95 mm, sensor 5.04 x 3.77 mm). "2" is the main sensor, "4" the main
  sensor's second (cropped) mode. Front logical "1": zoom 0.896 .. 10.
- OPPO Camera sees ids 0-5 (camera_id_list).

## How OPPO Camera decides lenses
- SDK `CameraCharacteristicsHelper.initialize()` gives each camera id an OPPO role (`getCameraTypeByTypeId`):
  0 rear_main, 1 front_main, 2 rear_wide (ultra-wide), 3 front_wide, 6 rear_tele, 8 rear_portrait, 12 rear_sat, ...
  On the Find X9 the role comes from the HAL tag com.oplus.supported.cameraid.type; the port derives it from the id
  (dexpatch camconfig: only ids 0 and 1).
- App zoom bar (`ZoomUIManager` r2, `BaseMode.D7()` -> cb/b): min zoom 1.0 for the rear because the ultra-wide is only
  offered through SAT (role rear_sat, multi-lens logical camera) or the "none SAT" ultra-wide path, both gated by
  feature flags (`com.oplus.feature.ultra.wide.angle.support`, `pref_none_sat_ultra_wide_angle_key`, ...).
- Feature flags: `CameraConfig` -> SDK `FeatureApi/CameraConfigure.getProjectSupportFeatureValue()` -> `sVendorTagMap`.
  That map is only filled from a "version 2" config file `oplus_camera_feature_config` (big-endian ints: version,
  count, then {tag, length, bytes}; tag 1 = "key:value|key:value", tag 2 = feature protobuf). Version 1
  (`camera_unit_feature_config.protobuf`, present) wins when it exists and does not fill the map. On the Find X9 the
  values come from the HAL's static vendor tags (`CameraUnitUtils.getVendorTagConfig`), which the Pixel does not have.
- Stream fps per camera: `CameraCharacteristicsWrapper.KEY_AVAILABLE_STREAM_FPS_RANGES` (OPPO HAL tag) ->
  `sCameraTypeStreamFpsRangesMap`; null on the Pixel ("availableStreamFpsRanges: null") -> likely why there is no
  60 fps video option.

## Tried
- `ultrawide_role_experiment.diff`: role = id ^ (id >> 1) (0 rear_main, 1 front_main, 3 rear_wide). The SDK then lists
  [rear_main, rear_wide], but the zoom bar is unchanged (feature flags / SAT still missing). Not committed.

## Options
1. SAT: give Pixel "0" the role rear_sat (12) and the physical cameras their roles, so OPPO's SAT zoom (smooth zoom
   animation, 0.6x point) drives CONTROL_ZOOM_RATIO on the logical camera. Needs a role lookup that does not fit the
   current 9-unit patch, and SAT probably reads more OPPO vendor tags.
2. Feature map: ship an `oplus_camera_feature_config` (version 2) with the protobuf as tag 2 and a key:value list as
   tag 1 (ultra-wide support, 60 fps, ...), and drop the version-1 file. Needs the list of keys/values OPPO Camera
   expects; the Find X9 HAL's values are unknown.
3. Stream fps: synthesize KEY_AVAILABLE_STREAM_FPS_RANGES from android.control.aeAvailableTargetFpsRanges.

## v37 findings (60 fps)
- OPPO's device configs (oplus_camera_config = all feature values, oplus_camera_algo_switch_config, oplus_camera_aps_config)
  are decrypted by libOplusStringJNI.so through libOplusSecurity.so (Find X9 odm, needs only libc/libm/libdl/liblog),
  loaded with android_load_sphal_library() -> fails on the Pixel ("load library failed"). `patches/oplusstring.py`
  retargets that import to dlopen; with libOplusSecurity.so in /product/lib64 the configs decode (tested live:
  sApsVersion 6, sApsMode 1, full preview configs). OPPO Camera then shows the Find X9 feature set: 1080/60 default,
  MASTER mode, EV, filters, zoom points 1/2/3/6. Not wired into fix_boot.sh yet.
- With those configs video mode adds two 640x360 helper streams; the APS replacement must close every ImageBuffer it
  does not deliver (NoneApsImpl does the same) - fixed in native/apsclient (v37), before that the HAL starved
  ("Failed to get stream buffer", 2 fps) and the extra addRef leaked one buffer per preview frame.
- Recording at "60" still runs at 30 fps: the request keeps CONTROL_AE_TARGET_FPS_RANGE at 30 (to check:
  VideoMode.updateFpsRangeByVideoType / checkSetStreamFpsRange, which needs KEY_AVAILABLE_STREAM_FPS_RANGES).
- PRO mode (professional_case) asks for rear_sat/rear_wide/rear_tele RAW streams -> Pixel HAL aborts
  ("raw_streams.size() <= 2"): needs a camconfig_pixel.py fix.
- A version-2 oplus_camera_feature_config is read by the SDK, but the app only looks for it under its own root
  (/apex/com.oplus.camera.aps or /odm); pointing the app root at /system changed too much at once. Dropped.
- Decoded Find X9 configs on the Pixel (live test, 2026-11-07): front camera preview/photos broken ("only pixels"),
  photo preview went black (together with the v37 no-addRef stub). Do not enable the decoder until the decoded
  configs are adapted to the Pixel's cameras; a reboot removes the live test (merge dir is rebuilt at boot).

## v39 findings (ultra-wide, zoom animation)
- OPPO's "none SAT ultra-wide" (BaseMode.D7 pref_none_sat_ultra_wide_angle_key -> cb/b.m) is a camera switch for OPPO:
  pref change -> BlurPreviewAnimator.onNoneSatUltraWideAngleChanged -> createCaptureSession; slider minimum stays 1.0
  (ZoomUIManager.y0 sets r2.z = 1.0 when m && !h && !i). Not used any more: bb/h1.w() returns 0.6 instead.
- A RAW stream on the logical camera locks the Pixel's lead camera ("Lock lead camera to default camera Rear due to
  logical raw configured").
- Tap zoom animation: the app sends one value (ZoomUIManager.n -> ZoomPresenter.T3); with com.oplus.pre.zoomratio.support
  it also sends EASE_START (CamCmdUtil) and OPPO's HAL animates. The Pixel HAL has no such command. Needs new code
  (a stepping animator); same-size patches can't add method references - options: an extra classesN.dex reached via a
  same-length type-descriptor rename in classes12.dex (keep string order), or stepping from native code.
- ART kept using /data/dalvik-cache code compiled from an older APK although the vdex dex checksums differed (2 of 34);
  hot methods (ZoomUIManager.Y) ran old code, others new. Fixed by recompiling (colorport_settings.sh).
- adb 'input swipe'/'motionevent' never starts the zoom bar's slide gesture (only onDown/onShowPress) - test drags by hand.
- v39 zoom animation, how it is wired: classes12 type string ".../zoom/ui/d1;" (log Supplier made in
  ZoomUIManager.onZoomClick, defined in classes24) renamed to ".../dz;"; hl/h.g (getRealZoomRatio) = 'return new
  dz(-ui,false).get()'. dz (patches/zoomease_dex.py, own dex writer + assembler) remembers the tap target, holds the
  last ratio and runs a ValueAnimator calling il/g0.T3(f,f,true) per frame (presenters via gb/e1$a.a). Decompile with
  REA/JADX: build a small APK (AndroidManifest + one classesN.dex as classes.dex) - the full 34-dex APK times out.
- PHOTO is em/d3 (CommonCapMode); com.oplus.camera.module.a is CommonVideoMode (cb/b.H0 = video fps).

## v40: PORTRAIT mode

- Symptom: endless `looperExecuteModeChangeTask ... mAfterModeName: portrait`, HAL `The stream is not available, format: 35, 4608x3456`.
- Size path: `gm/h1.U9` (PortraitCapMode.getPictureSize). On the Pixel the characteristic `com.oplus.tunning.back.portrait.normal.4g.picturesize` (bb/r.T3) is null (cached in shared_prefs `com.oplus.ocs.camera.camera_characteristics_cache.xml`), `Da("type_still_capture_yuv_main")` reads `com.oplus.portrait.mode.picture.size.1x/2x`, and the last fallback is `com.oplus.tunning.back.portrait.normal.picturesize` (log lambda `com/oplus/camera/i2`; `rl/a0` logs "use surfaceSize, rear size").
- With those keys missing from oplus_camera_config, the size came out as 4608x3456. The decoded Find X9 config has 4096x3072; the Pixel config now has 4032x3024 (largest 4:3 YUV size of camera 0).
- Not the cause: `camera_unit_config` "mode_type_feature_support_preview_size" dual_bokeh 4608X3456 (changing it did nothing).
- Live edit pitfall: the module file and /system/etc/camera/config/<file> are the same inode (bind mount) - write it once; `cat a > b` between the two truncates it.

## v40: Master / XPAN / Hi-Res

- "Mode not supported in Camera on this device" = string camera_shortcut_mode_notsupport_hint (0x7f1105fb), only in CameraEntry.b (shortcut mode check): xpan -> com.oplus.feature.xpan.mode.support, highPixel -> com.oplus.camera.hasselblad.super.definition.support, portrait -> com.oplus.feature.portrait.support, professional (Master) -> ia/m0.U() = com.oplus.feature.master.mode.version > 0.
- Shortcut test without touching the screen: `am start -a com.oplus.camera.action.SHORTCUT_TYPE_MENU -n com.oplus.camera/.Camera --ei mode N --ez rear true` (4 Master, 21 XPAN, 24 Hi-Res, 2 portrait, 6 video, 0 photo).
- XPAN = app gm/z3 (preview J2 constant 1920x864), SDK producer.mode.XpanMode.getSurfaceSize: capture_yuv size from com.oplus.xpan.main.picturesize, which the SDK takes from camera_unit_config vendor_tag_type_values (not oplus_camera_config). xpan_case used capture_raw10_fullsize + capture_raw10_dol (APS input); the port's APS stub only does YUV (addFrameBuff -> JPEG).
- Photo mode does not go through the APS stub's addFrameBuff; XPAN does (4000x2000 frame -> JPEG).
- Hi-Res: Pixel exposes no maximum-resolution stream configurations to apps, so no 50 MP.
- Live-edit: camera_unit_config in the module had a new inode after a sed -i, so the bind-mounted path was a different file; check `stat -c %i` before writing both.
