#!/bin/bash
# gather_v15.sh - copy a few ColorOS files out of the extracted firmware so they can be analysed for v15.
# Read-only on the firmware. Run from WSL:  bash /mnt/c/Users/Asus/Downloads/coloros-port/devtools/investigate/gather_v15.sh
R="$HOME/coloros-port/root"
O="/mnt/c/Users/Asus/Downloads/coloros-port/out/v15src"
[ -d "$R" ] || { echo "Not found: $R (run build.sh first)"; exit 1; }
sudo -v || exit 1
mkdir -p "$O"
n=0
grab() {   # grab <file> : copies it to out/v15src/<path with / replaced by _>
  local f="$1" dst="$O/$(echo "${1#$R/}" | tr '/' '_')"
  sudo cp -f "$f" "$dst" && sudo chmod 644 "$dst" && n=$((n+1)) && echo "  $(du -h "$dst" | cut -f1)  ${f#$R/}"
}
echo "== framework"
for name in framework.jar oplus-framework.jar framework-res.apk; do
  sudo find "$R" -xdev -name "$name" -type f 2>/dev/null | while read -r f; do grab "$f"; done
done
echo "== power profiles"
sudo find "$R" -xdev -iname 'power_profile*.xml' -type f 2>/dev/null | while read -r f; do grab "$f"; done
echo "== battery app (reverse charging)"
sudo find "$R" -xdev -iname '*batter*.apk' -type f 2>/dev/null | while read -r f; do grab "$f"; done
echo "== OS testing app"
sudo find "$R" -xdev -type d \( -iname '*test*' -o -iname '*engineer*' \) -path '*app*' 2>/dev/null | sed "s|^$R/||" | tee "$O/test_app_dirs.txt"
echo
ls -la "$O" | tail -n +2
echo "Done. Files are in Downloads\\coloros-port\\out\\v15src"
