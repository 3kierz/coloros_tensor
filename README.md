# ColorOS 17 on Google Tensor Pixels

Build scripts and patches that turn the ColorOS 17 firmware of the OPPO Find X9 (PLJ110_17.0.0.101 CN01, MediaTek) into a system image that boots on Google Pixel phones with Tensor chips through **Dynamic System Update (DSU)**. The Pixel keeps its own vendor, kernel and firmware (from the installed ROM, e.g. MistOS); only the system side is ColorOS.

- Main target: **Pixel 8 (shiba, Tensor G3)**
- Also built for: Pixel 7 Pro (cheetah), Pixel 7 (panther). Any Pixel can be added with `collect_device.bat`.
- What changed in each version: [CHANGELOG.md](CHANGELOG.md)

> This repository contains **no OPPO or Google files**. Every fix is either a script or a small byte patch that checks the exact original code before changing it. You need your own copy of the Find X9 firmware.

## Status (v32)

| Area | State |
|---|---|
| Boot, setup, mobile data, Wi-Fi, hotspot | Works |
| Swap / memory (heat, performance) | Works since v20 |
| Fingerprint unlock + lock-screen icon | Works since v20 |
| Dim screen while enrolling a fingerprint | Fixed in v21 |
| Fingerprint enrolment progress | Works since v24 |
| Half-dim screen at power-on | Fixed (v22 test) |
| Tap to wake (screen off / AOD) | Works since v22 |
| Fingerprint on the always-on display | Works since v28 |
| Flashlight brightness / slider | Works since v22 |
| About phone: battery capacity | Works since v20; processor name: v21 fix |
| VoLTE | Registers since v41 (Shannon IMS; ColorOS's MediaTek IMS manager patched, dexpatch `mtkims`). Call settings over IMS (UT) not available |
| Reverse wireless charging | Charges since v21; status indicator v25 fix |
| Auto-brightness | Works since v24 |
| Bluetooth | Works with HCI snoop logging on (v22 default) |
| Mobile data SIM | Switching works, but data moves back to the eSIM (likely ColorOS smart data switch) |
| Face unlock | Works (one face; clearing works since v24; backup-face option removed in v25) |
| Always-on display | Works but needs polishing |
| Vibration | Works, but feels harsh |
| App lock | works from v40 (cryptoeng stub from `build_cryptoeng.sh`, run as system) |
| OPPO Camera | Photo preview, photos, video (60 fps, 4K), mode switching, front camera and the 0.6x ultra-wide work (v34-v38, the port's own APS client library); no OPPO image processing |

## Requirements

- Windows with **WSL (Ubuntu)**, about 45 GB free inside WSL
- The Find X9 firmware zip (contains `payload.bin`) in `Downloads`
- A Pixel with an unlocked bootloader running an AOSP-based ROM (tested on MistOS), USB debugging on, and **DSU Sideloader**
- `platform-tools` (adb) in `Downloads\platform-tools-latest-windows\platform-tools`

The scripts use the folders above (`/mnt/c/Users/Asus/Downloads/...`). Change the paths at the top of `build.sh`, `fix_boot.sh` and `capture.sh` if yours differ.

## Building

```bash
bash /mnt/c/Users/Asus/Downloads/coloros-port/build.sh
```
Extracts the firmware and merges system, system_ext, product and the `my_*` partitions into one tree at `~/coloros-port/root`. This only has to run once.

```bash
bash /mnt/c/Users/Asus/Downloads/coloros-port/fix_boot.sh
```
Applies every Pixel fix to the tree, compiles the SELinux policy against the Pixel vendor policy, and builds `~/coloros-port/system.img.gz`. It can be run again at any time, because every step recognises its own earlier result.

```bash
bash /mnt/c/Users/Asus/Downloads/coloros-port/sideload.sh
```
Pushes the image to the phone. Install it with DSU Sideloader.

### Flashable zip (OrangeFox / TWRP) instead of DSU

```bash
bash /mnt/c/Users/Asus/Downloads/coloros-port/make_flashable.sh
```
Run it after `fix_boot.sh`, with the phone connected (adb, root). It writes `Downloads\ColorOS-port-<device>-<version>-flashable.zip` (~8 GB), which installs ColorOS as the real system instead of a DSU image. The zip writes the **whole super partition** of the active slot:

- `system`: ColorOS
- `vendor`, `vendor_dlkm`, `system_dlkm`: read from the phone while the zip is built, so they match the kernel, `boot` and `vendor_boot` that stay on the phone
- `product`, `system_ext`: left out (the image never mounts them)

The super metadata is built from the phone's own layout (`devtools/lpsuper.py`; no AOSP tools needed). `boot`, `init_boot`, `vendor_boot` and `dtbo` are not touched, so the kernel, KernelSU and OrangeFox stay. The installer also turns off AVB verification in `vbmeta` and clears the DSU and OTA snapshot state. It stops without writing anything if the device, the super size or the vendor partitions are not the ones the zip was built from. The vendor check can be overridden by putting `force` in the zip's name.

ColorOS plus the Pixel vendor does not fit in the Pixel 8's super partition (8136 MiB) as it is. When `system.img` is too big, the script packs the tree again (sudo) with stronger compression (lz4hc level 12, 64 KiB clusters) and leaves out the removable China-only apps in `FLASH_DROP_DEFAULT`. Set `FLASH_DROP="..."` to choose a different list.

To install:
1. Copy the zip to the phone, or use OrangeFox's ADB sideload: `adb sideload <zip>`.
2. In OrangeFox, flash the zip.
3. Wipe > Format Data > type `yes`. This is needed when coming from another ROM or from DSU.
4. Reboot to system.

`SUPER_IMG=1` also writes a raw `super.img` for `fastboot flash super`. That image only works for the slot it was built for, and vbmeta must be flashed separately with `--disable-verity --disable-verification`.

### Quick test rounds (KernelSU module)

After one full image is flashed, later changes can be tested without a new image:
```bash
MODULE=1 bash /mnt/c/Users/Asus/Downloads/coloros-port/fix_boot.sh
```
This writes `Downloads\ColorOS-port-test-module-<version>.zip` with only the files changed since the flashed image. Install it in KernelSU Manager and reboot. SELinux policy, init `.rc` files and `/my_product` still need a full image (the script warns). After flashing a new full image, remove the old test module. For an image built before v30, run `bash make_module.sh --baseline` once first. KernelSU hides module mounts from apps that have no root ("Umount modules", on by default). An app whose files come from the module, such as OPPO Camera with the camera libraries, must therefore be excluded: in KernelSU Manager, open the app's profile under Superuser and turn off "Umount modules" (or turn the default off in KernelSU's settings).

### Other Pixels

1. On that phone, in its normal ROM, run `collect_device.bat` from the platform-tools folder. It creates `device_<codename>.zip` (no root needed).
2. Build with that data: `bash fix_boot.sh device_<codename>.zip`. The image is saved as `ColorOS-FindX9-<codename>-system-v32.img.gz` in Downloads and cannot be confused with the Pixel 8 image.

Device data collected before v20 has no sensor list, so auto-brightness stays unpatched for that device until `collect_device.bat` is run again.

### Build options

| Option | Meaning |
|---|---|
| `PERMISSIVE=0` | Keep SELinux enforcing (default: all domains permissive while bringing up) |
| `DENSITY=`, `SCREENHOLE=x1,y1:x2,y2` | Override screen density / punch-hole position |
| `CPU_NAME=`, `BATTERY_MAH=` | About phone values (default: from the device data) |
| `BRIGHT_SENSOR=` | Number of the Pixel's `com.google.sensor.auto_brightness` sensor |
| `GPUEXT=0` | Experiment: leave out OPPO's crashing graphics-service extension |
| `TAPWAKE=0`, `TAP_SENSOR=` | Leave out / override the tap-to-wake patch (framework.jar + services.jar) |
| `IMS=0` | Leave out the Pixel Shannon IMS apps (VoLTE) |
| `FACECAM=0` | Leave out the face-enrolment preview size patch |
| `CAMFMT=1` | Keep v21's camera server patch (default: original library restored) |
| `BTSNOOP=0` | Do not default Bluetooth HCI snoop logging on |
| `OPPOCAM=0` | Leave out OPPO Camera stage 1 (odm camera config + SDK path patch) |
| `MODULE=1` | Build a KernelSU test module with the changes since the flashed image (no image) |
| `UDFPSD=0`, `UDFPS_X=`, `UDFPS_Y=` | Leave out / position the AOD fingerprint service |
| `CRYPTOENG=0` | Leave out the app-lock cryptoeng stub |
| `STABILITY=0` | Leave out the OPlus stability HAL (`IOplusProject`) |
| `DEBUGLOG=0` | Do not turn on OPPO's debug logs (`persist.sys.assert.panic`) |
| `TORCH_MAX=` | Highest torch level of the device (Pixel 8: 45) |
| `CAMX9=0` | OPPO Camera keeps the short Pixel feature list instead of the adapted Find X9 list and filters |
| `PANOAOD=0`, `PANOAOD_VALUE=` | Leave out the panoramic (Full-screen) AOD patch / panel feature bits (default 12) |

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
| `patches/dexpatch.py` | Byte patches of Java code in ColorOS jars/APKs: battery-stats crash, charger warnings, auto-brightness, tap to wake, About phone, fingerprint ring / dim layer / enrolment, flashlight |
| `patches/systemui_udfps_touch.py` | SystemUI: fingerprint touches reach the Pixel fingerprint sensor |
| `patches/binpatch.py` | Byte patches of native libraries (v21 camera server patch, now reverted by default) |
| `devtools/a64.py` | Finds string references and disassembles common AArch64 instructions in native libraries |
| `patches/patch_composer_ext.py` | `libcomposer_ext.so`: no 2.4 s wait for a MediaTek display service on screen wake |
| `patches/camconfig_pixel.py` | Adapts OPPO's camera configuration to the Pixel camera HAL |
| `patches/camconfig_x9.py`, `devtools/decode_camera_config.sh` | Find X9 OPPO Camera feature list: decoded once on the phone, adapted to the Pixel at build time |
| `patches/cutout_hole.py` | Punch-hole position from a device's cutout description |
| `collect_device.bat` | Collects another Pixel's vendor data |
| `native/udfpsd/udfpsd.c` | AOD fingerprint service (arms the Pixel long-press sensor) |
| `build_cryptoeng.sh` | Builds the app-lock cryptoeng stub (cyberphantom52/oplus_cryptoeng_stub) |
| `build_stability.sh` | Fetches the OPlus stability HAL prebuilt (Xia-s-Projekt/oplus-stability-hal v1.0.0, checksum-pinned) |
| `capture.sh`, `logs.sh`, `logs.bat`, `perf.sh` | Log and performance capture |
| `sideload.sh` | Pushes the image to the phone |
| `make_module.sh` | Packs the changes since the flashed image into a KernelSU module |
| `make_flashable.sh` | Recovery-flashable zip that writes the whole super partition (ColorOS + the phone's vendor) |
| `devtools/lpsuper.py` | Reads and writes dynamic-partition (super) metadata, in place of AOSP `lpmake` / `lpdump` |
| `devtools/flashzip.py`, `patches/flash_update-binary.sh` | Packs the flashable zip, and its recovery installer script |
| `devtools/dextool.py` | Lists, disassembles and cross-references dex code in an APK/JAR (no Java needed) |
| `devtools/arsc.py` | Prints the resource values of an APK (overlays, framework-res) |
| `inspect_*.sh`, `find_class.sh`, `pull_mistos_*.sh`, `gather_v15.sh` | One-off investigation helpers from earlier versions |

### How the code patches work

ColorOS keeps its dex files uncompressed inside the APK/JAR, so a fix can be written over the original bytes without rebuilding the app. Each patch in `patches/dexpatch.py` names the complete original instructions (unique in that dex) and a replacement of exactly the same size. It then corrects the dex checksum and SHA-1 and the zip CRCs. If the pattern is not found, for example on a different ColorOS build, nothing is changed. Precompiled code (oat) for a patched app is moved out, so Android recompiles it.

To find what to patch, use `devtools/dextool.py`, for example:
```bash
DEXF=classes.dex python3 devtools/dextool.py oplus-services.jar dis 'DisplayManagerServiceExtImpl;$' 'onSystemReady'
```
