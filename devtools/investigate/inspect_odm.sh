#!/usr/bin/env bash
# inspect_odm.sh - look inside the Find X9 'odm' partition (skipped by build.sh) for the OPPO camera
# SDK classes OplusCamera needs (com.oplus.ocs.camera...). Read-only: does not change the port image.
#   bash /mnt/c/Users/Asus/Downloads/coloros-port/devtools/investigate/inspect_odm.sh
set -uo pipefail
WORK="$HOME/coloros-port"; OUT_WIN="/mnt/c/Users/Asus/Downloads/coloros-port/out"
REP="$OUT_WIN/odm_camera_report.txt"; ODM="$WORK/parts/odm"
cd "$WORK" || exit 1
if [ ! -f imgs/odm.img ]; then
  echo "Dumping odm from payload.bin (3.3 GB)..."
  payload-dumper-go -o imgs -p odm payload.bin >/dev/null || { echo "payload dump failed"; exit 1; }
fi
if [ ! -d "$ODM/etc" ]; then
  echo "Unpacking odm..."
  sudo rm -rf "$ODM"; sudo mkdir -p "$ODM"
  sudo fsck.erofs --extract="$ODM" --xattrs --preserve --force imgs/odm.img >/dev/null || { echo "unpack failed"; exit 1; }
fi
{
  echo "== odm top level"; sudo ls "$ODM"
  echo; echo "== jars/apks containing com.oplus.ocs.camera classes"
  sudo find "$ODM" "$WORK/root" -type f \( -name '*.jar' -o -name '*.apk' \) 2>/dev/null | while read -r f; do
    hit=$(sudo unzip -p "$f" 'classes*.dex' 2>/dev/null | grep -ac 'Lcom/oplus/ocs/camera/appinterface/adapter/CameraAdapterUtils;' || true)
    [ "${hit:-0}" -gt 0 ] && echo "  DEFINES/USES: ${f#$WORK/}  ($(sudo du -h "$f" | cut -f1))"
  done
  echo; echo "== shared-library / permission XMLs mentioning ocs or camera unit"
  sudo grep -rlsiE 'ocs|cameraunit|camera\.unit|oplus\.camera' "$ODM/etc" "$WORK/root/my_product/etc" "$WORK/root/system/etc/permissions" "$WORK/root/system/system_ext/etc/permissions" 2>/dev/null | sed "s#$WORK/##"
  echo; echo "== <library> entries"
  sudo grep -rhsE '<library ' "$ODM/etc" 2>/dev/null | head -40
  echo; echo "== odm camera-ish files"
  sudo find "$ODM" -iname '*ocs*' -o -iname '*cameraunit*' -o -iname '*camera_unit*' 2>/dev/null | sed "s#$WORK/##" | head -60
} > "$REP" 2>&1
echo "Report: $(wslpath -w "$REP")"
cat "$REP" | head -80
