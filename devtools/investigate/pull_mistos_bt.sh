#!/usr/bin/env bash
# pull_mistos_bt.sh - copy MistOS's standard (AOSP/Pixel) Bluetooth module (APEX) off the phone, so
# fix_boot.sh can use it instead of ColorOS's OPPO-modified Bluetooth stack.
# Run with the phone booted into MISTOS (not the ColorOS GSI), USB debugging on, root (Magisk/KernelSU).
#   bash /mnt/c/Users/Asus/Downloads/coloros-port/devtools/investigate/pull_mistos_bt.sh
set -uo pipefail
ADB="/mnt/c/Users/Asus/Downloads/platform-tools-latest-windows/platform-tools/adb.exe"
OUT="/mnt/c/Users/Asus/Downloads/coloros-port/mistos"
mkdir -p "$OUT"; cd "$OUT" || exit 1
"$ADB" wait-for-device
fp=$("$ADB" shell getprop ro.build.fingerprint | tr -d '\r')
echo "Phone: $fp"
case "$fp" in *oplus*|*OPPO*|*PLJ110*) echo "This looks like the ColorOS GSI - boot into MistOS first."; exit 1;; esac
SU(){ "$ADB" shell "su -c '$1' 2>/dev/null || /debug_ramdisk/su -c '$1'" 2>/dev/null | tr -d '\r'; }
echo "If Magisk/KernelSU asks to allow 'Shell' root access, tap Allow."
# which Bluetooth APEX is active, and which file it came from (an update in /data/apex wins over /system/apex)
SU 'cat /apex/apex-info-list.xml' > apex-info-list.xml
python3 -I - apex-info-list.xml > bt_apex.txt <<'PY'
import re, sys
x = open(sys.argv[1], errors='replace').read()
for m in re.finditer(r'<apex-info\b[^>]*>', x):
    t = m.group(0)
    g = lambda k: (re.search(k + r'="([^"]*)"', t) or [None, ''])[1]
    name = g('moduleName')
    if ('btservices' in name or name.endswith('.bt') or name == 'com.android.bt') and g('isActive') == 'true':
        print(name, g('modulePath'), g('versionCode'))
PY
cat bt_apex.txt
[ -s bt_apex.txt ] || { echo "No active Bluetooth APEX found in apex-info-list.xml"; exit 1; }
rm -f ./*.apex ./*.capex
while read -r name path ver; do
  f="$name.apex"; case "$path" in *.capex) f="$name.capex";; esac
  echo "Copying $path (version $ver) ..."
  SU "cp $path /sdcard/Download/_bt_copy && chmod 644 /sdcard/Download/_bt_copy" >/dev/null
  "$ADB" pull /sdcard/Download/_bt_copy "$f" >/dev/null && SU 'rm -f /sdcard/Download/_bt_copy' >/dev/null
  [ -s "$f" ] && echo "  saved $(wslpath -w "$OUT/$f") ($(du -h "$f" | cut -f1))" || echo "  FAILED to copy $path"
done < bt_apex.txt
echo "$fp" > source_fingerprint.txt
echo "Done. fix_boot.sh will use it on the next build."
