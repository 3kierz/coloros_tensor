# ColorOS 17 (OPPO Find X9, PLJ110_17.0.0.101 CN01) Port for Google Pixel: Changelog

Primary target: Google Pixel 8 (shiba, Tensor G3). From v14 on, the build can also target other Pixel devices; the Pixel 7 Pro (cheetah, Tensor G2) has been tested.

All builds are tested through Dynamic System Update. Version numbers were not recorded for every early change, so the changes before v9 are grouped as Initial Bring-up, and v16 to v19 (fingerprint work) are grouped together.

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

**1. Always-on display (Pixel 8 and Pixel 7 Pro)**
ColorOS turns the screen off and relies on OPPO's display hardware to keep the clock lit. A Pixel needs Android's standard DOZE state for this, so the clock disappears or never appears on the panel. Surfaceflinger also reports that the Pixel's display does not support the DOZE_SUSPEND power mode. A fix in `services.jar` is proposed and awaits approval.

**2. Fingerprint enrolment progress**
Enrolment works, but OPPO's enrolment screen shows no progress while the finger is scanned.

**3. Face unlock**
ColorOS uses the Pixel's own face unlock service, but that service crashes repeatedly because it cannot open the front camera in time ("RgbCamera::Open has timed out"). The cause is still being investigated.

**4. Reverse wireless charging (Battery Share)**
Does not work yet. On a Pixel it is controlled through Google's wireless charger service, which ColorOS does not use. No log has been captured yet.

**5. VoLTE**
The Pixel's IMS service (Shannon IMS) is installed on its system_ext and product partitions, which ColorOS replaces. ColorOS only includes MediaTek's IMS service.

**6. Thermal throttling during heavy use**
The Pixel's own thermal protection lowers CPU limits at about 39–41 °C skin temperature. Charging from a computer while running scrcpy reaches this point quickly.

**7. Bluetooth**
ColorOS's OPPO-modified Bluetooth stack does not find the Soundcore R50i NC with the Pixel's controller.

**8. OPPO Camera**
The app starts further than before but stops while it sets up its camera modes, because it expects OPPO camera features that are absent. Open Camera works.

**9. Vibration feel**
Vibrations use standard Android on/off patterns since v12, so they feel rougher than on the Find X9 or on Pixel software.

**10. Colours changing suddenly**
Not yet diagnosed. A log captured right after it happens is needed.

**11. eSIM management**
Adding or switching eSIM profiles is not available, because ColorOS does not include Google's eSIM manager. Profiles that are already active continue to work.
