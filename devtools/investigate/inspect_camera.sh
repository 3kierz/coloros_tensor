#!/usr/bin/env bash
# inspect_camera.sh - READ-ONLY: what OPPO Camera (OplusCamera) needs, and where those parts live on the
# Find X9 odm/my_* partitions. Needs the odm unpacked by inspect_odm.sh (~/coloros-port/parts/odm).
#   bash /mnt/c/Users/Asus/Downloads/coloros-port/devtools/investigate/inspect_camera.sh      (1-5 minutes, prints progress)
set -uo pipefail
WORK="$HOME/coloros-port"; ROOT="$WORK/root"; ODM="$WORK/parts/odm"
REP="/mnt/c/Users/Asus/Downloads/coloros-port/out/inspect_camera.txt"
CAM="$ROOT/my_product/app/OplusCamera"
[ -d "$ODM/etc" ] || { echo "odm not unpacked at $ODM - run inspect_odm.sh first (let the dump finish)"; exit 1; }
[ -d "$CAM" ] || CAM=$(sudo find "$ROOT" "$WORK/removed_apps" -maxdepth 4 -type d -name OplusCamera 2>/dev/null | head -1)
sudo -v || exit 1
T=$(mktemp -d)
apk_has(){ sudo unzip -p "$1" 'classes*.dex' 2>/dev/null | grep -aq "$2"; }
{
echo "== 1. OplusCamera folder"; sudo ls -la "$CAM" "$CAM/lib/arm64" 2>/dev/null | head -60
APK=$(sudo find "$CAM" -name '*.apk' | head -1); echo "apk: ${APK#$ROOT}"
echo; echo "== 2. libraries/features the camera app asks for (manifest strings)"
sudo unzip -p "$APK" AndroidManifest.xml 2>/dev/null | tr -c '[:print:]' '\n' | grep -E '^[a-z][a-z0-9_]*(\.[a-z0-9_]+){2,}$' \
  | grep -iE 'ocs|camera|oplus|unit|library|mtk|mediatek' | sort -u | head -60
sudo unzip -p "$APK" AndroidManifest.xml 2>/dev/null | od -An -c | tr -d ' \n' | grep -oE 'uses-library' | head -1
echo; echo "== 3. odm layout"
for d in app priv-app framework etc/permissions lib64 bin; do echo "-- odm/$d"; sudo ls "$ODM/$d" 2>/dev/null | head -80; done
} > "$REP" 2>&1
echo "part 1 done"
{
echo; echo "== 4. who DEFINES com.oplus.ocs.camera classes (odm + my_product + my_stock + system_ext jars/apks)"
for f in $(sudo find "$ODM" "$ROOT/my_product" "$ROOT/my_stock" "$ROOT/system/system_ext/framework" "$ROOT/system/framework" \
           -maxdepth 4 -type f \( -name '*.apk' -o -name '*.jar' \) -size -400M 2>/dev/null); do
  if apk_has "$f" 'Lcom/oplus/ocs/camera/appinterface/adapter/CameraAdapterUtils;'; then
    if sudo unzip -p "$f" 'classes*.dex' | grep -aq 'CameraAdapterUtils.java'; then
      echo "  DEFINES: ${f#$WORK/}  ($(sudo du -h "$f" | cut -f1))"
    else
      echo "  uses:    ${f#$WORK/}"
    fi
  fi
done
echo; echo "-- native files mentioning ocs camera"
sudo grep -rlas 'com/oplus/ocs/camera\|ocs_camera\|OcsCamera' "$ODM/lib64" "$ODM/bin" "$ROOT/system/system_ext/lib64" 2>/dev/null | sed "s#$WORK/##" | head -30
echo; echo "== 5. camera-related permission/library XMLs"
sudo grep -rlsE 'ocs|camera' "$ODM/etc/permissions" "$ROOT/my_product/etc/permissions" "$ROOT/system/system_ext/etc/permissions" 2>/dev/null | sed "s#$WORK/##"
sudo grep -rhsE '<library |<uses-library|<feature name="[^"]*camera' "$ODM/etc" "$ROOT/my_product/etc/permissions" 2>/dev/null | sort -u | head -40
echo; echo "== 6. OPPO/MediaTek camera HAL & algorithm libs on odm (sizes)"
sudo find "$ODM" -type f \( -iname '*camera*' -o -iname '*cam_*' -o -iname '*mtkcam*' -o -iname '*ocs*' -o -iname '*hasselblad*' \) 2>/dev/null \
  | head -120 | while read -r f; do printf '  %8s  %s\n' "$(sudo du -h "$f" | cut -f1)" "${f#$WORK/}"; done
echo; echo "-- total size of odm camera-ish files"
sudo find "$ODM" -type f \( -iname '*camera*' -o -iname '*cam_*' -o -iname '*mtkcam*' -o -iname '*ocs*' \) -print0 2>/dev/null | sudo du -ch --files0-from=- 2>/dev/null | tail -1
} >> "$REP" 2>&1
rm -rf "$T"
echo "Report: $(wslpath -w "$REP")"; head -150 "$REP"
