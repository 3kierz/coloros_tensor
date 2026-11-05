# ColorOS 17 on Google Tensor Pixels

Build scripts and patches that turn the ColorOS 17 firmware of the OPPO Find X9 (PLJ110_17.0.0.101 CN01, MediaTek) into a system image that boots on Google Pixel phones with Tensor chips through **Dynamic System Update (DSU)**. The Pixel keeps its own vendor, kernel and firmware (from the installed ROM, e.g. MistOS); only the system side is ColorOS.

- Main target: **Pixel 8 (shiba, Tensor G3)**
- Also built for: Pixel 7 Pro (cheetah), Pixel 7 (panther). Any Pixel can be added with `collect_device.bat`.
- What changed in each version: [CHANGELOG.md](CHANGELOG.md)

> This repository contains **no OPPO or Google files**. Every fix is either a script or a small byte patch that checks the exact original code before changing it. You need your own copy of the Find X9 firmware.

## Status (v20)

| Area | State |
|---|---|
| Boot, setup, SIM, mobile data, Wi-Fi | Works |
| Fingerprint unlock | Works (v19). Lock-screen ring: v20 fix |
| Fingerprint enrolment progress | Open: no progress shown while enrolling |
| Auto-brightness | v20 fix (uses the Pixel's corrected light sensor) |
| Tap to wake | v20 fix (Pixel tap sensor). On v19: `adb shell settings put secure doze_tap_gesture 1` |
| Heat / performance | v20 fix: swap (zram) works again, OPPO no longer turns off MGLRU |
| About phone (processor, battery) | v20 fix |
| Always-on display | Open (needs Android's DOZE state; fix proposed) |
| Face unlock | Open: the Pixel face service cannot open the front camera in time |
| Reverse wireless charging | Open: no log yet |
| VoLTE | Open: the Pixel's IMS service lives on partitions ColorOS replaces |
| OPPO Camera | Open (Open Camera works) |
| Bluetooth audio pairing | Partly (some headsets not found) |

**v20 fixes are untested:** they come from the analysis of the v19 logs, and the image has not been flashed yet. The changelog explains how to check each fix.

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

### Other Pixels

1. On that phone, in its normal ROM, run `collect_device.bat` from the platform-tools folder. It creates `device_<codename>.zip` (no root needed).
2. Build with that data: `bash fix_boot.sh device_<codename>.zip`. The image is saved as `ColorOS-FindX9-<codename>-system-v20.img.gz` in Downloads and cannot be confused with the Pixel 8 image.

Device data collected before v20 has no sensor list, so auto-brightness stays unpatched for that device until `collect_device.bat` is run again.

### Build options

| Option | Meaning |
|---|---|
| `PERMISSIVE=0` | Keep SELinux enforcing (default: all domains permissive while bringing up) |
| `DENSITY=`, `SCREENHOLE=x1,y1:x2,y2` | Override screen density / punch-hole position |
| `CPU_NAME=`, `BATTERY_MAH=` | About phone values (default: from the device data) |
| `BRIGHT_SENSOR=` | Number of the Pixel's `com.google.sensor.auto_brightness` sensor |
| `GPUEXT=0` | Experiment: leave out OPPO's crashing graphics-service extension |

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
| `patches/dexpatch.py` | Byte patches of Java code in ColorOS jars/APKs: battery-stats crash, charger warnings, auto-brightness, About phone battery, fingerprint ring |
| `patches/systemui_udfps_touch.py` | SystemUI: fingerprint touches reach the Pixel fingerprint sensor |
| `patches/patch_composer_ext.py` | `libcomposer_ext.so`: no 2.4 s wait for a MediaTek display service on screen wake |
| `patches/cutout_hole.py` | Punch-hole position from a device's cutout description |
| `collect_device.bat` | Collects another Pixel's vendor data |
| `capture.sh`, `logs.sh`, `logs.bat`, `perf.sh` | Log and performance capture |
| `sideload.sh` | Pushes the image to the phone |
| `devtools/dextool.py` | Lists, disassembles and cross-references dex code in an APK/JAR (no Java needed) |
| `devtools/arsc.py` | Prints the resource values of an APK (overlays, framework-res) |
| `inspect_*.sh`, `find_class.sh`, `pull_mistos_*.sh`, `gather_v15.sh` | One-off investigation helpers from earlier versions |

### How the code patches work

ColorOS keeps its dex files uncompressed inside the APK/JAR, so a fix can be written over the original bytes without rebuilding the app. Each patch in `patches/dexpatch.py` names the complete original instructions (unique in that dex) and a replacement of exactly the same size. It then corrects the dex checksum and SHA-1 and the zip CRCs. If the pattern is not found, for example on a different ColorOS build, nothing is changed. Precompiled code (oat) for a patched app is moved out, so Android recompiles it.

To find what to patch, use `devtools/dextool.py`, for example:
```bash
DEXF=classes.dex python3 devtools/dextool.py oplus-services.jar dis 'DisplayManagerServiceExtImpl;$' 'onSystemReady'
```
