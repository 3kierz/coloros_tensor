#!/usr/bin/env bash
# pull_mistos_overlays.sh - copy MistOS's (Pixel 8) product/system_ext overlay APKs off the phone and find the
# ones that carry Pixel 8 device config (power_profile.xml = battery capacity, SystemUI camera ring, ...).
# Run with the phone booted into MISTOS (not the ColorOS GSI). No root needed.
#   bash /mnt/c/Users/Asus/Downloads/coloros-port/devtools/investigate/pull_mistos_overlays.sh
set -uo pipefail
ADB="/mnt/c/Users/Asus/Downloads/platform-tools-latest-windows/platform-tools/adb.exe"
OUT="/mnt/c/Users/Asus/Downloads/coloros-port/mistos/overlays"
"$ADB" wait-for-device
fp=$("$ADB" shell getprop ro.build.fingerprint | tr -d '\r'); echo "Phone: $fp"
case "$fp" in *oplus*|*OPPO*|*PLJ110*) echo "This looks like the ColorOS GSI - boot into MistOS first."; exit 1;; esac
rm -rf "$OUT"; mkdir -p "$OUT"; cd "$OUT" || exit 1
"$ADB" shell "cmd overlay list" | tr -d '\r' > mistos_overlay_list.txt
"$ADB" shell "dumpsys batterystats 2>/dev/null | grep -iE 'capacity' | head -5; dumpsys battery | grep -iE 'capacity|charge counter'" | tr -d '\r' > mistos_battery_capacity.txt
for d in /product/overlay /system_ext/overlay /system/overlay; do
  for f in $("$ADB" shell "find $d -name '*.apk' 2>/dev/null" | tr -d '\r'); do
    rel=${f#/}; mkdir -p "$(dirname "$rel")"
    "$ADB" pull "$f" "$rel" >/dev/null 2>&1 && echo "  pulled $f"
  done
done
echo
echo "== overlays carrying Pixel device config"
for a in $(find . -name '*.apk' | sort); do
  hits=$(unzip -l "$a" 2>/dev/null | awk '{print $4}' | grep -E 'res/xml/power_profile|res/xml/.*cutout|res/raw/.*cutout' | tr '\n' ' ')
  [ -n "$hits" ] && echo "  $a: $hits"
done
echo; echo "== MistOS battery capacity"; cat mistos_battery_capacity.txt
du -sh "$OUT"; echo "Saved to: $(wslpath -w "$OUT")"
