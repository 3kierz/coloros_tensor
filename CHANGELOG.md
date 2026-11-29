# ColorOS 17 (OPPO Find X9, PLJ110_17.0.0.101 CN01) Port for Google Pixel: Changelog

Primary target: Google Pixel 8 (shiba, Tensor G3). From v14 on, the build can also target other Pixel devices; the Pixel 7 Pro (cheetah, Tensor G2) has been tested.

All builds are tested through Dynamic System Update. Version numbers were not recorded for every early change, so the changes before v9 are grouped as Initial Bring-up, and v16 to v19 (fingerprint work) are grouped together.

---

## v44 (not yet tested on the phone)

**teozazaa's "Pixel 8 ColorOS 17 Native Engine" v10.0 tweaks (`fix_boot.sh` `NATIVE10`, `patches/native_v10/`)**
Ported from his v10.0 module (its `module.prop` says v9.6_final_perf) as text patches against the stock files. The patches are checked against the stock files first, so another ColorOS build is refused rather than overwritten. Applying them to the stock files gives his files exactly (line endings kept as stock). `NATIVE10=0` puts the stock files back and leaves everything else out.
- **Memory manager** (`my_partitions.diff`): Nirvana gets 8 GB tables with fewer background kills (`NirvanaSupportMinRam` 8, higher `Range`/`LoadCleanRule` values). Osense trim, resource, compress and nandswap switches are off, with longer delays after freeze. The decisionmaker memory levels are lowered for 8 GB.
- **Adaptive refresh rate**: in `refresh_rate_config.xml` the default rate id is `3-0-2-3` and 239 apps (chats, calls, settings, some games) go from `3-1-2-3` to `1-1-2-3`. SurfaceFlinger's kernel idle timer and content detection are on, and `min_refresh_rate` is 60. In the vendor `display_port_0.xml` the 120 Hz-only blocking zones (below 15 nits, above 50000 lux) are removed.
- **Brightness**: his Pixel 8 nit table (`display_brightness_config_default.xml`, 0..3827 DBV, the Pixel panel's range) replaces the Find X9 table (0..8191). OPPO's brightness animations, drag optimisation and dual light sensor fusion are off (`display_brightness_app_list.xml`). The vendor displayconfig gets instant ramps and AOD brightness from the light sensor (0.35..0.85, default 0.50) (`displayconfig.diff`). It is bind-mounted over `/vendor/etc/displayconfig` at `post-fs`, like the thermal config. His extra `display_id_4619827078044484352.xml` is added too.
- **SIM settings**: the 4G/3G/2G and 5G/4G/3G/2G network mode lists (`com.oplus.app-features.xml`). His CN->GLOBAL region lines from v7 in the same file are not taken.
- **Props**: SurfaceFlinger latch-unsignaled with no backpressure, input resample latency 0 with motion prediction, notifications without avalanche suppression or cooldown, LZ77eh zram props, Osense compress/defrag/dynamic swappiness and hybridswap off, full-screen and all-day AOD with AOD brightness 1400, ColorOS 17 interruptible/continuous transitions, no starting-surface snapshot, desktop mode off, launcher spring values (the ones his `service.sh` sets last), and Ultra HDR / ProXDR off during gestures. His log silencing and debug-flag switch-off are applied only with `DEBUGLOG=0`.
- **Boot script** (`colorport_native10.sh`, at boot_completed): top-app/foreground cpusets 0-8 (the Cortex-X3 included), swappiness 30, watermark_scale_factor 40, his lmk minfree levels, Nirvana background-kill checks off, `stop emdlogger` (MediaTek modem logger), panel `dimming_on` writable by system, notification settings and SystemUI device_config, and `max_cached_processes` 48. The AOD switches are set only when they were never set, so a user's choice is kept.
- **Freezers off** (`NATIVE10_FREEZE=0` keeps them): `ro.config.use_freezer=false`, Android's cached-apps freezer, and OPPO Hans/Athena/NAS. The persist values are forced again at `zygote-start`. This gives instant background messages at some battery cost.
- **Breeno speech packages** are disabled only with `NATIVE10_BREENO=1`, because the port keeps Breeno working (ro.product.brand fix).

**His APK/jar changes as byte patches** (`NATIVE10_APKS=0` reverts them; `patches/bytediff.py`, `patches/native_v10/*.bdiff`)
Every changed byte run in his copies is recorded against the stock file (offset, stock bytes, new bytes). Before anything is written, every run is checked, and the whole file is refused if a run matches neither. Applying the runs to the stock files gives his files exactly. The repo holds the 9 small .bdiff files, not his 400 MB of APKs. These run before the port's own dexpatches: on the v43 tree, 8 of his SystemUI runs were already the same as the port's fingerprint patches, and every port dexpatch still reports "already" after his runs. Precompiled code of each changed APK/jar is moved out so ART recompiles it. oplus-framework.jar is a boot jar, so the first boot is slower.
- **SystemUI**:
  - Quick Settings / notification blur without the grey tint (the `NotifiAndQsPlatformBlurExKt` colours are 0).
  - Media-card progressive blur 30 -> 12.
  - The separate QS panel is laid out at density 480.
  - Opaque black bouncer scrim (`getBouncerScrimAlpha` 1.0, `BouncerColors.surfaceColor`, `KeyguardSecurityContainer.reloadBackgroundColor`).
  - The UDFPS overlay is always shown and handles touches (`UdfpsController` show/hideUdfpsOverlay, `setHandleTouches`, `shouldHandleTouches`, `isFpClientStop`, `setPressedIconTouchable`).
  - Flashlight level follows the torch strength.
  - A keyguard feature flag.
  - His one changed drawable (`scenario_capsule_light_wheel.webp`, zip CRC not fixed) is a stray hit and not taken.
- **OplusLauncher**: Recents "clear all" (his "no excepted task" fix: remove-all task, clear-all button, `OplusClearAllPanelView`, all-tasks dismiss animation), `OplusDepthController`, and 90 resource values.
- **AssistantScreen**: 2 methods and 50 resource values.
- **AudioEffectCenter**: one call in `AudioxService` skipped.
- **oplus-framework.jar**: `BLUR_BLEND_COLOR` zeroed. This is the same as dexpatch `blurtint`, which v42 tested and did not use.
- **TeleService**: two SIM-settings platform checks (`simsettings.platformadaptor.d.b` / `.D`) return at once.
- **mediatek-services.jar**: MediaTek MBrain `notifyAppSwitch` / `setAmsResumeListener` emptied. His copy is only recompressed.
- **Display overlay 24087** (my_product): one resource value. His copy is only recompressed.
- His **SystemUIPlugin.apk** is exactly the v42 `island` patch and is left to `ISLAND`.

Not taken:
- His haptics. They write another phone's measured f0/redc/q to `/mnt/vendor/persist/haptics/cs40l26.cal`, set the vibrator scale to 20% and change the haptic intensity settings.
- His thermal changes: trip points 5-10 °C higher and a bypass of the CPU cooling-device votes, which turns off throttling. The port keeps its own v42 polling-only change.
- The prebuilt ART cache, which was compiled against his system image.
- His RAM-info-off setting for Recents.

**OrangeFox beta 3 patch 3 in the flashable zip (`make_flashable.sh`, `OFOX_TAG`)**
The default OrangeFox release goes from `OrangeFox-R12.0-16_beta_3_1-aio` to `OrangeFox-R12.0-16_beta_3_3-aio` (leegarchat, 2026-11-28). Its notes fix `/system` from erofs ports (tested on ColorOS) vanishing in recovery: its fstabs now carry erofs lines, and it creates a missing dm node on demand. The minimal zip has the same layout as before (`export.txt`, `install-linux-x86_64`, `bin/modules/shiba.lgz`). A test rebuild of the saved shiba `vendor_boot` worked: 34.1 MB of the 64 MB partition. `patch_vendor_boot.py` now finds erofs lines already in OrangeFox's `recovery.fstab.*` and only sets the `twrp.flags` entries. Not flashed yet. `OFOX_TAG=OrangeFox-R12.0-16_beta_3_1-aio` builds with the old release.

## v42 (not yet tested on the phone)

**Thermal polling every 5 s (teozazaa's "Tensor G3 Thermal Tweak v5.1", `patches/thermal_polling.py`)**
The Pixel thermal HAL polls the skin-temperature virtual sensors only every 300 s (the two charging ones every 60 s) while they are below their first threshold, so a fast heat-up is noticed late and throttled hard. `thermal_polling.py` sets 5 s on the same 8 sensors as Teo's module (`VIRTUAL-SKIN`, `-CPU-LIGHT-ODPM`, `-CPU-MID`, `-CPU-HIGH`, `-SOC`, `-GPU`, `-CHARGE-WIRED`, `-CHARGE-PERSIST`), by sensor name, and refuses to write if anything else would change: `HotThreshold`, `HotHysteresis` and the rest stay Google's. Applied to the test phone's vendor config it gives a file byte-identical to his module's. The vendor partition is not rebuilt, so `fix_boot.sh` takes the config from the vendor the port boots with (phone over adb, else the factory `vendor.img`), installs the patched copy as `/system/etc/colorport/thermal_info_config.json` and bind-mounts it over `/vendor/etc/thermal_info_config.json` at `post-fs` (`colorport_thermal.rc`), before the thermal HAL starts. His module on its own did nothing on the port: this KernelSU does not mount module `vendor/` files. Tested live (bind mount at boot from a KernelSU module, same file): the HAL loads it and the skin sensors refresh every ~5-6 s (`TimeToCache`). The `chg_mdis` "Permission denied" from `pixel-thermal` was already there before (read-only node on this kernel). `THERMAL=0` leaves it out; after a vendor update run `fix_boot.sh` again.

**Flashable zip keeps the phone's kernel (root kept) (`make_flashable.sh`)**
The first v42 zip put the SULTAN17 `cp2a_zuma_ksu-susfs` nightly into `boot`/`vendor_kernel_boot`. That kernel is 6.1.162 built Jun 5, older than the test phone's Sultan 6.1.177 (Sep 26), and its KernelSU (version 32735, uapi 6) does not match the phone's manager/`ksud` 3.4.0 (uapi 4): after flashing, apps had no root, `ksud` refused to run and no KernelSU module was mounted (adb `su` still worked). Fixed on the phone by writing the saved original `boot` and `vendor_kernel_boot` (`$WORK/flashable/bootside`, read from the phone before the build) back to slot a: Sultan 6.1.177, `ksud` and modules work again. `make_flashable.sh` now keeps the phone's kernel unless `SULTAN=1`; with it, it prints both kernel versions and stops when the download is older (`SULTAN_FORCE=1` overrides).

**AOD fingerprint daemon no longer burns a CPU core (`native/udfpsd/udfpsd.c`)**
Found at 99.8% CPU (one core, as root) after the framework had restarted: when system_server restarts, the daemon's sensor event queue loses its connection and `ALooper_pollOnce` / `ASensorEventQueue_getEvents` fail immediately every time, and the loop retried with no wait until the next reboot (heat, battery, thermal throttling). It now exits when the connection is gone (looper error, a lost queue, or arming failing 3 times) so init restarts it with a new connection, and any other unexpected wake-up waits 100 ms. Tested live: 0.0% CPU while idle; the restart path is not tested yet.

**No dark style page (HDR headroom capped, `ro.display.brightness.hdr_max_headroom=1.0`)**
ColorOS's "Home screen, Lock screen & style" page draws in extended-range Display P3 and asks for 1.1x HDR headroom. That puts display brightness into `HBM_HDR`, and on the port SDR content is then dimmed against SurfaceFlinger's panel brightness (~120 nits) while the Pixel HWC drives the panel at ~570 nits (level 3146/3827): the page looked clearly darker on the phone than in a screenshot. With the headroom capped at 1.0 it looks normal (tested live on the Pixel 8). HDR photos and videos no longer get extra brightness. `HDRCAP=0` leaves it out. Also tried and not used: skipping ColorOS's render-intent override in SurfaceFlinger (no effect on this, and the display then switches between sRGB and P3 modes) and zeroing `ViewSeamlessSpringConfigFactory.BLUR_BLEND_COLOR` in `oplus-framework.jar` (dexpatch set `blurtint`, kept but not applied by `fix_boot.sh`).

**Window blur centred again (binpatch `sfblur`, `surfaceflinger`)**
After the Native Engine module's `surfaceflinger` was switched off (it caused the washed-out Instagram card in recents), the blur behind the notification shade, recents and dialogs was off-centre. With `persist.renderengine.window_blur_kawase2_preallocate_buffers=true`, ColorOS's blur surface-size helper returns 1x1 whenever no preallocated buffer is passed in. One instruction (`b.ne` -> `cbnz x19`, at 0x64ec2c) now uses the size from the blur rect in that case; this is the same edit as in teozazaa's `surfaceflinger`, without his three other changes. Tested live on the Pixel 8 (stock ColorOS `surfaceflinger` + this patch, bind-mounted): blur centred again. `SFBLUR=0` leaves it out.

**Dynamic Island fitted to the Pixel 8 hole (dexpatch `island`, `SystemUIPlugin.apk`; teozazaa's patch)**
Taken from teozazaa's "Pixel 8 ColorOS 17 Native Engine" v7.0 module, which ships a patched `SystemUIPlugin.apk`; only its island changes are used. ColorOS sizes OPPO's capsule ("seedling") for the Find X9's small hole, so around the Pixel 8's hole the pill was too thin and its content off-centre. `capsule.h.f()` passed the capsule container's top and bottom padding to `setPadding()` the wrong way round (swapped back), the capsule heights go from 30/33/26dp to 36/38/34dp and `default_hole_width` from 20 to 26dp. The same-size patch applied to the stock APK gives a file byte-identical to Teo's. His other SystemUI changes (UDFPS, flashlight, QS blur and density) are not taken: the port patches those areas its own way. The hole position stays `503,28:577,101` (same value in both). `ISLAND=0` leaves it out.

**Google Play Store built in (`fix_boot.sh` `playstore_install`, `colorport-playstore.xml`)**
ColorOS's CN build ships only a 25 KB stub of the Play Store (`com.android.vending` 22.7.54 in `my_product/priv-app/GooglePlayServicesUpdater`), so a fresh install had no working store. Play Services (the `com.google.android.gmssystem` APEX) and Google Services Framework are already in the ROM. Now the full Play Store (49.3.28, the phone's own install, kept in `$WORK/playstore` and read over adb when that folder is empty; `PLAYSTORE_DIR=` for another copy) replaces the stub in the same folder. The phone already ran it as an update over that stub, so the signatures match. ColorOS's stub is kept in `$WORK/removed_apps`, and `PLAYSTORE=0` puts it back.

Its native libraries are stored uncompressed in the APK (nothing was extracted on the phone), so no `lib/` folder is needed. ColorOS's privileged-permission allowlist already covers the Pixel's, except `QUERY_ADVANCED_PROTECTION_MODE`, added in `colorport-playstore.xml`. Allowlists are not enforced here (`ro.control_privapp_permissions=log`), so a gap could not stop boot.

ColorOS's `CNGmsControlService` (OplusExSystemService) still decides Google services by SIM: off with a Chinese SIM (MCC 460), on with any other, unchanged with none.

Tested: the install step in a scratch tree with the real APK. Not tested on the phone: mounting it over the stub while an update sits in `/data` risks Android removing the app.

**Gboard as the only keyboard (`fix_boot.sh` `keyboard_install`, `colorport_keyboard.rc`)**
Gboard (`com.google.android.inputmethod.latin`, the phone's Play Store install, kept in `$WORK/gboard` and read from the phone over adb when that folder is empty; `GBOARD_DIR=` for another copy) is now a system app at `/product/app/LatinIMEGooglePrebuilt`, where a Pixel keeps it. Play Store updates install over it. ColorOS's own keyboards are moved to `$WORK/removed_apps`, the same as the debloat:
- OPPO Keyboard (`com.oplus.keyboard`);
- Sogou (`com.sohu.inputmethod.sogouoem`);
- Baidu (`com.baidu.input_oppo`).

They are removed only once Gboard is in place. OPPO's Secure Keyboard (`com.oplus.securitykeyboard`, the password-field keyboard: not an input method, and it uses none of the others) stays.

Default keyboard: this CN ColorOS prefers OPPO Keyboard, then Baidu, then Sogou (`OplusInputMethodCustomizeHelper` in `oplus-services.jar`). With none of them installed it returns nothing, and Android picks the system keyboard that declares itself default, which is Gboard. As a safety net, `colorport_keyboard.sh` enables and selects Gboard after boot while no default keyboard is set (first boot); a keyboard picked later is kept. Tested:
- the boot script on the phone (with the boot service's permissions);
- the install step in a scratch tree with the real Gboard APK.

Not yet built into an image. `KEYBOARD=0` leaves Gboard out and puts ColorOS's keyboards back.

**eSIM menu (`fix_boot.sh` `esim_install`, `ro.vendor.oplus.esim.support`)**
The Pixel 8's eSIM chip already worked in the modem (an eSIM profile ran as SIM 2), but ColorOS had no eSIM manager and no `android.hardware.telephony.euicc` feature, and ColorOS's own eSIM switch, `ro.vendor.oplus.esim.support`, was unset. So the "SIM & eSIM settings" menu was missing, and profiles could not be added, switched or deleted. `esim_install` adds the Pixel's own eSIM set from the factory image, where a Pixel keeps it:
- `/product/priv-app/EuiccGoogle` (Google's eSIM manager);
- `/system_ext/priv-app/EuiccSupportPixel-P23` with its eSIM/NFC chip firmware files, `EuiccSupportPixelPermissions` and `EuiccGoogleOverlay`;
- the euicc and euicc.mep feature XMLs, which the Pixel keeps in `/product`;
- the privileged-permission allowlists and the install-for-user XML.

ColorOS's eSIM switch on that page is an OPPO hardware switch (GPIO: SIM slot 2 is either the physical SIM or the eSIM chip), read from OPPO's SIM service. The Pixel has none, so ColorOS falls back to `Settings.System esim_switch_status`. That was unset, so the switch stayed off, could not be turned on, and "Add eSIM" was hidden. The Pixel's eSIM chip is always on, so `colorport_esim.rc` sets it to 1 after every boot. Tested live: the switch is on and the profile switches, Add eSIM and Reset eSIM appear.

"Add eSIM" then said "eSIM limit reached / Delete other eSIMs and try again" with two profiles on the chip: ColorOS allows 10 eSIM profiles on export builds (`FEATURE_REGION_EXP`) but only 2 on this CN build. The Pixel's chip holds more, and Google's eSIM manager reports a full chip itself, so `dexpatch esimlimit` turns that check in `TeleService.apk` (`EsimSettingsActivity$a`, `if-ne count, limit` to a `goto` with the same target) into a jump that always skips the dialog. Tested live: with two profiles, Add eSIM opens Google's "Connect to mobile network" setup (Set up an eSIM / Transfer a SIM from another device).

ColorOS's phone app (`EuiccDemand.getEsimSupportType`) and Settings (`SimUtils`) show the eSIM menu only when that property is 1 or 2, and treat both the same; the build sets 1 and keeps Google's eSIM manager as the eSIM service. Tested live: the eSIM manager runs as a privileged system app, Android's eSIM connector binds to it, the phone app stays up, and Mobile network shows "SIM & eSIM settings" with the eSIM section and its profiles. `ESIM=0` leaves it out.

**Pixel Camera built in and running (`fix_boot.sh` `gcam_install`, `patches/pixelcam_framework.py`, `colorport-pixelcamera.xml`, `make_flashable.sh` drop list)**
Pixel Camera 10.4 (`com.google.android.GoogleCamera`) is now a system app at `/product/app/GoogleCamera`, as on a Pixel, so Play Store or sideloaded updates install over it. The APKs are the Play Store install from the test phone (base + 15 splits, 496 MB), kept in `$WORK/gcam` and read from the phone over adb when that folder is empty (`GCAM_DIR=` for another set, `GCAM=0` to leave it all out). A system app folder may hold a split cluster; the base is renamed `GoogleCamera.apk`. Its camera library (`com.google.android.camera.experimental2023`) and TPU libraries come with the Pixel vendor.

Pixel Camera only runs on a Pixel, and the port is OPPO / OP5E17L1 on purpose. It worked earlier only while a separate module made the whole phone claim to be a Pixel 8; without it: `UnsupportedOperationException: Device is not recognized or not supported` (it hashes `Build.MANUFACTURER` + `Build.DEVICE`), then, past that, the launcher closes itself unless the phone declares `com.google.android.feature.PIXEL_2019_EXPERIENCE`. Now only Pixel Camera sees a Pixel:
- `framework.jar` (`patches/pixelcam_framework.py`): `Instrumentation.newApplication(ClassLoader, String, Context)`, where every app's Application is created before its providers, first calls a new `colorportPixelCameraProps(Context)`; for that package only it sets `Build.MANUFACTURER/BRAND/MODEL/DEVICE/PRODUCT/FINGERPRINT` from the Pixel vendor's `ro.product.vendor.*` / `ro.vendor.build.fingerprint` (Google, google, Pixel 8, shiba, shiba, the CP2A fingerprint). Android 17's ART refuses writes to final fields: the usual custom-ROM reflection trick silently failed inside the framework, and a test app doing it was SIGKILLed. Those six `Build` fields are therefore made non-final (`classes3.dex`) and assigned directly; apps only read them. The two dex files are disassembled and rebuilt with Apktool 3.0.3 / smali and a Temurin 21 JRE, which `fix_boot.sh` fetches once into `$WORK/tools` (pinned URLs and SHA-256). The script reproduces the tested `framework.jar` byte for byte. Boot classpath jar: its boot image is recompiled on the first boot.
- `/system/etc/sysconfig/colorport-pixelcamera.xml` declares only `PIXEL_2019_EXPERIENCE`, not the whole list of Pixel features, which other Google apps also read.
Tested live on the Pixel 8 (framework.jar and sysconfig bind-mounted, zygote restarted): Pixel Camera starts and works. Still missing: Google's TPU app service (`com.google.edgetpu.IEdgeTpuAppService`, part of the Pixel `system_ext` that ColorOS replaces); Pixel Camera only logs "Unable to initialize Firefly Processor", so at most an AI feature is missing. Two dead ends: same-size patches of Pixel Camera's own checks (it reads `Build` in about 30 places; its HDR+ engine still failed), and patching its APK at all (a bind-mounted modified `base.apk` in `/data/app` made Android remove the whole app on the next restart, because its signature no longer matched).

Space: super had 17 MiB free; Pixel Camera adds about 334 MiB compressed (lz4 -9 estimate), so `make_flashable.sh` now leaves out eight China-only apps from `my_stock/del-app` (Health, OPPOStore, BrowserVideo, KeKeThemeSpace, FamilyGuard, KeKeUserCenterMember, Gamecenter, OplusQuickGame; about 486 MiB compressed). Its drop list had been an unfilled `@DROP@` placeholder, so nothing was left out before. Not yet built as a full image.

**Fingerprint works on the bouncer (dexpatch `udfpsbouncer`, `SystemUI.apk`)**
After swiping up on the lock screen (PIN / face / fingerprint screen) the fingerprint did nothing. Capture `1128-1233-fingerprint-bouncer`: ColorOS switches the bouncer to its biometric state after about 1.5 s and starts fingerprint authentication (`isShow=true`, `startListeningForFingerprint`), and all 13 touches were inside the sensor (540,1763, r 101), but none reached `UdfpsController`: the AOSP touch overlay logged `update shouldHandleTouches=false`. AOSP's `DeviceEntryUdfpsTouchOverlayViewModel` stops handling touches while the primary bouncer shows and leaves that screen to the OEM's own icon path, which the port bypasses since v19. `UdfpsTouchOverlayBinder` now uses `true` instead of that value (same-size patch in `classes7.dex`): the overlay only exists while fingerprint authentication runs (ColorOS cancels it on the plain PIN bouncer) and it is a spy window, so touches outside the sensor still reach the PIN pad. Tested live on the Pixel 8 with the patched SystemUI bind-mounted: the phone unlocks with the fingerprint on the bouncer.
Also set: `persist.sys.block.fingerprint=false` (`FORCE_PROPS`, as in teozazaa's module; `FPBLOCK=1` keeps OPPO's `true`). It was tried first and did not fix this alone; the working test had both, so it is kept until tested without it. It switches off OPPO's "block policy", which holds a fingerprint unlock until OPPO's own finger-up path reports.

**OPPO Camera records video again (`patches/camconfig_x9.py`)**
Pressing record in Video mode only showed "hold for longer to record a video". The log showed why: recording started (HEVC encoder running) and the app stopped it about 0.1 s later. `Util.K0()` in OPPO Camera chooses OPPO's OZO surround audio unless the camera config has `com.oplus.surround.record.ozo.none.support`, or the audio HAL answers `surround_record` with something other than `ozo`; the Pixel answers nothing, so the app asked for an `audio/ozoaudio` encoder, which only OPPO phones have, never opened the microphone, and gave up. Since v41 the config is built from the Find X9's list, which doesn't have that key (the Find X9 has OZO). `camconfig_x9.py` now adds it, so OPPO Camera uses AAC. Tested live on the Pixel 8 with the new config bind-mounted over `/system/etc/camera/config/oplus_camera_config`: the app creates `audio/mp4a-latm`, opens an AudioRecord, the timer runs, and a 16 s clip is saved (1920x1080 HEVC, 569 frames, AAC 48 kHz). Noticed, not changed: that clip averaged 35 fps at the 60 fps setting in a dim room (the repeating request asks for 30-60 fps, so auto-exposure can lower it), and the audio is mono.

**OrangeFox mounts the ColorOS system ("No OS installed" fixed, `devtools/patch_vendor_boot.py`)**
After flashing the zip, OrangeFox warned "No OS installed" on reboot although ColorOS booted. OrangeFox's Pixel files in the recovery fragment of vendor_boot (`system/etc/recovery.fstab.<family>` and `system/etc/twrp.flags.<family>`) only know `/system` as ext4, so the recovery could not mount ColorOS's EROFS system; Android itself boots through the first-stage fstab, which already had the erofs line. `patch_vendor_boot.py` now also adds an erofs `/system` line in front of the ext4 one in every `recovery.fstab.*` (the layout OrangeFox already uses for malibu) and sets `/system` to erofs in every `twrp.flags.*`; `make_flashable.sh` runs it on the OrangeFox vendor_boot. Checked on the built vendor_boot: zuma's files are changed, a second run finds nothing to change, and the image keeps its size. The recovery ramdisk is recompressed with `lz4 -l -9`, as the first-stage ramdisk already was on the booting test phone. Not yet checked in OrangeFox on the phone. Side effect: this recovery can no longer mount an ext4 `/system` of another ROM through `twrp.flags` (`recovery.fstab` still lists ext4 second).

**All-in-one flashable zip for other users (`make_flashable.sh`, `devtools/bootimg.py`)**
The zip now also writes the boot partitions of the active slot, so a phone only needs the right Pixel bootloader:
- `boot` and `vendor_kernel_boot`: **now the phone's own kernel by default** (see "Flashable zip kept root" below); with `SULTAN=1`, the SULTAN17 kernel (github.com/Ante0/SULTAN17 Nightly, `Sultan_17.0.0-<cp2a|cp3a>_<zuma|gs201|zumapro>_<variant>.zip`, default `ksu-susfs`). Its `Image.lz4` goes into boot and its `dtb` into vendor_kernel_boot, as its AnyKernel3 zip does; `devtools/bootimg.py` does that without magiskboot (moves the AVB blob behind the bigger kernel and updates the footer; given the phone's own kernel/dtb it reproduces the phone's images byte for byte).
- `vendor_boot`: OrangeFox (github.com/leegarchat/twrp_device_google_pixels, default `OrangeFox-R12.0-16_beta_3_1-aio`), built on the PC with OrangeFox's own `install-linux-x86_64 install --file` plus the device's touch archive; `devtools/patch_vendor_boot.py` (moved into the repo) makes sure the first-stage fstab keeps its erofs `/system` line.
- `init_boot`, `dtbo`, `vbmeta`: the phone's (Pixel CP2A); vbmeta flags set to 3 (verification off).
The base images are read from the phone's active slot over adb (`$WORK/flashable/bootside`, `PULL=1` reads them again). The zip flashes from any Android build: the installer no longer compares the vendor partitions, and it does not stop on another bootloader. It only reports whether the phone's bootloader is the same as, newer or older than the one the zip was built on (build number at the end of `ro.bootloader`), with fastboot instructions for older ones. Bootloader and radio are never written from recovery (that skips the anti-rollback check; an older bootloader can hard-brick a Pixel). Each boot partition is written in 4 KiB blocks and read back. `devtools/lpsuper.py` now rounds super partitions to at least 1 MiB (the Pixel 8 super says 512 KiB, which made `flashzip.py` fail on a system image that wasn't a whole number of MiB). Tested on PC: the boot step with the real downloads, and the installer's write loop against fake partitions (all six byte-identical, with older, same, newer and unreadable bootloader versions). Flashed on the test phone: see below, the Sultan nightly was not newer. `BOOTSIDE=0` gives the old super-only zip; `SULTAN=0`, `SULTAN_VARIANT`, `SULTAN_ZIP`, `OFOX=0`, `OFOX_TAG`, `OFOX_ZIP` choose the parts.
**OrangeFox "No OS installed" (2): system first in super (`make_flashable.sh`)**
Even with the EROFS fstab lines, OrangeFox still said "No OS installed" after flashing the zip; the phone booted fine. Its log showed that `system_a` was never mapped: `/dev/block/mapper` had vendor_a, system_dlkm_a and vendor_dlkm_a, but no system_a. OrangeFox maps the super partitions in metadata order (fs_mgr `CreateLogicalPartitions`) and stops at the first error. Its startup helper has already mapped vendor_a for the touch modules, so it got `DM_DEV_CREATE failed for [vendor_a]: Device or resource busy`. The zip wrote system last (system_dlkm, vendor, vendor_dlkm, system), so system_a was never reached. A stock Pixel lists system first.

The zip now writes the super metadata in that order: system, system_dlkm, vendor, vendor_dlkm. Checked in OrangeFox:
- system_a maps by hand (`lptools_new --map system_a`) and mounts as EROFS, with ColorOS's `system/build.prop` there;
- the new metadata order dumps as system_a first.

Not yet tested with a rebuilt zip.

**Any bootloader version (`make_flashable.sh` firmware, `flash_update-binary.sh`, `devtools/flashzip.py` `fw:`)**
The zip now carries the firmware that matches its vendor: the active slot's bootloader partitions (`abl bl1 bl2 bl31 gcf gsa gsa_bl1 ldfw pbl tzsw`, the set a Pixel OTA updates; it differs between the test phone's two slots) and `modem`. They are read from the phone with the boot images, and the build checks that `abl` carries the bootloader version it records. `dram_train` (this phone's own DRAM training) and `dpm` (the same in both slots) are left out. The installer compares bootloader versions (`<board>-<android>-<build number>`):
- **Phone older** (same board, e.g. ripcurrent from Android 15/16): writes the zip's bootloader parts and modem to the active slot, as an OTA does. Every partition is checked for presence and size before anything is written; the firmware is written last (modem first), each one read back by SHA-1.
- **Same or newer:** kept. A bootloader is never downgraded, because Pixel anti-rollback can brick the phone.
- **Unreadable, another board, or a zip built without firmware:** kept, with the fastboot instructions.

Previously an older bootloader was only reported, and the newer vendor, kernel and modem software could then run on firmware made for another build (no signal or no boot). `FIRMWARE=0` builds a zip without firmware (+~250 MiB otherwise, mostly the 200 MiB modem partition). Tested: the decision logic for every case under dash, and packing plus write and read-back in a test zip. Not yet tested by flashing a phone that has an older bootloader.

The zip carries a `README.txt` (required bootloader/Pixel build, recovery steps, KernelSU manager, how to go back, credits) and the installer names teozazaa for the Dynamic Island patch.

**OPlus stability HAL (`build_stability.sh`, `IOplusProject`)**
ColorOS's `framework.jar`, `oplus-services`, `oplus-framework`, Bluetooth, EngineerMode and the power-key monitor in `lib_inputflingerEx.so` call `vendor.oplus.hardware.stability.oplus_project.IOplusProject`, which the Find X9 ships in its vendor partition; the Pixel has none (this is the HAL behind the 5 s power-key wait worked around with the `saupwk` props). `build_stability.sh` fetches Xia-s-Projekt/oplus-stability-hal v1.0.0 (pure Rust, checksum-pinned; same V1 interface hash as ColorOS's stub; links only against libc/libdl/liblog/libbinder_ndk, all symbols present in ColorOS's `libbinder_ndk.so`). `fix_boot.sh` installs it as `/system/bin/colorport-stability-service` with a framework VINTF fragment, running as system under the `shell` domain like the cryptoeng stub. Most OPlus `/proc` nodes it reads don't exist on Tensor, so it answers with empty/default values; the three V3-only calls are not implemented. The `saupwk` workarounds stay until the HAL is confirmed on the phone. `STABILITY=0` leaves it out.

**Power-key workaround only without the stability HAL (`persist.sys.saupwk_test`)**
`saupwkProcessKey()` in `lib_inputflingerEx.so` waits up to 5 s for `IOplusProject` on every power press unless `persist.sys.saupwk_test` is true. Measured on the Pixel 8 (real presses on `gpio_keys`, time from press to `PhoneWindowManager` seeing `KEYCODE_POWER`, `saupwk_test` off): 30-33 ms with the stability HAL running, 5065-5079 ms with it stopped; 32-46 ms with the workaround on. So with the HAL installed, `fix_boot.sh` now sets `saupwk_test` to false (build.prop and a `zygote-start` setprop in `colorport_stability.rc`, which also clears the `true` stored by older builds). With `STABILITY=0` or no fetched HAL, the old forcing moves to its own `colorport_saupwk.rc` and build.prop keeps `true`. `persist.sys.saupwk_en=0` and the theia `kp_freeze_detect` switch stay off in both cases. Not yet tested as a full image (init `.rc` changes can't be tested with a module).

**Test modules start the stability HAL (`make_module.sh`)**
Init reads `.rc` files before a KernelSU module mounts, so a `MODULE=1` test module never started the new service. When the module carries `colorport-stability-service`, it now also gets a `service.sh` that starts it after boot (as system, falling back to root) and writes what happened to `/data/adb/modules/colorport_dev/service.log`. This is only an approximation of the full image: the service runs in KernelSU's su domain and starts late, and servicemanager may already have loaded the VINTF manifests before the module merged the new fragment in; in that case registration fails with "not declared in VINTF" and only a full image can test it.

**Test module no longer merges `/system/bin` or `/system/etc/init` (stuck boot animation fix)**
The first v42 test module put the new `colorport-stability-service` into `/system/bin`. Because the file was new, `post-fs-data.sh` merged the whole of `/system/bin` from `/data/adb/colorport_merge` and bound it over `/system` during boot. On that boot Pixel's `insmod_sh_shiba` (`init.shiba.rc`) exited with status 1, so `vendor.all.modules.ready` was never set, the vibrator HAL (`vendor.vibrator.cs40l26`) never started, and system_server waited for it forever in `VibratorManagerService` (watchdog after 72 s, boot animation forever). Running the loader by hand set the props and the phone finished booting. The exact failing step under init was not pinned down (no SELinux denial was logged). New files in `bin/` and `etc/init/` directories now stay out of the mount (`unmounted/` in the module); `service.sh` starts the stability HAL from there. Tested on the Pixel 8 (installed module rearranged by hand to this layout): `insmod_sh_shiba` exits 0 again, boot completes in about 35 s, and the HAL registers. `service.sh` copies the binary to `/dev/colorport/` first, because `/data/adb` is root-only and the `system` user could not start it from the module folder; it also uses lowercase `ps -o` columns (ColorOS's toybox rejects `USER`), which had made it start a second copy as root. Verified: running as system, `getInterfaceHash` returns `87177176cb812e29538fd78965a31f1f545d2baa`, `get_eng_version` returns 6, `get_pcb_version` returns 0, and `platform_app` already looks the service up.

## v41

**Full-screen (panoramic) AOD can be turned on (dexpatch `panoaod`, `SystemUI.apk`)**
The Always-On Display page only offered "Partial screen". ColorOS decides at SystemUI start whether the panel supports panoramic AOD by asking OPPO's display panel HAL (`vendor.oplus.hardware.displaypanelfeature`) for feature 217; the Pixel has no such HAL ("displayPanelFeature is null or empty!"), so `oplus_keyguard_panoramic_aod_support` stayed 0 and the Aod app hid the option, although the feature list enables it (`com.oplus.systemui.panoramic_aod.enable`). `SmoothTransitionController.getDisplayPanelFeature()` now answers 217 itself with 12 (bit 4 panoramic, bit 8 all day; bit 2 smooth transition and bit 1 stay off, so the display still dozes as before). Other feature ids keep the HAL path. Tested live: both support settings read 1, "Full-screen AOD" appears and can be selected, and with the screen off the phone dozes (DOZE_SUSPEND, doze brightness 0.063) with the wallpaper, clock, widgets, media and notifications shown. `PANOAOD=0` leaves it out.

**OPPO Camera is the Find X9 camera (`patches/camconfig_x9.py`, dexpatch `camroot` and `cameis`, `devtools/decode_camera_config.sh`)**
OPPO Camera looked like a generic OPPO camera because it only got the Pixel's short feature list (18 keys, v37): the Find X9's own `oplus_camera_config` is encrypted for the Find X9's `libOplusSecurity.so`. It is now decoded once on the phone with that library (`devtools/decode_camera_config.sh`, 633 entries; the encrypted file has a 4-byte header, then `decode(buf, len, 1)`), cached in the work folder, and adapted at build time (no OPPO data in the repository). The full list breaks the Pixel; found by live tests and bisection:
- `com.oplus.capture.surface.decision.support`: the shutter waits for a capture decision from OPPO's image processor (APS) and no photo is saved (the blurry picture was only the quick thumbnail). Found by bisecting all 618 keys (11 runs).
- preview/capture HDR keys (`preview.hdr.*`, `common.cap.preview.sdr.to.hdr`, ...): harsh, over-contrasted preview, front and rear.
- APS-processing keys (`high.fps.video.preview.process.by.aps`, `init.aps.both.preview.capture.support`, ...): no preview in MASTER, XPAN and Night.
- OPPO EIS keys: OPPO's EIS runs in APS, so video had no stabilization.
- RAW10 / turbo RAW / MIPI capture and MediaTek keys.
These groups are left out and the Pixel's tested values replace the Find X9 ones (582 entries). Result, tested live: Find X9 UI (EV control, zoom points 0.6/1/2/3/6, HI-RES, MASTER), natural preview, MASTER/XPAN/Night previews, 4080x3072 photos, portrait photos.
- Video stabilization: the camera SDK sets Android's `CONTROL_VIDEO_STABILIZATION_MODE` only with `com.oplus.feature.video.super.eis.only.wide.support`, and then OFF unless OPPO's "super stabilization" is chosen; the Pixel's record template is OFF too. `camconfig_x9.py` adds the key and dexpatch `cameis` asks for ON in the other cases: the request now carries `videoStabilizationMode = ON` (Pixel EIS).
- Filters: OPPO Camera reads its filter LUTs (`filters_lut`, `filters_res`, `meishe_lut`) under its algorithm data root, `/odm` on the Find X9 - on the Pixel that is the Pixel's odm. dexpatch `camroot` changes the root string to the existing `/etc/camera/`, so the files are read from `/system/etc/camera/etc/camera/`, an isolated folder `fix_boot.sh` fills from the Find X9 odm (about 42 MB). Not yet confirmed that the filters apply.
- Portrait: a shot fired within a few seconds of switching into PORTRAIT can be dropped; the next one saves.
`CAMX9=0` keeps the short Pixel list. Without the decoded list the build keeps the Pixel list and says how to decode it.

**OPPO Camera filters (film looks) work: live preview and saved photos**
The filter button was missing: OPPO Camera offers filters only when the camera SDK's APS algorithm list (`oplus_camera_algo_switch_config`, encrypted on the Find X9 and unreadable here) lists `aps_algo_filter` for the mode. Five pieces, all tested live:
- `patches/camalgo_x9.py`: a plain algorithm list from the decoded Find X9 one (`devtools/decode_camera_config.sh` now decodes it too) with every algorithm off except `aps_algo_filter`, APS version 2 / mode 1 (what the patched SDK already used; the capture lists are only parsed in mode 1 or 2).
- Live preview: the Meishe engine (`libMsEffectSdk.so`) loads its renderer `libmsnativefilter.so` (Find X9 odm, EGL/GLES only) with `android_load_sphal_library()`; `patches/oplusstring.py` retargets that to `dlopen` and the renderer goes to `/product/lib64`. The renderer only runs on OPPO-group devices ("Current device is Google", "Authentication is not allowed."): it reads the port's own `ro.colorport.cam.maker=OPPO` instead of `ro.product.manufacturer` (same-size string patch). It then runs on the Pixel's Mali-G715.
- dexpatch `camsdkroot`: the SDK's filter engine reads `<model root>/etc/camera/{meishe_lut,filters_lut,filters_res}`, root `/odm` (the Pixel's); now `/etc/camera`, the same isolated folder as OPPO Camera (`camroot`).
- Saved photos: on the Find X9 OPPO's APS applies the filter. The port's APS replacement (`native/apsclient`) now reads `filter_type` from the capture parameters, loads the LUT (`meishe_lut` `.MS-LUT` files: N^3 RGB8 after a header; `filters_lut`: N^3 RGBA8; `800t.bin` -> `800t_sdr.bin`) and applies it per pixel with trilinear interpolation (4 threads, about 1 s for 4080x3072). Only the colour LUT: 800T's halation glow and grain are not reproduced.
- Filters are switched by swiping across the preview or in the filter panel; the panel's filter thumbnails stay blank (open).
Watermark: OPPO Camera turns the photo watermark on only with `aps_algo_watermark`, and then OPPO's APS draws it itself from a style id (`realme_brand_imprint_inspirationPhoto_1`; the parameter object carries no bitmaps). The app only frames the quick thumbnail. Reproducing OPPO's watermark renderer is out of reach for now, so `aps_algo_watermark` stays off (otherwise the thumbnail shows a frame the saved photo lacks).

**VoLTE registers again (dexpatch `mtkims`, `mediatek-ims-common.jar`)**
v40's VoLTE fix was undone by v40 itself: removing the MediaTek IMS app (`com.mediatek.ims`) also removed MediaTek's IMS binder (`mtkIms`). ColorOS's `ImsManager` is MediaTek's `MtkImsManager`, whose `getOrThrowExceptionIfServiceUnavailable()` demands that binder besides the real IMS service, so every IMS call threw "MtkImsService is unavailable" (106). `ImsPhoneCallTracker.startListeningForCalls()` failed, telephony never enabled VoLTE in Shannon IMS (its capability history stayed empty, no IMS PDN request), and both SIMs stayed unregistered (`isImsRegistered=false`, registration tech -1). The patch lets `MtkImsManager` work with Shannon alone:
- the service check needs only the IMS connection; `isServiceAvailable()` gives Android's answer;
- outgoing and incoming calls use Shannon's session (`createCallSession`, `takeCall`: MediaTek only wraps it);
- MediaTek-only extras (`setMTRedirect`, `fallBackAospMTFlow`, `hangupAllCall`, `setSipHeader`, `setCallIndication`, `setImsPreCallInfo`, `getPendingMtkCallSession`) do nothing, MediaTek's config object reports unavailable;
- the call-settings (UT) interface is null (MediaTek's needs its service; ColorOS's `ImsManager` has no own one to fall back to - an `invoke-super` crashed the phone app with `NoSuchMethodError`). Telephony skips a null UT interface.
Switching ColorOS to Android's plain `ImsManager` (`ro.vendor.mtk_telephony_add_on_policy=1`) was tried and crashes the phone app: OPPO's `OplusCallManagerImplExt` casts to `MtkImsManager` in 14 places.
Tested live (KernelSU test module, two DITO SIMs): both register over LTE (`isImsRegistered=true`, MmTel `Voice: true, SMS: true`), no phone app crash. Calls work over VoLTE (confirmed by the owner; the log shows an IMS call going active and ending normally). `IMS=0` leaves it out (and reverts it).

---

## v40

**OPPO Camera: PORTRAIT mode works on the rear camera (`patches/oplus_camera_config.pixel.json`)**
Portrait showed a frozen preview: the mode switch failed and retried every 100 ms. OPPO Camera asked the Pixel for a 4608x3456 YUV picture, which the Pixel's rear camera does not offer, so the camera driver rejected the session ("The stream is not available ... 4608x3456"). The Pixel camera config left out OPPO's portrait size keys, and without them the app falls back to a built-in 4608x3456. The config now sets them to sizes the Pixel supports: `com.oplus.tunning.back.portrait.normal.picturesize` and `com.oplus.portrait.mode.picture.size.1x` / `.2x` = 4032x3024 (the Find X9 uses 4096x3072). Tested live: the portrait session opens with 1440x1080 preview + 4032x3024 capture.

**OPPO Camera: Master and XPAN modes (launcher shortcuts and the mode bar)**
The camera icon's long-press shortcuts Master, XPAN and Hasselblad Hi-Res showed "Mode not supported in Camera on this device": OPPO Camera checks a feature switch per mode, and the Pixel camera config had none of them.
- Master: `com.oplus.feature.master.mode.version` 2.1 (Find X9 value). PRO becomes OPPO's MASTER mode (Auto / Pro), as on the Find X9. Tested: preview, photo saved.
- XPAN: `com.oplus.feature.xpan.mode.support`. Three more fixes were needed: the preview is a fixed 1920x864 in the app (dexpatch `camxpan`: 1920x960), the capture used two full-size RAW10 streams that only OPPO's image processor can turn into a picture (`camconfig_pixel.py`: preview + YUV capture like the photo mode), and the picture size was the Find X9's 7872x2912 (now 4000x2000, the Pixel's widest YUV size; the Pixel has no 65:24 size). Tested: preview, 4000x2000 photo saved. The first shot after opening XPAN came out black once.
- Hasselblad Hi-Res stays off: it is a 50 MP mode, and the Pixel 8 gives apps at most 12 MP (no full-resolution output), so the shortcut still says the mode is not supported.

**App lock / privacy password can be turned on (`fix_boot.sh`, cryptoeng stub service)**
Turning on the privacy password went through the whole setup and then failed ("savePassword false"). The cryptoeng stub (cyberphantom52/oplus_cryptoeng_stub) now keeps its data under a Keystore2 key and refuses to work unless it runs as the system user ("cryptoeng keys must be accessed as system UID 1000"); the port started it as root. The service now runs as `user system`, and init creates its folder `/data/vendor_de/0/cryptoeng` (system, 0700) in post-fs-data, since the system user cannot create it there. Tested live with the stub run as system in the same SELinux context: the password is saved ("User enrolled"), a wrong password is rejected, the right one is accepted, and turning it off deletes the data.

**VoLTE registers (Shannon IMS)**
VoLTE never registered, so on LTE-only networks (DITO) calls could not work over IMS. Three ColorOS settings meant for the Find X9's MediaTek modem were in the way:
- ColorOS's carrier config names the MediaTek IMS app (`com.mediatek.ims`) for every carrier, so telephony bound it instead of the Pixel's Shannon IMS. The MediaTek IMS app is now removed from the image when Shannon IMS is installed, so telephony binds Shannon (the device default).
- ColorOS's framework reports VoLTE as unavailable on this device (`config_device_volte_available`), so Shannon never tried to register ("4gEnhanced: false, VOC is NOT ready"). AOSP's override `persist.dbg.volte_avail_ovr=1` is now set.
- Shannon now takes its IMS settings from the carrier config (`persist.vendor.ims.common_update_imsconfig_by_carrierconfig_bool`), as on a Pixel with Google's carrier settings.
Tested live on two DITO SIMs: both register for VoLTE (voice and SMS over IMS). `IMS=0` leaves all of this out.

---

## v39

OPPO Camera: switching between 1x and 0.6x is seamless. Tested live: 1x -> 0.6x -> 1x -> 0.6x -> 2x -> 0.6x by tapping, every step reaches the camera, no blur and no session rebuild.

**1. One camera instead of OPPO's separate ultra-wide mode (dexpatch `camuw`)**
v38 enabled OPPO's "none SAT ultra-wide" mode, which OPPO treats as switching to another camera: each 1x <-> 0.6x step rebuilt the capture session behind a blur, and the zoom slider stopped at 1x. The Pixel's rear camera covers 0.549 to 8 on its own, so OPPO Camera now just gets a minimum zoom of 0.6 on the normal camera and sends the zoom ratio; the Pixel changes lens by itself while you zoom.

**2. The 0.6 button works every time (dexpatch `camuw`)**
A tap on 0.6 only set OPPO's "wide angle" flag, and the zoom changed only when that flag changed, so 0.6 -> 1x -> 0.6 did nothing the second time (the button showed 0.6x, the preview stayed at 1x). The tap now changes the zoom like the other buttons.

**3. Stale compiled code**
The port patches OPPO Camera in place, and ART kept running methods it had compiled from an earlier copy of the APK, so only part of the patched code ran. `colorport_settings.sh` now recompiles OPPO Camera once whenever the APK changes.

**4. Animated zoom buttons (new `patches/zoomease_dex.py`, dexpatch `camuw`)**
On the Find X9 the camera driver animates a zoom button tap (OPPO's "ease" command); the Pixel's driver jumps. OPPO Camera now gets one extra class (an added `classes35.dex`) that steps the zoom from the old to the new value over 300 ms, about 60 steps per second; the Pixel changes lens on the way (2x -> 0.6x). Dragging and pinching are unchanged. Hooked in by renaming one class reference in `classes12.dex` (same length, string order kept) and replacing the body of `ZoomMode.getRealZoomRatio()`.

**5. Zoom bar lower (dexpatch `camzoombar`, resources.arsc)**
The zoom buttons sit 60dp lower, just above the bottom of the photo preview.

**6. 0.6 button on every launch (dexpatch `camuw`)**
On some launches the zoom bar showed only 1x / 2: OPPO Camera read its feature switch before the feature list was loaded and fell back to a minimum of 1x. It now always takes the minimum from the camera (0.6 rear, 0.9 front: `com.oplus.camera.front.wide.zoom.min.value` in `oplus_camera_config.pixel.json`; the Pixel's front camera goes down to 0.896). OPPO's separate ultra-wide mode is now switched off in every launch.

**7. PRO mode (`patches/camconfig_pixel.py`)**
PRO mode asked for RAW streams from three rear cameras; on the Pixel they are all the same camera, six RAW streams, and the camera driver aborted ("raw_streams.size() <= 2") - which also stopped every other camera until it restarted. PRO mode now uses the photo layout with one RAW stream; preview, the manual controls and photos work.

## v38

OPPO Camera: 0.6x ultra-wide on the rear camera. Tested live: the zoom bar shows 0.6 / 1 / 2, the Pixel switches to its ultra-wide sensor (active physical camera 3) at 0.6, and the photo is saved with the ultra-wide view; 1x and the front camera still work.

**1. The 0.6 zoom point (dexpatch `camuw`, `OplusCamera.apk`, and `patches/oplus_camera_config.pixel.json`)**
OPPO Camera only offers the ultra-wide when its mode feature table lists it for the camera, which needs OPPO's camera HAL tags. That check now passes. Together with `com.oplus.feature.high.definition.support` and `com.oplus.need.set.zoomratio` in the feature list, the zoom bar's minimum is 0.6.

**2. Sending 0.6 to the camera (dexpatch `camuw`)**
OPPO Camera turned 0.6 into a zoom ratio of 1.0, because on the Find X9 a separate physical camera takes over. The Pixel's logical rear camera accepts 0.549 to 8 and picks the lens itself, so the app now sends the zoom shown in the UI.

**3. No RAW stream in the photo use cases (`patches/camconfig_pixel.py`)**
OPPO's photo use cases add a RAW stream on the rear camera. With a RAW stream the Pixel HAL locks the lead camera to the main sensor ("Lock lead camera to default camera Rear due to logical raw configured"), so at 0.6 the camera stayed on the main sensor. Photos use the YUV stream, so RAW is removed everywhere except the PRO mode use cases (`professional_*`).

## v37

OPPO Camera: 60 fps and 4K video. Tested live: a 32 s rear 1080p/60 clip recorded at 59.5 fps.

**1. OPPO Camera's feature values (`patches/oplus_camera_config.pixel.json`)**
`oplus_camera_config` lists OPPO Camera's per-device features (60 fps video, 4K, ...). The Find X9's copy is encrypted for `libOplusSecurity.so`, which only exists on the Find X9's odm, so it never decoded on the Pixel and every feature was off. A plain JSON file is read as is, so `fix_boot.sh` now installs a short list for the Pixel 8: 60 fps (720p, 1080p, 4K) and 4K video on the rear and the front camera. The full Find X9 list was tested decoded (`patches/oplusstring.py`) and breaks the Pixel's cameras (front camera, photo preview), so it is not used.
In low light the camera runs the 60 fps setting at a variable 24-60 fps (OPPO's dynamic frame rate), as on OPPO phones.

**2. APS replacement buffers (`native/apsclient`)**
Buffers handed over with a preview frame that are not shown (OPPO's helper streams in video mode) are released at once; before, the camera driver ran out of buffers. The shown frame keeps its own reference while OPPO Camera draws it; without it the photo preview went black after a few seconds.

## v36

OPPO Camera takes photos (front camera tested live over adb; JPEG saved to DCIM, shown upright).

**Why the shutter did nothing in v35, and the fixes (dexpatch `camconfig`)**
- The "APS capture algorithms initialising" flag is created as `true` in the `ApsAdapterImpl` constructor (v35 only stopped `init()` setting it). It now starts out false.
- `AlgoSwitchConfig.getSupportApsPreview()` reads the raw config values (APS version 2, mode 0), not the patched getters, so it said "no APS preview". Preview capture results never reached APS, the preview results had no metadata, and OPPO Camera never got a preview decision ("capture, decisionResult is null"). It now returns true.
- `BaseMode.checkMemoryState()` compares a shot's memory need with APS's runtime memory info, which the port's APS replacement doesn't have. Every shot failed with "CF_MEMORY_IS_NOT_ENOUGH". The check now passes.
- The capture log line read OPPO's upscale tags; it now logs only the timestamp.

**OPPO result tags (new dexpatch set `camresult`)**
The SDK reads OPPO vendor result tags with plain `CaptureResult.get()` / `TotalCaptureResult.get()`. For every tag the Pixel HAL doesn't define, that throws `IllegalArgumentException` ("Could not find tag for key 'com.oplus.aps.sat.snapshot.sensors.mask'"), and OPPO Camera crashed as soon as a picture was taken. All 41 such calls now go through the SDK's own `Util.getCaptureResultValue()`, which catches the exception, so missing tags read as null. `OplusCaptureResultImpl.get()` is redirected the same way. This set has no revert.

**Photo orientation and mirroring (`native/apsclient`)**
- The JPEG gets an EXIF orientation tag taken from the capture's `JPEG_ORIENTATION`.
- Front-camera photos are saved mirrored, as the preview shows them, when OPPO Camera's mirror setting is on (`mirror_enable` in the capture parameters; normally done by APS). The frame is kept as NV21 until `processImages()` brings the parameters, then mirrored and encoded.

## v35

OPPO Camera: mode switching, front camera, photo capture (capture is untested on the phone).

**1. No crash when switching modes (dexpatch `camconfig`)**
`Camera2Impl.closeOldSession()` called `CameraCaptureSession.close()`. That makes Android reconfigure the camera with no streams, and ColorOS's camera server passed the empty configuration on to the Pixel HAL. The HAL crashed in `BuildPipelines` ("configuration has: 0" cameras), and OPPO Camera crashed with it. The close is skipped now: the next session replaces the old one anyway. Confirmed working.

**2. Front camera (`patches/camconfig_pixel.py`)**
OPPO's front-camera use cases ask for a RAW stream, which the Pixel 8's front camera does not have ("The stream is not available, format: 32", session error 10002). RAW is removed from `front_*` use cases and from entries that name a front camera.

**3. Photo capture**
- dexpatch `camconfig`: `ApsAdapterImpl.init()` no longer marks APS's capture algorithms as "initialising". The port's APS replacement never reports them ready, so every preview result lost its decision and the shutter did nothing ("capture, decisionResult is null").
- `native/apsclient`: `addFrameBuff()` turns the full-size frame into NV21 and then JPEG with the SDK's own `ApsUtils` (as its NoneApsImpl does). `processImages()` returns the JPEG as a capture result (message type 1, buffer type 256).
- Preview results now carry the frame's camera role as the camera id (0 = rear, 1 = front), which OPPO Camera checks before it shoots.

**Still open**: no ultra-wide (OPPO Camera only shows 1x and 2x), and the photo has no OPPO processing.

## v34

OPPO Camera: live preview in photo mode. Tested live on the Pixel 8 over adb with the test module; video recording already worked.

**1. The port's own APS client library (`native/apsclient/apsclient.c`)**
OPPO's APS engine cannot run on Tensor (v32). The port now ships its own `libAPSClient-jni.so`, built with the NDK by `fix_boot.sh`. It implements the 31 JNI natives of the SDK's `APSClient`. Every preview frame given to `addPreviewFrameBuff()` goes straight back, unprocessed, as an APS preview result: an `ApsResult` with message type 2 holding the frame's image buffer, posted through `APSClient.postEventFromNative()`. The other calls report success. OPPO's `libAPSClient-cmd-jni.so` is removed so the SDK loads this library.

**2. SDK patches (dexpatch `camconfig`)**
- `AlgoSwitchConfig.getApsMode()` returns 1 (full APS). OPPO's encrypted algorithm switch config cannot be read here, so the SDK used to fall back to "no APS", which never delivers a preview frame.
- `FullApsImpl.isApsPreviewInit()` returns true. Preview init needs the same unreadable config; without it every frame was dropped.
- `AlgoSwitchConfig.getApsVersion()` returns 3. With version 2 (the fallback) OPPO Camera waits for APS to render into its own SurfaceTexture. From version 3 on, the app draws the APS result buffers itself (`PreviewShow`).

**Still open**: taking a photo (APS capture: `addFrameBuff` / `processImages`) is not implemented yet. The preview is the plain camera frame, without OPPO's processing.

## v32

OPPO Camera stage 4: from "no crash" to a camera session on the Pixel's camera HAL. Tested live on the phone over adb with the test module.

**1. SDK log back in logcat**
Once `libAPSClient-alog-jni.so` loads, the Camera Unit SDK sends every log line through OPPO's APS logger (`libalog.so`). That logger only exists on the Find X9's odm ("Could not load libalog.so from sphal namespace"), so the SDK went silent. `ALog.isEnable()` now returns false, and the lines appear in logcat again.

**2. Camera configuration adapted to the Pixel (`patches/camconfig_pixel.py`)**
- The `tuning_data_yuv` and `tuning_data_raw` streams are removed. Only OPPO's camera HAL reports their size, so the session failed with "appSurfaceSize is null" (error 10002).
- `raw16_output` is removed. On a Pixel it is the same RAW surface as `raw_output` ("Surface already has a stream created for it").
- Every OPPO vendor session mode (`0x8001` for photo, `0x800b` for video and so on) is set to 0, the standard mode. The Pixel HAL rejected them ("Unknown configuration mode 32769").

With these changes the Pixel HAL accepts OPPO Camera's session (preview 1440×1080, capture YUV and RAW 4080×3072), and preview frames arrive.

**3. Preview needs OPPO's APS engine (findings)**
OPPO's photo modes pass the preview through its APS image engine. OPPO Camera never hands its own preview surface to the camera for photo modes; its multi-camera modes do. So APS is the only thing that draws a photo preview, and with APS missing the preview stays black ("APS_MISS_FRAME"). A test that gave the app's surface to the session instead (`isPreviewProcessByAps` = false, `isReuseAppSurface` = true) configured the session, but the preview request then had no target at all. It was dropped again; `camconfig_apsbypass` can undo it.
APS itself cannot run on a Pixel. Its core, `libAlgoProcess.so` (9 MB, on the Find X9's odm), is built on MediaTek's camera stack: `libmtkisp_metadata_v3`, `vendor.mediatek.hardware.camera.isphal`, MediaTek gralloc extras and ION. The APS client talks to it through a function table (`gAPSOps`: create, addPreviewFrameBuff, addFrameBuff, process, destroy and so on). Getting a preview would need a replacement library that implements that table and copies preview frames to the screen.

---

## v31

OPPO Camera status (v31 test module, 6 November): the app no longer crashes. Its full interface is up (Pro, Video, Photo, Portrait, 1×/2× zoom), and it opens the Pixel's rear camera ("connect … camera ID 0", Pixel HAL session created). The preview stays black, because the app never configures a capture session. Its threads sit idle, waiting for an event that does not arrive. Next step: find what the Camera Unit SDK waits for after the camera opens.

**1. OPPO Camera: libvndksupport.so for the product namespace**
A test of OPPO Camera's linker setup on the phone showed the next blocker after `libCombineLutJni.so`. `libAPSClient-jni.so` and `libOplusStringJNI.so` need `libvndksupport.so`, which apps from `/product` can only use if it is a public library. It is the only dependency of the 39 my_product libraries that is not public. It is now added to `/system/etc/public.libraries.txt`.

**2. Testing with a module: turn off "Umount modules" for OPPO Camera**
KernelSU hides module mounts from apps without root, so OPPO Camera kept the original `/product/lib64` although the module had added the libraries (root saw them, the app did not). In KernelSU Manager, open OPPO Camera under Superuser and turn off "Umount modules".

---

## v30

**1. KernelSU test modules instead of full images**
Most test rounds change only a few files, but each one meant building, copying and installing an 8 GB image. fix_boot.sh now records a manifest of `/system` whenever it builds an image. With `MODULE=1` it applies every patch to the tree as usual, then skips the SELinux compile and the image, and runs `make_module.sh`. That script packs only the files that changed since the flashed image into a KernelSU module (`Downloads\ColorOS-port-test-module-<version>.zip`). Files that were removed, such as stale precompiled code moved out after a patch, become whiteouts. Install the module in KernelSU Manager and reboot. Some changes still need a full image: SELinux policy, new or changed init `.rc` files (init reads them before modules are mounted), and anything under `/my_product`. The script warns when a change falls into one of these. Remove the test module after flashing a new full image. For an image built before v30, record its baseline once with `bash make_module.sh --baseline`, which refuses if fix_boot.sh has run since that image was built. The manifest identifies files up to 4 MB by their content. fix_boot.sh rewrites many small files (init scripts, props) with identical content on every run, and comparing by date alone listed them as changed. A baseline recorded by the first v30 version still compares by date. KernelSU Next 3.x does not mount module files by itself (it leaves that to a separate "metamodule"), so the first test module was installed but never appeared in `/system`. The module now mounts its own files from `post-fs-data.sh`. A file that replaces an existing one is bind-mounted over it. A directory that gains or loses files is merged into `/data/adb/colorport_merge`, labelled like the original, and bind-mounted over it. `skip_mount` keeps a metamodule from mounting the files a second time. The mount log is in `/data/adb/modules/colorport_dev/mount.log`. KernelSU also removes module mounts from apps that have no root ("Umount modules", on by default), so OPPO Camera still did not see the camera libraries that the module added. Turn "Umount modules" off for that app in KernelSU Manager. A full image does not need this.

---

## v29

Based on the v28 tests from 6 November. v28 results: the fingerprint now works on the always-on display. OPPO Camera gets past its camera list and crashes later.

**1. OPPO Camera, stage 3: native libraries**
The camera SDK (`/product/framework/com.oplus.camera.unit.sdk.jar`) loads its native libraries through the product linker namespace, which only searches `/product/lib64`. OPPO ships these libraries in `/my_product/lib64`, so the first one failed ("dlopen failed: library "libCombineLutJni.so" not found"), and so would `libOplusStringJNI.so` and the rest. The 39 libraries in `/my_product/lib64` (39 MB, no name clashes) are now copied to `/product/lib64`. They are copied rather than linked, because the linker checks a library's real path. All of their dependencies are present in the image. `OPPOCAM=0` removes them again.

---

## v28

Based on the v27 tests from 6 November. v27 results: the long-press sensor works on the always-on display and wakes the phone ("long press: 512 1794 … 253 211"), but the fingerprint was not read. OPPO Camera gets past opening the camera and then crashes.

**1. Fingerprint on the always-on display, second attempt**
v26 sent the wake-up and the touch with Android's `input` command. Each call starts a Java process, so the touch reached the fingerprint sensor 0.7 seconds after the press. The `input` command also cannot send a contact size, so the sensor was told about a touch with no area (`major: 0, minor: 0`) and only got a partial read. `colorport_udfpsd` now creates its own virtual touchscreen (Linux uinput). It sends the wake-up key and a touch at the position and contact size the sensor reports, within about 0.15 seconds. It also checks the screen state through a property instead of `dumpsys`.

**2. OPPO Camera: only the Pixel's main cameras get a role**
The Pixel shows OPPO Camera six camera IDs (0 to 5), not two. v27's rule (role = camera ID) gave IDs 4 and 5 no role at all, and the app crashed on the empty entry in its camera list. It also labelled IDs 2 and 3 as wide-angle and front wide-angle, which they are not. Only cameras 0 (rear main) and 1 (front main) now get a role. The others stay unconfigured, as OPPO handles cameras it doesn't know.

---

## v27

**1. OPPO Camera, stage 2: camera roles**
OPPO's Camera SDK gives each camera a role (rear main, front main, wide, tele and so on) from a tag that OPPO's camera HAL adds to every camera, `com.oplus.supported.cameraid.type`. The Pixel's camera HAL has no such tag, so every camera was "not configured" and opening the camera failed ("get CameraIdType failed", error 10003). OPPO's role numbers start with 0 = `rear_main` and 1 = `front_main`, which matches the Pixel's camera numbering (camera 0 is the main rear camera, camera 1 the front camera). When the tag is missing, the SDK now uses the camera's own number as its role. Expect the next blocker after this, probably in OPPO's capture modes, which ask for further OPPO tags. A capture named `oppocamera` shows where.

---

## v26

**1. Fingerprint on the always-on display and with the screen off (first attempt)**
On a stock Pixel, Android's doze code arms the sensor hub's low-power long-press sensor (`com.google.sensor.long_press`) while the screen is off or showing the always-on display. When a finger rests on the fingerprint area, the sensor fires, and doze wakes the screen and passes a "finger down" to the fingerprint service. ColorOS replaces that doze code with its own always-on display, so the sensor was never armed and a finger on the sensor did nothing until the screen was tapped. A small native service, `colorport_udfpsd` (source in `native/udfpsd/udfpsd.c`, built with the Android NDK during fix_boot.sh), now arms the sensor. When it fires while the screen is not awake, the service wakes the screen and sends a touch at the sensor position, which is the path that already works after tap to wake. The sensor is proximity-gated, so it ignores presses in a pocket. The position defaults to the Pixel 8 sensor centre (540, 1745) and can be set with `UDFPS_X=` and `UDFPS_Y=`. `UDFPSD=0` leaves it out. Its log can be read with `adb logcat -s colorport_udfpsd`.

---

## v25

Based on the v24 tests from 6 November. v24 results: auto-brightness follows the light, fingerprint enrolment progresses and completes, face data can be cleared and a face added again, and reverse wireless charging charges another phone (an iPhone 12). App lock was tested without the cryptoeng stub, so it still failed (run `build_cryptoeng.sh` before `fix_boot.sh`).

**1. Backup face option removed**
The Pixel's face service holds one face per user, so a backup face can never be saved ("failed to save data"). With multi-face mode already off since v23, ColorOS still offered OPPO's "alternate face" option. `FaceUtils.isSupportAlternateFace()` now returns false, so the option is no longer shown.

**2. Reverse wireless charging indicator**
ColorOS shows reverse charging in the status bar and battery screens from the transmit state its battery service gets from OPPO's charger service ("charging", "enable" or "disable"). Without that service the state was always empty ("getBroadcastDataFromHal: wirelessEnable is null"). The battery service now reads the state from the property `wireless_reverse_chg_type`, which the reverse-charging bridge sets to `charging` or `disable` whenever it switches the Pixel's charger.

---

## v24

Based on the v23 test captures from 6 November (OPPO debug logs were on for the first time). v23 results: OPPO Camera now starts. Clearing face data, fingerprint enrolment progress, app lock, reverse wireless charging and auto-brightness in sunlight were still broken.

**1. Auto-brightness stuck at the minimum**
The Pixel's display configuration includes a lux-throttling limit: below 1000 lux, brightness may not exceed 0.3437892 on Android's 0-to-1 scale. ColorOS runs its brightness on its own 0-to-8191 scale and passes that value to the same limiter. The limit therefore clamped ColorOS's auto-brightness value (3767 at 95 lux) to the minimum, 222: "brtRange=[0.0, 0.3437892]". The screen sat at about 32 nits in any light, although the light sensor and ColorOS's curve were correct. The Pixel's lux-throttling entry is now skipped, which is how phones without one behave.

**2. Clearing face data**
ColorOS deletes faces through `deleteMainUserFaces`, which removes only faces listed in OPPO's own face records (used to keep study-space faces apart). A face enrolled through the Pixel's face service has no such record ("records is empty"), so nothing was ever removed. Every face now counts as the main user's.

**3. Fingerprint enrolment progress**
OPPO's enrolment screen takes the total number of steps from OPPO's fingerprint service, which reports 0 on a Pixel ("startEnrollment total 0"). With a total of 0, every touch counted as a finger offset instead of progress. OPPO's own fallback, which uses the first count plus one as the total, now also applies when the total is 0. The lock-screen fingerprint switches that ColorOS leaves unset on non-OPPO phones are turned on once (taken from the Xiaomi 14 ColorOS 17 DSU fixes).

**4. App lock (privacy password)**
ColorOS stores the privacy password through OPPO's cryptoeng service ("CE_CMD_PMS_ENROLL", "savePassword false"). On the Find X9 that service keeps the password in the phone's secure storage, and a Pixel has no such service. `build_cryptoeng.sh` builds cyberphantom52/oplus_cryptoeng_stub (GPL-3.0), a reimplementation of the same interface whose version hash matches ColorOS's client. If the stub has been built, fix_boot.sh installs it as a system service with its VINTF declaration. Its data is kept in `/data/vendor_de/0/cryptoeng` under its own key, not in secure hardware. `CRYPTOENG=0` leaves it out.

**5. Reverse wireless charging: readable log**
The bridge service runs, but its log could only be read as root, so the capture could not show whether it switched the Pixel charger. The log is now readable, records the battery level and charging state, and `capture.sh` reads it as root.

**6. OPPO Camera, status**
Stage 1 works: the app starts, reads its configuration and builds its feature tables. It now fails when opening the camera ("get CameraIdType failed"), because OPPO's SDK takes each camera's role (rear_main, front_main and so on) from a camera-HAL tag, `com.oplus.supported.cameraid.type`, that the Pixel's camera HAL does not provide. Stage 2 will supply those roles for the Pixel's camera IDs.

---

## v23

Based on the v22 test captures from 6 November. v22 results: face unlock enrols and unlocks, the flashlight and its slider work (level 1 = 33 mA, level 2 = 64 mA), tap to wake works on the always-on display, the half-dim screen at power-on is gone, and the always-on display shows the fingerprint icon once it is enabled in Settings.

**1. Face unlock: backup face and clearing face data**
The Pixel's face service keeps exactly one face per user. When OPPO's Settings enrols a second ("backup") face, the service stops itself ("Check failed: !IsEnrolled()"), and Settings reports "failed to add face data". OPPO's clear-all path in multi-face mode first sends a command to OPPO's own face service, which a Pixel doesn't have, and never reached Android's face removal (no removal request appears in any capture). Settings now treats the phone as single-face: the backup-face option is gone, and clearing face data uses Android's normal removal. `FACECAM=0` leaves it out.

**2. OPPO Camera, stage 1**
The app stopped because OPPO's Camera Unit SDK found no device configuration ("checkAuthenticationPermission, config file not exist"), so the feature table stayed empty and the app crashed (`FeatureManager`). That configuration lives on the Find X9's odm partition (`/odm/etc/camera/config`), which a GSI cannot use, because the Pixel keeps its own odm. The build now extracts the Find X9 odm image once (about 3.3 GB, 10 to 15 minutes on the first run), copies its 20 camera configuration files to `/system/etc/camera/config`, and points the SDK there. Expect the app to get further and then stop at the next missing piece, most likely OPPO's camera metadata from its MediaTek camera HAL. A capture named `oppocamera` shows where. `OPPOCAM=0` leaves it out.

**3. OPPO debug logs actually on**
v22 set `persist.sys.assert.panic=true` as a build default, but the phone had a saved `false`, which wins over a default. Init now sets it back to true whenever it is false.

---

## v22

Based on the v21 test captures from 6 November and a face-enrolment log from MistOS. v21 results: the dim screen while enrolling a fingerprint is gone, Bluetooth works (the Soundcore R50i NC pairs) once HCI snoop logging is on, and the hotspot works. Still open after v21: flashlight, face unlock, tap to wake, enrolment progress, app lock, auto-brightness (see below).

**1. Face unlock: the real cause**
The MistOS log settled it. Google's own enrolment screen gives the face service a 1080×1080 preview, which the Pixel front camera offers. OPPO's enrolment screen (FaceEnrollNewActivity) sizes its preview from its layout, which is 840×840 pixels on the Pixel 8. The front camera has no 840×840 output in any format ("None of the available stream configurations matched stream: format: 4, width: 840, height: 840"), so the session fails and the face service's watchdog stops it ("failed to add face data"). OPPO's preview surface is now fixed at 1080×1080, as OPPO's older enrolment screen already does for its 3D-face path. The stream format rewrite that v21 changed in `libcameraservice.so` is stock Android behaviour (MistOS does the same), so v22 restores the original library. `FACECAM=0` leaves the new patch out, and `CAMFMT=1` keeps the v21 library patch.

**2. Flashlight: dim light, flicker and slider**
v21 scaled only the level used when the torch is switched on. The slider goes through a second path: OPPO converts its levels 1 to 4 to torch strengths only when the camera's maximum strength is known, and that value is never filled in, so the raw level (1 to 4 out of 45) reached the torch. The torch came on at the Pixel default, then dropped to level 4 (10 mA), which caused the flicker. The slider levels now map to 12, 23, 34 and 45. The strength the camera reports back is converted to OPPO's levels again, so the slider shows the right position.

**3. Tap to wake on the always-on display**
The v21 capture showed that Android's window manager had found the Pixel tap sensor but kept the wake gesture off, because ColorOS gives the window manager 0 for `wake_gesture_enabled` although the setting reads 1. The window manager now uses `double_tap_to_wake`, the setting of ColorOS's double-tap-to-wake switch, which it receives correctly. It is turned on once at boot.

**4. Bluetooth**
With HCI snoop logging switched on, the Bluetooth stack no longer crashes while scanning, and the Soundcore R50i NC pairs. The build now sets `persist.bluetooth.btsnooplogmode=full` as the default (a value set on the phone wins). `BTSNOOP=0` leaves it out.

**5. OPPO debug logs**
OPPO's apps only write their info and debug messages when `persist.sys.assert.panic` is true. The enrolment animation, app lock and brightness code report their decisions only there, so the v21 captures could not show why they fail. The build now sets it. `DEBUGLOG=0` leaves it out.

---

## v21

Based on the v20 test captures from 5 November. v20 results: swap now works (3.8 GB zram in use), the battery capacity shows 4575 mAh, and auto-brightness now reads the Pixel's corrected sensor but still sets brightness too low (see Known Issues).

**1. Tap to wake (screen off and always-on display)**
v20's setting had no effect, because ColorOS's always-on display replaces the Android doze code that uses it. Android's window manager has its own wake gesture, which wakes the screen when a one-time wake-up sensor fires. It is now connected to the Pixel's tap sensor, which is proximity-gated so it ignores taps in a pocket, and the gesture is switched on once. This changes `framework.jar`, so Android recompiles its startup code on the first boot, and that boot takes longer. `TAPWAKE=0` leaves it out.

**2. Half-dim screen at power-on and dim screen while enrolling a fingerprint**
Both came from OPPO's fingerprint dim layer, a dark overlay OPPO uses on screens without local high-brightness mode. It appeared once v20 made OPPO's fingerprint display start. ColorOS asks OPPO's display service whether the screen has local high-brightness mode. That service does not exist on a Pixel, so the answer was no, although the Pixel's fingerprint service already lights the sensor area itself. ColorOS now treats the screen as having it.

**3. Fingerprint enrolment progress**
OPPO's enrolment animation has 20 steps and ignored every update above 20 ("remaining invalid"). The Pixel's sensor counts down from 38 in steps of 2, so the progress never moved. The value is now halved before OPPO checks it.

**4. Flashlight**
ColorOS's flashlight slider has four levels and passed them to the Pixel's torch unchanged. The Pixel's scale runs from 1 to 45 with a default of 21, so the light came on at the default, then dropped to level 4 (about 10 mA instead of 58 mA). That caused the flicker and the dim light. The four levels now map to 12, 23, 34 and 45.

**5. About phone: processor**
ColorOS looks the processor name up in a list of OPPO phones. When the name is not in the list, it shows the number of cores instead, and that display only knows 1, 2, 4 and 8 cores. Tensor G3 has 9, which showed as "single-core". It now shows the processor name (Google Tensor G3).

**6. VoLTE (first attempt)**
The Pixel's phone settings, which ColorOS already applies, point telephony to Shannon IMS. That app lives on the Pixel's system_ext partition, which ColorOS replaces, so no IMS service was found. Shannon IMS and Shannon RCS are now copied from the Pixel factory image together with their permission files. The Pixel's IMS media service is left out, because it requires Google's platform signature. `IMS=0` leaves all of this out.

**7. Reverse wireless charging (first attempt)**
ColorOS's Battery app stores its reverse-charging switch as a setting and asks OPPO's charger service, which is absent, to start transmitting. A small boot service now waits for that setting to change and switches the Pixel's wireless charger to transmit mode (`/sys/class/power_supply/wireless/device/rtx`). It uses no power while idle. Its log is at `/data/local/tmp/colorport_rtx.log`.

**8. Face unlock**
ColorOS uses the Pixel's own face unlock service, and it opens the front camera correctly. The failure comes when it sets up its 840×840 face stream. ColorOS's camera server rewrites the stream's format from RGB_565 to the generic "implementation defined" format. This rewrite is an old Android rule for graphics-only buffers. The Pixel camera offers this hidden face stream only in its original format, so it rejects the session ("None of the available stream configurations matched stream: format: 34, width: 840, height: 840"). The face service then waits until its watchdog stops it ("RgbCamera::Open has timed out"), and setup reports "failed to add face data". The camera server now keeps the rewrite for the three RGBA/RGB formats it was meant for and leaves RGB_565 alone. This is a one-instruction change in `libcameraservice.so`. `FACECAM=0` leaves it out.

**9. Auto-brightness: learned curve reset**
With v20's sensor fix, ColorOS reads correct light levels (5 to 106 lux in the capture), but it still chose 32 nits in 106 lux. When auto-brightness is switched on, ColorOS takes its brightness from the curve it learned from slider drags. Until v19 every drag was recorded against the raw sensor's 2.6 lux, so the learned curve is far too dark, and it was never re-evaluated afterwards. OPPO's learned data (`/data/oppo/coloros/deepthinker/brightness/spline/`, `/data/system/aibrightness.csv`) and the stored last value are now cleared once, early in boot.

**10. Capture additions**
`capture.sh` now also saves the display and brightness state, the sensor list, system settings, the vibrator, the hotspot and tethering state, the IMS state, and the reverse-charging log. It also collects Bluetooth HCI snoop logs from every location the stack uses. ColorOS has no developer-options switch for the snoop log, so enable it with `adb shell su -c "setprop persist.bluetooth.btsnooplogmode full"`, then turn Bluetooth off and on.

---

## v20

**1. Auto-brightness**
ColorOS's brightness engine was given Android's standard light sensor. On a Pixel that is the raw sensor under the display, which reads about 2.6 lux in a lit room because Google corrects its readings in the sensor hub. The screen therefore stayed dim, and every slider adjustment was rejected as abnormal. ColorOS now uses the Pixel's corrected auto-brightness sensor (`com.google.sensor.auto_brightness`). Its sensor number is read from the device data, so other Pixels need a fresh `collect_device.bat` run (see change 8).

**2. Tap to wake**
OPPO's double tap needs OPPO's touch firmware, which sends nothing from a Pixel's screen while it is off. The Pixel wakes through its own tap sensor, which Android's doze code in ColorOS still supports, but only when the tap gesture setting is on, and ColorOS never sets it. A boot script now turns it on once, so a later choice in settings is kept.
Test on v19 without rebuilding: `adb shell settings put secure doze_tap_gesture 1`, then turn the screen off and tap it.

**3. Fingerprint ring on the lock screen**
OPPO's ring only appears while OPPO considers the fingerprint client running. That check asks OPPO's fingerprint service, which on a Pixel never has a current client ("current client is null"), so the ring window was never created. SystemUI now treats the client as running. Unlocking was already working.

**4. About phone: processor and battery capacity**
The processor now shows the device's chip (Google Tensor G3 on the Pixel 8, taken from the device data for other Pixels). The battery capacity now shows the device's typical capacity (4575 mAh on the Pixel 8) instead of Android's default of 1000 mAh. Settings is changed to always read the capacity property. Both values can be overridden with `CPU_NAME=` and `BATTERY_MAH=`.

**5. No OPPO code in the build files**
The v13 fixes for random restarts (battery statistics) and false charging warnings were stored as complete copies of OPPO's code files, 12 MB each. Each is a one-byte change, so they are now small byte patches like the other fixes. All code patches go through `patches/dexpatch.py`, which checks the exact original instructions and refuses any other ColorOS version.

**6. Graphics service crash loop (experiment, off by default)**
OPPO's extension to the graphics service crashes it about 25 times an hour. `GPUEXT=0` leaves the extension out. This is not yet tested on a phone.

**7. Memory: swap and memory reclaim**
The phone ran with no swap at all. The Pixel sets up compressed swap (zram) with Tensor's compression engine (`lz77eh`), but under ColorOS nothing selected that engine first. The kernel fell back to `lz4`, which it cannot initialise, and swap setup failed ("Cannot initialise lz4 compressing backend", "mkswap failed"). OPPO's memory scripts then tried again with Find X9 values. They also turned off the kernel's multi-generational memory reclaim (MGLRU), which the Pixel's kernel is tuned for. With no swap and little free memory, the phone spent much of its time reclaiming memory: about 78% I/O wait and heavy kernel worker load in the captures. This explains much of the heat, the stutter and the low benchmark scores. The compression engine is now selected right before the Pixel's own swap setup, and OPPO's memory scripts no longer start.
Check after boot: `adb shell cat /proc/swaps` should list `/dev/block/zram0`.

**8. Device data collection**
`collect_device.bat` now also saves the phone's sensor list, which provides the auto-brightness sensor number.

**9. Analysis tools**
Added `devtools/dextool.py` (lists, disassembles and cross-references the code in APK and JAR files, without Java) and `devtools/arsc.py` (reads the values in overlay and framework resource files). All v20 fixes were found with them.

---

## v16–v19: Fingerprint

**1. Fingerprint hardware service selection**
OPPO's fingerprint service only uses the newer (AIDL) fingerprint hardware interface when `vendor.fingerprint.aidl.support=1`. Otherwise it waits for an older interface that the Pixel does not have, and fingerprint setup closed immediately. The property is now set at early boot.

**2. Sensor type and position**
ColorOS reads the sensor type and icon position from properties that the Find X9 sets and the Pixel does not. They are now set for the Pixel 8's optical under-display sensor (centre 540,1763, diameter 202).

**3. Touches reach the Pixel fingerprint sensor**
ColorOS's SystemUI sent the sensor area to OPPO's own fingerprint display, which never tells the Pixel's fingerprint service that a finger is down, so nothing was scanned. SystemUI now runs OPPO's ring display and Android's standard sensor-area handling together, and OPPO's pressed-icon window can no longer block the touch. Enrolment and unlocking work.

---

## v15

**1. Power button delay on wake**
Patched `libcomposer_ext.so`. Every time the screen turned on, ColorOS's surfaceflinger tried 21 times, 100 ms apart, to connect to a MediaTek display extension that does not exist on a Pixel. This delayed screen wake by about 2.4 seconds. The patched library makes a single attempt with no wait. The patch tool checks every original instruction first and refuses any other version of the library.

---

## v14

**1. Support for other Pixel devices**
`fix_boot.sh` now accepts device data collected from another Pixel, for example `bash fix_boot.sh device_cheetah`.
- The device name, vendor security policy, density and punch-hole position are taken from that data. The punch-hole position is calculated from the device's own cutout description.
- The Titan M2 provisioning declaration is added only when the device's vendor does not declare it already.
- Images for other devices are saved under their own name, so they cannot be sideloaded to the Pixel 8 by mistake.
- Running the script without an argument still builds the Pixel 8 image.

**2. Device data collection**
Added `collect_device.bat`, which collects a phone's vendor security policy, manifests, overlays, properties and screen data into one zip, with no root needed.

**3. Simple log collection**
Replaced `logs.bat` with a short batch file that collects logs from any Android phone and saves them next to `adb.exe`.

**4. Phone service and modem crash loop**
Removed the Opportunistic Network Service (ONS). It crashed the phone service every three to four seconds on carriers that request opportunistic-network provisioning, because ColorOS does not declare the eSIM feature. Each crash restarted the radio, which also caused heat and stutter.

**5. CPU frequency limits**
Disabled ColorOS's `horae` and `thermald` daemons. Both are built for MediaTek chips and held the CPU clusters far below their normal maximum. The Pixel's own thermal service and the kernel's thermal limits remain active.

**6. Background retry daemon**
Disabled OPPO's `criticallog` daemon, which retried a Find X9-only hardware service every five seconds from boot onwards.

**7. Remaining OPPO product files**
Added the rest of `my_product/product_overlay` to `/product`: the camera SDK's precompiled code, the camera's default permissions, and OPPO ringtones and notification sounds. The Find X9 overlay packages are still excluded.

**8. Bluetooth module removed**
Removed the MistOS Bluetooth module that was added in v13.

**9. Build reliability**
The tools step now installs only missing packages, shows installation errors, and always prints error messages to the screen.

---

## v13

**1. Random system restarts**
Corrected the battery-statistics code in `services.jar`. It read the modem's per-network activity data with a key lookup (`SparseArray.get`) instead of a position lookup (`valueAt`), which crashed Android's core system service.

**2. False charging warnings**
Corrected OPPO's battery code in `oplus-services.jar` so that it reports a status code of 0 instead of -1 when OPPO's charger hardware service is absent. This removes the "not charging" status and the high-voltage notification.

**3. Power button delay on power-off**
Set `persist.sys.saupwk_test=true`. This makes OPPO's power-key monitor return before its five-second wait for a Find X9-only hardware service.

**4. Bluetooth module experiment (removed in v14)**
Added MistOS's standard Bluetooth module. It had no effect, because ColorOS keeps its Bluetooth stack in a system app and in the framework, not in a module.

**5. OPPO Camera SDK**
Added OPPO's camera SDK and its library registration to `/product`.

**6. Boot animation**
Added the tethering library that ColorOS's modified `libandroid.so` requires, so the boot animation now appears.

**7. Reduced log activity**
Set `log.tag.GED=S` and `log.tag.hwc-display=I`, which removes about 870 log lines per second that were written on every frame.

**8. Dynamic Island position**
Moved the camera-hole position up by one pixel, to `503,28:577,101`.

**9. System app removal (Tier 1)**
Removed 18 applications that do not work on a Pixel. They are moved to `removed_apps` so they can be restored.

**10. Diagnostic capture additions**
Extended the capture script with complete crash reports, crash dumps, SIM and mobile data state, power-key settings, battery and charger readings, and the boot timeline.

---

## v12

**1. Unlock crash after reboot**
UniRender is now disabled on every boot, because ColorOS saves a setting that re-enabled it from the second boot onwards.

**2. Vibration**
Removed OPPO's linear-motor feature flags so that ColorOS uses standard Android vibration.

**3. Device brand**
Set `ro.product.brand=OPPO`, which allows OPPO Browser and the Breeno assistant to run.

**4. Power button (first attempt)**
Set `persist.sys.saupwk_en=0` and turned off OPPO's key-press freeze detector. This did not resolve the delay; see v13, change 3.

---

## v11

**1. OPPO UniRender disabled**
Set `ro.oplus.sys.unirender.composeuni.enable=0`, which resolves the surfaceflinger abort that restarted the setup wizard.

**2. Display density**
Changed the screen density from 560 to 420.

**3. Colour mode**
Changed `persist.sys.sf.native_mode` from 301 to 2.

**4. Status bar and punch-hole position**
Set the camera-hole position to the Pixel 8's punch-hole and removed the Find X9's under-display light-sensor region.

---

## v10

**1. Framework manifests restored**
Restored the original framework manifests, which undoes the v9 manifest change. SIM service is functional.

---

## v9

**1. Dual-SIM configuration**
Set `persist.radio.multisim.config=dsds`, which stops the phone service crash loop and the repeated restart of the setup wizard.

**2. Framework manifest reduction (reverted in v10)**
Removed OPPO and MediaTek hardware-service declarations to reduce button delay. This stopped surfaceflinger from starting and did not reduce the delay.

---

## Initial Bring-up (v1–v8)

**1. Image build process**
Added a build process that extracts the hardware-independent partitions from the Find X9 firmware (system, system_ext, product and the my_* partitions) and merges them into a single system-as-root image. The EROFS tools are built from source so that the original SELinux labels and file capabilities are kept.

**2. SELinux policy compilation**
The ColorOS platform security policy is compiled against the target device's vendor policy with secilc 3.11, the same compiler Android's init uses. Conflicting statements are removed automatically, and domains that would block boot are set to permissive.

**3. Hardware property separation**
Removed the Find X9-specific boot, vendor, odm and remote-provisioning properties from the ColorOS property files, so that the Pixel's own values apply.

**4. Keystore and StrongBox (Titan M2)**
StrongBox is no longer forced into remote-key-provisioning-only mode. The Titan M2 remote provisioning interface is declared in the framework manifest, which allows keystore to start.

**5. Display service start order**
Removed surfaceflinger and the boot animation from the early "animation" start class, where ColorOS's surfaceflinger could not load its statistics library.

**6. Boot logger**
Added a boot logger that writes to /metadata and pauses when space is low.

**7. Memory configuration**
Set Dalvik heap values suited to the Pixel 8's memory.

---

## Known Issues

**1. Auto-brightness level**
The light readings have been correct since v20, and v21 cleared the curve ColorOS learned from the wrong readings. In the v21 capture the Pixel sensor read 7 to 9 lux and ColorOS chose 29 to 31 nits. The Pixel's own curve gives 24 to 32 nits for that light, so auto-brightness matched stock behaviour there. To find what is still wrong, capture it in a bright place (near a window or a lamp) with auto-brightness on, and note whether moving the slider changes the brightness.

**2. Bluetooth**
Works with HCI snoop logging on (v22 change 4). Without it, ColorOS's MediaTek-modified stack sends the Pixel's Broadcom chip MediaTek-only commands (`0xFD5F`, `0xFC51`), the chip stops answering ("HCI timeout"), and the stack restarts.

**3. SIM numbering and mobile data SIM**
In the v21 capture, slot 1 holds the physical SIM (0993…, subscription 3) and slot 2 holds the eSIM (0994…, subscription 2). ColorOS does not recognise the eSIM as embedded, because the Pixel's eSIM is not an OPPO one. Android picked subscription 2 (the eSIM) for mobile data by itself at boot. If you select the other SIM for mobile data in Settings and data stays on the eSIM, capture it right after selecting (`capture.sh simdata`).

**4. Face unlock**
Works since v22 for one face. The Pixel's face service supports only one face, so there is no backup face (v23 change 1).

**4b. Fingerprint on the always-on display**
v26 change 1 (first attempt, untested).

**4c. Mobile data switches back to the eSIM**
In the v22 capture, selecting SIM 1 (0993) for data worked, and about 20 seconds later data moved back to the eSIM. ColorOS's smart dual-SIM data switching is the likely cause. Turn off ColorOS's smart dual-SIM/data-switch options under SIM & network settings and test again.

**5. Fingerprint enrolment progress and app lock**
Since v21, Settings receives the halved count (19, 18 … 0) and enrolment completes, but OPPO's animation still does not move. App-lock setup returns to the start screen after the security question, without an error. Both report their reason only in OPPO's debug log, which v22 turns on (change 5). Capture both again on v22.

**6. Always-on display fingerprint icon**
Shows once enabled in ColorOS's settings (v22 test). See 4b for reading the fingerprint there.

**7. Graphics service crash loop**
OPPO's extension to the graphics service still crashes it several times an hour (`GPUEXT=0` leaves the extension out; not yet tested).

**8. Vibration feel**
Vibrations use plain Android on/off patterns since v12 and feel harsh. OPPO's own haptic patterns require OPPO's vibrator extension.

**9. OPPO Camera**
Port in progress (v23 stage 1: device configuration; v27/v28 stage 2: camera roles; v29 stage 3: native libraries). It stopped at start-up because OPPO's camera feature table (FeatureManager in OPPO's camera SDK) was empty. On the Find X9 the camera HAL and the odm partition fill it, and neither exists on a Pixel. A port is possible, but it means recreating OPPO's feature table and camera metadata one blocker at a time, and OPPO's image processing (it runs in OPPO's MediaTek camera HAL) would still be missing. This is planned after the current fixes are confirmed.

**10. Thermal throttling during heavy use**
The Pixel's own thermal protection lowers CPU limits at about 39–41 °C skin temperature.

**11. Missing-service retries**
`servicemanager` retries two missing services once a second (MediaTek `ILbs`, OPPO `ICharger`), which floods the logs.

**12. Colours changing suddenly**
Not yet diagnosed. A capture taken right after it happens is needed.

**13. eSIM management**
Adding or switching eSIM profiles is not available, because ColorOS does not include Google's eSIM manager.
