#!/usr/bin/env bash
# find_class.sh <ClassName> [more names...] - READ-ONLY: find which framework file (jar / vdex / odex)
# defines a Java class in the unpacked ColorOS tree, and copy it (plus its jar and oat files) to out/classes/.
#   bash /mnt/c/Users/Asus/Downloads/coloros-port/devtools/investigate/find_class.sh OplusBatteryServiceFeature
set -uo pipefail
ROOT="$HOME/coloros-port/root"; OUT="/mnt/c/Users/Asus/Downloads/coloros-port/out/classes"
[ $# -ge 1 ] || { echo "usage: find_class.sh <ClassName> ..."; exit 1; }
sudo -v || exit 1
mkdir -p "$OUT"
for name in "$@"; do
  echo "== $name"
  for f in $(sudo find "$ROOT/system/framework" "$ROOT/system/system_ext/framework" "$ROOT/system/product/framework" \
             "$ROOT"/my_*/framework "$ROOT"/my_*/product_overlay/framework "$ROOT/system/system_ext/priv-app" \
             -type f \( -name '*.jar' -o -name '*.vdex' -o -name '*.odex' -o -name '*.apk' \) -size -300M 2>/dev/null); do
    case "$f" in
      *.jar|*.apk) hit=$(sudo unzip -p "$f" 'classes*.dex' 2>/dev/null | grep -ac "/$name;" || true) ;;
      *)           hit=$(sudo grep -ac "/$name;" "$f" 2>/dev/null || true) ;;
    esac
    [ "${hit:-0}" -gt 0 ] || continue
    echo "  $hit  ${f#$ROOT}"
    base=$(basename "$f"); base=${base%.*}; dir=$(dirname "$f")
    for g in "$f" "$dir/$base.jar" "$dir/../$base.jar" "$dir/../../$base.jar" "$dir/$base.apk" \
             "$dir/oat/arm64/$base.vdex" "$dir/oat/arm64/$base.odex" "$dir/oat/arm64/$base.art"; do
      [ -f "$g" ] && sudo cp "$g" "$OUT/" && echo "     copied $(basename "$g") ($(sudo du -h "$g" | cut -f1))"
    done
  done
done
echo "Saved to: $(wslpath -w "$OUT")"; ls -la "$OUT"
