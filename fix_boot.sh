#!/usr/bin/env bash
# fix_boot.sh - make the ColorOS (Find X9 / MediaTek) system image bootable on a Google Pixel via DSU.
# Works on the tree build.sh left in ~/coloros-port/root, then rebuilds the image.
#   bash /mnt/c/Users/Asus/Downloads/coloros-port/fix_boot.sh                       (Pixel 8 / shiba, default)
#   DEVICE=cheetah DEVICE_DIR='C:\Users\Asus\Downloads\device_cheetah.zip' bash .../fix_boot.sh
#        (another Pixel: DEVICE_DIR = the zip or folder made by collect_device.bat on that phone)
# Options:  PERMISSIVE=0 ...   (don't make SELinux domains permissive - only once it boots)
#           DENSITY=... SCREENHOLE=x1,y1:x2,y2   (override the values taken from the device data)
#           CPU_NAME="Google Tensor G3" BATTERY_MAH=4575 BRIGHT_SENSOR=131088   (v20 About phone / brightness)
#           GPUEXT=0   (experiment: leave out OPPO's crashing gpuservice extension)
#           TAPWAKE=0 IMS=0 FACECAM=0   (v21: leave out tap-to-wake / Pixel IMS / face-camera patch)
#           MODULE=1    (v30: build a KernelSU test module with the changes since the flashed image, no image)
#           OPPOCAM=0   (v23: no OPPO Camera stage-1 config)  CRYPTOENG=0 (v24: no app-lock cryptoeng stub)  UDFPSD=0 (v26: no AOD fingerprint daemon)
#           STABILITY=0 (v42: no OPlus stability HAL, IOplusProject)  SFBLUR=0 (v42: no surfaceflinger blur-size patch)  HDRCAP=0 (v42: allow HDR headroom)  THERMAL=0 (v42: stock thermal polling)
#           BTSNOOP=0 DEBUGLOG=0       (v22: no Bluetooth snoop default / no OPPO debug logs)  CAMFMT=1 (v21 cameraserver patch)
#           NATIVE10=0 (v44: none of teozazaa's Native Engine v10 tweaks)  NATIVE10_FREEZE=0 (keep app freezers)  NATIVE10_BREENO=1 (disable Breeno speech)
#           NATIVE10_APKS=0 (v44: none of his SystemUI/Launcher/AssistantScreen/AudioEffectCenter/TeleService/oplus-framework/mediatek-services byte patches)
set -euo pipefail
trap 'm="ERROR: fix_boot.sh line $LINENO failed: $BASH_COMMAND"; echo "$m"; echo "$m" >/dev/tty 2>/dev/null || true; sleep 1' ERR

WORK="$HOME/coloros-port"; ROOT="$WORK/root"
DL="/mnt/c/Users/Asus/Downloads"
OUT_WIN="$DL/coloros-port/out"
ADB="$DL/platform-tools-latest-windows/platform-tools/adb.exe"
FACTORY="$DL/shiba_beta-cp21.260330.011-factory-f53107e8.zip"
PERMISSIVE="${PERMISSIVE:-1}"
DEVICE_DIR="${DEVICE_DIR:-${1:-}}"      # bash fix_boot.sh device_cheetah   (folder or zip from collect_device.bat)
if [ -n "$DEVICE_DIR" ]; then
  case "$DEVICE_DIR" in [A-Za-z]:\\*|[A-Za-z]:/*) DEVICE_DIR=$(wslpath -u "$DEVICE_DIR");; esac
  [ -e "$DEVICE_DIR" ] || { echo "ERROR: device data not found: $DEVICE_DIR"; exit 1; }
  DEVICE_DIR=$(realpath "$DEVICE_DIR")
fi
DEVICE="${DEVICE:-}"
if [ -z "${DEVICE:-}" ] && [ -n "$DEVICE_DIR" ]; then  # device name comes from the data itself
  if [ -d "$DEVICE_DIR" ]; then
    DEVICE=$(grep -ohE '^\[ro.product.vendor.device\]: \[[^]]*' "$DEVICE_DIR/props.txt" 2>/dev/null | sed 's/.*\[//' | tr -d '\r' || true)
  elif [ -f "$DEVICE_DIR" ]; then
    DEVICE=$(unzip -p "$DEVICE_DIR" '*/props.txt' 'props.txt' 2>/dev/null | grep -ohE '^\[ro.product.vendor.device\]: \[[^]]*' | sed 's/.*\[//' | tr -d '\r' | head -1 || true)
  fi
  [ -n "$DEVICE" ] || { echo "ERROR: could not read the device name from $DEVICE_DIR (no props.txt?)"; exit 1; }
fi
DEVICE="${DEVICE:-shiba}"
VERSION="v42"
LOG="$WORK/fix_boot.log"; REPORT="$OUT_WIN/fix_report.txt"

mkdir -p "$OUT_WIN"
exec > >(tee "$LOG") 2>&1
step(){ echo; echo "==== $* ===="; }
die(){ echo "ERROR: $*"; cp "$LOG" "$OUT_WIN/" 2>/dev/null || true; exit 1; }
rep(){ echo "$*" | tee -a "$REPORT" >/dev/null; }
lbl(){ sudo setfattr -h -n security.selinux -v "$1" "$2"; }   # label a file/symlink
: > "$REPORT"

[ -e "$ROOT/system/bin/init" ] || die "No extracted tree at $ROOT - run build.sh first."
PDIR="$DL/coloros-port/patches"

# ------------------------------------------------------------------ device profile
# shiba (Pixel 8) = the original target: vendor policy from the connected phone (or factory zip), fixed values.
# Any other Pixel: everything device-specific comes from DEVICE_DIR (collect_device.bat output).
if [ -n "$DEVICE_DIR" ]; then
  case "$DEVICE_DIR" in [A-Za-z]:\\*|[A-Za-z]:/*) DEVICE_DIR=$(wslpath -u "$DEVICE_DIR");; esac
  if [ -f "$DEVICE_DIR" ] && [[ "$DEVICE_DIR" == *.zip ]]; then
    DX="$WORK/devices/$DEVICE"; rm -rf "$DX"; mkdir -p "$DX"
    unzip -o -q "$DEVICE_DIR" -d "$DX" || die "Could not unpack $DEVICE_DIR"
    d=$(find "$DX" -maxdepth 3 -name props.txt -printf '%h\n' | head -1); [ -n "$d" ] || die "No props.txt inside $DEVICE_DIR"
    DEVICE_DIR="$d"
  fi
  [ -f "$DEVICE_DIR/props.txt" ] || die "DEVICE_DIR has no props.txt: $DEVICE_DIR"
  DCODE=$(grep -oE '^\[ro.product.vendor.device\]: \[[^]]*' "$DEVICE_DIR/props.txt" | sed 's/.*\[//' | tr -d '\r' || true)
  [ -n "$DCODE" ] && [ "$DCODE" != "$DEVICE" ] && die "DEVICE=$DEVICE but the device data is from '$DCODE'"
elif [ "$DEVICE" != shiba ]; then
  die "DEVICE=$DEVICE needs DEVICE_DIR=<zip or folder from collect_device.bat on that phone>"
fi
dprop(){ grep -oE "^\[$1\]: \[[^]]*" "$DEVICE_DIR/props.txt" 2>/dev/null | sed 's/.*\[//' | tr -d '\r' | head -1 || true; }
if [ "$DEVICE" = shiba ] && [ -z "$DEVICE_DIR" ]; then
  DENSITY="${DENSITY:-420}"; SCREENHOLE="${SCREENHOLE:-503,28:577,101}"   # Pixel 8 1080x2400; hole 1 px up (user)
else
  DENSITY="${DENSITY:-$(dprop ro.sf.lcd_density)}"
  SCREENHOLE="${SCREENHOLE:-$(python3 -I "$PDIR/cutout_hole.py" "$DEVICE_DIR/display.txt" "$DEVICE_DIR/window_displays.txt" 2>/dev/null || true)}"
fi
# v20: About-phone values + the Pixel's corrected light sensor (auto-brightness)
#  CPU_NAME   -> ro.product.cpuinfo (ColorOS Settings shows it as the processor; unset = "single-core" guess)
#  BATTERY_MAH -> ro.product.batterycapacity (typical capacity; ColorOS otherwise shows AOSP's 1000 mAh)
#  BRIGHT_SENSOR -> numeric type of com.google.sensor.auto_brightness (dumpsys sensorservice)
if [ -n "$DEVICE_DIR" ]; then SOC=$(dprop ro.soc.model); SENSORS="$DEVICE_DIR/sensors.txt"
else SOC="Tensor G3"; SENSORS="$OUT_WIN/sensors_dump.txt"; fi
case "$SOC" in GS101) SOC="Tensor";; GS201) SOC="Tensor G2";; zuma|GS301) SOC="Tensor G3";; esac
CPU_NAME="${CPU_NAME:-${SOC:+Google $SOC}}"
case "$DEVICE" in   # typical capacities (mAh)
  oriole) B=4614;; raven) B=5003;; bluejay) B=4410;; panther) B=4355;; cheetah) B=5000;; lynx) B=4385;;
  felix) B=4821;; tangorpro) B=7020;; shiba) B=4575;; husky) B=5050;; akita) B=5000;; tokay|caiman) B=4700;;
  komodo) B=5060;; comet) B=4650;; tegu) B=5100;; *) B="";;
esac
BATTERY_MAH="${BATTERY_MAH:-$B}"
BRIGHT_SENSOR="${BRIGHT_SENSOR:-$(grep -aoE 'com\.google\.sensor\.auto_brightness\([0-9]+\)' "$SENSORS" 2>/dev/null | head -1 | grep -oE '[0-9]+' || true)}"
echo "Device: $DEVICE   density: ${DENSITY:-<leave>}   punch hole: ${SCREENHOLE:-<unknown - Find X9 value removed>}"
# v21 tap to wake: numeric type of com.google.sensor.single_touch (proximity-gated tap, one-shot wake-up)
TAP_SENSOR="${TAP_SENSOR:-$(grep -aoE 'com\.google\.sensor\.single_touch\([0-9]+\)' "$SENSORS" 2>/dev/null | head -1 | grep -oE '[0-9]+' || true)}"
[ "${TAPWAKE:-1}" = 0 ] && TAP_SENSOR=""      # TAPWAKE=0: leave framework.jar/services.jar wake gesture alone
echo "        tap-to-wake sensor type: ${TAP_SENSOR:-<unknown - no sensors.txt>}"
echo "        cpu: ${CPU_NAME:-<unknown>}   battery: ${BATTERY_MAH:-<unknown>} mAh   auto-brightness sensor type: ${BRIGHT_SENSOR:-<unknown - no sensors.txt>}"
if [ -z "$DEVICE_DIR" ]; then
  others=$(ls -d "$DL"/device_* "$DL"/coloros-port/device_* 2>/dev/null | grep -v '\.zip$' | xargs -r -n1 basename | sort -u | tr '\n' ' ' || true)
  echo "Building for YOUR Pixel 8 (shiba).${others:+ For another phone run e.g.:  bash fix_boot.sh ${others%% *}}"
fi
rep "Device: $DEVICE ${DEVICE_DIR:+(data: $DEVICE_DIR)} density=${DENSITY:-none} screenhole=${SCREENHOLE:-none}"
SYS="$ROOT/system"; PL="$SYS/etc/selinux"; SE="$SYS/system_ext/etc/selinux"; PR="$SYS/product/etc/selinux"

# ------------------------------------------------------------------ 1. tools
step "1/6 Tools"
echo "(sudo may ask for your Ubuntu password)"; sudo -v || die "sudo failed (wrong password?)"
need=""
for t in flex:flex bison:bison gcc:gcc make:make git:git setfattr:attr unzip:unzip pigz:pigz debugfs:e2fsprogs python3:python3; do
  command -v "${t%%:*}" >/dev/null 2>&1 || need="$need ${t#*:}"
done
if [ -n "$need" ]; then
  echo "Installing:$need"
  sudo apt-get install -y -q $need || { sudo apt-get update -q && sudo apt-get install -y -q $need; } || die "apt-get could not install:$need"
fi
SECILC="$WORK/tools/secilc-3.11"
if [ ! -x "$SECILC" ]; then
  echo "Building secilc 3.11 (SELinux policy compiler, same one Android init uses)..."
  rm -rf /tmp/selinux-src
  git clone -q --depth 1 --branch 3.11 https://github.com/SELinuxProject/selinux.git /tmp/selinux-src || die "clone selinux failed"
  make -C /tmp/selinux-src/libsepol/src libsepol.a -j"$(nproc)" >/dev/null || die "libsepol build failed"
  mkdir -p "$WORK/tools"
  cc -O2 -I/tmp/selinux-src/libsepol/include /tmp/selinux-src/secilc/secilc.c \
     /tmp/selinux-src/libsepol/src/libsepol.a -o "$SECILC" || die "secilc build failed"
fi
echo "secilc ok"

# ------------------------------------------------------------------ 2. Pixel vendor policy
step "2/6 Getting the $DEVICE vendor SELinux policy"
VEND="$WORK/pixel_vendor"; rm -rf "$VEND"; mkdir -p "$VEND"
SRC=""
if [ -n "$DEVICE_DIR" ]; then
  for pair in "vendor_selinux:vendor/etc" "odm_selinux:odm/etc"; do
    s_=${pair%%:*}; d_=${pair#*:}; src_="$DEVICE_DIR/$s_"; [ -d "$src_/selinux" ] && src_="$src_/selinux"
    [ -d "$src_" ] || continue
    mkdir -p "$VEND/$d_"; cp -r "$src_" "$VEND/$d_/selinux"
  done
  [ -s "$VEND/vendor/etc/selinux/vendor_sepolicy.cil" ] && SRC="device data ($(dprop ro.vendor.build.fingerprint))"
  [ -n "$SRC" ] || die "No vendor_sepolicy.cil in $DEVICE_DIR/vendor_selinux"
elif [ -f "$ADB" ] && "$ADB" get-state 2>/dev/null | grep -q device \
     && [ "$("$ADB" shell getprop ro.product.vendor.device | tr -d '\r')" = "$DEVICE" ]; then
  echo "Phone found over adb - reading the policy of the vendor you actually boot with (MistOS)..."
  "$ADB" exec-out 'cd / && tar -cf - vendor/etc/selinux $( [ -d odm/etc/selinux ] && echo odm/etc/selinux ) 2>/dev/null' \
    | tar -xf - -C "$VEND" 2>/dev/null || true
  FP=$("$ADB" shell getprop ro.vendor.build.fingerprint | tr -d '\r')
  [ -s "$VEND/vendor/etc/selinux/vendor_sepolicy.cil" ] && SRC="phone ($FP)"
fi
if [ -z "$SRC" ]; then
  echo "Phone not available (or files unreadable) - falling back to the factory image vendor.img..."
  [ -f "$FACTORY" ] || die "Connect the phone with USB debugging on (MistOS booted), or keep the factory zip in Downloads."
  cd "$WORK"
  [ -f vendor.img ] || { unzip -p "$FACTORY" 'shiba_beta-*/image-*.zip' > fimg.zip && unzip -o -q fimg.zip vendor.img && rm -f fimg.zip; }
  sudo rm -rf vendor_x
  if sudo fsck.erofs vendor.img >/dev/null 2>&1; then
    sudo fsck.erofs --extract=vendor_x vendor.img >/dev/null
  else
    mkdir -p vendor_x/etc; sudo debugfs -R "rdump /etc/selinux vendor_x/etc" vendor.img >/dev/null 2>&1
  fi
  mkdir -p "$VEND/vendor/etc"; sudo cp -r vendor_x/etc/selinux "$VEND/vendor/etc/"; sudo chown -R "$USER" "$VEND"
  [ -d vendor_x/odm/etc/selinux ] && { mkdir -p "$VEND/odm/etc"; sudo cp -r vendor_x/odm/etc/selinux "$VEND/odm/etc/"; sudo chown -R "$USER" "$VEND"; }
  SRC="factory image shiba_beta-cp21 (may differ slightly from MistOS's vendor)"
fi
VS="$VEND/vendor/etc/selinux"
[ -s "$VS/vendor_sepolicy.cil" ] || die "Could not get vendor_sepolicy.cil"
VER=$(tr -d '\r\n ' < "$VS/plat_sepolicy_vers.txt")
rep "Vendor policy source: $SRC"; rep "Vendor SELinux API version: $VER"
echo "Vendor policy from: $SRC  (version $VER)"

# ------------------------------------------------------------------ 3. first-stage mount + labels
step "3/6 Stop MistOS's system_ext/product from being mounted over ColorOS (skip_mount.cfg)"
for d in system_ext/etc/init/config etc/init/config; do
  sudo mkdir -p "$SYS/$d"
  printf '/oem\n/product\n/system_ext\n' | sudo tee "$SYS/$d/skip_mount.cfg" >/dev/null
  lbl u:object_r:system_file:s0 "$SYS/$d"; lbl u:object_r:system_file:s0 "$SYS/$d/skip_mount.cfg"
done
for l in system_ext product; do [ -L "$ROOT/$l" ] && lbl u:object_r:system_file:s0 "$ROOT/$l"; done

# ro.boot.* must come from the Pixel bootloader, never from the ROM. ColorOS sets e.g.
# ro.boot.product.hardware.sku=dsds, which hides the Pixel's SKU (G9BQD) VINTF manifest ->
# Titan M2 StrongBox RKP not declared -> citadel KeyMint aborts -> keystore2 never sets
# keystore.module_hash.sent -> init blocks before perform_apex_config (no linkerconfig, no APEX rc).
# Also: remote_provisioning.* (ColorOS sets strongbox.rkp_only=1 + a CN RKP server -> citadel tries to
# register IRemotelyProvisionedComponent/strongbox, which the Pixel does not declare -> abort) and
# ro.vendor.build.* (vendor's own values must win).
PAT='^(ro\.boot\.|ro\.vendor\.build\.|remote_provisioning\.|ro\.product\.vendor\.|ro\.product\.odm\.|ro\.product\.vendor_dlkm\.|ro\.product\.odm_dlkm\.)'
for bp in $(sudo find "$ROOT" -maxdepth 4 \( -name build.prop -o -name default.prop -o -name prop.default \) | sort); do
  if sudo grep -qE "$PAT" "$bp"; then
    sudo grep -nE "$PAT" "$bp" | sed "s#^#  commenting in ${bp#$ROOT}: #"
    sudo sed -E "s/${PAT}/#colorport# &/" "$bp" > "$WORK/prop.tmp"
    sudo sh -c "cat '$WORK/prop.tmp' > '$bp'"          # same inode -> label kept
  fi
done
echo "  init scripts that touch remote_provisioning:"; sudo grep -rln "remote_provisioning" "$SYS/etc/init" "$SYS/system_ext/etc/init" "$SYS/product/etc/init" 2>/dev/null | sed 's/^/    /' || true
sudo tee "$SYS/etc/init/zz_colorport_fixes.rc" >/dev/null <<'EOF2'
# ColorOS -> Pixel 8: keep Titan M2 StrongBox out of RKP-only mode (Pixel declares no strongbox RKP HAL)
on early-init
    setprop remote_provisioning.strongbox.rkp_only 0
    setprop remote_provisioning.tee.rkp_only 0
    setprop remote_provisioning.hostname remoteprovisioning.googleapis.com

# Fingerprint: OPPO's AuthService / FingerprintServiceProviderExtImpl / BiometricServiceExtImpl only use the
# AIDL fingerprint HAL when vendor.fingerprint.aidl.support=1. Otherwise AuthService hard-codes a HIDL sensor
# "0:2:15" -> HidlToAidlSensorAdapter looks for IBiometricsFingerprint@2.1 (doesn't exist on Pixel), the
# boot-time FingerprintInternalCleanupClient never finishes, every later op (generateChallenge) queues behind
# it -> Settings gets no token -> "startEnrollActivity, mToken == null, will finish". Pixel's goodix HAL is AIDL.
# Must be set before system_server starts (read in static initializers) -> early-init.
on early-init
    setprop vendor.fingerprint.aidl.support 1

# Fingerprint type for ColorOS: OplusFingerprintSupportUtils (framework), SystemUI, Settings' enroll guide,
# power/display code all read persist.vendor.fingerprint.sensor_type ("optical"/"ultrasonic"/"side"/
# "front"/"back"; unset = "unknow" -> treated as a non-UDFPS sensor). The Find X9 vendor sets these, Pixel's
# doesn't. Pixel 8 goodix HAL: optical UDFPS, center (540,1763), radius 101 on a 1080x2400 panel.
# Settings: iconlocation = distance from the bottom edge to the icon centre (2400-1763), iconsize = diameter.
# persist props are loaded in post-fs-data, so set them at zygote-start (before system_server/SystemUI).
on zygote-start
    setprop persist.vendor.fingerprint.sensor_type optical
    setprop persist.vendor.fingerprint.optical.iconlocation 637
    setprop persist.vendor.fingerprint.optical.iconsize 202

on property:remote_provisioning.strongbox.rkp_only=1
    setprop remote_provisioning.strongbox.rkp_only 0

# OPPO theia key-press freeze detector ("saupwk"): on every power key press the input thread waits 5 s
# for vendor.oplus.hardware.stability.oplus_project.IOplusProject (Find X9 HAL, absent on Pixel)
# -> presses queue up, screen off needs several presses, screen on takes ~10 s. Turn the detector off.
on property:persist.oplus.theia.enable_kp_freeze_detect=true
    setprop persist.oplus.theia.enable_kp_freeze_detect false

on property:sys.boot_completed=1
    setprop persist.oplus.theia.enable_kp_freeze_detect false

# the actual switch for that monitor (lib_inputflingerEx.so); also override a stored persist value
on zygote-start
    setprop persist.sys.saupwk_en 0

on property:persist.sys.saupwk_en=1
    setprop persist.sys.saupwk_en 0

# persist.sys.saupwk_test (the 5 s IOplusProject wait per power press) is set in colorport_stability.rc or
# colorport_saupwk.rc, depending on whether the v42 stability HAL is installed.

# OPPO UniRender: ColorOS stores persist.sys.unirender.composeuni.enable=true during the first boot, which
# overrides ro.oplus.sys.unirender.composeuni.enable=0 from the 2nd boot on -> the unlock animation is
# composed by UniRender -> Mali can't import its buffers -> surfaceflinger aborts on every PIN unlock.
# zygote-start runs after persist props are loaded and before surfaceflinger starts (class core, 'on boot').
on zygote-start
    setprop persist.sys.unirender.composeuni.enable false
    setprop sys.unirender.composeuni.boot 0
    setprop sys.unirender.com.android.launcher.enable 0

on property:persist.sys.unirender.composeuni.enable=true
    setprop persist.sys.unirender.composeuni.enable false

on property:sys.unirender.composeuni.boot=1
    setprop sys.unirender.composeuni.boot 0

on property:sys.unirender.com.android.launcher.enable=1
    setprop sys.unirender.com.android.launcher.enable 0

# OPPO criticallog retries the Find X9-only IOplusProject HAL forever (5 s waits); 'disabled' doesn't cover
# an explicit 'start criticallog' in OPPO's rc, so stop it whenever it runs
on property:init.svc.criticallog=running
    stop criticallog

# OPPO/MediaTek thermal + performance daemons (pin Tensor CPUs to minimum frequency); Pixel thermal HAL stays
on property:init.svc.horae=running
    stop horae

on property:init.svc.thermald=running
    stop thermald

# v20 tap to wake: OPPO's screen-off double tap needs OPPO touch firmware (gesture key events); the Pixel's
# touch panel sends nothing while the screen is off. The Pixel wakes from a CHRE sensor instead
# (com.google.sensor.single_touch = config_dozeTapSensorType from the Pixel vendor overlay), which AOSP's
# DozeTriggers in ColorOS's SystemUI still registers - but only when Settings.Secure doze_tap_gesture is on,
# and ColorOS never sets it (null). colorport_settings.sh turns it on once (a user's later choice is kept).
service colorport_settings /system/bin/sh /system/etc/colorport_settings.sh
    user root
    group root
    seclabel u:r:shell:s0
    disabled
    oneshot

on property:sys.boot_completed=1
    start colorport_settings
    start colorport_rtx

# v21 auto-brightness reset: OPPO learns the user's brightness curve from slider drags
# (/data/oppo/coloros/deepthinker/brightness/spline/, /data/system/aibrightness.csv). Up to v19 every drag was
# recorded against the raw sensor's ~2.6 lux, so the learned curve is far too dark (32 nits at 106 lux).
# Remove it once, before system_server loads it (marker /data/system/colorport_abr_reset_v21).
on post-fs-data
    exec u:r:shell:s0 root system -- /system/bin/sh /system/etc/colorport_reset.sh

# v21 reverse wireless charging: ColorOS's Battery app stores its switch in Settings.System
# wireless_reverse_charging_state (1/0) and asks OPPO's charger HAL, which a Pixel doesn't have. This
# service sleeps on inotifyd until Android rewrites settings_system.xml, then mirrors the switch into the
# Pixel wireless charger's transmit switch (/sys/class/power_supply/wireless/device/rtx).
service colorport_rtx /system/bin/sh /system/etc/colorport_rtx.sh
    user root
    group root system
    seclabel u:r:shell:s0
    disabled

# v20 swap: the Pixel vendor only sets mmd.zram.comp_algorithm (lz77eh = Tensor's compression engine) and
# then runs 'swapon_all /vendor/etc/fstab.zram.*' on boot_completed. Under ColorOS's init nothing writes the
# algorithm to zram0 first -> the kernel default lz4 is used -> "zram: Cannot initialise lz4 compressing
# backend", mkswap fails -> the phone runs with NO swap (heat, stutter, low benchmark scores). Write it here:
# /system/etc/init is processed before /vendor/etc/init for the same trigger. lzo-rle first as a fallback.
on property:sys.boot_completed=1
    write /sys/block/zram0/comp_algorithm lzo-rle
    write /sys/block/zram0/comp_algorithm ${mmd.zram.comp_algorithm:-lz77eh}
EOF2
# v22 DEBUGLOG: a saved persist.sys.assert.panic=false on the phone overrides the build.prop default (v22 test),
# so init turns it back on whenever it is false (persist props load before zygote starts).
if [ "${DEBUGLOG:-1}" = 1 ]; then sudo tee -a "$SYS/etc/init/zz_colorport_fixes.rc" >/dev/null <<'EOF3'

on property:persist.sys.assert.panic=false
    setprop persist.sys.assert.panic true
EOF3
fi
sudo chmod 0644 "$SYS/etc/init/zz_colorport_fixes.rc"; lbl u:object_r:system_file:s0 "$SYS/etc/init/zz_colorport_fixes.rc"
sudo tee "$SYS/etc/colorport_settings.sh" >/dev/null <<'EOF2'
#!/system/bin/sh
# ColorOS port: settings ColorOS leaves unset on a Pixel (runs once per boot, after boot_completed).
# Only writes a value that was never set, so turning the feature off later is kept.
setdef() { [ "$(settings get "$1" "$2" 2>/dev/null)" = null ] && settings put "$1" "$2" "$3"; }
setdef secure doze_tap_gesture 1      # AOSP doze tap (only used if AOSP doze sensors run)
# v24 (from the Xiaomi 14 ColorOS 17 DSU fixes): OPPO's lock-screen fingerprint switches, unset on a non-OPPO phone
setdef secure oplus_customize_fingerprint_unlock_switch 1
setdef secure oplus_customize_fingerprint_unlock_enter_desktop 1
# v21 tap to wake goes through PhoneWindowManager's wake gesture (patched to the Pixel tap sensor). ColorOS
# stores wake_gesture_enabled=0, so turn it on once per install (marker), not on every boot.
# v21 auto-brightness: OPPO restores the brightness it stored for the last lux (2.6 lux from the raw sensor)
if [ "$(settings get global colorport_abr_init 2>/dev/null)" != 1 ]; then
  settings delete system screen_brightness_duration && settings put global colorport_abr_init 1
fi
if [ "$(settings get global colorport_ttw_init 2>/dev/null)" != 1 ]; then
  settings put secure wake_gesture_enabled 1 && settings put global colorport_ttw_init 1
fi
# v22 the wake gesture follows double_tap_to_wake (services.jar patch); turn it on once
if [ "$(settings get global colorport_ttw_init2 2>/dev/null)" != 1 ]; then
  settings put secure double_tap_to_wake 1 && settings put global colorport_ttw_init2 1
fi
# v39 OPPO Camera: the port patches OplusCamera.apk in place (same size). ART kept running methods it had compiled
# from an earlier copy of the APK (/data/dalvik-cache), so only part of the patched code ran (live test: the 0.6x
# button did nothing). Recompile once whenever the APK changes; the zip central directory at its end holds every
# entry's CRC, so its hash changes with any patched dex.
A=/my_product/app/OplusCamera/OplusCamera.apk
if [ -f $A ]; then
  h=$(tail -c 65536 $A | md5sum | cut -d' ' -f1)
  if [ "$(settings get global colorport_ocam_apk 2>/dev/null)" != "$h" ]; then
    cmd package compile -f -m speed-profile com.oplus.camera >/dev/null 2>&1 && settings put global colorport_ocam_apk "$h"
  fi
fi
exit 0
EOF2
sudo chmod 0755 "$SYS/etc/colorport_settings.sh"; lbl u:object_r:system_file:s0 "$SYS/etc/colorport_settings.sh"
sudo tee "$SYS/etc/colorport_reset.sh" >/dev/null <<'EOF2'
#!/system/bin/sh
# ColorOS port: one-time resets of data that earlier builds trained wrongly (runs at post-fs-data)
M=/data/system/colorport_abr_reset_v21
if [ ! -e $M ]; then
  rm -rf /data/oppo/coloros/deepthinker/brightness/spline/* /data/system/aibrightness.csv
  touch $M
fi
exit 0
EOF2
sudo chmod 0755 "$SYS/etc/colorport_reset.sh"; lbl u:object_r:system_file:s0 "$SYS/etc/colorport_reset.sh"
sudo tee "$SYS/etc/colorport_rtx.sh" >/dev/null <<'EOF2'
#!/system/bin/sh
# ColorOS port: reverse wireless charging bridge (ColorOS switch -> Pixel wireless charger Tx mode).
# Log: /data/local/tmp/colorport_rtx.log (last 200 lines)
NODE=""
for n in /sys/class/power_supply/wireless/device/rtx /sys/class/power_supply/wireless/rtx; do
  [ -e "$n" ] && { NODE=$n; break; }
done
LOG=/data/local/tmp/colorport_rtx.log
log() { echo "$(date '+%m-%d %H:%M:%S') $*" >> $LOG; tail -n 200 $LOG > $LOG.t 2>/dev/null && mv $LOG.t $LOG; chmod 0644 $LOG; }
[ -n "$NODE" ] || { log "no rtx node - nothing to do"; exit 0; }
last=""
apply() {
  v=$(settings get system wireless_reverse_charging_state 2>/dev/null)
  [ "$v" = 1 ] || v=0
  [ "$v" = "$last" ] && return
  log "setting wireless_reverse_charging_state=$v, battery $(cat /sys/class/power_supply/battery/capacity)% $(cat /sys/class/power_supply/battery/status)"
  echo "$v" > "$NODE" 2>>$LOG && log "rtx <- $v (now: $(cat $NODE 2>/dev/null))" || log "write $v to $NODE failed"
  # v25 ColorOS status bar / battery UI (oplus-services reads this property; "charging" = transmitting)
  if [ "$v" = 1 ]; then setprop wireless_reverse_chg_type charging; else setprop wireless_reverse_chg_type disable; fi
  last=$v
}
apply
# SettingsProvider rewrites the file via a temp file + rename, so watch the directory (n = created, y = moved in)
inotifyd - /data/system/users/0:ny | while read -r ev dir file; do
  case "$file" in settings_system.xml*) apply;; esac
done
EOF2
sudo chmod 0755 "$SYS/etc/colorport_rtx.sh"; lbl u:object_r:system_file:s0 "$SYS/etc/colorport_rtx.sh"

# Pixel's vendor init.zuma.rc starts class 'animation' (bootanim + surfaceflinger) in late-fs, before
# APEXes are mounted, to show the animation before FBE unlock. Google's surfaceflinger uses
# libstatssocket_lazy for that; ColorOS's (MediaTek) one links libstatssocket directly, so it's stuck in
# the bootstrap mount namespace without it ("libstatssocket.so not found") on every restart.
# Drop 'animation' from ColorOS's own rc files so they start with class 'core' at 'on boot' instead.
for rc in $(sudo grep -lE '^service (surfaceflinger|bootanim) ' "$SYS"/etc/init/*.rc "$SYS"/system_ext/etc/init/*.rc 2>/dev/null); do
  sudo grep -nE '^\s*class .*animation' "$rc" | sed "s#^#  ${rc#$ROOT}: #" || echo "  ${rc#$ROOT}: already without 'animation'"
  sudo sed -E 's/^(\s*class .*)\banimation\b/\1/; s/[ ]+$//; s/^(\s*class)$/\1 core/' "$rc" > "$WORK/rc.tmp"
  sudo sh -c "cat '$WORK/rc.tmp' > '$rc'"
  sudo grep -nE '^\s*class ' "$rc" | sed "s#^#    now: #" || true
done

# Boot animation: ColorOS's (OPPO-modified) libandroid.so needs libcom.android.tethering.connectivity_native.so,
# which only lives inside the tethering APEX and isn't visible to /system/bin/bootanimation here:
#   CANNOT LINK EXECUTABLE "/system/bin/bootanimation": library "libcom.android.tethering.connectivity_native.so" not found
# -> bootanim exits after 30 ms, black screen until the lock screen. Copy the lib from ColorOS's own
# tethering APEX (same build) into /system/lib64.
bootlib_fix(){
  local LIBN=libcom.android.tethering.connectivity_native.so t="$WORK/apex_x" ap img off
  if [ -e "$SYS/lib64/$LIBN" ]; then echo "  bootanimation: $LIBN already in /system/lib64"; return 0; fi
  for ap in $(sudo find "$SYS/apex" "$SYS/system_ext/apex" -maxdepth 1 \( -iname '*tethering*.apex' -o -iname '*tethering*.capex' \) 2>/dev/null); do
    sudo rm -rf "$t"; mkdir -p "$t"; sudo cat "$ap" > "$t/a.zip"
    if unzip -l "$t/a.zip" 2>/dev/null | grep -q ' original_apex$'; then
      unzip -o -q "$t/a.zip" original_apex -d "$t" && mv -f "$t/original_apex" "$t/a.zip"
    fi
    unzip -o -q "$t/a.zip" apex_payload.img -d "$t" 2>/dev/null || { echo "  bootanimation: no payload in ${ap#$ROOT}"; continue; }
    img="$t/apex_payload.img"; rm -f "$t/lib.so"
    if [ "$(od -An -tx4 -j1024 -N4 "$img" | tr -d ' ')" = "e0f5e1e2" ]; then
      sudo dump.erofs --cat --path="/lib64/$LIBN" "$img" > "$t/lib.so" 2>/dev/null || true
    else
      debugfs -R "dump -p /lib64/$LIBN $t/lib.so" "$img" >/dev/null 2>&1 || true
    fi
    if [ -s "$t/lib.so" ] && [ "$(head -c4 "$t/lib.so" | od -An -c | tr -d ' ')" = '177ELF' ]; then
      sudo install -m 0644 "$t/lib.so" "$SYS/lib64/$LIBN"
      lbl u:object_r:system_lib_file:s0 "$SYS/lib64/$LIBN"
      echo "  bootanimation: copied $LIBN ($(stat -c %s "$t/lib.so") bytes) from ${ap#$ROOT}"
      sudo rm -rf "$t"; return 0
    fi
    echo "  bootanimation: $LIBN not found in ${ap#$ROOT}"
  done
  sudo rm -rf "$t"
  echo "  WARNING: bootanimation fix: $LIBN not found in any tethering APEX"
}
bootlib_fix || echo "  WARNING: bootanimation fix failed (not critical)"

# ColorOS daemons that only make sense on the Find X9 / MediaTek, marked disabled (and stopped by
# zz_colorport_fixes.rc if something starts them explicitly):
#  criticallog - retries the Find X9-only IOplusProject HAL (5 s getService wait) in a loop from boot on
#  horae       - OPPO thermal/performance controller, configs only for MediaTek chips (horae_MT6xxx.conf);
#                on Tensor it pins all CPU cores to their lowest frequency (heat model without OPPO sensors)
#  thermald    - ColorOS (MediaTek) thermal daemon in system_ext; the Pixel's own thermal HAL + kernel
#                thermal limits (vendor.thermal-hal, TMU) stay active and keep protecting the phone
for svc in criticallog horae thermald; do
  for rc in $(sudo grep -lE "^service $svc " "$SYS"/etc/init/*.rc "$SYS"/system_ext/etc/init/*.rc "$ROOT"/my_*/etc/init/*.rc 2>/dev/null || true); do
    if ! sudo awk -v s="$svc" '$1=="service" && $2==s {f=1;next} /^(service|on) /{f=0} f && /^[ \t]+disabled/{found=1} END{exit !found}' "$rc"; then
      sudo awk -v s="$svc" '{print} $1=="service" && $2==s {print "    disabled"}' "$rc" > "$WORK/rc.tmp" && sudo sh -c "cat '$WORK/rc.tmp' > '$rc'"
      echo "  $svc: disabled in ${rc#$ROOT}"
    else
      echo "  $svc: already disabled in ${rc#$ROOT}"
    fi
  done
done

# v20 memory: OPPO's nandswap scripts (product/etc/init/init.oplus.nandswap.rc) are for the Find X9's
# hybridswap partition and kernel. post-fs-data: 'echo 0 > /sys/kernel/mm/lru_gen/enabled' turns off the
# multi-gen LRU the Pixel kernel is tuned for; boot_completed: re-sizes zram0 with lz4 (unsupported here) and
# runs mkswap/swapon on it again, after the Pixel's own setup. Their 'start' lines and the vdc call for the
# missing hybridswap partition are commented out; OPPO's memcg permission lines stay (harmless).
NRC="$SYS/product/etc/init/init.oplus.nandswap.rc"
if [ -f "$NRC" ]; then
  if sudo grep -qE '^\s*(start init\.oplus\.nandswap|exec .*vdc cryptfs encryptDev .*hybridswap)' "$NRC"; then
    sudo sed -E 's/^(\s*)(start init\.oplus\.nandswap|exec .*vdc cryptfs encryptDev .*hybridswap)/\1#colorport# \2/' "$NRC" > "$WORK/rc.tmp"
    sudo sh -c "cat '$WORK/rc.tmp' > '$NRC'"; echo "  OPPO nandswap: start lines disabled in ${NRC#$ROOT} (Pixel zram + MGLRU stay)"
  else
    echo "  OPPO nandswap: already disabled"
  fi
  rep "OPPO nandswap/hybridswap scripts disabled (Pixel zram, MGLRU kept)"
fi

# ONS (Opportunistic Network Service, runs in the phone process): ONSProfileActivator.isESIMSupported() calls
# EuiccManager.createForCardId() on a null EuiccManager (ColorOS declares no android.hardware.telephony.euicc)
# whenever the carrier config asks for CBRS/opportunistic provisioning (e.g. Orange on the Pixel 7 Pro) ->
# com.android.phone crash loop (calls/data drop each time). ONS isn't needed here, so it is left out.
# Debloat tier 1: apps that crash or can't work on a Pixel 8 (OPPO AON/IR hardware, China-only payment,
# NFC, carrier registration and car apps). Moved (not deleted) to ~/coloros-port/removed_apps so they can be
# put back (OplusCamera is kept: camera port in progress): sudo mv ~/coloros-port/removed_apps/<part>/<dir>/<App> ~/coloros-port/root/<part>/<dir>/
DEBLOAT_T1="my_stock/app/Pictorial my_product/app/AONService my_product/del-app/ConsumerIRApp
 my_stock/app/TasWallet my_stock/del-app/FinShellWallet my_stock/app/KeKePay my_stock/app/SecurePay my_stock/del-app/UPTsmService
 my_stock/app/DigitalKeyFramework my_stock/del-app/SoftsimRedteaRoaming my_stock/priv-app/CTAutoRegist my_stock/app/RegService
 my_stock/app/OplusPhoneActivation my_stock/app/PhoneNOAreaInquireProvider my_stock/priv-app/Cota my_stock/app/CarLink
 my_stock/priv-app/OCar my_product/priv-app/AndroidAutoStubCN
 system/priv-app/ONS"
echo "  debloat (tier 1):"
DEB_TOTAL=0
for a in $DEBLOAT_T1; do
  if [ -d "$ROOT/$a" ]; then
    kb=$(sudo du -sk "$ROOT/$a" | cut -f1); DEB_TOTAL=$((DEB_TOTAL + kb))
    sudo mkdir -p "$WORK/removed_apps/$(dirname "$a")"
    sudo rm -rf "$WORK/removed_apps/$a"
    sudo mv "$ROOT/$a" "$WORK/removed_apps/$a"
    printf '    removed %-45s %6d MB\n' "$a" $((kb / 1024))
  elif [ -d "$WORK/removed_apps/$a" ]; then
    kb=$(sudo du -sk "$WORK/removed_apps/$a" | cut -f1); DEB_TOTAL=$((DEB_TOTAL + kb))
    printf '    already removed %-37s %6d MB\n' "$a" $((kb / 1024))
  else
    echo "    not found: $a"
  fi
done
echo "  debloat total: $((DEB_TOTAL / 1024)) MB"

# my_product/product_overlay: on the Find X9, OPPO's (odm/vendor) init overlay-mounts this over /product.
# That mount doesn't exist on the Pixel, so e.g. /product/framework/com.oplus.camera.unit.sdk.jar (OPPO camera
# SDK, CameraAdapterUtils) is missing -> OplusCamera NoClassDefFoundError. Copy its framework, etc and media
# into /product. Its Find X9 overlay APKs are NOT copied
# (product overlays outrank the Pixel's vendor ones: cutout/rounded corners). Full listing saved for review.
PO="$ROOT/my_product/product_overlay"
if [ -d "$PO" ]; then
  (cd "$PO" && sudo find . | sort) > "$OUT_WIN/product_overlay_list.txt" 2>/dev/null || true
  echo "  product_overlay: $(wc -l < "$OUT_WIN/product_overlay_list.txt") entries (list: out\\product_overlay_list.txt)"
  # framework jars + their precompiled oat, permission/library XMLs (camera SDK, camera default grants),
  # media (OPPO ringtones/notification sounds). Everything except overlay APKs.
  for sub in framework etc media; do
    [ -d "$PO/$sub" ] || continue
    for f in $(cd "$PO" && sudo find "$sub" -type f | sort); do
      sudo mkdir -p "$SYS/product/$(dirname "$f")"
      sudo cp -a "$PO/$f" "$SYS/product/$f"
    done
    echo "    + /product/$sub: $(cd "$PO" && sudo find "$sub" -type f | wc -l) files (e.g. $(cd "$PO" && sudo find "$sub" -type f | head -2 | tr '\n' ' '))"
  done
else
  echo "  product_overlay: not present"
fi

# v21 VoLTE: the Pixel phone overlay (com.android.phone.overlay.vendor.zuma, active under ColorOS) tells
# telephony to bind com.shannon.imsservice / com.shannon.rcsservice. They live on the Pixel's system_ext,
# which ColorOS replaces, so no IMS service was found -> no VoLTE/VoWiFi. Copy them (and their privapp
# permission files) from the Pixel factory image. PixelImsMediaService is left out: it runs as
# android.uid.phone and needs Google's platform key. IMS=0 skips this.
ims_install(){
  local fi="$WORK/pixel_fac/system_ext.img" a d
  if [ ! -s "$fi" ]; then
    [ -f "$FACTORY" ] || { echo "  VoLTE: no Pixel factory zip ($FACTORY) - Shannon IMS not added"; return 0; }
    echo "  VoLTE: extracting system_ext.img from the Pixel factory image..."
    mkdir -p "$WORK/pixel_fac"
    unzip -p "$FACTORY" "$(unzip -Z1 "$FACTORY" | grep -m1 '/image-.*\.zip$')" > "$WORK/pixel_fac/img.zip" \
      && unzip -o -q "$WORK/pixel_fac/img.zip" system_ext.img -d "$WORK/pixel_fac" && rm -f "$WORK/pixel_fac/img.zip" \
      || { echo "  VoLTE: could not extract system_ext.img"; return 0; }
  fi
  for a in ShannonIms ShannonRcs; do
    d="$SYS/system_ext/priv-app/$a"; sudo mkdir -p "$d"
    sudo debugfs -R "dump /priv-app/$a/$a.apk $d/$a.apk" "$fi" >/dev/null 2>&1
    if [ -s "$d/$a.apk" ]; then
      sudo chmod 0755 "$d"; sudo chmod 0644 "$d/$a.apk"
      lbl u:object_r:system_file:s0 "$d"; lbl u:object_r:system_file:s0 "$d/$a.apk"
      echo "  VoLTE: added /system_ext/priv-app/$a ($(stat -c %s "$d/$a.apk") bytes)"
    else
      sudo rm -rf "$d"; echo "  VoLTE: $a not found in the Pixel system_ext"
    fi
  done
  for x in com.shannon.imsservice.xml com.shannon.rcsservice.xml; do
    sudo debugfs -R "dump /etc/permissions/$x $SYS/system_ext/etc/permissions/$x" "$fi" >/dev/null 2>&1
    [ -s "$SYS/system_ext/etc/permissions/$x" ] && { sudo chmod 0644 "$SYS/system_ext/etc/permissions/$x"; lbl u:object_r:system_file:s0 "$SYS/system_ext/etc/permissions/$x"; }
  done
  rep "VoLTE: Pixel Shannon IMS/RCS added from the factory image"
  # v40: ColorOS's carrier config (CarrierConfig.apk res/xml/vendor.xml, first block = every carrier) sets
  # config_ims_package_override_string = com.mediatek.ims, so telephony bound the Find X9's MediaTek IMS (useless on
  # the Pixel's Shannon modem) instead of the device default com.shannon.imsservice. Without that package the
  # override names nothing and telephony binds Shannon. (vendor.xml is deflated binary XML in a signed APK.)
  if [ -s "$SYS/system_ext/priv-app/ShannonIms/ShannonIms.apk" ] && [ -d "$SYS/system_ext/priv-app/ImsService" ]; then
    sudo rm -rf "$SYS/system_ext/priv-app/ImsService"
    rep "VoLTE: removed ColorOS's MediaTek IMS (/system_ext/priv-app/ImsService, com.mediatek.ims)"
  fi
}
if [ "${IMS:-1}" = 1 ]; then ims_install; else
  sudo rm -rf "$SYS/system_ext/priv-app/ShannonIms" "$SYS/system_ext/priv-app/ShannonRcs" \
    "$SYS/system_ext/etc/permissions/com.shannon.imsservice.xml" "$SYS/system_ext/etc/permissions/com.shannon.rcsservice.xml"
fi

# v42 eSIM: the Pixel 8's eSIM chip works in the modem (an eSIM profile runs as SIM 2), but ColorOS has no eSIM
# manager (LPA) and declares no android.hardware.telephony.euicc -> no eSIM menu, profiles can't be added, switched or
# deleted. Add the Pixel's own set from the factory image, where the Pixel keeps it:
#   /product/priv-app/EuiccGoogle (com.google.android.euicc, Google's eSIM manager)
#   /system_ext/priv-app/EuiccSupportPixel-P23 (+ its eSIM/NFC chip firmware files), EuiccSupportPixelPermissions,
#   EuiccGoogleOverlay (static overlay for EuiccGoogle)
#   feature, privileged-permission and user-type XMLs.
# The Pixel puts the euicc feature files in /product (not /vendor). ColorOS's own switch is the
# ro.vendor.oplus.esim.support prop (FORCE_PROPS). Tested live. ESIM=0 leaves it out.
esim_install(){
  local pf="$WORK/pixel_fac/product.img" sf="$WORK/pixel_fac/system_ext.img" a img part d x n=0
  if [ ! -s "$pf" ]; then
    [ -f "$FACTORY" ] || { echo "  eSIM: no Pixel factory zip ($FACTORY) - eSIM manager not added"; return 0; }
    echo "  eSIM: extracting product.img from the Pixel factory image..."
    mkdir -p "$WORK/pixel_fac"
    unzip -p "$FACTORY" "$(unzip -Z1 "$FACTORY" | grep -m1 '/image-.*\.zip$')" > "$WORK/pixel_fac/img.zip" \
      && unzip -o -q "$WORK/pixel_fac/img.zip" product.img -d "$WORK/pixel_fac" && rm -f "$WORK/pixel_fac/img.zip" \
      || { echo "  eSIM: could not extract product.img"; return 0; }
  fi
  [ -s "$sf" ] || { echo "  eSIM: no Pixel system_ext.img - eSIM manager not added"; return 0; }
  for a in product:EuiccGoogle system_ext:EuiccSupportPixel-P23 system_ext:EuiccSupportPixelPermissions system_ext:EuiccGoogleOverlay; do
    part=${a%%:*}; a=${a#*:}; img=$pf; [ "$part" = system_ext ] && img=$sf
    d="$SYS/$part/priv-app/$a"; sudo rm -rf "$d"; sudo mkdir -p "$SYS/$part/priv-app"
    sudo debugfs -R "rdump /priv-app/$a $SYS/$part/priv-app" "$img" >/dev/null 2>&1
    if [ -s "$d/$a.apk" ]; then
      sudo chown -R 0:0 "$d"; sudo chmod 0755 "$d"; sudo find "$d" -type f -exec chmod 0644 {} +
      for x in "$d" "$d"/*; do lbl u:object_r:system_file:s0 "$x"; done; n=$((n + 1))
    else
      sudo rm -rf "$d"; echo "  eSIM: $a not found in the Pixel $part"
    fi
  done
  [ -d "$SYS/product/priv-app/EuiccGoogle" ] || { echo "  eSIM: EuiccGoogle missing - eSIM manager not added"; return 0; }
  epx(){ # img src dst
    sudo debugfs -R "dump $2 $3" "$1" >/dev/null 2>&1
    [ -s "$3" ] && { sudo chmod 0644 "$3"; lbl u:object_r:system_file:s0 "$3"; } || echo "  eSIM: $2 not found"
  }
  sudo mkdir -p "$SYS/product/etc/permissions" "$SYS/product/etc/sysconfig" "$SYS/system_ext/etc/permissions"
  for x in android.hardware.telephony.euicc.xml android.hardware.telephony.euicc.mep.xml; do
    epx "$pf" /etc/permissions/$x "$SYS/product/etc/permissions/$x"; done
  for x in com.google.euiccpixel.xml com.google.euiccpixel.permissions.xml; do
    epx "$sf" /etc/permissions/$x "$SYS/system_ext/etc/permissions/$x"; done
  # EuiccGoogle's privapp allowlist is one block of the Pixel's privapp-permissions-google-p.xml
  { echo '<?xml version="1.0" encoding="utf-8"?>'; echo '<permissions>'
    sudo debugfs -R "cat /etc/permissions/privapp-permissions-google-p.xml" "$pf" 2>/dev/null \
      | awk '/package="com.google.android.euicc"/,/<\/privapp-permissions>/ {print}'
    echo '</permissions>'; } > "$WORK/esim.tmp"
  grep -q 'com.google.android.euicc' "$WORK/esim.tmp" || echo "  eSIM: WARNING no privapp allowlist for EuiccGoogle"
  sudo cp "$WORK/esim.tmp" "$SYS/product/etc/permissions/com.google.android.euicc.xml"
  sudo tee "$SYS/product/etc/sysconfig/preinstalled-packages-colorport-esim.xml" >/dev/null <<'EOF2'
<?xml version="1.0" encoding="utf-8"?>
<!-- colorport v42: from the Pixel's preinstalled-packages-pixel-carrier.xml -->
<config>
    <install-in-user-type package="com.google.android.euicc">
        <install-in user-type="SYSTEM" />
        <install-in user-type="FULL" />
        <install-in user-type="PROFILE" />
    </install-in-user-type>
    <install-in-user-type package="com.google.euiccpixel">
        <install-in user-type="SYSTEM" />
    </install-in-user-type>
    <install-in-user-type package="com.google.euiccpixel.permissions">
        <install-in user-type="SYSTEM" />
    </install-in-user-type>
</config>
EOF2
  # ColorOS's eSIM switch is an OPPO GPIO (SIM slot 2 = physical SIM or eSIM chip), read from OPPO's SIM HAL; the Pixel
  # has none (getEsimGpio -1), so ColorOS falls back to Settings.System esim_switch_status (1 = eSIM on, unset = off):
  # the switch stayed off and "Add eSIM" was hidden. The Pixel's eSIM chip is always on: set 1 after every boot.
  # Tested live: switch on, profile switches, Add eSIM and Reset eSIM shown.
  sudo tee "$SYS/etc/init/colorport_esim.rc" >/dev/null <<'EOF2'
# colorport v42: ColorOS eSIM switch on (the Pixel's eSIM chip has no OPPO GPIO switch)
on property:sys.boot_completed=1
    start colorport_esim

service colorport_esim /system/bin/settings put system esim_switch_status 1
    user root
    group root
    seclabel u:r:shell:s0
    disabled
    oneshot
EOF2
  for x in "$SYS/product/etc/permissions/com.google.android.euicc.xml" "$SYS/product/etc/sysconfig/preinstalled-packages-colorport-esim.xml" "$SYS/etc/init/colorport_esim.rc"; do
    sudo chmod 0644 "$x"; lbl u:object_r:system_file:s0 "$x"; done
  rep "eSIM: Pixel eSIM manager added ($n apps: EuiccGoogle, EuiccSupportPixel, permissions, overlay) + euicc feature"
}
if [ "${ESIM:-1}" = 1 ]; then esim_install; else
  sudo rm -rf "$SYS/product/priv-app/EuiccGoogle" "$SYS/system_ext/priv-app/EuiccSupportPixel-P23" \
    "$SYS/system_ext/priv-app/EuiccSupportPixelPermissions" "$SYS/system_ext/priv-app/EuiccGoogleOverlay" \
    "$SYS/product/etc/permissions/android.hardware.telephony.euicc.xml" "$SYS/product/etc/permissions/android.hardware.telephony.euicc.mep.xml" \
    "$SYS/product/etc/permissions/com.google.android.euicc.xml" "$SYS/product/etc/sysconfig/preinstalled-packages-colorport-esim.xml" \
    "$SYS/system_ext/etc/permissions/com.google.euiccpixel.xml" "$SYS/system_ext/etc/permissions/com.google.euiccpixel.permissions.xml" \
    "$SYS/etc/init/colorport_esim.rc"
fi

# v42 Pixel Camera (GCam) built in: /product/app/GoogleCamera, where a Pixel keeps it (a normal, non-privileged
# system app; Play Store / sideloaded updates install over it in /data). The APKs are the Play Store install from the
# phone: base + 15 splits (~500 MB, Pixel Camera 10.4), in $WORK/gcam - read from the phone over adb (root) when that
# folder is empty, GCAM_DIR=path uses another set. Its camera library (com.google.android.camera.experimental2023)
# and TPU libraries are on the Pixel vendor. A system app may be a split cluster: every .apk in its folder is one
# package (base = the APK without a split name). GCAM=0 leaves it out.
gcam_install(){
  local src="${GCAM_DIR:-$WORK/gcam}" d="$SYS/product/app/GoogleCamera" f n
  if ! ls "$src"/*.apk >/dev/null 2>&1; then
    echo "  Pixel Camera: no APKs in $src - reading them from the phone"
    local p t="$DL/.colorport_gcam"; mkdir -p "$src"; rm -rf "$t"; mkdir -p "$t"
    p=$("$ADB" shell pm path com.google.android.GoogleCamera 2>/dev/null | tr -d '\r' | head -1 | sed 's/^package://; s#/base.apk$##')
    [ -n "$p" ] || { echo "  Pixel Camera: not installed on the phone (or no phone) - not added"; rm -rf "$t"; return 0; }
    "$ADB" shell "su -c 'rm -rf /sdcard/Download/.gcam; mkdir -p /sdcard/Download/.gcam; cp $p/*.apk /sdcard/Download/.gcam/'"
    "$ADB" pull /sdcard/Download/.gcam "$(wslpath -w "$t")" >/dev/null && mv "$t"/.gcam/*.apk "$src"/
    "$ADB" shell 'rm -rf /sdcard/Download/.gcam'; rm -rf "$t"
    ls "$src"/*.apk >/dev/null 2>&1 || { echo "  Pixel Camera: copy failed - not added"; return 0; }
  fi
  ls "$src"/base.apk >/dev/null 2>&1 || ls "$src"/GoogleCamera.apk >/dev/null 2>&1 \
    || { echo "  Pixel Camera: no base.apk in $src - not added"; return 0; }
  sudo rm -rf "$d"; sudo mkdir -p "$d"
  for f in "$src"/*.apk; do
    n=$(basename "$f"); [ "$n" = base.apk ] && n=GoogleCamera.apk
    sudo cp "$f" "$d/$n"; sudo chmod 0644 "$d/$n"; lbl u:object_r:system_file:s0 "$d/$n"
  done
  sudo chmod 0755 "$d"; lbl u:object_r:system_file:s0 "$d"
  rep "Pixel Camera added: /product/app/GoogleCamera ($(ls "$d" | wc -l) APKs, $(sudo du -sm "$d" | cut -f1) MiB)"
}
if [ "${GCAM:-1}" = 1 ]; then gcam_install; else sudo rm -rf "$SYS/product/app/GoogleCamera"; fi

# v42 keyboards: Gboard is the only keyboard, and the default. ColorOS's own keyboards are removed (moved to
# $WORK/removed_apps, like the debloat): OPPO Keyboard (com.oplus.keyboard), Sogou (com.sohu.inputmethod.sogouoem),
# Baidu (com.baidu.input_oppo). OPPO's Secure Keyboard (my_stock/app/OplusSecurityKeyboard, com.oplus.securitykeyboard,
# the password-field keyboard; not an input method and independent of the others) stays.
# Gboard goes to /product/app/LatinIMEGooglePrebuilt, where a Pixel keeps it (Play Store updates install over it).
# Default: this CN ColorOS prefers OPPO Keyboard / Baidu / Sogou (OplusInputMethodCustomizeHelper, oplus-services.jar);
# with none of them installed it returns nothing and Android picks the system keyboard that declares itself default:
# Gboard. colorport_keyboard.rc also enables + selects Gboard after boot while no default keyboard is set (first boot);
# a keyboard the user picks later is kept. The APK is the phone's Play Store install, in $WORK/gboard (read from the
# phone over adb when empty; GBOARD_DIR=path for another copy). KEYBOARD=0 leaves all of this out.
KB_DROP="my_product/del-app/Keyboard my_product/app/SogouInput_U_Product my_product/del-app/BaiduInput_U_Product_Del"
GBOARD_PKG=com.google.android.inputmethod.latin
keyboard_install(){
  local src="${GBOARD_DIR:-$WORK/gboard}" d="$SYS/product/app/LatinIMEGooglePrebuilt" a f n p t
  if ! ls "$src"/*.apk >/dev/null 2>&1; then
    echo "  Gboard: no APK in $src - reading it from the phone"
    t="$DL/.colorport_gboard"; mkdir -p "$src"; rm -rf "$t"; mkdir -p "$t"
    p=$("$ADB" shell pm path $GBOARD_PKG 2>/dev/null | tr -d '\r' | head -1 | sed 's/^package://; s#/[^/]*\.apk$##')
    [ -n "$p" ] || { echo "  Gboard: not installed on the phone (or no phone) - keyboards left as they are"; rm -rf "$t"; return 0; }
    "$ADB" shell "su -c 'rm -rf /sdcard/Download/.gboard; mkdir -p /sdcard/Download/.gboard; cp $p/*.apk /sdcard/Download/.gboard/'"
    "$ADB" pull /sdcard/Download/.gboard "$(wslpath -w "$t")" >/dev/null && mv "$t"/.gboard/*.apk "$src"/
    "$ADB" shell 'rm -rf /sdcard/Download/.gboard'; rm -rf "$t"
    ls "$src"/*.apk >/dev/null 2>&1 || { echo "  Gboard: copy failed - keyboards left as they are"; return 0; }
  fi
  ls "$src"/base.apk >/dev/null 2>&1 || ls "$src"/LatinIMEGooglePrebuilt.apk >/dev/null 2>&1 \
    || { echo "  Gboard: no base.apk in $src - keyboards left as they are"; return 0; }
  sudo rm -rf "$d"; sudo mkdir -p "$d"
  for f in "$src"/*.apk; do
    n=$(basename "$f"); [ "$n" = base.apk ] && n=LatinIMEGooglePrebuilt.apk
    sudo cp "$f" "$d/$n"; sudo chmod 0644 "$d/$n"; lbl u:object_r:system_file:s0 "$d/$n"
  done
  sudo chmod 0755 "$d"; lbl u:object_r:system_file:s0 "$d"
  # only with Gboard in place: remove ColorOS's keyboards
  for a in $KB_DROP; do
    if [ -d "$ROOT/$a" ]; then
      sudo mkdir -p "$WORK/removed_apps/$(dirname "$a")"; sudo rm -rf "$WORK/removed_apps/$a"
      sudo mv "$ROOT/$a" "$WORK/removed_apps/$a"; echo "    removed keyboard $a"
    elif [ -d "$WORK/removed_apps/$a" ]; then echo "    already removed keyboard $a"
    else echo "    keyboard not found: $a"; fi
  done
  sudo tee "$SYS/etc/init/colorport_keyboard.rc" >/dev/null <<'EOF2'
# colorport v42: Gboard as the default keyboard while none is set (first boot); a later user choice is kept
on property:sys.boot_completed=1
    start colorport_keyboard

service colorport_keyboard /system/bin/sh /system/etc/colorport_keyboard.sh
    user root
    group root
    seclabel u:r:shell:s0
    disabled
    oneshot
EOF2
  sudo tee "$SYS/etc/colorport_keyboard.sh" >/dev/null <<'EOF2'
#!/system/bin/sh
# colorport v42: Gboard as the default keyboard while none is set (first boot)
IME=com.google.android.inputmethod.latin/com.android.inputmethod.latin.LatinIME
case "$(settings get secure default_input_method)" in
  ''|null) ime enable "$IME"; ime set "$IME";;
esac
EOF2
  sudo chmod 0644 "$SYS/etc/init/colorport_keyboard.rc" "$SYS/etc/colorport_keyboard.sh"
  lbl u:object_r:system_file:s0 "$SYS/etc/init/colorport_keyboard.rc"; lbl u:object_r:system_file:s0 "$SYS/etc/colorport_keyboard.sh"
  rep "Keyboards: Gboard added (/product/app/LatinIMEGooglePrebuilt, default); OPPO Keyboard, Sogou, Baidu removed; OPPO Secure Keyboard kept"
}
if [ "${KEYBOARD:-1}" = 1 ]; then keyboard_install; else
  sudo rm -rf "$SYS/product/app/LatinIMEGooglePrebuilt" "$SYS/etc/init/colorport_keyboard.rc" "$SYS/etc/colorport_keyboard.sh"
  for a in $KB_DROP; do   # put ColorOS's keyboards back
    [ -d "$WORK/removed_apps/$a" ] && [ ! -d "$ROOT/$a" ] && { sudo mkdir -p "$ROOT/$(dirname "$a")"; sudo mv "$WORK/removed_apps/$a" "$ROOT/$a"; echo "    restored keyboard $a"; }
  done
fi

# v42 Google Play Store built in. ColorOS CN ships only a 25 KB stub of it (com.android.vending 22.7.54,
# my_product/priv-app/GooglePlayServicesUpdater), so a fresh install had no working Play Store; Play Services
# (com.google.android.gms, the com.google.android.gmssystem APEX) and Services Framework are already in the ROM.
# The full Play Store from the phone (Play Store install, $WORK/playstore; read over adb when empty, PLAYSTORE_DIR=path
# for another copy) replaces the stub in the same folder; the stub (and its stale oat/) goes to $WORK/removed_apps.
# Its native libraries are stored uncompressed in the APK (nothing extracted on the phone), so a system copy needs no
# lib/ folder. Privileged permissions: ColorOS's allowlist (privapp-permissions-google-product.xml) has all of the
# Pixel's but QUERY_ADVANCED_PROTECTION_MODE - added in colorport-playstore.xml (ro.control_privapp_permissions=log
# here, so a gap would only leave a permission ungranted). ColorOS's CNGmsControlService still switches Google apps
# off with a Chinese SIM (MCC 460) and on with any other. PLAYSTORE=0 keeps the stub.
PS_DIR=my_product/priv-app/GooglePlayServicesUpdater
playstore_install(){
  local src="${PLAYSTORE_DIR:-$WORK/playstore}" d="$ROOT/$PS_DIR" f n p t x
  if ! ls "$src"/*.apk >/dev/null 2>&1; then
    echo "  Play Store: no APK in $src - reading it from the phone"
    t="$DL/.colorport_vending"; mkdir -p "$src"; rm -rf "$t"; mkdir -p "$t"
    p=$("$ADB" shell pm path com.android.vending 2>/dev/null | tr -d '\r' | grep -m1 '^package:/data/' | sed 's/^package://; s#/[^/]*\.apk$##')
    [ -n "$p" ] || { echo "  Play Store: no updated Play Store on the phone (or no phone) - stub kept"; rm -rf "$t"; return 0; }
    "$ADB" shell "su -c 'rm -rf /sdcard/Download/.vending; mkdir -p /sdcard/Download/.vending; cp $p/*.apk /sdcard/Download/.vending/'"
    "$ADB" pull /sdcard/Download/.vending "$(wslpath -w "$t")" >/dev/null && mv "$t"/.vending/*.apk "$src"/
    "$ADB" shell 'rm -rf /sdcard/Download/.vending'; rm -rf "$t"
    ls "$src"/base.apk >/dev/null 2>&1 || { echo "  Play Store: copy failed - stub kept"; return 0; }
  fi
  ls "$src"/base.apk >/dev/null 2>&1 || { echo "  Play Store: no base.apk in $src - stub kept"; return 0; }
  [ -d "$d" ] || { echo "  Play Store: $PS_DIR not in this ColorOS build - not added"; return 0; }
  if [ ! -d "$WORK/removed_apps/$PS_DIR" ]; then       # keep ColorOS's original stub once
    sudo mkdir -p "$WORK/removed_apps/$(dirname "$PS_DIR")"; sudo cp -a "$d" "$WORK/removed_apps/$PS_DIR"
  fi
  sudo rm -rf "$d"; sudo mkdir -p "$d"
  for f in "$src"/*.apk; do
    n=$(basename "$f"); [ "$n" = base.apk ] && n=GooglePlayServicesUpdater.apk
    sudo cp "$f" "$d/$n"; sudo chmod 0644 "$d/$n"; lbl u:object_r:system_file:s0 "$d/$n"
  done
  sudo chmod 0755 "$d"; lbl u:object_r:system_file:s0 "$d"
  x="$ROOT/my_product/etc/permissions/colorport-playstore.xml"
  sudo tee "$x" >/dev/null <<'EOF2'
<?xml version="1.0" encoding="utf-8"?>
<!-- colorport v42: the Pixel's Play Store privileged permissions that ColorOS's allowlist lacks -->
<permissions>
    <privapp-permissions package="com.android.vending">
        <permission name="android.permission.QUERY_ADVANCED_PROTECTION_MODE"/>
    </privapp-permissions>
</permissions>
EOF2
  sudo chmod 0644 "$x"; lbl u:object_r:system_file:s0 "$x"
  rep "Play Store: full Play Store added ($(unzip -p "$d/GooglePlayServicesUpdater.apk" AndroidManifest.xml 2>/dev/null | strings -e l | grep -m1 -oE '^[0-9]+\.[0-9]+\.[0-9]+-[0-9]+' || echo "from the phone"), $(sudo du -sm "$d" | cut -f1) MiB) in place of ColorOS's stub"
}
if [ "${PLAYSTORE:-1}" = 1 ]; then playstore_install
elif [ -d "$WORK/removed_apps/$PS_DIR" ]; then       # put the stub back
  sudo rm -rf "$ROOT/$PS_DIR" "$ROOT/my_product/etc/permissions/colorport-playstore.xml"
  sudo cp -a "$WORK/removed_apps/$PS_DIR" "$ROOT/$PS_DIR"; echo "  Play Store: ColorOS's stub restored"
fi

# v43 Quick Share (and its AirDrop mode). ColorOS CN declares the cn.google.services feature in
# my_product/etc/permissions/oplus_google_cn_gms_features.xml; Play Services then runs in China mode and disables
# its whole nearby.sharing module (no Quick Share tile, share target or settings, so no AirDrop either). Dropping
# just that feature (services_updater stays) is what a global ColorOS has; GMS re-enables Quick Share on the next
# boot. AirDrop itself is then a Google server-side rollout per device. QUICKSHARE=0 keeps the CN file.
QS_F="$ROOT/my_product/etc/permissions/oplus_google_cn_gms_features.xml"
if [ -f "$QS_F" ]; then
  if [ "${QUICKSHARE:-1}" = 1 ]; then
    if sudo grep -q 'cn.google.services' "$QS_F"; then
      [ -f "$WORK/removed_apps/oplus_google_cn_gms_features.xml" ] || sudo cp -a "$QS_F" "$WORK/removed_apps/oplus_google_cn_gms_features.xml"
      sudo sed -i '/cn\.google\.services/d' "$QS_F"
    fi
    rep "Quick Share: cn.google.services feature removed (Play Services out of China mode, Quick Share/AirDrop enabled)"
  elif [ -f "$WORK/removed_apps/oplus_google_cn_gms_features.xml" ]; then
    sudo cp -a "$WORK/removed_apps/oplus_google_cn_gms_features.xml" "$QS_F"; echo "  Quick Share: ColorOS's CN GMS features restored"
  fi
fi

# v44 NATIVE10: the config, prop and boot-time parts of teozazaa's "Pixel 8 ColorOS 17 Native Engine" v10.0
# (module.prop v9.6_final_perf). Taken from his module as text patches against the stock files, so another ColorOS
# build is refused instead of being overwritten:
#   patches/native_v10/my_partitions.diff   OPPO memory manager (Nirvana / Osense: 8 GB tables, fewer kills,
#        no trim/compress/nandswap), decisionmaker memory levels, refresh_rate_config (adaptive: default rate id
#        3-0-2-3, chat/call/settings apps 1-1-2-3 instead of fixed 120 Hz), display_brightness_app_list (OPPO
#        brightness animations, drag optimisation and dual light sensor fusion off), app-features (4G/3G and
#        5G/4G/3G network mode lists in the SIM settings; only v10's edit - his CN->GLOBAL region lines are not taken)
#   patches/native_v10/display_brightness_config_default.xml   his Pixel 8 nit table (0..3827 DBV, the Pixel
#        panel's range) instead of the Find X9 one (0..8191)
#   patches/native_v10/displayconfig.diff   (further down, NATIVE10 display part) Pixel vendor displayconfig
# Not taken: his haptics (cs40l26.cal written to /mnt/vendor/persist with another phone's f0/redc/q, vibrator scale
# 20%, haptic intensity settings), his thermal thresholds (+5..10 C trip points) and cooling-device vote bypass
# (turns off CPU throttling) and the prebuilt ART cache (compiled against his system image). His APK/jar changes
# are byte patches further down (NATIVE10 APKs/jars, before the dexpatches). Not tested on the phone yet.
# NATIVE10=0 restores the stock files. NATIVE10_FREEZE=0 keeps the Android/OPPO app freezers (battery).
# NATIVE10_BREENO=1 also disables Breeno's speech packages (off by default: the port keeps Breeno working).
N10="$PDIR/native_v10"; N10_BK="$WORK/removed_apps/native10"; N10_RC="$SYS/etc/init/colorport_native10.rc"; N10_SH="$SYS/etc/colorport_native10.sh"
# apply / revert a diff on files under $2 without replacing the files (same inode -> SELinux label kept)
n10_patch(){ local d="$1" base="$2" mode="$3" t f; t=$(mktemp -d)
  for f in $(grep -E '^\+\+\+ b/' "$d" | sed -E 's#^\+\+\+ b/##; s/\t.*//'); do
    sudo test -f "$base/$f" || { echo "  NATIVE10: $f missing"; rm -rf "$t"; return 1; }
    mkdir -p "$t/$(dirname "$f")"; sudo cat "$base/$f" > "$t/$f"
  done
  if patch -d "$t" -p1 --binary -R --dry-run -s -f < "$d" >/dev/null 2>&1; then
    [ "$mode" = apply ] && { rm -rf "$t"; echo already; return 0; }
    patch -d "$t" -p1 --binary -R -s -f --no-backup-if-mismatch < "$d" >/dev/null
  elif [ "$mode" = apply ] && patch -d "$t" -p1 --binary --dry-run -s -f < "$d" >/dev/null 2>&1; then
    patch -d "$t" -p1 --binary -s -f --no-backup-if-mismatch < "$d" >/dev/null
  elif [ "$mode" = apply ]; then rm -rf "$t"; echo "  WARNING: NATIVE10: $(basename "$d") does not fit these files (other ColorOS build?)"; return 1
  else rm -rf "$t"; return 0; fi
  for f in $(cd "$t" && find . -type f | sed 's#^\./##'); do sudo sh -c "cat '$t/$f' > '$base/$f'"; done
  rm -rf "$t"; echo done; }
N10_BR="$SYS/system_ext/etc/display_brightness_config_default.xml"
sudo rm -f "$N10_RC" "$N10_SH"
if [ "${NATIVE10:-1}" = 1 ]; then
  r=$(n10_patch "$N10/my_partitions.diff" "$ROOT" apply) && rep "NATIVE10: memory manager, refresh rate, brightness and network-mode configs ($r)" || echo "$r"
  if sudo test -f "$N10_BR"; then
    # removed_apps is root's (created with sudo by the earlier steps)
    sudo test -f "$N10_BK/display_brightness_config_default.xml" || { sudo mkdir -p "$N10_BK"; sudo cp -a "$N10_BR" "$N10_BK/display_brightness_config_default.xml"; }
    sudo sh -c "cat '$N10/display_brightness_config_default.xml' > '$N10_BR'"
    rep "NATIVE10: Pixel 8 brightness nit table (0..3827) in display_brightness_config_default.xml"
  fi
  sudo tee "$N10_RC" >/dev/null <<'EOF3'
# v44 NATIVE10 (teozazaa's Native Engine v10, fix_boot.sh; NATIVE10=0 leaves it out)
on property:sys.boot_completed=1
    start colorport_native10

service colorport_native10 /system/bin/sh /system/etc/colorport_native10.sh
    user root
    group root system
    seclabel u:r:shell:s0
    disabled
    oneshot
EOF3
  if [ "${NATIVE10_FREEZE:-1}" = 1 ]; then sudo tee -a "$N10_RC" >/dev/null <<'EOF3'

# OPPO Hans / Athena / NAS freezers off; a value ColorOS stored earlier would override the build.prop default
on zygote-start
    setprop persist.vendor.enable.hans false
    setprop persist.sys.hans.enable false
    setprop persist.sys.athena.enable 0
    setprop persist.sys.athena.freezer 0
    setprop persist.sys.nas.enable 0
    setprop persist.sys.oplus.nas.power 0
    setprop persist.sys.oplus.freeze.enable false
EOF3
  fi
  sudo tee "$N10_SH" >/dev/null <<'EOF3'
#!/system/bin/sh
# v44 NATIVE10: boot-time part of teozazaa's Native Engine v10 service.sh (haptics and thermal bypass left out)
setdef() { [ "$(settings get "$1" "$2" 2>/dev/null)" = null ] && settings put "$1" "$2" "$3"; }
# all 9 cores (incl. the Cortex-X3, cpu 8) for top-app and foreground
for cs in /dev/cpuset/top-app/cpus /dev/cpuset/foreground/cpus; do [ -w "$cs" ] && echo 0-8 > "$cs"; done
echo 30 > /proc/sys/vm/swappiness
echo 40 > /proc/sys/vm/watermark_scale_factor
setprop sys.lmk.minfree_levels "18432:0,23040:100,27648:200,32256:250,55296:900,80640:950"
setprop sys.nirvana.bg_app_monitor_enabled false
setprop sys.nirvana.check_cch_kill_cycle false
setprop sys.nirvana.enable_lowfree_cch_clean false
# MediaTek modem logger (no MediaTek modem on a Pixel)
stop emdlogger
# panel dimming left to the system/HWC
d=/sys/class/backlight/panel0-backlight/dimming_on
[ -e $d ] && chmod 664 $d && chown system:system $d
# adaptive refresh rate: 60 Hz allowed when idle
settings put system min_refresh_rate 60.0
settings put global min_refresh_rate 60.0
settings put system oplus_customize_screen_refresh_rate 0
# notifications at once (no cooldown, no avalanche throttling)
settings put secure lock_screen_show_only_unseen_notifications 0
settings put system notification_cooldown_enabled 0
settings put system notification_cooldown_all 0
for ns in system secure global; do settings delete $ns recommend_notify_interval; done
for f in notification_avalanche_suppression notification_avalanche_throttle_hun stabilize_heads_up_group_v2 avalanche_replace_hun_when_critical; do
  cmd device_config put systemui com.android.systemui.$f false
done
device_config put activity_manager max_cached_processes 48
# AOD: full-screen / all-day AOD offered and on (only where never set, so the user's choice is kept)
setdef secure oplus_keyguard_panoramic_aod_support 1
setdef secure oplus_keyguard_panoramic_aod_all_day_support 1
setdef secure oplus_keyguard_workshop_aod_support 1
setdef secure panoramic_forced_disable_state 0
setdef secure Setting_AodSwitchEnable 1
setdef secure Setting_AodEnable 1
setdef secure Setting_Aod_ShowWallpaper 1
for ns in system global secure; do settings put $ns log_switch_type 0; done
settings put secure gesture_mistouch_prevention_enable 0
settings put system gesture_mistouch_prevention_enable 0
EOF3
  [ "${NATIVE10_FREEZE:-1}" = 1 ] && sudo tee -a "$N10_SH" >/dev/null <<'EOF3'
# Android's cached-app freezer off (instant messages in the background; costs some battery)
settings put global cached_apps_freezer disabled
for ns in activity_manager activity_manager_native_boot; do
  device_config put $ns use_freezer false
  device_config put $ns freezer_cutoff_adj 999
  device_config put $ns freeze_binder_enabled false
done
EOF3
  [ "${NATIVE10_BREENO:-0}" = 1 ] && sudo tee -a "$N10_SH" >/dev/null <<'EOF3'
for p in com.heytap.speechassist com.oplus.ovoicemanager com.oplus.ovoicemanager.wakeup com.oplus.voice.crs com.oplus.nas.voice com.oppo.instant.local.service; do
  pm disable-user --user 0 $p
done
EOF3
  echo "exit 0" | sudo tee -a "$N10_SH" >/dev/null
  sudo chmod 0644 "$N10_RC"; lbl u:object_r:system_file:s0 "$N10_RC"
  sudo chmod 0755 "$N10_SH"; lbl u:object_r:system_file:s0 "$N10_SH"
  rep "NATIVE10: boot script (cpusets 0-8, swap/lmk, notifications, AOD defaults; freezers off: ${NATIVE10_FREEZE:-1}, Breeno off: ${NATIVE10_BREENO:-0})"
else
  r=$(n10_patch "$N10/my_partitions.diff" "$ROOT" revert) && [ "$r" = done ] && echo "  NATIVE10: stock configs restored"
  if [ -f "$N10_BK/display_brightness_config_default.xml" ] && sudo test -f "$N10_BR"; then
    sudo sh -c "cat '$N10_BK/display_brightness_config_default.xml' > '$N10_BR'"; echo "  NATIVE10: stock brightness table restored"
  fi
fi


# Bluetooth: v13 added MistOS's com.android.bt APEX, but ColorOS has no Bluetooth APEX - its (OPPO) stack is
# /system/app/Bluetooth with the framework built into framework.jar/services.jar - so Android skipped the
# APEX's app as a duplicate and only its classpath jars were added. Remove it again.
for o in "$SYS/apex/com.android.bt.apex" "$SYS/apex/com.android.bt.capex"; do
  [ -f "$o" ] && sudo rm -f "$o" && echo "  Bluetooth: removed the unused MistOS module $(basename "$o") (ColorOS keeps its own stack)"
done

# Code fixes in ColorOS's framework jars and system apps: same-size byte patches of their dex code
# (patches/dexpatch.py - each patch names the exact original instructions, so another ColorOS build is
# refused instead of being broken). v20: the v13 fixes are byte patches too (they were full copies of
# OPPO's dex files): services.jar battery-stats crash + oplus-services.jar charger warnings.
PDIR="$DL/coloros-port/patches"
# dexpatch <set> <file> <desc> [options]   returns 0 patched, 3 already patched, other = not applied
dexpatch(){
  local set="$1" f="$2" desc="$3" rc=0; shift 3
  [ -f "$f" ] && [ -f "$PDIR/dexpatch.py" ] || { echo "  WARNING: $(basename "$f") or patches/dexpatch.py missing - $desc NOT applied"; return 1; }
  sudo python3 -I "$PDIR/dexpatch.py" "$set" "$f" "$WORK/dexpatch.tmp" "$@" || rc=$?
  case "$rc" in
    0) sudo sh -c "cat '$WORK/dexpatch.tmp' > '$f'"; rep "$(basename "$f"): $desc";;   # same inode -> label kept
    3) :;;
    *) echo "  WARNING: $(basename "$f") not patched (different ColorOS build?) - $desc NOT applied";;
  esac
  sudo rm -f "$WORK/dexpatch.tmp"; return $rc
}
moveoat(){ # <app dir>: precompiled code no longer matches the patched APK -> move it out (ART recompiles)
  local d="$1" n; n=$(basename "$d")
  [ -d "$d/oat" ] || return 0
  sudo mkdir -p "$WORK/removed_apps"; sudo rm -rf "$WORK/removed_apps/oat_$n"
  sudo mv "$d/oat" "$WORK/removed_apps/oat_$n"; echo "    moved out stale ${d#$ROOT}/oat"
}
movejaroat(){ # <framework jar>: its precompiled oat/odex no longer matches -> move it out (odrefresh recompiles)
  local jar="$1" base f; base=$(basename "$jar" .jar); sudo mkdir -p "$WORK/removed_apps/oat_$base"
  for f in $(sudo find "$(dirname "$jar")/oat" -maxdepth 2 -name "$base.*" 2>/dev/null); do
    sudo mv "$f" "$WORK/removed_apps/oat_$base/$(basename "$(dirname "$f")")_$(basename "$f")"
    echo "    moved out stale ${f#$ROOT}"
  done
}
# v44 NATIVE10 APKs/jars: teozazaa's Native Engine v10 changes to ColorOS's own APKs and jars, as byte patches
# (patches/bytediff.py, patches/native_v10/*.bdiff) recorded from his files against the stock ones. Every byte run
# is checked (stock -> patched, already new -> kept, anything else -> the whole file is refused), and applying them
# to the stock files gives his files exactly. They run before the port's own dexpatches below, which touch some of
# the same SystemUI methods in the same way (they then report "already"); none of those was changed by his patches.
#  SystemUI: QS/notification blur without the grey tint (NotifiAndQsPlatformBlurExKt colours -> 0), media-card
#     progressive blur 30 -> 12, separate-QS panel laid out at density 480, opaque black bouncer scrim
#     (getBouncerScrimAlpha 1.0, BouncerColors.surfaceColor 0, reloadBackgroundColor), UDFPS overlay shown on the
#     bouncer/always (UdfpsController show/hideUdfpsOverlay, setHandleTouches, shouldHandleTouches,
#     isFpClientStop, setPressedIconTouchable), flashlight level from the torch strength, a keyguard feature flag
#  OplusLauncher: Recents "clear all" (OplusRecentsViewImpl remove-all / clear-all button, OplusClearAllPanelView,
#     all-tasks dismiss animation; his "no excepted task" fix), OplusDepthController, 90 resource values
#  AssistantScreen: 2 methods + 50 resource values;  AudioEffectCenter: one call in AudioxService skipped
#  oplus-framework.jar: BLUR_BLEND_COLOR zeroed (= dexpatch blurtint, which v42 had tested and not used)
#  TeleService: two SIM-settings platform checks (simsettings.platformadaptor.d.b / .D) return at once
#  mediatek-services.jar: MBrainLocalService.notifyAppSwitch / setAmsResumeListener emptied (MediaTek MBrain)
#  display overlay 24087 (my_product): one resource value
# His SystemUIPlugin.apk is the v42 'island' patch exactly (left to ISLAND). His one changed SystemUI drawable
# (scenario_capsule_light_wheel.webp, zip CRC not fixed) is a stray hit and not taken. NATIVE10_APKS=0 (or
# NATIVE10=0) reverts them. Precompiled code of a changed APK/jar is moved out (ART recompiles; the oplus-framework
# boot image is rebuilt on the first boot, which is then slower).
n10_apk(){ # <bdiff name> <file> [revert=1]
  local bd="$PDIR/native_v10/$1.bdiff" f="$2" rc=0
  sudo test -f "$f" || { echo "  NATIVE10: $(basename "$f") not found - $1 skipped"; return 1; }
  sudo python3 -I "$PDIR/bytediff.py" apply "$f" "$bd" "$WORK/bytediff.tmp" ${3:-} || rc=$?
  case "$rc" in
    0) sudo sh -c "cat '$WORK/bytediff.tmp' > '$f'"; rep "$(basename "$f"): teozazaa's Native Engine v10 changes ${3:+reverted}"   # same inode -> label kept
       case "$f" in *.jar) movejaroat "$f";; *) moveoat "$(dirname "$f")";; esac;;
    3) :;;
    *) echo "  WARNING: $(basename "$f") does not fit teozazaa's v10 patch (other ColorOS build?) - not changed";;
  esac
  sudo rm -f "$WORK/bytediff.tmp"; return 0
}
N10_APKS="SystemUI:$SYS/system_ext/priv-app/SystemUI/SystemUI.apk OplusLauncher:$SYS/system_ext/priv-app/OplusLauncher/OplusLauncher.apk AssistantScreen:$ROOT/my_stock/app/AssistantScreen/AssistantScreen.apk AudioEffectCenter:$ROOT/my_product/app/AudioEffectCenter/AudioEffectCenter.apk oplus-framework:$SYS/framework/oplus-framework.jar TeleService:$SYS/system_ext/priv-app/TeleService/TeleService.apk mediatek-services:$SYS/system_ext/framework/mediatek-services.jar display_overlay_24087:$ROOT/my_product/overlay/android_framework_res_overlay.display.product.24087.apk"
for x in $N10_APKS; do
  if [ "${NATIVE10:-1}" = 1 ] && [ "${NATIVE10_APKS:-1}" = 1 ]; then n10_apk "${x%%:*}" "${x#*:}"; else n10_apk "${x%%:*}" "${x#*:}" revert=1; fi
done

# Random restarts: MobileRadioPowerStatsCollector reads the modem's per-RAT stats with SparseArray.get(i)
# (key lookup) while walking by index -> NPE with the Pixel modem's report -> system_server restart.
SJ="$SYS/framework/services.jar"
rc=0; dexpatch batterystats "$SJ" "battery-stats modem crash fixed (SparseArray.get -> valueAt)" || rc=$?
if [ "$rc" = 0 ] || [ "$rc" = 3 ]; then movejaroat "$SJ"; fi
# v24 auto-brightness stuck at minimum: the Pixel's lux-throttling cap (0.34 on Android's 0..1 scale) clamps
# ColorOS's 0..8191 brightness to the minimum. Skip it (dexpatch luxthrottle).
rc=0; dexpatch luxthrottle "$SJ" "auto-brightness: Pixel lux-throttling cap removed" || rc=$?
if [ "$rc" = 0 ]; then movejaroat "$SJ"; fi
# v21 tap to wake: ColorOS's AOD (OplusDozeService) never runs AOSP's doze tap sensor, and OPPO's own screen-off
# tap needs OPPO touch firmware. PhoneWindowManager's wake gesture (setting wake_gesture_enabled) wakes the
# screen when its one-shot wake-up sensor fires: point it at the Pixel's proximity-gated tap sensor, and let
# SensorManager.getDefaultSensor() return wake-up sensors for that type (framework.jar).
FWJ="$SYS/framework/framework.jar"
if [ -n "$TAP_SENSOR" ]; then
  rc=0; dexpatch tapwake "$SJ" "wake gesture uses the Pixel tap sensor (type $TAP_SENSOR)" sensor_type="$TAP_SENSOR" || rc=$?
  if [ "$rc" = 0 ]; then movejaroat "$SJ"; fi
  rc=0; dexpatch tapwake_fw "$FWJ" "getDefaultSensor($TAP_SENSOR) returns the wake-up tap sensor" sensor_type="$TAP_SENSOR" || rc=$?
  if [ "$rc" = 0 ]; then movejaroat "$FWJ"; echo "    framework.jar changed: its boot image is recompiled on the first boot (slower first boot)"; fi
else
  echo "  tap to wake: no sensor list for $DEVICE (re-run collect_device.bat) - not patched"
  dexpatch tapwake "$SJ" "tap-to-wake patch of an earlier build removed" revert=1 || true
  dexpatch tapwake_fw "$FWJ" "tap-to-wake patch of an earlier build removed" revert=1 || true
fi
# v42 Pixel Camera runs only on a Pixel: it hashes Build.MANUFACTURER/DEVICE ("Device is not recognized or not
# supported") and closes its launcher without the PIXEL_2019_EXPERIENCE feature. The port stays OPPO for everything
# else: patches/pixelcam_framework.py gives only com.google.android.GoogleCamera the Pixel vendor's Build identity
# (framework.jar: Instrumentation.newApplication hook + six Build fields made non-final, Android 17 ART refuses
# writes to final fields), and colorport-pixelcamera.xml declares that one Pixel feature (not the whole Pixel list,
# which other Google apps also read). The smali rebuild needs Java + Apktool: fetched once into $WORK/tools (pinned,
# checksum-checked). framework.jar is a boot classpath jar: its boot image is recompiled on the first boot.
pixelcam_tools(){   # -> sets JAVA, APKTOOL
  local t="$WORK/tools" u
  JAVA="$t/jre/bin/java"; APKTOOL="$t/apktool_3.0.3.jar"
  if [ ! -x "$JAVA" ]; then
    echo "  Pixel Camera: fetching a Java runtime (Temurin 21 JRE) into $t"
    mkdir -p "$t"; u="https://github.com/adoptium/temurin21-binaries/releases/download/jdk-21.0.13.1%2B2/OpenJDK21U-jre_x64_linux_hotspot_21.0.13.1_2.tar.gz"
    curl -fsSL -o "$t/jre.tar.gz" "$u" && echo "18f44fab9065217f3ba61d0eef8a7b5f3c3713aa7293001b0d4ac10ede3850f0  $t/jre.tar.gz" | sha256sum -c --quiet \
      && rm -rf "$t/jre" && mkdir -p "$t/jre" && tar -xzf "$t/jre.tar.gz" -C "$t/jre" --strip-components=1 || { rm -f "$t/jre.tar.gz"; return 1; }
    rm -f "$t/jre.tar.gz"
  fi
  if [ ! -s "$APKTOOL" ]; then
    echo "  Pixel Camera: fetching Apktool 3.0.3 into $t"
    curl -fsSL -o "$APKTOOL.part" https://github.com/iBotPeaches/Apktool/releases/download/v3.0.3/apktool_3.0.3.jar \
      && echo "dbf930b076c6b9be08d57c449cacefc3bdd6b71ebd59b3066fc0e1f5b14f9423  $APKTOOL.part" | sha256sum -c --quiet \
      && mv "$APKTOOL.part" "$APKTOOL" || { rm -f "$APKTOOL.part"; return 1; }
  fi
}
if [ "${GCAM:-1}" = 1 ] && [ -d "$SYS/product/app/GoogleCamera" ]; then
  FWJ="$SYS/framework/framework.jar"
  if pixelcam_tools; then
    rc=0; python3 -I "$PDIR/pixelcam_framework.py" "$FWJ" "$WORK/framework.pixelcam.jar" "$JAVA" "$APKTOOL" "$WORK/pixelcam_work" || rc=$?
    case "$rc" in
      0) sudo sh -c "cat '$WORK/framework.pixelcam.jar' > '$FWJ'"; movejaroat "$FWJ"   # same inode -> label kept
         rep "framework.jar: Pixel Camera gets the Pixel vendor's Build identity (only that app)"
         echo "    framework.jar changed: its boot image is recompiled on the first boot (slower first boot)";;
      3) :;;
      *) echo "  WARNING: framework.jar not patched - Pixel Camera will refuse to start";;
    esac
    rm -rf "$WORK/framework.pixelcam.jar" "$WORK/pixelcam_work"
  else
    echo "  WARNING: could not fetch Java/Apktool - Pixel Camera identity not added, Pixel Camera will refuse to start"
  fi
  X="$SYS/etc/sysconfig/colorport-pixelcamera.xml"
  sudo tee "$X" >/dev/null <<'EOXML'
<?xml version="1.0" encoding="utf-8"?>
<!-- colorport v42: Pixel Camera (built in at /product/app/GoogleCamera) closes its launcher on devices without this
     feature. Only this one Pixel feature is declared, so other Google apps don't switch on Pixel-only features. -->
<config>
    <feature name="com.google.android.feature.PIXEL_2019_EXPERIENCE" />
</config>
EOXML
  sudo chmod 0644 "$X"; lbl u:object_r:system_file:s0 "$X"
else
  sudo rm -f "$SYS/etc/sysconfig/colorport-pixelcamera.xml"
fi
# v41 VoLTE: ColorOS's ImsManager is MediaTek's MtkImsManager, which refuses every call without MediaTek's own IMS
# service (com.mediatek.ims, removed in v40): "MtkImsService is unavailable" -> ImsPhoneCallTracker never starts
# listening -> telephony never enables VoLTE in Shannon IMS -> no IMS registration. dexpatch mtkims lets it work
# with Shannon alone (MediaTek-only extras become no-ops). Boot classpath jar: boot image recompiled on first boot.
MIJ="$SYS/system_ext/framework/mediatek-ims-common.jar"
if [ "${IMS:-1}" = 1 ] && [ -s "$SYS/system_ext/priv-app/ShannonIms/ShannonIms.apk" ]; then
  rc=0; dexpatch mtkims "$MIJ" "VoLTE: MtkImsManager works with Shannon IMS (no MediaTek IMS service)" || rc=$?
  if [ "$rc" = 0 ]; then movejaroat "$MIJ"; echo "    mediatek-ims-common.jar changed: its boot image is recompiled on the first boot"; fi
else
  dexpatch mtkims "$MIJ" "MtkImsManager patch of an earlier build removed" revert=1 || true
fi
# False charging warnings: getPsyBatteryNotify() returns -1 (= every warning bit) without OPPO's charger HAL.
OSJ="$SYS/framework/oplus-services.jar"
rc=0; dexpatch charger "$OSJ" "charger notify code -1 -> 0 without OPPO charger HAL" || rc=$?
if [ "$rc" = 0 ] || [ "$rc" = 3 ]; then movejaroat "$OSJ"; fi
# v25 reverse wireless charging indicator: ColorOS reads the Tx state from OPPO's charger HAL; read the property
# wireless_reverse_chg_type (set by colorport_rtx.sh) instead (dexpatch rtxstate).
rc=0; dexpatch rtxstate "$OSJ" "reverse wireless charging state for the status bar" || rc=$?
if [ "$rc" = 0 ]; then movejaroat "$OSJ"; fi
# v42 screen colour: ColorOS sends the Find X9 vendor colour modes 301/303/307 (Vivid/Natural/Pro) to
# SurfaceFlinger; the Pixel HWC doesn't know them ("Unknown RenderIntent" every frame, native colours), while
# build.prop's native_mode=2 (Pixel Adaptive) applies until ColorOS sets its mode -> colours change at random.
# Map them to the Pixel's Adaptive (3) / Natural (0) modes (dexpatch colormode).
rc=0; dexpatch colormode "$OSJ" "screen colour modes -> Pixel Adaptive/Natural (no vendor mode 301)" || rc=$?
if [ "$rc" = 0 ]; then movejaroat "$OSJ"; fi
# v20 auto-brightness: OPPO's brightness engine reads TYPE_LIGHT = the Pixel's raw under-display sensor
# (~2.6 lux indoors) -> dim screen and every slider drag rejected. Use the Pixel's corrected
# com.google.sensor.auto_brightness sensor (its type number comes from the device's sensor list).
if [ -n "$BRIGHT_SENSOR" ]; then
  rc=0; dexpatch brightness "$OSJ" "auto-brightness uses com.google.sensor.auto_brightness (type $BRIGHT_SENSOR)" sensor_type="$BRIGHT_SENSOR" || rc=$?
else
  echo "  auto-brightness: no sensor list for $DEVICE (re-run collect_device.bat: sensors.txt) - OPPO keeps the raw light sensor"
  rc=0; dexpatch brightness "$OSJ" "auto-brightness patch of an earlier build removed" revert=1 || rc=$?
fi
if [ "$rc" = 0 ]; then movejaroat "$OSJ"; fi

# v20 About phone battery capacity (Settings reads PowerProfile = 1000 mAh unless it uses the property)
SET_APK=$(sudo find "$SYS/system_ext/priv-app/Settings" -maxdepth 1 -name Settings.apk 2>/dev/null | head -1 || true)
if [ -n "$SET_APK" ] && [ -n "$BATTERY_MAH" ]; then
  rc=0; dexpatch battery "$SET_APK" "About phone battery capacity from ro.product.batterycapacity ($BATTERY_MAH mAh)" || rc=$?
  if [ "$rc" = 0 ] || [ "$rc" = 3 ]; then moveoat "$(dirname "$SET_APK")"; fi
fi
if [ -n "$SET_APK" ]; then
  # v21 processor: OPPO's table has no Tensor entry -> the card showed the core count, and 9 cores = "single-core"
  [ -n "$CPU_NAME" ] && { dexpatch cpuname "$SET_APK" "About phone processor shows ro.product.cpuinfo" || true; }
  # v21 fingerprint enrolment progress: OPPO's 20-step animation rejected the Pixel's remaining=38..0
  dexpatch enrollprogress "$SET_APK" "fingerprint enrolment progress (Pixel remaining / 2)" || true
  # v22 face unlock: OPPO's enrolment preview was 840x840, a size the Pixel front camera does not offer
  # (Google's own enrolment uses 1080x1080) -> -10009 -> face HAL abort -> "failed to add face data"
  if [ "${FACECAM:-1}" = 1 ]; then dexpatch faceprev "$SET_APK" "face enrolment preview 1080x1080" || true
  else dexpatch faceprev "$SET_APK" "face enrolment preview patch removed" revert=1 || true; fi
  # v23 one face only: the Pixel face HAL aborts on a second ("backup") face, and OPPO's multi-face clear path
  # never removed anything. MultiFaceUtil.isSupportMultipleFaces() = false.
  if [ "${FACECAM:-1}" = 1 ]; then dexpatch singleface "$SET_APK" "one face (no backup face, plain face removal)" || true
  else dexpatch singleface "$SET_APK" "single-face patch removed" revert=1 || true; fi
  moveoat "$(dirname "$SET_APK")"
fi

# v26 fingerprint on the always-on display / screen off: stock Pixel doze arms the sensor hub's long-press sensor
# (com.google.sensor.long_press) and turns a long press on the sensor into "finger down"; ColorOS's own AOD never
# arms it. native/udfpsd/udfpsd.c arms it and, on a press while the screen is not awake, wakes the screen and
# sends a touch at the sensor (UDFPS_X/UDFPS_Y, default Pixel 8 centre 540,1745). Built with the Android NDK
# (~/build/android-ndk-r29, installed by build_cryptoeng.sh). UDFPSD=0 leaves it out. Log: logcat -s colorport_udfpsd
NDK_CC="$HOME/build/android-ndk-r29/toolchains/llvm/prebuilt/linux-x86_64/bin/aarch64-linux-android35-clang"
UD_SRC="$DL/coloros-port/native/udfpsd/udfpsd.c"; UD_BIN="$WORK/colorport_udfpsd"
if [ "${UDFPSD:-1}" = 1 ]; then
  if [ -x "$NDK_CC" ] && [ -f "$UD_SRC" ]; then "$NDK_CC" -O2 -Wall -o "$UD_BIN" "$UD_SRC" -landroid -llog || echo "  WARNING: udfpsd build failed"; fi
  if [ -f "$UD_BIN" ]; then
    sudo install -m 0755 "$UD_BIN" "$SYS/bin/colorport_udfpsd"; lbl u:object_r:system_file:s0 "$SYS/bin/colorport_udfpsd"
    sudo tee "$SYS/etc/init/colorport_udfpsd.rc" >/dev/null <<EOF3
service colorport_udfpsd /system/bin/colorport_udfpsd ${UDFPS_X:-540} ${UDFPS_Y:-1745} ${UDFPS_SENSOR:-131085}
    user root
    group root system input
    seclabel u:r:shell:s0
    disabled

on property:sys.boot_completed=1
    start colorport_udfpsd
EOF3
    sudo chmod 0644 "$SYS/etc/init/colorport_udfpsd.rc"; lbl u:object_r:system_file:s0 "$SYS/etc/init/colorport_udfpsd.rc"
    rep "AOD fingerprint: colorport_udfpsd (long-press sensor ${UDFPS_SENSOR:-131085}, touch ${UDFPS_X:-540},${UDFPS_Y:-1745})"
  else
    echo "  AOD fingerprint: no NDK found (run build_cryptoeng.sh once to install it) - colorport_udfpsd left out"
  fi
else
  sudo rm -f "$SYS/bin/colorport_udfpsd" "$SYS/etc/init/colorport_udfpsd.rc"
fi

# v24 app lock / privacy password: ColorOS stores the privacy password through OPPO's cryptoeng HAL
# (CE_CMD_PMS_ENROLL ... "savePassword false" without it). cyberphantom52/oplus_cryptoeng_stub reimplements
# vendor.oplus.hardware.cryptoeng.ICryptoeng V1 (same interface hash); build it with build_cryptoeng.sh.
# Its data: /data/vendor_de/0/cryptoeng, encrypted with a Keystore2 key. CRYPTOENG=0 leaves it out.
# v40: the current stub only works as UID 1000 (Keystore2 keys "must be accessed as system UID 1000"; as root every
# save failed -> "savePassword false", app lock / privacy password could not be turned on), and as system it cannot
# create its folder in /data/vendor_de/0 (root 0771) -> init creates it (post-fs-data, after init_user0).
CE_BIN="$WORK/cryptoeng/vendor-oplus-hardware-cryptoeng-service"
if [ "${CRYPTOENG:-1}" = 1 ] && [ -f "$CE_BIN" ]; then
  sudo install -m 0755 "$CE_BIN" "$SYS/bin/colorport-cryptoeng-service"; lbl u:object_r:system_file:s0 "$SYS/bin/colorport-cryptoeng-service"
  sudo tee "$SYS/etc/vintf/manifest/colorport_cryptoeng.xml" >/dev/null <<'EOF3'
<manifest version="9.0" type="framework">
    <hal format="aidl">
        <name>vendor.oplus.hardware.cryptoeng</name>
        <version>1</version>
        <fqname>ICryptoeng/default</fqname>
    </hal>
</manifest>
EOF3
  sudo tee "$SYS/etc/init/colorport_cryptoeng.rc" >/dev/null <<'EOF3'
on post-fs-data
    mkdir /data/vendor_de/0/cryptoeng 0700 system system

service colorport_cryptoeng /system/bin/colorport-cryptoeng-service
    class late_start
    user system
    group system
    seclabel u:r:shell:s0
EOF3
  for f in "$SYS/etc/vintf/manifest/colorport_cryptoeng.xml" "$SYS/etc/init/colorport_cryptoeng.rc"; do sudo chmod 0644 "$f"; lbl u:object_r:system_file:s0 "$f"; done
  rep "app lock: cryptoeng stub installed (vendor.oplus.hardware.cryptoeng.ICryptoeng/default)"
else
  sudo rm -f "$SYS/bin/colorport-cryptoeng-service" "$SYS/etc/vintf/manifest/colorport_cryptoeng.xml" "$SYS/etc/init/colorport_cryptoeng.rc"
  if [ "${CRYPTOENG:-1}" = 1 ]; then echo "  app lock: no cryptoeng stub built - run build_cryptoeng.sh first (app lock stays broken)"; fi
fi

# v42 stability HAL: ColorOS's framework.jar, oplus-services, oplus-framework, Bluetooth, EngineerMode and the
# power-key monitor (lib_inputflingerEx.so, "saupwk") call vendor.oplus.hardware.stability.oplus_project.
# IOplusProject, which lives in the Find X9 vendor partition - absent on the Pixel. Xia-s-Projekt/oplus-stability-hal
# reimplements V1 (same interface hash as ColorOS's V1 stub; the 3 V3-only calls get UNKNOWN_TRANSACTION).
# Fetch it with build_stability.sh. Most OPlus /proc nodes it reads don't exist on Tensor, so it answers with
# empty/default values. Runs as system (not root) so its setters can't change /proc/sys/kernel/hung_task_*.
# STABILITY=0 leaves it out.
# saupwkProcessKey() (lib_inputflingerEx.so, called on the InputReader thread for every key) only checks
# property_get_bool("persist.sys.saupwk_test") - if true it returns before getStatbilityHalService(), the
# 5 s wait for IOplusProject. (saupwk_en is not checked there.) Measured on the Pixel 8 with saupwk_test off:
# power press -> PhoneWindowManager 30-33 ms with this HAL running, 5065-5079 ms without it. So: HAL installed
# -> saupwk_test false (the stored persist value from older builds is true, hence the setprop at zygote-start);
# no HAL -> colorport_saupwk.rc keeps forcing it true. saupwk_en=0 / theia kp_freeze_detect=false stay either way.
ST_BIN="$WORK/stability/vendor.oplus.hardware.stability.oplus_project-V1-service"
ST_ON=0
if [ "${STABILITY:-1}" = 1 ] && [ -f "$ST_BIN" ]; then
  ST_ON=1
  sudo install -m 0755 "$ST_BIN" "$SYS/bin/colorport-stability-service"; lbl u:object_r:system_file:s0 "$SYS/bin/colorport-stability-service"
  sudo tee "$SYS/etc/vintf/manifest/colorport_stability.xml" >/dev/null <<'EOF3'
<manifest version="9.0" type="framework">
    <hal format="aidl">
        <name>vendor.oplus.hardware.stability.oplus_project</name>
        <version>1</version>
        <fqname>IOplusProject/default</fqname>
    </hal>
</manifest>
EOF3
  sudo tee "$SYS/etc/init/colorport_stability.rc" >/dev/null <<'EOF3'
service colorport_stability /system/bin/colorport-stability-service
    interface aidl vendor.oplus.hardware.stability.oplus_project.IOplusProject/default
    class hal
    user system
    group system
    seclabel u:r:shell:s0

# IOplusProject answers now -> no need to skip the power-key check (see fix_boot.sh v42)
on zygote-start
    setprop persist.sys.saupwk_test false
EOF3
  sudo rm -f "$SYS/etc/init/colorport_saupwk.rc"
  for f in "$SYS/etc/vintf/manifest/colorport_stability.xml" "$SYS/etc/init/colorport_stability.rc"; do sudo chmod 0644 "$f"; lbl u:object_r:system_file:s0 "$f"; done
  rep "stability HAL: oplus-stability-hal installed (vendor.oplus.hardware.stability.oplus_project.IOplusProject/default), saupwk_test off"
else
  sudo rm -f "$SYS/bin/colorport-stability-service" "$SYS/etc/vintf/manifest/colorport_stability.xml" "$SYS/etc/init/colorport_stability.rc"
  if [ "${STABILITY:-1}" = 1 ]; then echo "  stability HAL: not fetched - run build_stability.sh first"; fi
  sudo tee "$SYS/etc/init/colorport_saupwk.rc" >/dev/null <<'EOF3'
# No IOplusProject HAL: skip saupwkProcessKey's 5 s wait for it on every power press (see fix_boot.sh v42)
on zygote-start
    setprop persist.sys.saupwk_test true

on property:persist.sys.saupwk_test=false
    setprop persist.sys.saupwk_test true
EOF3
  sudo chmod 0644 "$SYS/etc/init/colorport_saupwk.rc"; lbl u:object_r:system_file:s0 "$SYS/etc/init/colorport_saupwk.rc"
  rep "stability HAL: not installed, saupwk_test workaround on"
fi

# v42 thermal polling (teozazaa's "Tensor G3 Thermal Tweak v5.1"): the Pixel thermal HAL polls the skin-temperature
# virtual sensors only every 300 s (charging ones 60 s) while below their first threshold, so a fast heat-up is
# noticed late and then throttled hard. patches/thermal_polling.py sets 5 s on the same 8 sensors as his module
# (PollingDelay only; thresholds untouched - the script refuses any other change). The vendor partition isn't rebuilt,
# so the patched copy lives in /system/etc/colorport and is bind-mounted over /vendor/etc/thermal_info_config.json at
# post-fs, before the thermal HAL starts. Source: the vendor the port boots with (phone over adb, else the factory
# vendor.img). If the vendor is later updated, run fix_boot.sh again (the bound copy must match it). THERMAL=0 skips.
TH_OUT="$SYS/etc/colorport/thermal_info_config.json"; TH_RC="$SYS/etc/init/colorport_thermal.rc"; TH_SRC="$WORK/thermal_info_config.vendor.json"
sudo rm -f "$TH_OUT" "$TH_RC"
if [ "${THERMAL:-1}" = 1 ]; then
  rm -f "$TH_SRC"
  if [ -f "$ADB" ] && "$ADB" get-state 2>/dev/null | grep -q device \
     && [ "$("$ADB" shell getprop ro.product.vendor.device | tr -d '\r')" = "$DEVICE" ]; then
    # the vendor file itself: if an older build's bind mount is active, read the vendor partition's copy underneath
    "$ADB" exec-out "su -c 'f=/vendor/etc/thermal_info_config.json; if grep -q \" \$f \" /proc/mounts; then mkdir -p /dev/cpv && mount -o ro /dev/block/mapper/vendor\$(getprop ro.boot.slot_suffix) /dev/cpv 2>/dev/null && cat /dev/cpv/etc/thermal_info_config.json; umount /dev/cpv 2>/dev/null; rmdir /dev/cpv; else cat \$f; fi'" > "$TH_SRC" 2>/dev/null || true
    python3 -I -c 'import json,sys; json.load(open(sys.argv[1]))' "$TH_SRC" 2>/dev/null || "$ADB" exec-out 'cat /vendor/etc/thermal_info_config.json' > "$TH_SRC" 2>/dev/null || true
  fi
  if ! python3 -I -c 'import json,sys; json.load(open(sys.argv[1]))' "$TH_SRC" 2>/dev/null && [ -f "$WORK/vendor.img" ]; then
    sudo debugfs -R "cat /etc/thermal_info_config.json" "$WORK/vendor.img" > "$TH_SRC" 2>/dev/null || true
  fi
  rc=0; python3 -I "$PDIR/thermal_polling.py" "$TH_SRC" "$WORK/thermal_info_config.patched.json" || rc=$?
  if [ "$rc" = 0 ]; then
    sudo mkdir -p "$SYS/etc/colorport"; sudo install -m 0644 "$WORK/thermal_info_config.patched.json" "$TH_OUT"
    lbl u:object_r:vendor_configs_file:s0 "$TH_OUT"
    sudo tee "$TH_RC" >/dev/null <<'EOF3'
# v42 thermal polling (teozazaa): skin sensors polled every 5 s instead of 300 s / 60 s (fix_boot.sh, THERMAL=0 skips)
on post-fs
    mount none /system/etc/colorport/thermal_info_config.json /vendor/etc/thermal_info_config.json bind
EOF3
    sudo chmod 0644 "$TH_RC"; lbl u:object_r:system_file:s0 "$TH_RC"
    rep "thermal: skin sensors polled every 5 s (teozazaa's Tensor G3 thermal tweak, PollingDelay only)"
  else
    echo "  WARNING: thermal polling not applied (no vendor thermal_info_config.json, or an unknown layout)"
  fi
fi

# v44 NATIVE10 display part (teozazaa's Native Engine v10, patches/native_v10/displayconfig.diff): the Pixel vendor's
# displayconfig with instant brightness ramps (screenBrightnessRampIncreaseMaxMillis 0, fast ramps 10.0), no
# 120 Hz-only blocking zones below 15 nits / above 50000 lux in display_port_0.xml (so the adaptive 60-120 Hz
# also applies there) and AOD brightness from the light sensor (dozeBrightnessSensorValueToBrightness 0.35..0.85,
# default 0.50). His extra display_id_4619827078044484352.xml (a copy of display_port_0.xml) is added too. Like the
# thermal config, the vendor isn't rebuilt: the patched folder is bind-mounted over /vendor/etc/displayconfig at
# post-fs. Source: the phone over adb (the vendor partition's own copy), else the flashable's vendor.img.
DC_OUT="$SYS/etc/colorport/displayconfig"; DC_RC="$SYS/etc/init/colorport_displayconfig.rc"; DC_SRC="$WORK/displayconfig.vendor"
sudo rm -rf "$DC_OUT" "$DC_RC"
if [ "${NATIVE10:-1}" = 1 ]; then
  rm -rf "$DC_SRC"; mkdir -p "$DC_SRC"
  DC_FILES=$(grep -E '^\+\+\+ b/' "$N10/displayconfig.diff" | sed -E 's#^\+\+\+ b/##; s/\t.*//')
  if [ -f "$ADB" ] && "$ADB" get-state 2>/dev/null | grep -q device \
     && [ "$("$ADB" shell getprop ro.product.vendor.device | tr -d '\r')" = "$DEVICE" ]; then
    for f in $DC_FILES; do
      "$ADB" exec-out "su -c 'd=/vendor/etc/displayconfig; if grep -q \" \$d \" /proc/mounts; then mkdir -p /dev/cpv && mount -o ro /dev/block/mapper/vendor\$(getprop ro.boot.slot_suffix) /dev/cpv 2>/dev/null && cat /dev/cpv/etc/displayconfig/$f; umount /dev/cpv 2>/dev/null; rmdir /dev/cpv; else cat \$d/$f; fi'" > "$DC_SRC/$f" 2>/dev/null || true
    done
  fi
  for img in "$WORK/vendor.img" "$WORK/flashable/vendor.img"; do
    [ -f "$img" ] || continue
    for f in $DC_FILES; do grep -q '<displayConfiguration' "$DC_SRC/$f" 2>/dev/null || debugfs -R "cat /etc/displayconfig/$f" "$img" > "$DC_SRC/$f" 2>/dev/null || true; done
  done
  if (cd "$DC_SRC" && patch -p1 -s -f --dry-run < "$N10/displayconfig.diff" >/dev/null 2>&1); then
    (cd "$DC_SRC" && patch -p1 -s -f --no-backup-if-mismatch < "$N10/displayconfig.diff" >/dev/null)
    cp "$DC_SRC/display_port_0.xml" "$DC_SRC/display_id_4619827078044484352.xml"
    sudo mkdir -p "$DC_OUT"; sudo install -m 0644 "$DC_SRC"/*.xml "$DC_OUT/"
    sudo chmod 0755 "$DC_OUT"; lbl u:object_r:vendor_configs_file:s0 "$DC_OUT"
    for f in "$DC_OUT"/*.xml; do lbl u:object_r:vendor_configs_file:s0 "$f"; done
    sudo tee "$DC_RC" >/dev/null <<'EOF3'
# v44 NATIVE10 display (teozazaa): Pixel displayconfig with instant ramps, adaptive Hz everywhere, sensor AOD brightness
on post-fs
    mount none /system/etc/colorport/displayconfig /vendor/etc/displayconfig bind
EOF3
    sudo chmod 0644 "$DC_RC"; lbl u:object_r:system_file:s0 "$DC_RC"
    rep "NATIVE10: vendor displayconfig (instant ramps, no 120 Hz blocking zones, AOD brightness from the light sensor)"
  else
    echo "  WARNING: NATIVE10 displayconfig not applied (no vendor displayconfig, or it differs from the Pixel 8 one)"
  fi
fi

# v23 OPPO Camera, stage 1 (OPPOCAM=1, default): the Camera Unit SDK stops at start-up without its device
# config (/odm/etc/camera/config/camera_unit_config on the Find X9; the Pixel's /odm has none). Copy the Find X9
# odm camera config to /system/etc/camera/config and point the SDK's /odm fallback at / (dexpatch camconfig).
# The odm image is extracted once from payload.bin (~3.3 GB, 10-15 min). OPPOCAM=0 removes both.
ODM_IMG="$WORK/odm_x/odm.img"; CAMCFG="$SYS/etc/camera/config"
CAM_SDKS=$(sudo find "$ROOT/my_product/product_overlay/framework" "$SYS/product/framework" -maxdepth 1 -name com.oplus.camera.unit.sdk.jar 2>/dev/null || true)
if [ "${OPPOCAM:-1}" = 1 ]; then
  if [ ! -s "$ODM_IMG" ] || [ "$(stat -c %s "$ODM_IMG")" -lt 3000000000 ]; then
    echo "  OPPO Camera: extracting the Find X9 odm image (once, 10-15 min) ..."
    mkdir -p "$WORK/odm_x"; rm -f "$ODM_IMG"
    ( cd "$WORK" && payload-dumper-go -p odm -o odm_x payload.bin >/dev/null 2>&1 ) || echo "  WARNING: odm extraction failed"
  fi
  if [ -s "$ODM_IMG" ]; then
    sudo mkdir -p "$CAMCFG"; n=0
    for f in $(dump.erofs --ls --path=/etc/camera/config "$ODM_IMG" 2>/dev/null | awk '$2==1 {print $3}'); do
      dump.erofs --cat --path="/etc/camera/config/$f" "$ODM_IMG" 2>/dev/null | sudo tee "$CAMCFG/$f" >/dev/null && n=$((n+1))
    done
    # v32 Pixel camera HAL: no OPPO tuning streams, no duplicate RAW stream, standard session modes
    for f in camera_unit_config third_camera_unit_config; do
      [ -f "$CAMCFG/$f" ] || continue
      sudo python3 -I "$PDIR/camconfig_pixel.py" "$CAMCFG/$f" "$WORK/camcfg.tmp" && sudo sh -c "cat '$WORK/camcfg.tmp' > '$CAMCFG/$f'"
      sudo rm -f "$WORK/camcfg.tmp"
    done
    # v37: oplus_camera_config holds OPPO Camera's device feature values (a JSON list of vendor tags). The Find X9's
    # copy is encrypted for libOplusSecurity.so (odm only) and never decoded here, so every feature was off - e.g. no
    # 60 fps video. A plain JSON file is read as is: install the Pixel's own short list (patches/oplus_camera_config.pixel.json:
    # 60 fps and 4K video on both cameras; v38: high.definition.support + need.set.zoomratio for the 0.6x zoom point;
    # v40: PORTRAIT picture sizes - without them OPPO Camera asks for 4608x3456, which the Pixel has not). The full Find X9 list breaks the Pixel's cameras.
    [ -f "$PDIR/oplus_camera_config.pixel.json" ] && sudo cp "$PDIR/oplus_camera_config.pixel.json" "$CAMCFG/oplus_camera_config"
    # v41 Find X9 camera: with the Find X9 list decoded once (devtools/decode_camera_config.sh ->
    # $WORK/oplus_camera_config.x9.json) OPPO Camera gets the Find X9's own feature list (X9 UI, EV, zoom points,
    # HI-RES, filters, Hasselblad style/watermark), minus what needs OPPO's image processor or MediaTek hardware and with
    # the Pixel's tested values on top (patches/camconfig_x9.py). CAMX9=0 keeps the short Pixel list.
    X9CAM="$WORK/oplus_camera_config.x9.json"
    if [ "${CAMX9:-1}" = 1 ] && [ -s "$X9CAM" ] && [ -f "$PDIR/camconfig_x9.py" ]; then
      if python3 -I "$PDIR/camconfig_x9.py" "$X9CAM" "$PDIR/oplus_camera_config.pixel.json" "$WORK/camx9.tmp"; then
        sudo cp "$WORK/camx9.tmp" "$CAMCFG/oplus_camera_config"; rep "OPPO Camera: Find X9 feature list (adapted to the Pixel)"
      else echo "  WARNING: camconfig_x9.py failed - OPPO Camera keeps the short Pixel feature list"; fi
      rm -f "$WORK/camx9.tmp"
      # v41: the APS algorithm list (encrypted on the Find X9, empty here) - only aps_algo_filter, which the port's APS
      # replacement implements; OPPO Camera shows its filter button only with it (patches/camalgo_x9.py)
      X9ALGO="$WORK/oplus_camera_algo_switch_config.x9.json"
      if [ -s "$X9ALGO" ] && python3 -I "$PDIR/camalgo_x9.py" "$X9ALGO" "$WORK/camalgo.tmp"; then
        sudo cp "$WORK/camalgo.tmp" "$CAMCFG/oplus_camera_algo_switch_config"; rep "OPPO Camera: APS algorithm list (filters)"
      else echo "  OPPO Camera: algorithm list not decoded - no filters (run devtools/decode_camera_config.sh)"; fi
      rm -f "$WORK/camalgo.tmp"
    elif [ "${CAMX9:-1}" = 1 ]; then
      echo "  OPPO Camera: Find X9 feature list not decoded yet - run devtools/decode_camera_config.sh once (phone on adb)"
    fi
    # v41 Find X9 filters (film looks, styles): OPPO Camera reads them under its algorithm data root, /odm on the Find X9
    # (the Pixel's own /odm here). dexpatch camroot moves that root to /etc/camera/, so the files go to
    # /system/etc/camera/etc/camera/ - an isolated folder with only these.
    FLT="$SYS/etc/camera/etc/camera"; sudo rm -rf "$FLT"
    if [ "${CAMX9:-1}" = 1 ]; then
      for d in filters_lut filters_res meishe_lut; do
        sudo mkdir -p "$FLT/$d"
        for f in $(dump.erofs --ls --path="/etc/camera/$d" "$ODM_IMG" 2>/dev/null | awk '$2==1 {print $3}'); do
          dump.erofs --cat --path="/etc/camera/$d/$f" "$ODM_IMG" 2>/dev/null | sudo tee "$FLT/$d/$f" >/dev/null
        done
      done
      sudo chmod -R a+rX "$SYS/etc/camera/etc"; lbl u:object_r:system_file:s0 "$SYS/etc/camera/etc"
      for f in $(sudo find "$SYS/etc/camera/etc"); do lbl u:object_r:system_file:s0 "$f"; done
      rep "OPPO Camera: Find X9 filters ($(sudo find "$FLT" -type f | wc -l) files) in /system/etc/camera/etc/camera"
    fi
    sudo chmod 0755 "$SYS/etc/camera" "$CAMCFG"; sudo chmod 0644 "$CAMCFG"/*
    lbl u:object_r:system_file:s0 "$SYS/etc/camera"; lbl u:object_r:system_file:s0 "$CAMCFG"
    for f in "$CAMCFG"/*; do lbl u:object_r:system_file:s0 "$f"; done
    rep "OPPO Camera: $n Find X9 camera config files in /system/etc/camera/config"
  fi
  for j in $CAM_SDKS; do rc=0; dexpatch camconfig "$j" "OPPO camera SDK config from /system/etc/camera/config" || rc=$?; if [ "$rc" = 0 ]; then movejaroat "$j"; fi; done
  # v36: OPPO-only result tags read as null instead of crashing OPPO Camera when taking pictures (no revert)
  for j in $CAM_SDKS; do rc=0; dexpatch camresult "$j" "OPPO camera SDK result tags missing on the Pixel read as null" || rc=$?; if [ "$rc" = 0 ]; then movejaroat "$j"; fi; done
  # v41 video stabilization: the Pixel's EIS (CONTROL_VIDEO_STABILIZATION_MODE ON) instead of OPPO's APS EIS; takes
  # effect with com.oplus.feature.video.super.eis.only.wide.support (set by camconfig_x9.py)
  for j in $CAM_SDKS; do rc=0; dexpatch cameis "$j" "OPPO camera SDK: video uses the Pixel's EIS" || rc=$?; if [ "$rc" = 0 ]; then movejaroat "$j"; fi; done
  # v41 filters: the SDK's filter engine reads <model root>/etc/camera/{meishe_lut,filters_lut,filters_res}; root /odm
  # (the Pixel's) -> /etc/camera, the isolated folder filled above (dexpatch camsdkroot)
  if [ "${CAMX9:-1}" = 1 ]; then
    for j in $CAM_SDKS; do rc=0; dexpatch camsdkroot "$j" "OPPO camera SDK finds the Find X9 filters" || rc=$?; if [ "$rc" = 0 ]; then movejaroat "$j"; fi; done
  else
    for j in $CAM_SDKS; do rc=0; dexpatch camsdkroot "$j" "camera SDK filter root patch of an earlier build removed" revert=1 || rc=$?; if [ "$rc" = 0 ]; then movejaroat "$j"; fi; done
  fi
  # v38/v39: 0.6x ultra-wide. OPPO Camera treats the Pixel's logical rear camera as one camera with zoom 0.6 .. 8 and
  # sends the zoom ratio; the Pixel switches to its ultra-wide sensor by itself, in the same session (dexpatch camuw;
  # needs com.oplus.feature.high.definition.support in oplus_camera_config and no RAW stream in the photo use cases,
  # see camconfig_pixel.py). colorport_settings.sh recompiles OPPO Camera when the APK changes.
  OCAM_APK="$ROOT/my_product/app/OplusCamera/OplusCamera.apk"
  rc=0; dexpatch camuw "$OCAM_APK" "OPPO Camera 0.6x ultra-wide" || rc=$?
  if [ "$rc" = 0 ]; then moveoat "$(dirname "$OCAM_APK")"; fi
  # v40: XPAN preview 1920x960 (OPPO's fixed 1920x864 is not a Pixel size; capture streams: camconfig_pixel.py)
  rc=0; dexpatch camxpan "$OCAM_APK" "OPPO Camera XPAN preview size" || rc=$?
  if [ "$rc" = 0 ]; then moveoat "$(dirname "$OCAM_APK")"; fi
  # v39: zoom bar 60dp lower (resources.arsc) and animated zoom buttons: patches/zoomease_dex.py adds one class as an
  # extra classesN.dex (the Pixel HAL has no zoom easing; camuw points the zoom button path at it)
  rc=0; dexpatch camzoombar "$OCAM_APK" "OPPO Camera zoom bar lower" || rc=$?
  if [ "$rc" = 0 ]; then moveoat "$(dirname "$OCAM_APK")"; fi
  # v41: algorithm data root /odm -> /etc/camera/ (Find X9 filters copied above)
  if [ "${CAMX9:-1}" = 1 ]; then
    rc=0; dexpatch camroot "$OCAM_APK" "OPPO Camera finds the Find X9 filters" || rc=$?
  else
    rc=0; dexpatch camroot "$OCAM_APK" "OPPO Camera filter root patch of an earlier build removed" revert=1 || rc=$?
  fi
  if [ "$rc" = 0 ]; then moveoat "$(dirname "$OCAM_APK")"; fi
  if [ -f "$OCAM_APK" ]; then
    rc=0; sudo python3 -I "$PDIR/zoomease_dex.py" --apk "$OCAM_APK" "$WORK/ocam_ze.tmp" || rc=$?
    if [ "$rc" = 0 ]; then
      sudo sh -c "cat '$WORK/ocam_ze.tmp' > '$OCAM_APK'"; rep "OplusCamera.apk: animated zoom buttons (extra dex)"; moveoat "$(dirname "$OCAM_APK")"
    elif [ "$rc" != 3 ]; then echo "  WARNING: OplusCamera.apk zoom animation dex NOT added"; fi
    sudo rm -f "$WORK/ocam_ze.tmp"
  fi
  # v29 stage 3: the camera SDK (/product/framework) loads its JNI libraries through the product linker namespace,
  # which only searches /product/lib64; OPPO ships them in /my_product/lib64 ("libCombineLutJni.so not found").
  # Copy them (the linker checks the real path, so symlinks would not pass). Marker file lists what was added.
  n=0; : > "$WORK/myproduct_libs.added"
  for f in "$ROOT/my_product/lib64"/*.so; do
    b=$(basename "$f"); [ -e "$SYS/product/lib64/$b" ] && ! grep -qx "$b" "$WORK/myproduct_libs.list" 2>/dev/null && continue
    sudo cp -p "$f" "$SYS/product/lib64/$b"; lbl u:object_r:system_file:s0 "$SYS/product/lib64/$b"; echo "$b" >> "$WORK/myproduct_libs.added"; n=$((n+1))
  done
  mv "$WORK/myproduct_libs.added" "$WORK/myproduct_libs.list"
  rep "OPPO Camera: $n my_product libraries available in /product/lib64"
  # v41 filters: OPPO Camera's live filter preview runs on the Meishe engine (libMsEffectSdk.so), which loads its
  # renderer libmsnativefilter.so (Find X9 odm, needs only EGL/GLES) with android_load_sphal_library() - vendor/odm
  # only. patches/oplusstring.py retargets that import to dlopen (product namespace), and the renderer goes to
  # /product/lib64. The renderer is licensed to OPPO-group devices: it reads ro.product.manufacturer ("Google" here,
  # "Authentication is not allowed"); it reads the port's own ro.colorport.cam.maker (=OPPO, FORCE_PROPS) instead.
  if [ "${CAMX9:-1}" = 1 ] && [ -f "$SYS/product/lib64/libMsEffectSdk.so" ]; then
    rc=0; sudo python3 -I "$PDIR/oplusstring.py" "$SYS/product/lib64/libMsEffectSdk.so" "$WORK/msfx.tmp" || rc=$?
    [ "$rc" = 0 ] && sudo sh -c "cat '$WORK/msfx.tmp' > '$SYS/product/lib64/libMsEffectSdk.so'" && rep "libMsEffectSdk.so: Meishe renderer loaded with dlopen"
    sudo rm -f "$WORK/msfx.tmp"
    if dump.erofs --cat --path=/lib64/libmsnativefilter.so "$ODM_IMG" > "$WORK/msnf.tmp" 2>/dev/null && [ -s "$WORK/msnf.tmp" ] &&
       python3 -I -c 'import sys; p=sys.argv[1]; d=open(p,"rb").read(); o=b"ro.product.manufacturer\0"; n=b"ro.colorport.cam.maker\0\0"
assert d.count(o)==1, "manufacturer property not found"; open(p,"wb").write(d.replace(o,n))' "$WORK/msnf.tmp"; then
      sudo cp "$WORK/msnf.tmp" "$SYS/product/lib64/libmsnativefilter.so"; sudo chmod 0644 "$SYS/product/lib64/libmsnativefilter.so"
      lbl u:object_r:system_file:s0 "$SYS/product/lib64/libmsnativefilter.so"; echo "libmsnativefilter.so" >> "$WORK/myproduct_libs.list"
      rep "OPPO Camera: Meishe filter renderer (Find X9 odm) in /product/lib64"
    else echo "  WARNING: libmsnativefilter.so not added - OPPO Camera filters have no live preview"; fi
    rm -f "$WORK/msnf.tmp"
  fi
  # v34 stage 4: OPPO's APS engine (libAPSClient-jni.so -> libAlgoProcess.so) needs MediaTek's ISP and cannot run
  # on Tensor; without it photo preview stays black. The port's own libAPSClient-jni.so (native/apsclient)
  # hands the camera frames straight back as APS preview results; OPPO Camera then draws them itself (APS
  # version 3, dexpatch camconfig). The -cmd- variant is removed so the SDK loads this one.
  APS_SRC="$DL/coloros-port/native/apsclient/apsclient.c"; APS_SO="$WORK/libAPSClient-jni.so"
  if [ -x "$NDK_CC" ] && [ -f "$APS_SRC" ] && "$NDK_CC" -O2 -Wall -Wno-unused-parameter -shared -fPIC -o "$APS_SO" "$APS_SRC" -landroid -llog -lnativewindow; then
    sudo cp "$APS_SO" "$SYS/product/lib64/libAPSClient-jni.so"; sudo chmod 0644 "$SYS/product/lib64/libAPSClient-jni.so"
    lbl u:object_r:system_file:s0 "$SYS/product/lib64/libAPSClient-jni.so"
    sudo rm -f "$SYS/product/lib64/libAPSClient-cmd-jni.so"
    rep "OPPO Camera: APS replacement library installed (preview)"
  else
    echo "  WARNING: OPPO Camera APS replacement not built (NDK missing?) - photo preview will be black"
  fi
  # v31: libAPSClient-jni.so / libOplusStringJNI.so need libvndksupport.so, which the product app namespace only
  # sees if it is a public library (the only dependency of the my_product libraries that is not)
  PUBL="$SYS/etc/public.libraries.txt"
  if ! sudo grep -qx libvndksupport.so "$PUBL"; then
    echo libvndksupport.so | sudo tee -a "$PUBL" >/dev/null; rep "OPPO Camera: libvndksupport.so added to public.libraries.txt"
  fi
else
  sudo rm -rf "$SYS/etc/camera"
  for b in $(cat "$WORK/myproduct_libs.list" 2>/dev/null); do sudo rm -f "$SYS/product/lib64/$b"; done; rm -f "$WORK/myproduct_libs.list"
  sudo sed -i '/^libvndksupport.so$/d' "$SYS/etc/public.libraries.txt"
  for j in $CAM_SDKS; do rc=0; dexpatch camconfig "$j" "OPPO camera SDK patch removed" revert=1 || rc=$?; if [ "$rc" = 0 ]; then movejaroat "$j"; fi; done
fi

# v21 tried to fix face unlock in cameraserver (keep the 840x840 stream's RGB_565 format). The v21 capture
# and a MistOS comparison showed the format override is stock behaviour and the real fault is the 840x840
# size (fixed in Settings above, faceprev). v22 puts the original libcameraservice.so code back;
# CAMFMT=1 keeps the v21 patch.
CSL="$SYS/lib64/libcameraservice.so"
if [ -f "$CSL" ] && [ -f "$PDIR/binpatch.py" ]; then
  if [ "${CAMFMT:-0}" = 1 ]; then o=""; else o="revert=1"; fi
  rc=0; sudo python3 -I "$PDIR/binpatch.py" camfmt "$CSL" "$WORK/binpatch.tmp" $o || rc=$?
  if [ "$rc" = 0 ]; then sudo sh -c "cat '$WORK/binpatch.tmp' > '$CSL'"; rep "libcameraservice.so: v21 format patch ${o:+removed}${o:-applied}"; fi
  [ "$rc" = 0 ] || [ "$rc" = 3 ] || echo "  WARNING: libcameraservice.so not patched (different ColorOS build?) - v21 camera patch state unchanged"
  sudo rm -f "$WORK/binpatch.tmp"
fi

# v20 gpuservice crash loop: OPPO/MediaTek's gpuservice extension (libgpuserviceextimpl.so, PreCacheService)
# dereferences an uninitialised mutex in writeAllRePathInfos() whenever a client asks for it -> gpuservice
# SIGSEGV ~25 times per hour (crash_dump CPU time, GPU stats service restarting). EXPERIMENT (opt-in):
# GPUEXT=0 moves the library out; gpuservice dlopen()s it at runtime and should fall back to its built-in
# no-op extension (not verified yet: check 'adb shell pidof gpuservice' keeps the same pid). Default: kept.
GEXT="$SYS/system_ext/lib64/libgpuserviceextimpl.so"; GEXT_OFF="$WORK/removed_apps/system_ext/lib64/libgpuserviceextimpl.so"
if [ "${GPUEXT:-1}" = 0 ] && [ -f "$GEXT" ]; then
  sudo mkdir -p "$(dirname "$GEXT_OFF")"; sudo mv "$GEXT" "$GEXT_OFF"
  echo "  gpuservice: moved out OPPO extension $(basename "$GEXT") (GPUEXT=0)"; rep "gpuservice: OPPO PreCache extension removed (GPUEXT=0)"
elif [ "${GPUEXT:-1}" != 0 ] && [ -f "$GEXT_OFF" ] && [ ! -f "$GEXT" ]; then
  sudo mv "$GEXT_OFF" "$GEXT"; echo "  gpuservice: OPPO extension put back"
fi

# Fingerprint touches never reach the Pixel HAL: ColorOS SystemUI sends showUdfpsOverlay/hideUdfpsOverlay to
# OPPO's own on-screen fingerprint UI, which never calls FingerprintManager.onPointerDown() (OPPO's HAL reads
# the touch panel itself; Pixel's goodix HAL waits for onPointerDown/onUiReady). patches/systemui_udfps_touch.py
# flips both 'if-eqz mControl' branches to goto/16 in classes.dex (same size, in place) so the stock AOSP
# UdfpsControllerOverlay handles the sensor area. v19: OPPO's show/hide is still called first (ring/icon, and
# hide so the ring doesn't stay on screen), then the AOSP overlay; OPPO's pressed-icon window is kept
# non-touchable so it can't swallow the touch. SystemUI's precompiled oat code is moved out.
SUI=$(sudo find "$SYS/system_ext/priv-app" "$SYS/priv-app" -maxdepth 2 -name SystemUI.apk 2>/dev/null | head -1 || true)
if [ -n "$SUI" ] && [ -f "$PDIR/systemui_udfps_touch.py" ]; then
  rc=0; sudo python3 -I "$PDIR/systemui_udfps_touch.py" "$SUI" "$WORK/SystemUI.patched.apk" || rc=$?
  if [ "$rc" = 0 ]; then
    sudo sh -c "cat '$WORK/SystemUI.patched.apk' > '$SUI'"     # same inode -> label kept
    rep "SystemUI.apk: UDFPS touches go to the fingerprint HAL + OPPO ring show/hide (v19)"
    if [ -d "$(dirname "$SUI")/oat" ]; then
      sudo mkdir -p "$WORK/removed_apps"; sudo rm -rf "$WORK/removed_apps/oat_SystemUI"
      sudo mv "$(dirname "$SUI")/oat" "$WORK/removed_apps/oat_SystemUI"; echo "    moved out stale ${SUI#$ROOT} oat"
    fi
  elif [ "$rc" = 3 ]; then echo "  SystemUI.apk: already patched (UDFPS touch)"
  else echo "  WARNING: SystemUI.apk not patched - fingerprint touch NOT fixed"; fi
  sudo rm -f "$WORK/SystemUI.patched.apk"
  # v20 fingerprint ring: OPPO only creates its ring/icon window when its fingerprint client counts as
  # running (getAuthRegisteredResult != -1); on a Pixel OPPO's provider never has a current client -> -1 ->
  # "fpIcon is null", no ring on the lock screen. dexpatch fpring: BaseFpControl.isFpClientStop() = false.
  rc=0; dexpatch fpring "$SUI" "SystemUI.apk: OPPO fingerprint ring shown on the lock screen" || rc=$?
  if [ "$rc" = 0 ]; then moveoat "$(dirname "$SUI")"; fi
  # v21 half-dim screen at power-on / dim screen while enrolling: OPPO's fingerprint dim layer for panels
  # without local HBM. The Pixel panel has local HBM (driven by its fingerprint HAL).
  dexpatch lhbm "$SUI" "SystemUI.apk: no OPPO fingerprint dim layer (Pixel local HBM)" || true
  # v42 fingerprint on the bouncer (lock screen swiped up): AOSP's touch overlay stops handling touches while the
  # primary bouncer shows (shouldHandleTouches=false), so the finger never reached the HAL there. See udfpsbouncer().
  dexpatch udfpsbouncer "$SUI" "SystemUI.apk: fingerprint works on the bouncer" || true
  # v42 eSIM: ColorOS (CN build) refuses "Add eSIM" at 2 profiles ("eSIM limit reached"); the chip holds more and
  # Google's eSIM manager reports a full chip itself. See esimlimit(). Tested live.
  [ "${ESIM:-1}" = 1 ] && { dexpatch esimlimit "$SYS/system_ext/priv-app/TeleService/TeleService.apk" "TeleService.apk: no eSIM profile limit" || true; }
  # v21 flashlight: ColorOS's 4 slider levels went to the Pixel torch (1..45) unscaled -> dim + flicker
  dexpatch torch "$SUI" "SystemUI.apk: flashlight levels scaled to the Pixel torch" torch_max="${TORCH_MAX:-45}" || true
  # v22 the slider path: OPPO's level 1..4 -> torch strength (its own table is skipped on the Pixel), and back
  dexpatch torchlevel "$SUI" "SystemUI.apk: flashlight slider scaled to the Pixel torch" torch_max="${TORCH_MAX:-45}" || true
  # v41 panoramic ("Full-screen") AOD: SystemUI asks OPPO's display panel HAL (absent on a Pixel) for feature 217
  # and hides the option without it. dexpatch panoaod answers 217 itself (PANOAOD_VALUE, default 12 = panoramic +
  # all day). PANOAOD=0 leaves it out.
  if [ "${PANOAOD:-1}" = 0 ]; then
    dexpatch panoaod "$SUI" "panoramic AOD patch of an earlier build removed" revert=1 || true
  else
    dexpatch panoaod "$SUI" "SystemUI.apk: panoramic (Full-screen) AOD offered" value="${PANOAOD_VALUE:-12}" || true
  fi
  moveoat "$(dirname "$SUI")"
else
  echo "  WARNING: SystemUI.apk or patches/systemui_udfps_touch.py not found - fingerprint touch NOT fixed"
fi

# v42 Dynamic Island (teozazaa's patch, from his Pixel 8 ColorOS Native Engine module): OPPO's capsule is sized
# for the Find X9's small hole; on the Pixel 8 hole the pill was too thin and its content off-centre. dexpatch
# island: capsule padding top/bottom swapped back, capsule heights 30/33/26 -> 36/38/34dp, hole width 20 -> 26dp
# (SystemUIPlugin.apk). The hole position itself is SCREENHOLE (ro.oplus.display.screenhole.positon). ISLAND=0
# leaves it out.
SUIP=$(sudo find "$SYS/system_ext/app" "$SYS/app" -maxdepth 2 -name SystemUIPlugin.apk 2>/dev/null | head -1 || true)
if [ "${ISLAND:-1}" = 0 ]; then
  [ -n "$SUIP" ] && { dexpatch island "$SUIP" "Dynamic Island patch of an earlier build removed" revert=1 || true; }
elif [ -n "$SUIP" ]; then
  rc=0; dexpatch island "$SUIP" "SystemUIPlugin.apk: Dynamic Island fitted to the Pixel hole (teozazaa)" || rc=$?
  if [ "$rc" = 0 ] || [ "$rc" = 3 ]; then moveoat "$(dirname "$SUIP")"; fi
else
  echo "  WARNING: SystemUIPlugin.apk not found - Dynamic Island patch NOT applied"
fi

# Slow screen wake: on every power-on surfaceflinger (ColorOS/MediaTek build) creates a client for MediaTek's
# display extension (vendor.mediatek.hardware.composer_ext); ComposerExt::ClientImpl::Init retries 21 times with
# usleep(100000) -> setPowerMode blocked ~2.1 s. One attempt, no sleep (patches/patch_composer_ext.py).
for so in $(sudo find "$SYS" -path '*lib64*' -name libcomposer_ext.so 2>/dev/null); do
  rc=0; sudo python3 -I "$PDIR/patch_composer_ext.py" "$so" "$WORK/composer_ext.tmp" || rc=$?
  case "$rc" in
    0) sudo sh -c "cat '$WORK/composer_ext.tmp' > '$so'"; echo "  ${so#$ROOT}: MediaTek composer_ext retry loop removed (screen wake)"
       rep "libcomposer_ext.so: retry loop removed";;
    3) echo "  ${so#$ROOT}: already patched";;
    *) echo "  WARNING: ${so#$ROOT} not patched (unknown version) - screen wake stays slow";;
  esac
  sudo rm -f "$WORK/composer_ext.tmp"
done

# v42 window blur off-centre (notification shade, recents, dialogs): with
# persist.renderengine.window_blur_kawase2_preallocate_buffers=true, ColorOS's surfaceflinger sizes the blur
# surface 1x1 whenever no preallocated buffer is passed -> the blur is drawn in the wrong place. Use the size from
# the blur rect then (binpatch sfblur, teozazaa's fix from his Native Engine module). SFBLUR=0 leaves it out.
SFB="$SYS/bin/surfaceflinger"
if [ -f "$SFB" ] && [ -f "$PDIR/binpatch.py" ]; then
  if [ "${SFBLUR:-1}" = 1 ]; then o=""; else o="revert=1"; fi
  rc=0; sudo python3 -I "$PDIR/binpatch.py" sfblur "$SFB" "$WORK/binpatch.tmp" $o || rc=$?
  if [ "$rc" = 0 ]; then sudo sh -c "cat '$WORK/binpatch.tmp' > '$SFB'"; rep "surfaceflinger: v42 blur size patch ${o:+removed}${o:-applied}"; fi
  [ "$rc" = 0 ] || [ "$rc" = 3 ] || echo "  WARNING: surfaceflinger not patched (different ColorOS build?) - window blur stays off-centre"
  sudo rm -f "$WORK/binpatch.tmp"
fi
rep "Debloat tier 1: $((DEB_TOTAL / 1024)) MB removed"

# Dalvik heap config normally comes from the device side (Find X9: OPPO odm/vendor, Pixel: Google
# product partition) - neither is present here. With dalvik.vm.heapsize unset ART defaults to 16 MB and
# caps heapgrowthlimit to it -> system_server OOMs while PackageManager scans ColorOS's apps -> zygote
# crash x4 -> 'zygote-fatal' reboot. Use 8 GB-phone values (Pixel 8 class).
BPS="$SYS/build.prop"
sudo sed -E '/^# >>> colorport (heap|props)/,/^# <<< colorport (heap|props)/d' "$BPS" > "$WORK/bp.tmp"
cat >> "$WORK/bp.tmp" <<'EOF2'
# >>> colorport props (Pixel 8)
# Pixel 8 = 1 SIM + eSIM, modem runs 2 logical modems (MistOS: dsds). Without it phone count=1 while
# 2 RILs answer -> UiccController ArrayIndexOutOfBounds -> com.android.phone crash loop -> setup restarts.
persist.radio.multisim.config=dsds
# Dalvik heap (8 GB RAM)
dalvik.vm.heapstartsize=16m
dalvik.vm.heapgrowthlimit=384m
dalvik.vm.heapsize=512m
dalvik.vm.heaptargetutilization=0.5
dalvik.vm.heapminfree=8m
dalvik.vm.heapmaxfree=32m
# <<< colorport props
EOF2
sudo sh -c "cat '$WORK/bp.tmp' > '$BPS'"          # same inode -> label kept
echo "  set dalvik heap: $(sudo grep -cE '^dalvik\.vm\.heap' "$BPS") heap props in /system/build.prop"

# v9 stripped OPPO/MediaTek entries from the framework VINTF manifests. That broke surfaceflinger
# (ColorOS's MediaTek SF registers vendor.mediatek.framework.mtksf_ext itself -> refused -> abort) and
# did not cure the 1 s getService waits. Undo it: restore the pristine manifests from the original images.
restore_from_img(){ # img path-inside-img dest
  local img="$1" src="$2" dst="$3" tmp="$WORK/restore.tmp"
  [ -f "$img" ] || return 1
  rm -f "$tmp"
  if sudo dump.erofs --cat --path="$src" "$img" > "$tmp" 2>/dev/null && [ -s "$tmp" ]; then :; else
    sudo rm -rf "$WORK/restore_x"; sudo mkdir -p "$WORK/restore_x"
    sudo fsck.erofs --extract="$WORK/restore_x" --force "$img" >/dev/null 2>&1 || return 1
    sudo cat "$WORK/restore_x$src" > "$tmp" 2>/dev/null || return 1
    sudo rm -rf "$WORK/restore_x"
  fi
  [ -s "$tmp" ] || return 1
  sudo sh -c "cat '$tmp' > '$dst'"      # same inode -> label kept
  echo "  restored $dst"
}
if [ -f "$OUT_WIN/vintf_removed.txt" ] || [ -f "$WORK/.vintf_stripped" ]; then
  echo "  undoing v9 manifest stripping..."
  restore_from_img "$WORK/imgs/system.img" /system/etc/vintf/manifest.xml "$SYS/etc/vintf/manifest.xml" || echo "  WARNING: could not restore system manifest.xml"
  restore_from_img "$WORK/imgs/system.img" /system/etc/vintf/manifest/mtksf_ext-mtk-default.xml "$SYS/etc/vintf/manifest/mtksf_ext-mtk-default.xml" || echo "  WARNING: could not restore mtksf_ext manifest"
  restore_from_img "$WORK/imgs/system_ext.img" /etc/vintf/manifest/mtk-mbrainj-default.xml "$SYS/system_ext/etc/vintf/manifest/mtk-mbrainj-default.xml" || echo "  WARNING: could not restore mbrainj manifest"
  for n in commondcs hummingbird oplusSensor osense.client urcc; do
    sudo grep -q "vendor.oplus.hardware.$n<" "$SYS/etc/vintf/manifest.xml" && echo "    ok: vendor.oplus.hardware.$n declared again" || echo "    MISSING: vendor.oplus.hardware.$n"
  done
  sudo grep -q "mtksf_ext" "$SYS/etc/vintf/manifest/mtksf_ext-mtk-default.xml" && echo "    ok: mtksf_ext declared again" || echo "    MISSING: mtksf_ext"
  mv "$OUT_WIN/vintf_removed.txt" "$OUT_WIN/vintf_removed_v9_UNDONE.txt" 2>/dev/null || true
fi

# Force Pixel-8 values for props ColorOS sets for the Find X9 (comment every ColorOS definition, then
# set ours in the managed block of /system/build.prop):
#  ro.sf.lcd_density 560 -> 420 (Pixel 8, 1080x2400)       - UI scale / status bar layout
#  ro.oplus.sys.unirender.composeuni.enable 1 -> 0          - OPPO UniRender in surfaceflinger; its full-screen
#        buffers can't be imported by the Mali GPU: "Failed to create a valid texture" -> SF abort -> setup restarts
#  persist.sys.sf.native_mode 301 -> 2 (MistOS value)       - OPPO/MTK colour mode id unknown to Pixel HWC
#  ro.oplus.display.screenhole.positon 591,46:665,120 (Find X9) -> 503,29:577,102 (Pixel 8 hole, from the
#        vendor cutout circle c=540,65.75 r=36.25) - ColorOS SystemUI places icons around this, not Android's cutout
#  ro.product.brand -> OPPO: ColorOS never sets it, so init derives it from odm/vendor (= google since the
#        vendor values are Pixel's) -> Build.BRAND=google -> HeyTap MSP "brand env" check blocks Browser/Breeno.
#        (ro.product.vendor.*/odm.* stay Pixel for the Pixel HALs; manufacturer/model are already OPPO/PLJ110)
#  persist.sys.saupwk_en=0: OPPO power-key monitor in lib_inputflingerEx.so (theia "saupwk"); on every power
#        press the InputReader thread waits 5 s for the Find X9 IOplusProject HAL -> laggy power key.
#  screenhole 1 px higher than v12 (user: island sat 1 px low)
#  log.tag.GED=S: ColorOS's MediaTek libgui/hwui tries /proc/ged (MediaTek GPU extension, absent on Tensor) every
#        frame and logs 3 errors each time (~870 lines/s from surfaceflinger + SystemUI) -> silence that tag.
#  log.tag.hwc-display=I: Pixel HWC logs "assignLayer::DimLayer" at debug level on every frame (10k lines/min).
FORCE_PROPS="${DENSITY:+ro.sf.lcd_density=$DENSITY }ro.oplus.sys.unirender.composeuni.enable=0 persist.sys.sf.native_mode=2 ${SCREENHOLE:+ro.oplus.display.screenhole.positon=$SCREENHOLE }ro.product.brand=OPPO persist.sys.saupwk_en=0 persist.sys.unirender.composeuni.enable=false log.tag.GED=S log.tag.hwc-display=I"
# v42 HDR darkening: windows that ask for HDR headroom (ColorOS's "Home screen, Lock screen & style" page wants
# 1.1x) switch brightness to HBM_HDR, and SDR content is dimmed against SurfaceFlinger's idea of the panel
# brightness (~120 nits) while the Pixel HWC drives the panel at ~570 nits -> the page looks dark on the phone
# (not in screenshots). Cap the headroom at 1.0 (no HDR boost): tested live, the page looks normal. HDRCAP=0 leaves it out.
[ "${HDRCAP:-1}" = 1 ] && FORCE_PROPS="$FORCE_PROPS ro.display.brightness.hdr_max_headroom=1.0"
# v42: persist.sys.saupwk_test=true only without the stability HAL (it answers the power-key check itself)
[ "${ST_ON:-0}" = 1 ] && FORCE_PROPS="$FORCE_PROPS persist.sys.saupwk_test=false" || FORCE_PROPS="$FORCE_PROPS persist.sys.saupwk_test=true"
# v22 Bluetooth: with HCI snoop logging on (persist.bluetooth.btsnooplogmode=full) the stack no longer crashes
# while scanning and the Soundcore R50i NC pairs (user test). Default for the property (a value set on the
# phone wins). BTSNOOP=0 leaves it out.
[ "${BTSNOOP:-1}" = 1 ] && FORCE_PROPS="$FORCE_PROPS persist.bluetooth.btsnooplogmode=full"
# v43 Bluetooth "can't find / can't connect to headphones until BT is restarted a few times": my_product turns on
# OPPO's netless-over-BLR feature (persist.sys.bt.netless_over_blr / blr_over_mrc_ibf), and at every BT start the
# MTK-built stack (oplus_netless_init_config) sends three MediaTek vendor commands 0xFC51 0001/0101/0301 to the
# controller. The Pixel's Broadcom chip randomly accepts some of them (status 0x00 instead of 0x11) -> classic
# BR/EDR goes deaf for that whole BT session: inquiry gets zero responses (headsets in pairing mode never show up)
# and pages to paired headsets end in PAGE_TIMEOUT, while LE keeps working; an unanswered 0301 also forces an extra
# stack restart. Only starts where all three were rejected worked. Tested live: with both props false no 0xFC51 is
# sent and 5/5 BT restarts found the Soundcore R50i NC within 0.5 s (before: 1 start in 4). BTNETLESS=1 keeps OPPO's.
[ "${BTNETLESS:-0}" = 1 ] || FORCE_PROPS="$FORCE_PROPS persist.sys.bt.netless_over_blr=false persist.sys.bt.blr_over_mrc_ibf=false"
# v40 VoLTE (Shannon IMS): ColorOS's ImsManager.isVolteEnabledByPlatform() needs config_device_volte_available, false
# in ColorOS's framework-res (MediaTek decides elsewhere) -> Shannon saw "VoLTE not supported by platform"
# (VOLTE_ENABLED_BY_PLATFORM 0, "4gEnhanced: false, VOC is NOT ready") and never registered. persist.dbg.volte_avail_ovr=1
# is AOSP's own override for that check. Shannon also takes its IMS settings from the carrier config with
# persist.vendor.ims.common_update_imsconfig_by_carrierconfig_bool (Pixels get that from Google's carrier settings).
# Tested live: both DITO SIMs register ("APN_IMS REGISTERED - VoLTE", MmTel Voice/SMS true). IMS=0 leaves it out.
[ "${IMS:-1}" = 1 ] && FORCE_PROPS="$FORCE_PROPS persist.dbg.volte_avail_ovr=1 persist.vendor.ims.common_update_imsconfig_by_carrierconfig_bool=true"
# v22 OPPO apps (Settings, SystemUI, ...) drop their info/debug logs unless persist.sys.assert.panic is true;
# the open issues need them in the captures. DEBUGLOG=0 leaves it out.
[ "${DEBUGLOG:-1}" = 1 ] && FORCE_PROPS="$FORCE_PROPS persist.sys.assert.panic=true"
# v41: OPPO Camera's filter renderer (Meishe, libmsnativefilter.so) only runs on OPPO-group devices; it reads this
# port-owned property instead of ro.product.manufacturer (see the OPPO Camera section)
[ "${CAMX9:-1}" = 1 ] && FORCE_PROPS="$FORCE_PROPS ro.colorport.cam.maker=OPPO"
# v42 fingerprint on the bouncer (lock screen swiped up to PIN / face / fingerprint): my_product sets
# persist.sys.block.fingerprint=true, OPPO's "block policy" (oplus-services OplusFingerprintBlockPolicyFlags, SystemUI
# OnScreenFingerprintUiMech): the unlock waits for OPPO's own finger-up path (OplusFingerWakeUpAndUnlockController
# .dispatchTouchUpForUnblock), but on the Pixel the touches go through AOSP's UDFPS overlay (v19). Off, as in
# teozazaa's module. Read once by system_server and SystemUI (reboot). FPBLOCK=1 keeps OPPO's value.
[ "${FPBLOCK:-0}" = 1 ] || FORCE_PROPS="$FORCE_PROPS persist.sys.block.fingerprint=false"
# v42 eSIM menu: ColorOS's phone app and Settings show "SIM & eSIM settings" only with ro.vendor.oplus.esim.support
# 1 or 2 (TeleService EuiccDemand.getEsimSupportType, Settings SimUtils; both treat 1 and 2 alike) and with Google's
# eSIM manager installed (esim_install). Tested live. ESIM=0 leaves it out.
[ "${ESIM:-1}" = 1 ] && FORCE_PROPS="$FORCE_PROPS ro.vendor.oplus.esim.support=1"
# v44 NATIVE10 props (teozazaa's Native Engine v10 system.prop/service.sh; haptics props not taken). Where his
# post-fs-data.sh and service.sh set the same launcher spring prop twice, the value service.sh sets last is used.
if [ "${NATIVE10:-1}" = 1 ]; then
  # SurfaceFlinger: latch unsignaled buffers, no GL backpressure, kernel idle timer + content detection (60-120 Hz)
  FORCE_PROPS="$FORCE_PROPS debug.sf.latch_unsignaled=1 debug.sf.enable_gl_backpressure=0 debug.sf.disable_backpressure=1 ro.surface_flinger.game_default_frame_rate_override=120 ro.surface_flinger.support_kernel_idle_timer=true ro.surface_flinger.use_content_detection_for_refresh_rate=true debug.sf.kernel_idle_timer_update_overlay=true debug.sf.show_refresh_rate_overlay_render_rate=1"
  FORCE_PROPS="$FORCE_PROPS sys.madvise.optimize.enable=1 ro.config.max_cached_processes=128 sys.input.resample.latency=0 persist.input.enable_motion_prediction=true persist.sys.disable.forcestop=true persist.device_config.runtime_native.usap_pool_enabled=true sys.usap.enable=true"
  # notifications at once: no avalanche suppression / heads-up throttling / cooldown
  FORCE_PROPS="$FORCE_PROPS persist.device_config.systemui.notification_avalanche_suppression=false persist.device_config.systemui.notification_avalanche_throttle_hun=false persist.device_config.systemui.stabilize_heads_up_group_v2=false persist.device_config.systemui.avalanche_replace_hun_when_critical=false persist.device_config.device_personalization_services.SmartNotification__no_cooldown_when_charging=true"
  # zram on Tensor's LZ77eh engine (the v20 rc writes it to zram0); OPPO Osense compress/defrag/dynamic swappiness off
  FORCE_PROPS="$FORCE_PROPS persist.vendor.zram_comp_algorithm=lz77eh mmd.zram.comp_algorithm=lz77eh sys.osense.compress.enable=false persist.sys.osense.compress.enable=false sys.osense.enable_defrag=false persist.sys.osense.enable_defrag=false sys.osense.enable_idle_dynamic_swappiness=false sys.osense.enable_startup_dynamic_swappiness=false sys.osense.enable_highload_swappiness=false sys.osense.enable_psi_dynamic_swappiness=false sys.osense.enable_balanced_swappiness=false persist.sys.oplus.osense_memcg_compress.adaptive=false persist.sys.oplus.hybridswap=false persist.sys.oplus.hybridswap_app_memcg=false persist.sys.oplus.hybridswap_app_uid_memcg=false sys.oplus.vm.oplus_compact_memory=0"
  # AOD (full screen / all day) and its brightness
  FORCE_PROPS="$FORCE_PROPS ro.oplus.display.aod.brightness=1400.0 persist.sys.oplus.aod_support=1 persist.sys.oplus.panoramic_aod=1 persist.sys.oplus.aod_all_day_support=1"
  # ColorOS 17 interruptible / continuous transitions, no starting-surface snapshot compression, pre-ready recents
  FORCE_PROPS="$FORCE_PROPS persist.wm.debug.interrupt_recents_from_remote=true persist.wm.debug.interrupt_transition=true persist.flexible.support_multi_interrupt_anim=true persist.wm.enable.shortcut.continuous=true persist.full_scene_continuous.enable=true persist.wm.enable.predictive.continuous=true persist.transition.activity_or_task_secondary.enable=true persist.wm.debug.nav_blockable_animation=true persist.wm.debug.nav_integration=true persist.wm.debug.light_os_smooth_anim=true persist.wm.enable_surface_preview=false persist.wm.debug.pre_starting_surface=false persist.wm.enable.preReadyRecents=true persist.wm.debug.pre_ready_in_recent_transition=true persist.wm.debug.start_activity_optimization=true persist.wm.debug.desktop_mode=false persist.wm.debug.desktop_mode_2=false"
  # launcher spring physics ("Find X cushion"), icon surface reuse, animation level
  FORCE_PROPS="$FORCE_PROPS persist.oplus.launcher.portrait_stack.merge_transition.spring_stiffness_start=300.0 persist.oplus.launcher.portrait_stack.merge_transition.spring_stiffness_end=2000.0 persist.oplus.launcher.portrait_stack.merge_transition.spring_stiffness_fast_finish=1000.0 persist.oplus.launcher.portrait_stack.merge_transition.fast_finish_phase_boundary=0.992 persist.oplus.launcher.portrait_stack.merge_transition.gesture.spring_stiffness_start=220.0 persist.oplus.launcher.portrait_stack.merge_transition.gesture.spring_stiffness_end=2000.0 persist.sys.full_task_anim_response=0.3 persist.sys.oplus.iconsurface_reuse=1 persist.wm.flexible.exchange_continuous_animation=true persist.wm.flexible.ex_change_v2=true persist.sys.drag.blur=true persist.sys.oplus.anim_level=1 persist.sys.launcher.high_end_anim=1 persist.sys.wallpaperanimation.enable=true"
  # no Ultra HDR / ProXDR tone-mapping shift during gestures
  FORCE_PROPS="$FORCE_PROPS persist.sys.feature.hdr_vision_app=0 persist.sys.feature.uhdr.support=false ro.surface_flinger.prime_shader_cache.ultrahdr=0"
  # OPPO Hans / Athena / NAS / Android freezers off (instant background messages; costs some battery)
  [ "${NATIVE10_FREEZE:-1}" = 1 ] && FORCE_PROPS="$FORCE_PROPS ro.config.use_freezer=false persist.vendor.enable.hans=false persist.sys.hans.enable=false sys.hans.enable=false persist.sys.athena.enable=0 persist.sys.oplus.athena.enable=0 persist.sys.athena.delaystart=0 persist.sys.athena.virtualfreeze=0 persist.sys.athena.cgroupfreeze=0 persist.sys.athena.freezer=0 persist.sys.nas.enable=0 persist.sys.oplus.nas.power=0 persist.sys.oplus.freeze.enable=false persist.sys.oplus.athena.direct_clear_request_support=true sys.oplus.athena.direct_clear_request_support=true"
  # his log silencing and debug-flag switch-off only without DEBUGLOG (the port keeps OPPO debug logs by default)
  [ "${DEBUGLOG:-1}" = 1 ] || FORCE_PROPS="$FORCE_PROPS persist.log.tag.SurfaceFlinger=WARN log.tag.SurfaceFlinger=WARN log.tag.OplusBlur_Material=W log.tag.OplusRequestedLayerState=W log.tag.OplusShellTransition=W log.tag.ShellTaskOrganizerExt=W log.tag.RecentTasksController=W log.tag.UserAwareMgr=W log.tag.SystemUi--NavBar=W log.tag.SurfaceTransactionApplier=W log.tag.ContinuousTransitionController=W log.tag.Athena=W log.tag.WindowManager=W log.tag.OplusRecentsView=W log.tag.CustomRectFSpringAnim=W log.tag.AbsAnimation=W log.tag.LauncherLayoutStatisticsManager=W log.tag.GestureFailedStatisticHelper=W log.tag.ShellDesktopMode=S persist.log.tag.ShellDesktopMode=S log.tag.AudioBoost=S persist.log.tag.AudioBoost=S persist.sys.assert.enable=false persist.sys.alwayson.enable=false"
fi
# Find X9-only geometry with no Pixel equivalent: just remove (comment out) everywhere
DROP_PROPS="ro.lcd.display.screen.underlightsensor.region ro.oplus.lcd.display.screen.underlightsensor.region"
[ -n "$SCREENHOLE" ] || DROP_PROPS="$DROP_PROPS ro.oplus.display.screenhole.positon"   # unknown hole: no Find X9 value
for k in $DROP_PROPS; do kre=$(printf '%s' "$k" | sed 's/\./\\./g')
  for bp in $(sudo find "$ROOT" -maxdepth 4 \( -name build.prop -o -name default.prop -o -name prop.default \) | sort); do
    if sudo grep -qE "^${kre}=" "$bp"; then
      sudo grep -nE "^${kre}=" "$bp" | sed "s#^#  removing from ${bp#$ROOT}: #"
      sudo sed -E "s/^(${kre}=)/#colorport# \1/" "$bp" > "$WORK/prop.tmp"; sudo sh -c "cat '$WORK/prop.tmp' > '$bp'"
    fi
  done
done
for kv in $FORCE_PROPS; do
  k=${kv%%=*}; kre=$(printf '%s' "$k" | sed 's/\./\\./g')
  for bp in $(sudo find "$ROOT" -maxdepth 4 \( -name build.prop -o -name default.prop -o -name prop.default \) | sort); do
    if sudo grep -qE "^${kre}=" "$bp"; then
      sudo grep -nE "^${kre}=" "$bp" | sed "s#^#  overriding in ${bp#$ROOT}: #"
      sudo sed -E "s/^(${kre}=)/#colorport# \1/" "$bp" > "$WORK/prop.tmp"
      sudo sh -c "cat '$WORK/prop.tmp' > '$bp'"
    fi
  done
done
# v20 values that may contain spaces (one per line): About phone processor + battery capacity
INFO_PROPS=""
[ -n "$CPU_NAME" ] && INFO_PROPS="ro.product.cpuinfo=$CPU_NAME"
[ -n "$BATTERY_MAH" ] && INFO_PROPS="$INFO_PROPS${INFO_PROPS:+
}ro.product.batterycapacity=$BATTERY_MAH"
while IFS= read -r kv; do
  [ -n "$kv" ] || continue; k=${kv%%=*}; kre=$(printf '%s' "$k" | sed 's/\./\\./g')
  for bp in $(sudo find "$ROOT" -maxdepth 4 \( -name build.prop -o -name default.prop -o -name prop.default \) | sort); do
    if sudo grep -qE "^${kre}=" "$bp"; then
      sudo sed -E "s/^(${kre}=)/#colorport# \1/" "$bp" > "$WORK/prop.tmp"; sudo sh -c "cat '$WORK/prop.tmp' > '$bp'"
    fi
  done
done <<< "$INFO_PROPS"
BPS="$SYS/build.prop"
sudo sed -E '/^# >>> colorport force/,/^# <<< colorport force/d' "$BPS" > "$WORK/bp.tmp"
{ echo "# >>> colorport force ($DEVICE values)"; for kv in $FORCE_PROPS; do echo "$kv"; done
  [ -n "$INFO_PROPS" ] && printf '%s\n' "$INFO_PROPS"; echo "# <<< colorport force"; } >> "$WORK/bp.tmp"
sudo sh -c "cat '$WORK/bp.tmp' > '$BPS'"
echo "  forced: $FORCE_PROPS"
[ -n "$INFO_PROPS" ] && echo "  About phone: $(echo "$INFO_PROPS" | tr '\n' ' ')" && rep "About phone props: $(echo "$INFO_PROPS" | tr '\n' ';')"

# Vibration: these OPPO feature flags make ColorOS play every vibration as an OPPO linear-motor waveform
# through IVibrator.getExtension() (OPPO HAL ext). Pixel's cs40l26 HAL has no extension -> "hal vibrator
# service is null" -> nothing vibrates. Without the flags ColorOS uses plain Android vibration (as on
# ColorOS phones with a basic motor), which works on the Pixel HAL.
echo "  removing OPPO linear-motor vibration features:"
sudo python3 -I - "$ROOT" <<'PY'
import os, re, sys
root = sys.argv[1]
names = r'oplus\.(?:hardware|software)\.(?:vibrator_xlinear_type|vibrator_lmvibrator|vibrator_richctap|vibrator_oplus_v[\w.]*|haptic_vibrator_v[\w.]*)'
self_close = re.compile(r'[ \t]*<([\w:-]+)\b[^<>]*\bname="' + names + r'"[^<>]*/>[ \t]*\n?')
paired = re.compile(r'[ \t]*<([\w:-]+)\b[^<>]*\bname="' + names + r'"[^<>]*(?<!/)>.*?</\1\s*>[ \t]*\n?', re.S)
for top in sorted(os.listdir(root)):
    if not top.startswith('my_'):
        continue
    for d, _, files in os.walk(os.path.join(root, top, 'etc')):
        for f in files:
            if not f.endswith('.xml'):
                continue
            p = os.path.join(d, f)
            if os.path.islink(p):
                continue
            try:
                s = open(p, encoding='utf-8', errors='surrogateescape').read()
            except OSError:
                continue
            if not re.search(names, s):
                continue
            hits = [m.group(0).strip() for m in self_close.finditer(s)]
            n = self_close.sub('', s)
            hits += [' '.join(m.group(0).split())[:160] for m in paired.finditer(n)]
            n = paired.sub('', n)
            if n != s:
                with open(p, 'w', encoding='utf-8', errors='surrogateescape') as fh:   # same inode -> label kept
                    fh.write(n)
                for h in hits:
                    print('    %s: %s' % (p[len(root):], h))
            left = re.findall(names, n)
            if left:
                print('    NOTE still mentioned in %s: %s' % (p[len(root):], sorted(set(left))))
PY

# Pixel citadel (Titan M2) KeyMint always registers IRemotelyProvisionedComponent/strongbox under this
# system, but the Pixel vendor manifest only declares RKP 'default' -> servicemanager refuses -> citadel
# aborts -> keystore2 can't reach StrongBox -> boot blocked. servicemanager also accepts instances
# declared in the framework (system) manifest, so declare it there.
sudo mkdir -p "$SYS/etc/vintf/manifest"
sudo rm -f "$SYS/etc/vintf/manifest/colorport_strongbox_rkp.xml"
if [ -n "$DEVICE_DIR" ] && grep -rqs 'IRemotelyProvisionedComponent/strongbox' "$DEVICE_DIR/vendor_vintf"; then
  echo "  $DEVICE vendor already declares IRemotelyProvisionedComponent/strongbox - no framework fragment"
else
MV=$(sudo grep -ohE '<manifest version="[0-9.]+"' "$SYS/etc/vintf/manifest.xml" 2>/dev/null | head -1 | grep -oE '[0-9.]+' || true); MV=${MV:-8.0}
echo "  framework manifest meta-version: $MV"
sudo tee "$SYS/etc/vintf/manifest/colorport_strongbox_rkp.xml" >/dev/null <<EOF2
<manifest version="$MV" type="framework">
    <hal format="aidl">
        <name>android.hardware.security.keymint</name>
        <version>3</version>
        <fqname>IRemotelyProvisionedComponent/strongbox</fqname>
    </hal>
</manifest>
EOF2
sudo chmod 0644 "$SYS/etc/vintf/manifest/colorport_strongbox_rkp.xml"
lbl u:object_r:system_file:s0 "$SYS/etc/vintf/manifest/colorport_strongbox_rkp.xml"
echo "  declared IRemotelyProvisionedComponent/strongbox in the framework VINTF manifest"
fi
rep "ro.boot.*/ro.vendor.build.*/remote_provisioning.* lines left in ColorOS props: $(sudo grep -rhE "$PAT" "$ROOT" --include=build.prop 2>/dev/null | wc -l)"

# Bring-up logger: saves kernel/init log + logcat to /metadata/colorport/bootN every 2 s (readable from rooted MistOS)
sudo tee "$SYS/etc/init/zz_colorport_log.rc" >/dev/null <<'EOF'
# ColorOS -> Pixel 8 bring-up logger (remove once the port boots)
on early-init
    mkdir /metadata/colorport 0770 root root

on init
    start colorport_log

service colorport_log /system/bin/sh /system/etc/colorport_log.sh
    user root
    group root log
    seclabel u:r:shell:s0
    disabled
    oneshot
EOF
sudo tee "$SYS/etc/colorport_log.sh" >/dev/null <<'EOF'
#!/system/bin/sh
# Small-footprint logger: /metadata is only a few MB and is needed by DSU (gsid) and vold.
# Keeps ONLY the latest boot, snapshots (no endless follow file), and pauses if free space < 6 MB.
D=/metadata/colorport
rm -rf $D; mkdir -p $D
B=$D/boot; mkdir -p $B
echo "logger started, uptime $(cat /proc/uptime)" > $B/started.txt
i=0
while true; do
  FREE=$(df -k /metadata | tail -1 | awk '{print $4}')
  if [ "${FREE:-0}" -lt 6144 ]; then echo "paused: /metadata low (${FREE} KB)" > $B/heartbeat.txt; sync; sleep 10; continue; fi
  dmesg > $B/dmesg.tmp 2>&1 && mv $B/dmesg.tmp $B/dmesg.txt
  if [ $((i % 5)) -eq 0 ]; then
    timeout 5 logcat -b all -d -v threadtime -t 6000 > $B/logcat.tmp 2>&1 && mv $B/logcat.tmp $B/logcat.txt
    timeout 5 logcat -b crash -d -t 1500 > $B/crash.tmp 2>&1 && mv $B/crash.tmp $B/crash.txt
    getprop > $B/props.txt 2>&1
    ps -A > $B/ps.txt 2>&1
  fi
  echo "alive $(cat /proc/uptime) free=${FREE}KB" > $B/heartbeat.txt
  sync
  i=$((i+1)); sleep 2
done
EOF
sudo chmod 0644 "$SYS/etc/init/zz_colorport_log.rc"; sudo chmod 0755 "$SYS/etc/colorport_log.sh"
lbl u:object_r:system_file:s0 "$SYS/etc/init/zz_colorport_log.rc"; lbl u:object_r:system_file:s0 "$SYS/etc/colorport_log.sh"
echo "  added bring-up logger (/metadata/colorport)"
LABEL=$(sudo getfattr -h --only-values -n security.selinux "$SYS/bin/init" 2>/dev/null | tr -d '\0' || true)
echo "Label on /system/bin/init: ${LABEL:-<none>}"
LABELS_OK=0; [[ "$LABEL" == u:object_r:init_exec:s0 ]] && LABELS_OK=1
rep "Original SELinux file labels preserved: $LABELS_OK ($LABEL)"
# mediaserver: build.sh disabled mediaserver_mtk.rc; put it back if nothing else starts mediaserver
if ! sudo grep -qs '^service media ' "$SYS"/etc/init/*.rc "$SYS"/etc/init/hw/*.rc 2>/dev/null; then
  for f in "$SYS"/etc/init/hw/mediaserver_mtk.rc.disabled "$SYS"/etc/init/mediaserver_mtk.rc.disabled; do
    [ -f "$f" ] && sudo mv "$f" "${f%.disabled}" && echo "  re-enabled ${f%.disabled} (only mediaserver definition)"
  done
fi

# v30 MODULE=1: patch the tree as usual, then pack only the files that changed since the flashed image into a
# KernelSU module (make_module.sh) instead of compiling SELinux and building the 8 GB image.
if [ "${MODULE:-0}" = 1 ]; then
  step "Building the KernelSU test module (MODULE=1, no image)"
  VERSION="$VERSION" bash "$DL/coloros-port/make_module.sh"
  cat "$REPORT"; cp "$LOG" "$OUT_WIN/" 2>/dev/null || true
  exit 0
fi

# ------------------------------------------------------------------ 4. SELinux compile test exactly like init does
step "4/6 Compiling ColorOS + Pixel vendor SELinux policy (like init does at boot)"
[ -f "$PL/mapping/$VER.cil" ] || die "ColorOS has no SELinux mapping for vendor version $VER. It has: $(ls "$PL/mapping" | tr '\n' ' ')"
T="$WORK/sepolicy_test"; rm -rf "$T"; mkdir -p "$T"; : > "$T/removed.txt"
for f in "$SE/system_ext_sepolicy.cil" "$PR/product_sepolicy.cil"; do   # always start from pristine files
  [ -f "$f" ] || continue
  [ -f "$f.orig" ] || sudo cp -a "$f" "$f.orig"
  cp "$f.orig" "$T/$(basename "$f")"
done
if [ "$PERMISSIVE" = 1 ]; then
  # Bring-up only: every domain permissive, so missing MediaTek/OPLUS rules log denials instead of killing boot.
  ALLCIL=("$PL/plat_sepolicy.cil" "$T"/*.cil "$VS"/*.cil)
  # names that are real types (typepermissive rejects attributes)
  cat "${ALLCIL[@]}" 2>/dev/null | grep -oE '^\((type|typealias) [A-Za-z0-9_]+\)' \
    | sed -E 's/^\((type|typealias) //; s/\)$//' | sort -u > "$T/types.txt" || true
  # members of the "domain" attribute
  cat "${ALLCIL[@]}" 2>/dev/null \
    | grep -oE '^\(typeattributeset domain \([^)]*\)\)' | sed -E 's/^\(typeattributeset domain \(//; s/\)\)$//' \
    | tr ' ' '\n' | grep -E '^[A-Za-z0-9_]+$' | sort -u > "$T/domains.txt" || true
  # already-permissive ones would be duplicates
  cat "${ALLCIL[@]}" 2>/dev/null | grep -oE '^\(typepermissive [A-Za-z0-9_]+\)' \
    | sed -E 's/^\(typepermissive //; s/\)$//' | sort -u > "$T/already.txt" || true
  comm -12 "$T/domains.txt" "$T/types.txt" | comm -23 - "$T/already.txt" \
    | sed 's/.*/(typepermissive &) ;bringup/' >> "$T/system_ext_sepolicy.cil" || true
  echo "  domains: $(wc -l < "$T/domains.txt"), real types among them: $(comm -12 "$T/domains.txt" "$T/types.txt" | wc -l)"
  rep "Permissive domains added: $(grep -c ';bringup$' "$T/system_ext_sepolicy.cil")"
fi
args=("$PL/plat_sepolicy.cil" -m -M true -G -N -c 30 "$PL/mapping/$VER.cil")
[ -f "$PL/mapping/$VER.compat.cil" ]          && args+=("$PL/mapping/$VER.compat.cil")
[ -f "$T/system_ext_sepolicy.cil" ]           && args+=("$T/system_ext_sepolicy.cil")
[ -f "$SE/mapping/$VER.cil" ]                 && args+=("$SE/mapping/$VER.cil")
[ -f "$SE/mapping/$VER.compat.cil" ]          && args+=("$SE/mapping/$VER.compat.cil")
[ -f "$T/product_sepolicy.cil" ]              && args+=("$T/product_sepolicy.cil")
[ -f "$PR/mapping/$VER.cil" ]                 && args+=("$PR/mapping/$VER.cil")
[ -f "$VS/plat_pub_versioned.cil" ]           && args+=("$VS/plat_pub_versioned.cil")
args+=("$VS/vendor_sepolicy.cil")
for o in "$VEND/odm/etc/selinux/odm_sepolicy.cil" "$VS/../../odm/etc/selinux/odm_sepolicy.cil"; do [ -f "$o" ] && { args+=("$o"); break; }; done
# genfs labels: version comes from the VENDOR (genfs_labels_version.txt), file goes last - same as init
GV=$(tr -d '\r\n ' < "$VS/genfs_labels_version.txt" 2>/dev/null || true); GV=${GV:-202404}
GENFS="$PL/plat_sepolicy_genfs_$GV.cil"
GENFS_N="plat_sepolicy_genfs_$GV"
if [ -f "$GENFS" ]; then
  [ -f "$GENFS.orig" ] || sudo cp -a "$GENFS" "$GENFS.orig"
  cp "$GENFS.orig" "$T/$GENFS_N.cil"; args+=("$T/$GENFS_N.cil"); rep "genfs labels: plat_sepolicy_genfs_$GV.cil"; else rep "genfs labels: none for version $GV (init skips it too)"; fi
echo "  genfs labels version $GV; ColorOS has: $(ls "$PL" | grep -oE '^plat_sepolicy_genfs_[0-9]+\.cil$' | tr '\n' ' ')"
args+=(-v -o "$T/precompiled_sepolicy" -f /dev/null)

OK=0
for i in $(seq 1 80); do
  if "$SECILC" "${args[@]}" > "$T/err.txt" 2>&1; then OK=1; break; fi
  refs=$(grep -vE 'being copied|Previously declared|Skipping macro|Ignoring|same name as a macro' "$T/err.txt" \
         | grep -oE '(system_ext_sepolicy|product_sepolicy|plat_sepolicy_genfs_[0-9]+)\.cil:[0-9]+' | sort -u || true)
  grep -q 'Found conflicting' "$T/err.txt" && echo "  $(grep -c 'Found conflicting' "$T/err.txt") conflicting label rule set(s) reported"
  if [ -z "$refs" ]; then
    if grep -qi 'typepermissive' "$T/err.txt" && grep -q ';bringup$' "$T/system_ext_sepolicy.cil"; then
      echo "  error without a line number - dropping the bring-up permissive block and retrying:"; head -5 "$T/err.txt"
      sed -i '/;bringup$/d' "$T/system_ext_sepolicy.cil"; rep "Permissive block dropped (compile error: $(head -1 "$T/err.txt"))"; continue
    fi
    echo "--- secilc error not in a patchable file:"; grep -v '^Warning\|neverallow' "$T/err.txt" | tail -40; break
  fi
  n=$(echo "$refs" | wc -l); echo "  pass $i: removing $n incompatible ColorOS/MediaTek policy statements"
  for f in system_ext_sepolicy product_sepolicy "$GENFS_N"; do
    for ln in $(echo "$refs" | grep "^$f.cil:" | cut -d: -f2 | sort -rnu || true); do
      echo "$f.cil:$ln  $(sed -n "${ln}p" "$T/$f.cil")" >> "$T/removed.txt"; sed -i "${ln}d" "$T/$f.cil"
    done
  done
done
cp "$T/removed.txt" "$OUT_WIN/sepolicy_removed.txt"; cp "$T/err.txt" "$OUT_WIN/sepolicy_last_error.txt"
rep "Policy statements removed: $(wc -l < "$T/removed.txt")"
[ "$OK" = 1 ] || die "SELinux policy still doesn't compile - send me out\\sepolicy_last_error.txt"
echo "SELinux policy compiles against the Pixel vendor."
rep "SELinux compile: OK"
for f in system_ext_sepolicy product_sepolicy; do   # write back in place (keeps inode + label)
  dst="$SE/$f.cil"; [ "$f" = product_sepolicy ] && dst="$PR/$f.cil"
  [ -f "$T/$f.cil" ] && sudo cp "$T/$f.cil" "$dst"
done
[ -f "$T/$GENFS_N.cil" ] && sudo cp "$T/$GENFS_N.cil" "$GENFS"   # vendor (Tensor) sysfs labels win

# ------------------------------------------------------------------ 5. rebuild image
step "5/6 Rebuilding system.img"
cd "$WORK"; rm -f system.img
if [ "$LABELS_OK" = 1 ]; then
  sudo mkfs.erofs -zlz4hc system.img "$ROOT"            # keep the original labels + file capabilities
else
  echo "Original labels missing - labelling from file_contexts"
  sudo mkfs.erofs -zlz4hc --file-contexts="$WORK/file_contexts" --mount-point=/ system.img "$ROOT"
fi
sudo chown "$USER" system.img
# v30 manifest of /system in this image: make_module.sh (MODULE=1) packs only what changes after it
bash "$DL/coloros-port/make_module.sh" --scan > "$WORK/image_manifest.txt"
echo "  manifest: $(wc -l < "$WORK/image_manifest.txt") files (for MODULE=1 test modules)"
# DSU Sideloader only installs .gz - compress here with all CPU cores instead of on the phone.
echo "Compressing for DSU (pigz, all cores)..."
if [ "$DEVICE" = shiba ] && [ -z "$DEVICE_DIR" ]; then IMG="$WORK/system.img.gz"; else IMG="$WORK/system-$DEVICE.img.gz"; fi
rm -f "$IMG"; pigz -1 -c system.img > "$IMG"; ls -lh "$IMG"
copy_out(){ sudo sh -c 'sync; echo 3 > /proc/sys/vm/drop_caches'
  dd if="$1" of="$2" bs=8M conv=fsync status=progress 2>&1 | tail -2; [ "$(stat -c%s "$1")" = "$(stat -c%s "$2")" ]; }
WIN_IMG="$DL/ColorOS-FindX9-$DEVICE-system-$VERSION.img.gz"
if [ "$IMG" != "$WORK/system.img.gz" ]; then COPY_WIN="${COPY_WIN:-1}"; fi   # another phone: the file has to be sent
if [ "${COPY_WIN:-0}" = 1 ]; then
  echo "Copying to $(wslpath -w "$WIN_IMG") ..."
  if copy_out "$IMG" "$WIN_IMG"; then rep "Windows copy: $(wslpath -w "$WIN_IMG")"; else echo "WARNING: copy to Windows failed"; fi
fi

# ------------------------------------------------------------------ 6. done
step "6/6 Done"
rep "Image: $IMG"
cat "$REPORT"
echo
if [ "$IMG" = "$WORK/system.img.gz" ]; then
  echo "Next: bash /mnt/c/Users/Asus/Downloads/coloros-port/sideload.sh   (pushes system.img.gz to the phone)"
else
  echo "This image is for $DEVICE only - do NOT sideload it to the Pixel 8. Send $(wslpath -w "$WIN_IMG")"
  echo "and install it on the $DEVICE with DSU Sideloader (it takes .gz)."
fi
echo "Then run logs.sh (see README) so we can see how far it gets."
cp "$LOG" "$OUT_WIN/"
