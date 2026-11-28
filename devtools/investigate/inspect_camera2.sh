#!/usr/bin/env bash
# inspect_camera2.sh - READ-ONLY, part 2: find where OPPO's camera SDK (com.oplus.ocs.camera) is defined.
# Looks inside precompiled framework code (oat/*.vdex), all <library> declarations, the camera app's
# manifest, and the Find X9 vendor partition (dumped from payload.bin once, ~700 MB, shows progress).
#   bash /mnt/c/Users/Asus/Downloads/coloros-port/devtools/investigate/inspect_camera2.sh
set -uo pipefail
WORK="$HOME/coloros-port"; ROOT="$WORK/root"; ODM="$WORK/parts/odm"; VEN="$WORK/parts/vendor"
REP="/mnt/c/Users/Asus/Downloads/coloros-port/out/inspect_camera2.txt"
CLS='com/oplus/ocs/camera/appinterface/adapter/CameraAdapterUtils'
sudo -v || exit 1
cd "$WORK" || exit 1

echo "[1/4] camera app manifest"
APK=$(sudo find "$ROOT/my_product/app/OplusCamera" -name '*.apk' | head -1)
sudo unzip -p "$APK" AndroidManifest.xml > /tmp/cam_manifest.axml 2>/dev/null
python3 -I - /tmp/cam_manifest.axml > /tmp/cam_manifest.txt <<'PY'
import struct, sys
b = open(sys.argv[1], 'rb').read()
# AXML: file header (8) then string pool chunk
off = 8
typ, hsz, csz = struct.unpack_from('<HHI', b, off)
cnt, scnt, flags, sstart, _ = struct.unpack_from('<IIIII', b, off + 8)
utf8 = flags & 0x100
offs = struct.unpack_from('<%dI' % cnt, b, off + hsz)
base = off + sstart
out = []
for o in offs:
    p = base + o
    if utf8:
        n = b[p]; p += 1
        if n & 0x80: p += 1
        n = b[p]; p += 1
        if n & 0x80: n = ((n & 0x7f) << 8) | b[p]; p += 1
        out.append(b[p:p+n].decode('utf-8', 'replace'))
    else:
        n = struct.unpack_from('<H', b, p)[0]; p += 2
        if n & 0x8000: n = ((n & 0x7fff) << 16) | struct.unpack_from('<H', b, p)[0]; p += 2
        out.append(b[p:p+2*n].decode('utf-16-le', 'replace'))
print('\n'.join(out))
PY

{
echo "== 1. OplusCamera manifest strings (libraries / ocs / oplus.*)"
grep -E '^(uses-library|uses-static-library|uses-native-library|android\.hardware|com\.oplus|oplus\.|com\.coloros|vendor\.|libOcs|ocs)' /tmp/cam_manifest.txt | sort -u | head -80
echo "-- uses-library tag present: $(grep -c '^uses-library$' /tmp/cam_manifest.txt)"
echo "-- strings containing 'ocs':"; grep -i 'ocs' /tmp/cam_manifest.txt | sort -u | head -30
} > "$REP" 2>&1

echo "[2/4] precompiled framework code (vdex/odex) and jars"
{
echo; echo "== 2. framework code that DEFINES $CLS"
for f in $(sudo find "$ROOT/system" "$ROOT"/my_* "$ODM" -type f \( -name '*.vdex' -o -name '*.odex' -o -name '*.jar' -o -name '*.dex' \) 2>/dev/null); do
  case "$f" in *.jar) hit=$(sudo unzip -p "$f" 'classes*.dex' 2>/dev/null | grep -ac "L$CLS;" || true) ;;
               *)     hit=$(sudo grep -ac "L$CLS;" "$f" 2>/dev/null || true) ;; esac
  [ "${hit:-0}" -gt 0 ] && echo "  $hit  ${f#$WORK/}"
done
echo "-- apex payloads containing it"
for a in $(sudo find "$ROOT/system" -name '*.apex' -o -name '*.capex' 2>/dev/null); do
  sudo unzip -l "$a" 2>/dev/null | grep -q payload && sudo unzip -p "$a" apex_payload.img 2>/dev/null | grep -aq "L$CLS;" && echo "  ${a#$WORK/}"
done
} >> "$REP" 2>&1

echo "[3/4] every <library> declaration"
{
echo; echo "== 3. <library> declarations (system, system_ext, product, my_*, odm)"
sudo grep -rhsE '<library[^>]*(file|name)=' "$ROOT/system/etc/permissions" "$ROOT/system/system_ext/etc/permissions" \
  "$ROOT/system/product/etc/permissions" "$ROOT"/my_*/etc/permissions "$ROOT"/my_*/etc/sysconfig "$ODM/etc" 2>/dev/null \
  | sed -E 's/^[ \t]+//' | sort -u | head -120
} >> "$REP" 2>&1

echo "[4/4] Find X9 vendor partition"
if [ ! -d "$VEN/etc" ]; then
  if [ ! -f imgs/vendor.img ]; then
    echo "  dumping vendor from payload.bin (~700 MB, a few minutes)..."
    payload-dumper-go -o imgs -p vendor payload.bin || echo "  vendor dump failed"
  fi
  echo "  unpacking vendor..."
  sudo rm -rf "$VEN"; sudo mkdir -p "$VEN"
  sudo fsck.erofs --extract="$VEN" --force imgs/vendor.img >/dev/null 2>&1 || echo "  vendor unpack failed"
fi
{
echo; echo "== 4. Find X9 vendor: framework / permissions / camera SDK"
echo "-- vendor/framework:"; sudo ls -la "$VEN/framework" 2>/dev/null | head -40
echo "-- vendor <library> declarations:"; sudo grep -rhsE '<library' "$VEN/etc" 2>/dev/null | sed -E 's/^[ \t]+//' | sort -u | head -40
echo "-- vendor files defining the class:"
for f in $(sudo find "$VEN" -type f \( -name '*.jar' -o -name '*.apk' -o -name '*.vdex' -o -name '*.dex' \) 2>/dev/null); do
  case "$f" in *.jar|*.apk) sudo unzip -p "$f" 'classes*.dex' 2>/dev/null | grep -aq "L$CLS;" && echo "  ${f#$WORK/}" ;;
               *) sudo grep -aq "L$CLS;" "$f" && echo "  ${f#$WORK/}" ;; esac
done
echo "-- vendor camera apps/jars:"; sudo find "$VEN" -iname '*ocs*' -o -iname '*cameraunit*' -o -iname '*camera_unit*' 2>/dev/null | sed "s#$WORK/##" | head -30
} >> "$REP" 2>&1
echo "Report: $(wslpath -w "$REP")"; cat "$REP" | head -200
