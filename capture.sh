#!/usr/bin/env bash
# capture.sh - capture logs from the RUNNING ColorOS port while you reproduce a problem.
#   bash /mnt/c/Users/Asus/Downloads/coloros-port/capture.sh <name>
# e.g. capture.sh setup-loop   ->  out/logs/<time>-setup-loop/
ADB="/mnt/c/Users/Asus/Downloads/platform-tools-latest-windows/platform-tools/adb.exe"
NAME="${1:-live}"
OUT="/mnt/c/Users/Asus/Downloads/coloros-port/out/logs/$(date +%m%d-%H%M)-$NAME"
mkdir -p "$OUT"; cd "$OUT"
"$ADB" wait-for-device

echo "0) Saving boot timeline and everything logged since boot (before clearing)..."
timeout 30 "$ADB" logcat -b events -d > boot_events.txt 2>&1
grep -aE 'boot_progress|sf_stop_bootanim|wm_boot_animation_done|am_proc_start: \[[0-9]+,[0-9]+,[0-9]+,com\.android\.systemui' boot_events.txt > boot_timeline.txt 2>/dev/null
timeout 60 "$ADB" logcat -b all -d > logcat_since_boot.txt 2>&1
timeout 20 "$ADB" shell "getprop | grep -E 'ro.boottime|boot_completed|sys.boot'" > boot_props.txt 2>&1
timeout 20 "$ADB" shell "cat /proc/uptime" >> boot_props.txt 2>&1
echo "1) Clearing old logs and starting fresh recording..."
"$ADB" logcat -b all -c 2>/dev/null
"$ADB" logcat -b all -v threadtime > logcat.txt 2>&1 &  LOGPID=$!
timeout 20 "$ADB" shell getevent -lt > input_events.txt 2>&1 &  EVPID=$!

echo
echo ">>> Now reproduce the problem on the phone (e.g. go through setup until it jumps back,"
echo ">>> and press power / volume a few times). Only AFTER that, come back here and press ENTER."
read -r _

kill $LOGPID $EVPID 2>/dev/null; sleep 1
echo "2) Collecting state..."
timeout 20 "$ADB" logcat -b crash -d > crash.txt 2>&1
timeout 20 "$ADB" shell getprop > props.txt 2>&1
timeout 20 "$ADB" shell ps -A > ps.txt 2>&1
timeout 20 "$ADB" shell dumpsys activity activities > am_activities.txt 2>&1
timeout 20 "$ADB" shell dumpsys activity processes > am_processes.txt 2>&1
timeout 20 "$ADB" shell dumpsys window > window.txt 2>&1
timeout 20 "$ADB" shell dumpsys input > input.txt 2>&1
timeout 20 "$ADB" shell dumpsys power > power.txt 2>&1
timeout 20 "$ADB" shell dumpsys user > user.txt 2>&1
timeout 20 "$ADB" shell settings list secure > settings_secure.txt 2>&1
timeout 20 "$ADB" shell settings list global > settings_global.txt 2>&1
timeout 20 "$ADB" shell pm list packages -f -d > pkgs_disabled.txt 2>&1
timeout 20 "$ADB" shell "cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME" > home_resolve.txt 2>&1
timeout 20 "$ADB" shell "dumpsys dropbox 2>/dev/null" > dropbox_list.txt 2>&1
# full crash reports per type (the old 'tail -3000' cut off the part that says what crashed)
mkdir -p crashes
for tag in system_server_crash system_server_native_crash system_server_watchdog system_server_anr \
           system_app_crash system_app_native_crash system_app_anr data_app_crash data_app_native_crash data_app_anr SYSTEM_TOMBSTONE; do
  timeout 30 "$ADB" shell "dumpsys dropbox --print $tag 2>/dev/null | head -c 3000000" > "crashes/$tag.txt" 2>&1
  [ -s "crashes/$tag.txt" ] && grep -q 'Drop box contents: 0 entries' "crashes/$tag.txt" && rm -f "crashes/$tag.txt"
done
grep -ahE '^(Process|Cmdline|Abort message|signal|Exception|java\.|Caused by|pid: )' crashes/*.txt 2>/dev/null \
  | sed -E 's/pid: [0-9]+, tid: [0-9]+/pid: N, tid: N/' | sort | uniq -c | sort -rn | head -60 > crashes/SUMMARY.txt
timeout 20 "$ADB" shell "ls -la /data/tombstones /data/anr 2>&1" > tombstones_list.txt 2>&1
mkdir -p tombstones
for t in $(timeout 20 "$ADB" shell "ls -t /data/tombstones 2>/dev/null | grep -v pb | head -5" | tr -d '\r'); do
  timeout 30 "$ADB" pull "/data/tombstones/$t" tombstones/ >/dev/null 2>&1
done
# SIM / mobile data
timeout 20 "$ADB" shell "dumpsys isub" > telephony_isub.txt 2>&1
timeout 20 "$ADB" shell "settings get global multi_sim_data_call; settings get global mobile_data; settings list global | grep -iE 'mobile_data|multi_sim|data_roaming'" > telephony_settings.txt 2>&1
timeout 20 "$ADB" shell "dumpsys telephony.registry | head -400" > telephony_registry.txt 2>&1
timeout 20 "$ADB" shell "dumpsys connectivity | grep -iE 'NetworkAgentInfo|CELLULAR|subId|Default network' | head -60" > telephony_connectivity.txt 2>&1
# battery / charging (Pixel power_supply nodes vs what ColorOS's battery service shows)
timeout 20 "$ADB" shell "dumpsys battery" > battery.txt 2>&1
timeout 20 "$ADB" shell "for d in /sys/class/power_supply/*; do echo \"== \$d\"; cat \$d/uevent 2>&1 | head -60; done" > power_supply.txt 2>&1
timeout 20 "$ADB" shell "dumpsys batterystats --charged 2>/dev/null | head -60; dumpsys deviceidle | grep -iE 'charg|plug' | head" > battery_stats.txt 2>&1
timeout 20 "$ADB" shell "dumpsys notification --noredact 2>/dev/null | grep -iE 'pkg=|android.title|android.text' | grep -iE -B1 -A2 'charg|volt|battery' | head -60" > notif_charging.txt 2>&1
# power key / performance
timeout 20 "$ADB" shell "for p in persist.sys.saupwk_en persist.sys.saupwk_test persist.oplus.theia.enable_kp_freeze_detect persist.sys.unirender.composeuni.enable; do echo \"\$p=\$(getprop \$p)\"; done" > key_props.txt 2>&1
timeout 20 "$ADB" shell "top -b -n 1 -m 30" > top.txt 2>&1
timeout 20 "$ADB" shell cmd overlay list > overlays.txt 2>&1
timeout 20 "$ADB" shell "wm size; wm density; dumpsys window displays | grep -iE 'cutout|DisplayFrames|mStableInsets|insets'" > display_cutout.txt 2>&1
timeout 20 "$ADB" shell "dumpsys display | grep -iE 'cutout|mDisplayInfo|density|roundedCorner' | head -40" >> display_cutout.txt 2>&1
timeout 20 "$ADB" shell "ls -la /product/overlay /system/product/overlay /my_product/overlay /vendor/overlay /odm/overlay 2>&1" > overlay_dirs.txt 2>&1
timeout 30 "$ADB" shell dumpsys media.camera > camera.txt 2>&1
timeout 20 "$ADB" shell "dumpsys fingerprint; dumpsys face; dumpsys biometric" > biometrics.txt 2>&1
timeout 20 "$ADB" shell dumpsys bluetooth_manager > bluetooth.txt 2>&1
# v21: brightness / sensors / system settings / haptics / hotspot / IMS / BT snoop
timeout 30 "$ADB" shell dumpsys display > display.txt 2>&1
timeout 30 "$ADB" shell dumpsys sensorservice > sensors.txt 2>&1
timeout 20 "$ADB" shell settings list system > settings_system.txt 2>&1
timeout 20 "$ADB" shell dumpsys vibrator_manager > vibrator.txt 2>&1
timeout 30 "$ADB" shell "dumpsys wifi | grep -iE -A3 'SoftAp|hostapd|tether' | head -300; dumpsys tethering" > hotspot.txt 2>&1
timeout 30 "$ADB" shell "dumpsys telephony_ims 2>/dev/null; dumpsys activity service com.shannon.imsservice 2>/dev/null | head -100" > ims.txt 2>&1
timeout 20 "$ADB" shell "su -c 'cat /data/local/tmp/colorport_rtx.log; cat /sys/class/power_supply/wireless/device/rtx; ls /sys/class/power_supply/wireless/device/' 2>/dev/null; ls -l /sys/class/power_supply/wireless/device/rtx 2>&1; cat /proc/swaps" > misc.txt 2>&1
# v30 KernelSU test module state (is it installed / mounted, where /product points)
timeout 30 "$ADB" shell 'su -c "ls -la /data/adb/modules/; cat /data/adb/modules/colorport_dev/module.prop; tail -20 /data/adb/modules/colorport_dev/mount.log; ls -ld /product /system/product; ls /product/lib64; grep -e /system -e /product /proc/mounts"' > ksu_module.txt 2>&1
# BT HCI snoop (enable first: adb shell su -c "setprop persist.bluetooth.btsnooplogmode full", then BT off/on)
mkdir -p btsnoop
# v41: ColorOS forces the snoop into "filtered" mode and writes it to cached_hci/btsnoop_hci_<time>.cfa (one file per
# Bluetooth start; inquiry, connection and pairing traffic is kept), not to logs/btsnoop_hci.log.
for f in /data/misc/bluetooth/logs /data/misc/bluetooth/cached_hci /data/misc/bluedroid /data/log/bt /data/vendor/bluetooth; do
  timeout 60 "$ADB" exec-out "su -c 'tar -cf - $f 2>/dev/null'" 2>/dev/null | tar -xf - -C btsnoop 2>/dev/null
done
timeout 20 "$ADB" shell "getprop | grep -iE 'snoop|btsnoop'" > btsnoop/props.txt 2>&1
timeout 20 "$ADB" shell "lshal --types=b,c,l 2>/dev/null | head -400; service list" > services.txt 2>&1
timeout 20 "$ADB" shell "pm list features" > features.txt 2>&1
timeout 30 "$ADB" exec-out screencap -p > screen.png 2>/dev/null
echo
echo "Saved to: $(wslpath -w "$OUT")"
ls -la
