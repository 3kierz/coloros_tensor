#!/bin/bash
# decode_camera_config.sh - decrypt the Find X9's OPPO Camera feature list (oplus_camera_config) once, on the phone.
# The file is encrypted for the Find X9's libOplusSecurity.so (AArch64), so it is decoded with that library on any
# connected Android phone (adb, USB debugging). Output: ~/coloros-port/oplus_camera_config.x9.json and
# ~/coloros-port/oplus_camera_algo_switch_config.x9.json, which fix_boot.sh turns into the Pixel's OPPO Camera configs
# (patches/camconfig_x9.py, patches/camalgo_x9.py). Needs the extracted Find X9 odm image
# (fix_boot.sh extracts it) and the NDK (~/build/android-ndk-r29, installed by build_cryptoeng.sh).
set -e
WORK="$HOME/coloros-port"; DL="/mnt/c/Users/Asus/Downloads"
ADB="$DL/platform-tools-latest-windows/platform-tools/adb.exe"
ODM_IMG="$WORK/odm_x/odm.img"
CC="$HOME/build/android-ndk-r29/toolchains/llvm/prebuilt/linux-x86_64/bin/aarch64-linux-android33-clang"
SRC="$(dirname "$(readlink -f "$0")")/oplusdec.c"
[ -s "$ODM_IMG" ] || { echo "No $ODM_IMG - run fix_boot.sh once (it extracts the Find X9 odm image)."; exit 1; }
[ -x "$CC" ] || { echo "No NDK at $CC - run build_cryptoeng.sh once."; exit 1; }
T="$DL/colorport_camdec"; rm -rf "$T"; mkdir -p "$T"
dump.erofs --cat --path=/lib64/libOplusSecurity.so "$ODM_IMG" > "$T/libOplusSecurity.so"
"$CC" -O2 -o "$T/oplusdec" "$SRC"
for f in oplus_camera_config oplus_camera_algo_switch_config; do
  dump.erofs --cat --path=/etc/camera/config/$f "$ODM_IMG" > "$T/$f.enc"
done
"$ADB" push "$(wslpath -w "$T")" /data/local/tmp/ >/dev/null
"$ADB" shell 'cd /data/local/tmp/colorport_camdec && chmod 755 oplusdec && for f in oplus_camera_config oplus_camera_algo_switch_config; do ./oplusdec ./libOplusSecurity.so $f.enc $f.json; done'
for f in oplus_camera_config oplus_camera_algo_switch_config; do
  "$ADB" pull /data/local/tmp/colorport_camdec/$f.json "$(wslpath -w "$T")\\$f.json" >/dev/null
  [ -s "$T/$f.json" ] || { echo "decoding $f failed"; exit 1; }
  cp "$T/$f.json" "$WORK/$f.x9.json"; echo "Saved $WORK/$f.x9.json ($(stat -c %s "$T/$f.json") bytes)"
done
"$ADB" shell rm -rf /data/local/tmp/colorport_camdec
rm -rf "$T"
