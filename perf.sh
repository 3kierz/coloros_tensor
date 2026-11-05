#!/usr/bin/env bash
# perf.sh - why is the ColorOS port hot / slow? Records CPU/GPU frequency limits, governors, cpusets,
# uclamp, thermal state and the busiest processes, first at idle, then while you run Geekbench.
#   bash /mnt/c/Users/Asus/Downloads/coloros-port/perf.sh <name>
#   -> out/logs/<time>-perf-<name>/
ADB="/mnt/c/Users/Asus/Downloads/platform-tools-latest-windows/platform-tools/adb.exe"
NAME="${1:-run}"
OUT="/mnt/c/Users/Asus/Downloads/coloros-port/out/logs/$(date +%m%d-%H%M)-perf-$NAME"
mkdir -p "$OUT"; cd "$OUT"
"$ADB" wait-for-device
TMP=$(mktemp -d)

# run a shell script on the phone as root: SU <file-name> <<'EOF' ... EOF   (output on stdout)
SU() {
  cat > "$TMP/$1"
  "$ADB" push "$(wslpath -w "$TMP/$1")" "/data/local/tmp/$1" >/dev/null 2>&1
  timeout "${2:-60}" "$ADB" shell su -c "sh /data/local/tmp/$1" 2>&1 | tr -d '\r'
}

echo "1) Static configuration (idle)..."
SU static.sh > static.txt <<'EOF'
echo "######## cpufreq"
for p in /sys/devices/system/cpu/cpufreq/policy*; do
  echo "== $p cpus=$(cat $p/related_cpus) gov=$(cat $p/scaling_governor) min=$(cat $p/scaling_min_freq) max=$(cat $p/scaling_max_freq) hwmax=$(cat $p/cpuinfo_max_freq) cur=$(cat $p/scaling_cur_freq)"
  for f in $p/sched_pixel/* $p/$(cat $p/scaling_governor)/*; do [ -f "$f" ] && echo "   $(basename $f)=$(cat $f 2>/dev/null | head -c 120)"; done
done
echo "######## online cpus: $(cat /sys/devices/system/cpu/online)  isolated: $(cat /sys/devices/system/cpu/isolated 2>/dev/null)"
echo "######## cpusets"
for d in /dev/cpuset /dev/cpuset/*/; do [ -f $d/cpus ] && echo "$d cpus=$(cat $d/cpus)"; done
echo "######## cpuctl / uclamp"
for d in /dev/cpuctl /dev/cpuctl/*/; do echo "$d min=$(cat $d/cpu.uclamp.min 2>/dev/null) max=$(cat $d/cpu.uclamp.max 2>/dev/null) lat=$(cat $d/cpu.uclamp.latency_sensitive 2>/dev/null) shares=$(cat $d/cpu.shares 2>/dev/null)"; done
echo "######## sched sysctl"
for f in /proc/sys/kernel/sched_util_clamp_min /proc/sys/kernel/sched_util_clamp_max /proc/sys/kernel/sched_util_clamp_min_rt_default /proc/sys/kernel/sched_schedstats; do echo "$f=$(cat $f 2>/dev/null)"; done
echo "######## vendor_sched (Pixel)"
for f in /proc/vendor_sched/*; do [ -f "$f" ] && echo "$(basename $f)=$(cat $f 2>/dev/null | head -c 200 | tr '\n' ' ')"; done
for f in /sys/kernel/vendor_sched/*; do [ -f "$f" ] && echo "$(basename $f)=$(cat $f 2>/dev/null | head -c 200 | tr '\n' ' ')"; done
echo "######## thermal zones (idle)"
for z in /sys/class/thermal/thermal_zone*; do echo "$(cat $z/type) $(cat $z/temp) $(cat $z/mode 2>/dev/null)"; done
echo "######## cooling devices (idle, non-zero only)"
for c in /sys/class/thermal/cooling_device*; do s=$(cat $c/cur_state); [ "$s" != 0 ] && echo "$(cat $c/type) $s/$(cat $c/max_state)"; done
echo "######## GPU"
for g in /sys/devices/platform/1f000000.mali /sys/class/misc/mali0/device; do [ -d $g ] && for f in cur_freq max_freq min_freq scaling_max_freq scaling_min_freq power_policy dvfs_governor; do [ -f $g/$f ] && echo "$g/$f=$(cat $g/$f)"; done; done
echo "######## rc files that touch cpu/sched settings"
grep -lE "cpuset|uclamp|scaling_max_freq|scaling_min_freq|sched_|cpuctl|vendor_sched" /system/etc/init/*.rc /system/etc/init/hw/*.rc /system/system_ext/etc/init/*.rc /system/product/etc/init/*.rc /my_*/etc/init/*.rc /odm/etc/init/*.rc 2>/dev/null
echo "######## running OPPO perf/thermal daemons"
ps -A -o PID,NAME | grep -iE "horae|thermal|hans|athena|orms|perf|power|cpuctl|oplus_|sched|uxperf|gpu" | grep -v grep
echo "######## kernel"
uname -a
EOF
timeout 30 "$ADB" shell dumpsys thermalservice > thermalservice_idle.txt 2>&1
timeout 30 "$ADB" shell "dumpsys android.hardware.power.IPower/default" > powerhal.txt 2>&1
timeout 30 "$ADB" shell dumpsys power > power.txt 2>&1
timeout 30 "$ADB" shell getprop > props.txt 2>&1
timeout 30 "$ADB" shell "top -b -n 2 -d 3 -m 25" > top_idle.txt 2>&1

echo
echo ">>> Now open Geekbench on the phone and START the CPU benchmark, then press ENTER here right away."
echo ">>> (It records for ~90 s while the benchmark runs - leave the phone alone.)"
read -r _
echo "2) Recording during the benchmark..."
SU sample.sh 120 > during.txt <<'EOF' &
i=0
while [ $i -lt 45 ]; do
  echo "===== $(date +%T)"
  for p in /sys/devices/system/cpu/cpufreq/policy*; do printf "%s cur=%s max=%s  " "$(basename $p)" "$(cat $p/scaling_cur_freq)" "$(cat $p/scaling_max_freq)"; done; echo
  for z in /sys/class/thermal/thermal_zone*; do printf "%s=%s " "$(cat $z/type)" "$(cat $z/temp)"; done; echo
  for c in /sys/class/thermal/cooling_device*; do s=$(cat $c/cur_state); [ "$s" != 0 ] && printf "COOL %s=%s " "$(cat $c/type)" "$s"; done; echo
  i=$((i+1)); sleep 2
done
EOF
SAMPLER=$!
timeout 100 "$ADB" shell "top -b -n 12 -d 7 -m 20" > top_during.txt 2>&1
SU gbproc.sh > geekbench_proc.txt <<'EOF'
for n in com.primatelabs.geekbench6 com.primatelabs.geekbench5 com.primatelabs.geekbench; do GB=$(pidof $n) && break; done
echo "geekbench pid: $GB"
[ -n "$GB" ] || exit 0
GB=${GB%% *}
cat /proc/$GB/cgroup; echo
grep -iE "Cpus_allowed_list|voluntary" /proc/$GB/status
for t in /proc/$GB/task/*; do echo "$(basename $t) $(cat $t/comm) $(grep -E 'cpuset|:cpu' $t/cgroup | tr '\n' ' ')"; done | head -60
EOF
wait $SAMPLER
timeout 30 "$ADB" shell dumpsys thermalservice > thermalservice_after.txt 2>&1
timeout 60 "$ADB" logcat -d -b all > logcat.txt 2>&1
rm -rf "$TMP"
echo
echo "Saved to: $OUT"
echo "When Geekbench finishes, tell me the single-core / multi-core scores (and the stock scores you compare with)."
