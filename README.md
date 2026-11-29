# ColorOS 17 on Google Tensor Pixels

Build scripts and patches that turn the ColorOS 17 firmware of the OPPO Find X9 (PLJ110_17.0.0.101 CN01, MediaTek) into a system that runs on Google Pixel phones with Tensor chips. ColorOS replaces the Pixel's system; the Pixel keeps its own vendor, kernel and firmware.

- Main target: **Pixel 8 (shiba, Tensor G3)**
- Also built for: Pixel 7 Pro (cheetah), Pixel 7 (panther). Any Pixel can be added with `collect_device.bat`.
- What changed in each version: [CHANGELOG.md](CHANGELOG.md)

There are two ways to install it:
- **Flashable zip** (OrangeFox / TWRP): installs ColorOS as the phone's real system. It brings its own kernel, recovery and firmware, so it works from any Android build.
- **Dynamic System Update (DSU)**: boots ColorOS as a temporary system next to the installed ROM.

> This repository contains **no OPPO or Google files**. Every fix is either a script or a small byte patch that checks the exact original code before changing it. You need your own copy of the Find X9 firmware.

## Status (v42)

| Area | State |
|---|---|
| Boot, setup, mobile data, Wi-Fi, hotspot | Works |
| Swap / memory (heat, performance) | Works since v20; thermal polling every 5 s since v42 |
| Fingerprint unlock + lock-screen icon | Works since v20; on the swiped-up lock screen (bouncer) since v42 |
| Fingerprint on the always-on display | Works since v28 |
| Fingerprint enrolment | Works since v24 (no dim screen since v21) |
| Face unlock | Works (one face; clearing works since v24; backup-face option removed in v25) |
| Tap to wake (screen off / AOD) | Works since v22 |
| Auto-brightness | Works since v24 |
| Flashlight brightness / slider | Works since v22 |
| About phone: battery capacity, processor name | Works since v20 / v21 |
| Dynamic Island | Fitted to the Pixel 8 punch hole since v42 (teozazaa's patch) |
| VoLTE | Registers since v41 (Shannon IMS). Call settings over IMS (UT) not available |
| eSIM | Works since v42: Google's eSIM manager; add, switch and delete profiles in SIM & eSIM settings |
| Mobile data SIM | Switching works, but data moves back to the eSIM (likely ColorOS smart data switch) |
| Bluetooth | Works with HCI snoop logging on (v22 default); v43 fixes headphones not showing up / not connecting until BT was restarted several times (OPPO netless vendor commands off) |
| Reverse wireless charging | Charges since v21; status indicator v25 fix |
| App lock | Works since v40 (cryptoeng stub from `build_cryptoeng.sh`) |
| OPPO Camera | Find X9 camera app with filters: photos, video (60 fps, 4K, with sound since v42), all lenses; no OPPO image processing; no OPPO stabilisation |
| Pixel Camera | Built in and working since v42 (only Pixel Camera sees a Pixel identity) |
| Google Play, Gboard | Full Play Store and Gboard (default keyboard) built in since v42 |
| Always-on display | Works, but needs polishing |
| Vibration | Works, but feels harsh |

## Requirements

- Windows with **WSL (Ubuntu)**, about 45 GB free inside WSL
- The Find X9 firmware zip (contains `payload.bin`) in `Downloads`
- A Pixel with an unlocked bootloader, USB debugging on, and root over adb (KernelSU or Magisk) while building
- `platform-tools` (adb) in `Downloads\platform-tools-latest-windows\platform-tools`
- For a DSU install: an AOSP-based ROM (tested on MistOS) and **DSU Sideloader**

The scripts use the folders above (`/mnt/c/Users/Asus/Downloads/...`). Change the paths at the top of `build.sh`, `fix_boot.sh`, `make_flashable.sh` and `capture.sh` if yours differ.

## Building

```bash
bash /mnt/c/Users/Asus/Downloads/coloros-port/build.sh
```
Extracts the firmware and merges system, system_ext, product and the `my_*` partitions into one tree at `~/coloros-port/root`. This only has to run once.

```bash
bash /mnt/c/Users/Asus/Downloads/coloros-port/fix_boot.sh
```
Applies every Pixel fix to the tree, compiles the SELinux policy against the Pixel vendor policy, and builds the DSU image `~/coloros-port/system.img.gz`. It can be run again at any time, because every step recognises its own earlier result. Some parts are read from the connected phone the first time: Pixel Camera, Gboard and the Play Store (from their Play Store installs).

Then either build the flashable zip (next section), or push the DSU image to the phone and install it with DSU Sideloader:
```bash
bash /mnt/c/Users/Asus/Downloads/coloros-port/sideload.sh
```

### Flashable zip (OrangeFox / TWRP)

```bash
OUT=~/coloros-port/ColorOS-port-shiba-v42-flashable.zip bash /mnt/c/Users/Asus/Downloads/coloros-port/make_flashable.sh
```
Run it after `fix_boot.sh`, with the phone connected (adb, root). It packs the system again from `~/coloros-port/root` (the DSU image is not needed) and writes an all-in-one zip (~9 GB). The zip includes a `README.txt` for the people who flash it.

What the zip writes, all on the active slot:

| Partitions | Content |
|---|---|
| `super` | `system` (ColorOS) plus `vendor`, `vendor_dlkm` and `system_dlkm`, read from the phone while the zip is built. `product` and `system_ext` are left out. The metadata is built from the phone's own layout (`devtools/lpsuper.py`, no AOSP tools needed), with system first like a stock Pixel |
| `boot`, `vendor_kernel_boot` | The phone's own kernel (keeps KernelSU), or the SULTAN17 kernel with `SULTAN=1` |
| `vendor_boot` | OrangeFox recovery, with EROFS `/system` lines in the first-stage and recovery fstabs |
| `init_boot`, `dtbo` | From the phone |
| `vbmeta` | From the phone, with AVB verification turned off |
| Bootloader + modem | Only when the phone's bootloader is older than the zip's (as an OTA would do). The same or a newer bootloader is never touched, because a downgrade can brick a Pixel |

The installer checks the device and the super size before it writes anything, reads every boot and firmware partition back after writing it, and clears the DSU and OTA snapshot state.

ColorOS plus the Pixel vendor does not fit in the Pixel 8's super partition (8136 MiB) as it is. The script packs the tree (sudo) with stronger compression (lz4hc level 12, 64 KiB clusters) and leaves out the China-only apps in `FLASH_DROP_DEFAULT`. Set `FLASH_DROP="..."` to choose a different list.

To install:
1. Copy the zip to the phone, or use the recovery's ADB sideload: `adb sideload <zip>`.
2. In OrangeFox (or TWRP), flash the zip.
3. Wipe > Format Data > type `yes`. This is needed when coming from another ROM or from DSU.
4. Reboot to system. The first boot takes a few minutes.

`SUPER_IMG=1` also writes a raw `super.img` for `fastboot flash super`. That image only works for the slot it was built for, and vbmeta must be flashed separately with `--disable-verity --disable-verification`.

### Quick test rounds (KernelSU module)

After one full image is flashed, later changes can be tested without a new image:
```bash
MODULE=1 bash /mnt/c/Users/Asus/Downloads/coloros-port/fix_boot.sh
```
This writes `Downloads\ColorOS-port-test-module-<version>.zip` with only the files changed since the flashed image. Install it in KernelSU Manager and reboot. SELinux policy, init `.rc` files and `/my_product` still need a full image (the script warns). After flashing a new full image, remove the old test module. For an image built before v30, run `bash make_module.sh --baseline` once first.

KernelSU hides module mounts from apps without root ("Umount modules", on by default). An app whose files come from the module, such as OPPO Camera with the camera libraries, must be excluded: in KernelSU Manager, open the app's profile under Superuser and turn off "Umount modules".

### Other Pixels

1. On that phone, in its normal ROM, run `collect_device.bat` from the platform-tools folder. It creates `device_<codename>.zip` (no root needed).
2. Build with that data: `bash fix_boot.sh device_<codename>.zip`. The image is saved under the device's own name in Downloads, so it cannot be confused with the Pixel 8 image.

Device data collected before v20 has no sensor list, so auto-brightness stays unpatched for that device until `collect_device.bat` is run again.

### Build options

`fix_boot.sh` (set before the command, e.g. `GCAM=0 bash fix_boot.sh`):

| Option | Meaning |
|---|---|
| `PERMISSIVE=0` | Keep SELinux enforcing (default: all domains permissive while bringing up) |
| `MODULE=1` | Build a KernelSU test module with the changes since the flashed image (no image) |
| `DENSITY=`, `SCREENHOLE=x1,y1:x2,y2` | Override screen density / punch-hole position |
| `CPU_NAME=`, `BATTERY_MAH=` | About phone values (default: from the device data) |
| `BRIGHT_SENSOR=` | Number of the Pixel's `com.google.sensor.auto_brightness` sensor |
| `TAPWAKE=0`, `TAP_SENSOR=` | Leave out / override the tap-to-wake patch |
| `UDFPSD=0`, `UDFPS_X=`, `UDFPS_Y=`, `UDFPS_SENSOR=` | Leave out / position the AOD fingerprint service |
| `FPBLOCK=1` | Keep OPPO's fingerprint "block policy" (default off, so the fingerprint works on the bouncer) |
| `FACECAM=0` | Leave out the face-enrolment preview size patch |
| `TORCH_MAX=` | Highest torch level of the device (Pixel 8: 45) |
| `IMS=0` | Leave out the Pixel Shannon IMS apps (VoLTE) |
| `ESIM=0` | Leave out the eSIM manager, eSIM menu and profile-limit patch |
| `ISLAND=0` | Leave out the Dynamic Island fit (teozazaa) |
| `PANOAOD=0`, `PANOAOD_VALUE=` | Leave out the panoramic (full-screen) AOD patch / panel feature bits (default 12) |
| `HDRCAP=0` | Allow HDR headroom (default capped at 1.0, so the HDR pages are not dimmed) |
| `SFBLUR=0` | Leave out the SurfaceFlinger blur-size patch |
| `THERMAL=0` | Keep the stock thermal polling intervals |
| `OPPOCAM=0` | Leave out the OPPO Camera adaptation |
| `CAMX9=0` | OPPO Camera keeps the short Pixel feature list instead of the adapted Find X9 list and filters |
| `CAMFMT=1` | Keep v21's camera server patch (default: original library restored) |
| `GCAM=0`, `GCAM_DIR=` | Leave out Pixel Camera / take its APKs from another folder |
| `KEYBOARD=0`, `GBOARD_DIR=` | Keep ColorOS's keyboards instead of Gboard / take Gboard from another folder |
| `PLAYSTORE=0`, `PLAYSTORE_DIR=` | Keep ColorOS's Play Store stub / take the Play Store from another folder |
| `CRYPTOENG=0` | Leave out the app-lock cryptoeng stub |
| `STABILITY=0` | Leave out the OPlus stability HAL (`IOplusProject`) |
| `GPUEXT=0` | Experiment: leave out OPPO's crashing graphics-service extension |
| `BTSNOOP=0` | Do not default Bluetooth HCI snoop logging on |
| `BTNETLESS=1` | Keep OPPO's netless-over-BLR Bluetooth feature (its MediaTek vendor commands break classic Bluetooth on the Pixel chip) |
| `DEBUGLOG=0` | Do not turn on OPPO's debug logs (`persist.sys.assert.panic`) |

`make_flashable.sh`:

| Option | Meaning |
|---|---|
| `OUT=` | Path of the zip |
| `PULL=1` | Read the vendor, boot and firmware partitions from the phone again |
| `BOOTSIDE=0` | Super only: no kernel, recovery, vbmeta or firmware (the phone must then be on the zip's exact vendor) |
| `FIRMWARE=0` | No bootloader / modem in the zip |
| `SULTAN=1`, `SULTAN_VARIANT=`, `SULTAN_ZIP=`, `SULTAN_FORCE=1` | Use the SULTAN17 kernel instead of the phone's |
| `OFOX=0`, `OFOX_TAG=`, `OFOX_ZIP=` | Keep the phone's recovery / choose the OrangeFox release |
| `FLASH_DROP="..."` | Apps to leave out of the system so it fits into super |
| `SUPER_IMG=1` | Also write a raw `super.img` |
| `SYSIMG=` | Use this system image instead of packing `~/coloros-port/root` |

## Capturing a problem

```bash
bash /mnt/c/Users/Asus/Downloads/coloros-port/capture.sh <name>
```
Start it, reproduce the problem on the phone, then press Enter. Everything ends up in `out/logs/<time>-<name>/`: logcat since boot, crash reports, tombstones, and the state of input, display, power, battery, biometrics, camera, telephony and more. `perf.sh <name>` records CPU/GPU limits and load, first idle and then during a benchmark.

## Repository layout

| Path | Purpose |
|---|---|
| `build.sh` | Firmware → merged ColorOS tree |
| `fix_boot.sh` | All Pixel fixes + SELinux + image build (the file to read to see what the port changes) |
| `make_flashable.sh` | All-in-one recovery-flashable zip |
| `make_module.sh` | Packs the changes since the flashed image into a KernelSU module |
| `sideload.sh` | Pushes the DSU image to the phone |
| `collect_device.bat` | Collects another Pixel's vendor data |
| `build_cryptoeng.sh` | Builds the app-lock cryptoeng stub (cyberphantom52/oplus_cryptoeng_stub) and installs the NDK |
| `build_stability.sh` | Fetches the OPlus stability HAL prebuilt (Xia-s-Projekt/oplus-stability-hal v1.0.0, checksum-pinned) |
| `capture.sh`, `logs.sh`, `logs.bat`, `perf.sh` | Log and performance capture |
| `patches/dexpatch.py` | Byte patches of Java code in ColorOS jars/APKs (each set is described at the top of the file) |
| `patches/pixelcam_framework.py` | framework.jar: Pixel Camera sees a Pixel identity, every other app the port's |
| `patches/systemui_udfps_touch.py` | SystemUI: fingerprint touches reach the Pixel fingerprint sensor |
| `patches/binpatch.py`, `patches/patch_composer_ext.py` | Byte patches of native libraries |
| `patches/camconfig_pixel.py`, `patches/camconfig_x9.py`, `patches/camalgo_x9.py` | OPPO Camera's feature lists adapted to the Pixel camera HAL |
| `patches/cutout_hole.py`, `patches/thermal_polling.py` | Punch-hole position; thermal polling intervals |
| `patches/flash_update-binary.sh` | The flashable zip's installer script |
| `native/udfpsd/`, `native/apsclient/` | Small native services: AOD fingerprint, OPPO Camera's APS client |
| `devtools/` | Tools used by the build: super metadata (`lpsuper.py`), zip packer (`flashzip.py`), boot images (`bootimg.py`, `patch_vendor_boot.py`), dex and resources (`dextool.py`, `arsc.py`), AArch64 (`a64.py`), firmware payload (`payload_part.py`) |
| `devtools/investigate/` | One-off investigation helpers from earlier versions |
| `devnotes/` | Notes from investigations (OPPO Camera) |

### How the code patches work

ColorOS keeps its dex files uncompressed inside the APK/JAR, so a fix can be written over the original bytes without rebuilding the app. Each patch in `patches/dexpatch.py` names the complete original instructions (unique in that dex) and a replacement of exactly the same size. It then corrects the dex checksum and SHA-1 and the zip CRCs. If the pattern is not found, for example on a different ColorOS build, nothing is changed. Precompiled code (oat) for a patched app is moved out, so Android recompiles it.

To find what to patch, use `devtools/dextool.py`, for example:
```bash
DEXF=classes.dex python3 devtools/dextool.py oplus-services.jar dis 'DisplayManagerServiceExtImpl;$' 'onSystemReady'
```

## Credits

- Dynamic Island patch, thermal polling and blur fix: teozazaa (Pixel 8 ColorOS 17 Native Engine, Tensor G3 Thermal Tweak)
- SULTAN17 kernel: Ante0 (github.com/Ante0/SULTAN17; Sultan kernel by kerneltoast)
- OrangeFox for Pixel: leegarchat and the OrangeFox Pixel group
- App-lock cryptoeng stub: cyberphantom52; OPlus stability HAL: Xia-s-Projekt
- ColorOS is (c) OPPO; Pixel vendor and firmware images are (c) Google
