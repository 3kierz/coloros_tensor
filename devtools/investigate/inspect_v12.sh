#!/usr/bin/env bash
# inspect_v12.sh - quick READ-ONLY look at the already-unpacked ColorOS files (~/coloros-port/root)
# to find the switches for (1) the power-key 5 s wait (theia "saupwk") and (2) OPPO vibration.
#   bash /mnt/c/Users/Asus/Downloads/coloros-port/devtools/investigate/inspect_v12.sh        (about 1-3 minutes)
set -uo pipefail
ROOT="$HOME/coloros-port/root"; SYS="$ROOT/system"
REP="/mnt/c/Users/Asus/Downloads/coloros-port/out/inspect_v12.txt"
[ -d "$SYS/framework" ] || { echo "No unpacked ColorOS at $ROOT"; exit 1; }
sudo -v || exit 1
PROPRE='(persist|ro|sys|vendor|debug)\.[A-Za-z0-9_.]{3,80}'
{
echo "== 1. native files containing 'saupwk' (power-key monitor)"
for d in "$SYS/lib64" "$SYS/bin" "$SYS/system_ext/lib64" "$SYS/system_ext/bin"; do
  sudo grep -rlas 'saupwk' "$d" 2>/dev/null
done | sort -u | tee /tmp/saupwk_files.txt | sed "s#$ROOT##"
echo; echo "-- property names inside those files mentioning theia/kp/pwk/key/screen_monitor"
while read -r f; do echo "  [${f#$ROOT}]"
  sudo grep -aoE "$PROPRE" "$f" | grep -iE 'theia|kp|pwk|key|screen_monitor|stability|hang' | sort -u | sed 's/^/    /'
done < /tmp/saupwk_files.txt
echo; echo "-- strings around 'saupwk' / 'send key event'"
while read -r f; do
  sudo grep -aoE '[ -~]{0,60}(saupwk|send key event|kp_freeze)[ -~]{0,60}' "$f" | sort -u | head -30 | sed 's/^/    /'
done < /tmp/saupwk_files.txt

echo; echo "== 2. where theia props are set (rc / prop files)"
sudo grep -rnsE 'theia' "$SYS/etc/init" "$SYS/system_ext/etc/init" "$ROOT"/my_*/etc/init 2>/dev/null | grep -iE 'setprop|kp_|screen_monitor|enable' | sed "s#$ROOT##" | head -40
sudo grep -rnsE 'theia' --include='*.prop' "$ROOT" 2>/dev/null | sed "s#$ROOT##" | head -20

echo; echo "== 3. jars containing OplusVibratorManager"
for j in $(sudo find "$SYS/framework" "$SYS/system_ext/framework" "$SYS/system_ext/apex" "$SYS/apex" -name '*.jar' 2>/dev/null); do
  if sudo unzip -p "$j" 'classes*.dex' 2>/dev/null | grep -aq 'OplusVibratorManager'; then
    echo "  [${j#$ROOT}]"
    sudo unzip -p "$j" 'classes*.dex' | grep -aoE "$PROPRE" | grep -iE 'vib|motor|haptic|richtap|linear' | sort -u | sed 's/^/    prop: /'
    sudo unzip -p "$j" 'classes*.dex' | grep -aoE '[ -~]{0,50}(hal vibrator service is null|getExtension failed|IVibratorExt|vibrator_type|motor_type|linearmotor)[ -~]{0,50}' | sort -u | head -25 | sed 's/^/    str: /'
  fi
done
echo; echo "== 4. OPPO vibration feature flags in my_* / system_ext xml"
sudo grep -rhoasE '"?oplus\.[A-Za-z_.]*(vibrat|motor|haptic|richtap)[A-Za-z_.]*"?' "$ROOT"/my_*/etc "$SYS/system_ext/etc" "$SYS/etc/permissions" 2>/dev/null | sort | uniq -c | head -40
sudo grep -rlasE 'vibrat|lmvibrator|richtap' "$ROOT"/my_*/etc 2>/dev/null | sed "s#$ROOT##" | head -20
} > "$REP" 2>&1
echo "Report: $(wslpath -w "$REP")"; cat "$REP"
