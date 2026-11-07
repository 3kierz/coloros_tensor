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
| VoLTE | v21 first attempt (Pixel Shannon IMS) |
| Reverse wireless charging | Charges since v21; status indicator v25 fix |
| Auto-brightness | Works since v24 |
| Bluetooth | Works with HCI snoop logging on (v22 default) |
| Mobile data SIM | Switching works, but data moves back to the eSIM (likely ColorOS smart data switch) |
| Face unlock | Works (one face; clearing works since v24; backup-face option removed in v25) |
| Always-on display | Partly (fingerprint icon missing) |
| Vibration | Works, but feels harsh |
| App lock | works from v40 (cryptoeng stub from `build_cryptoeng.sh`, run as system) |
| OPPO Camera | Photo preview, photos, video (60 fps, 4K), mode switching, front camera and the 0.6x ultra-wide work (v34-v38, the port's own APS client library); no OPPO image processing, PRO mode crashes |

**v29 is untested.** The changelog explains how to check each fix.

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
| `DEBUGLOG=0` | Do not turn on OPPO's debug logs (`persist.sys.assert.panic`) |
| `TORCH_MAX=` | Highest torch level of the device (Pixel 8: 45) |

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
| `patches/cutout_hole.py` | Punch-hole position from a device's cutout description |
| `collect_device.bat` | Collects another Pixel's vendor data |
| `native/udfpsd/udfpsd.c` | AOD fingerprint service (arms the Pixel long-press sensor) |
| `build_cryptoeng.sh` | Builds the app-lock cryptoeng stub (cyberphantom52/oplus_cryptoeng_stub) |
| `capture.sh`, `logs.sh`, `logs.bat`, `perf.sh` | Log and performance capture |
| `sideload.sh` | Pushes the image to the phone |
| `make_module.sh` | Packs the changes since the flashed image into a KernelSU module |
| `devtools/dextool.py` | Lists, disassembles and cross-references dex code in an APK/JAR (no Java needed) |
| `devtools/arsc.py` | Prints the resource values of an APK (overlays, framework-res) |
| `inspect_*.sh`, `find_class.sh`, `pull_mistos_*.sh`, `gather_v15.sh` | One-off investigation helpers from earlier versions |

### How the code patches work

ColorOS keeps its dex files uncompressed inside the APK/JAR, so a fix can be written over the original bytes without rebuilding the app. Each patch in `patches/dexpatch.py` names the complete original instructions (unique in that dex) and a replacement of exactly the same size. It then corrects the dex checksum and SHA-1 and the zip CRCs. If the pattern is not found, for example on a different ColorOS build, nothing is changed. Precompiled code (oat) for a patched app is moved out, so Android recompiles it.

To find what to patch, use `devtools/dextool.py`, for example:
```bash
DEXF=classes.dex python3 devtools/dextool.py oplus-services.jar dis 'DisplayManagerServiceExtImpl;$' 'onSystemReady'
```
