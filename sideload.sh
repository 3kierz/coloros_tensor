#!/usr/bin/env bash
# sideload.sh - push the ready-made system.img.gz from WSL straight to the phone (no copy to C:, no
# on-phone compression). Then pick it in DSU Sideloader.
#   bash /mnt/c/Users/Asus/Downloads/coloros-port/sideload.sh
set -euo pipefail
ADB="/mnt/c/Users/Asus/Downloads/platform-tools-latest-windows/platform-tools/adb.exe"
SRC="$HOME/coloros-port/system.img.gz"
DST="/sdcard/Download/ColorOS-Pixel8-system.img.gz"

[ -f "$SRC" ] || { echo "No $SRC - run fix_boot.sh first."; exit 1; }
echo "Image: $(ls -lh "$SRC" | awk '{print $5}')  built $(date -r "$SRC" '+%Y-%m-%d %H:%M')"
echo "Waiting for the phone (MistOS, USB debugging on)..."; "$ADB" wait-for-device

NEED=$(( $(stat -c%s "$SRC") / 1024 ))
FREE=$("$ADB" shell "df -k /sdcard | tail -1" | tr -d '\r' | awk '{print $4}')
echo "Phone free space: $((FREE/1024/1024)) GB"
# DSU needs the .gz PLUS room to unpack it (~9 GB) PLUS the DSU userdata you choose
[ "$FREE" -gt $(( NEED + 9*1024*1024 + 8*1024*1024 )) ] || echo "WARNING: phone space is tight - DSU may fail. Delete old images in Download first."

"$ADB" shell "rm -f /sdcard/Download/ColorOS-Pixel8-system*.img* 2>/dev/null" || true
echo "Pushing over USB..."
"$ADB" push "$(wslpath -w "$SRC")" "$DST"
"$ADB" shell "ls -la $DST" | tr -d '\r'
echo
echo "Done. In DSU Sideloader pick:  Download/ColorOS-Pixel8-system.img.gz"
echo "(It is already .gz, so DSU Sideloader won't need to convert it.)"
