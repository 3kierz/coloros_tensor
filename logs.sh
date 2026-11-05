#!/usr/bin/env bash
# logs.sh - collect boot logs for the ColorOS DSU test on the Pixel 8.
#   bash .../logs.sh live    -> run BEFORE rebooting into DSU; records logcat while ColorOS boots
#   bash .../logs.sh after   -> run once you're back in MistOS after a failed boot (needs Magisk root)
ADB="/mnt/c/Users/Asus/Downloads/platform-tools-latest-windows/platform-tools/adb.exe"
MODE="${1:-after}"
OUT="/mnt/c/Users/Asus/Downloads/coloros-port/out/logs/$(date +%m%d-%H%M)-$MODE"
mkdir -p "$OUT"; cd "$OUT"
SU(){ "$ADB" shell "su -c '$1' 2>/dev/null || /debug_ramdisk/su -c '$1'" 2>&1 | tr -d '\r'; }
case "$MODE" in
  live)
    echo "Waiting for the phone (reboot into the DSU image now)..."
    "$ADB" wait-for-device
    echo "Connected. Recording logcat - press Ctrl+C when it bootloops or after ~5 min."
    "$ADB" shell getprop > props.txt 2>&1
    "$ADB" logcat -b all -v threadtime > logcat.txt 2>&1
    ;;
  after)
    echo "Waiting for MistOS (adb)..."; "$ADB" wait-for-device
    echo "If Magisk asks to allow 'Shell' root access, tap Allow."
    "$ADB" shell 'getprop | grep -iE "boot.?reason|bootreason|dsu|gsi"' | tr -d '\r' > bootreason.txt 2>&1
    # logs written by the ColorOS image's bring-up logger
    "$ADB" exec-out "su -c 'tar -cf - -C /metadata colorport 2>/dev/null'" | tar -xf - 2>/dev/null
    SU 'ls -laR /metadata/gsi 2>&1' > metadata.txt
    # free /metadata again right away (it is tiny and DSU/vold need it)
    [ -d colorport ] && SU 'rm -rf /metadata/colorport' >/dev/null
    SU 'df -h /metadata' > metadata_free.txt
    if [ -d colorport/boot ]; then B=colorport/boot                      # new single-boot logger
    elif [ -f colorport/count ]; then B=colorport/boot$(tr -d '\r\n' < colorport/count)   # old logger
    else B=""; fi
    if [ -z "$B" ]; then
      echo "No /metadata/colorport found - the ColorOS image never got as far as starting the logger (or root was denied)."
      echo "NO LOGGER OUTPUT (boot died before 'on init', or su denied)" > SUMMARY.txt
    else
      K=$B/kmsg_follow.txt; [ -s "$K" ] || K=$B/dmesg.txt
      {
        echo "== latest boot: $B =="; cat $B/started.txt $B/heartbeat.txt 2>/dev/null
        echo; echo "== /metadata after cleanup =="; cat metadata_free.txt
        echo; echo "== boot reason (MistOS view) =="; cat bootreason.txt
        echo; echo "== init / critical / fatal =="
        grep -aiE 'init: .*(fatal|critical|failed|exited|reboot|Unable|Could not|timed? ?out|Wait for)|critical process|reboot_target|Kernel panic|watchdog|apexd.*(error|fail)|vold.*(error|fail)' "$K" | tail -100
        echo; echo "== services that kept dying =="
        grep -aoE "Service '[^']+' \(pid [0-9]+\) (exited|received signal|killed).*" "$K" | sed -E 's/pid [0-9]+/pid N/' | sort | uniq -c | sort -rn | head -30
        echo; echo "== crash buffer: who crashes =="
        grep -aE "FATAL EXCEPTION|Process: |>>> .* <<<|Abort message|CANNOT LINK" $B/crash.txt $B/logcat.txt 2>/dev/null | sed -E 's/^[^:]*:[0-9-]+ [0-9:.]+ +[0-9]+ +[0-9]+ //' | sort | uniq -c | sort -rn | head -25
        echo; echo "== SELinux denials (top 30) =="
        grep -aoE 'avc:  denied  \{[^}]+\} for .*scontext=[^ ]+ tcontext=[^ ]+ tclass=[^ ]+' "$K" \
          | sed -E 's/ pid=[0-9]+//; s/ ino=[0-9]+//; s/ dev="[^"]*"//' | sort | uniq -c | sort -rn | head -30
        echo; echo "== logcat errors/fatal (last 80) =="
        grep -aE ' (E|F) ' $B/logcat.txt 2>/dev/null | tail -80
        echo; echo "== last 80 kernel lines =="; tail -80 "$K"
      } > SUMMARY.txt
      echo "Got logs from $B ($(wc -l < "$K") kernel lines)."
    fi
    ;;
esac
echo "Saved to: $(wslpath -w "$OUT" 2>/dev/null || echo "$OUT")"
ls -la
