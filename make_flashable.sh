#!/usr/bin/env bash
# make_flashable.sh - recovery-flashable zip (OrangeFox / TWRP) of the ColorOS port that writes the WHOLE super
# partition instead of installing system.img through DSU.
#   bash /mnt/c/Users/Asus/Downloads/coloros-port/make_flashable.sh        (after fix_boot.sh, phone on USB)
# What goes into super (active slot only):
#   system       ColorOS (system.img from fix_boot.sh)
#   vendor, vendor_dlkm, system_dlkm (and any other non-system partition the phone has): read from the phone over
#                adb (root), so they are exactly the ones that match its boot / vendor_boot / kernel
#   product, system_ext: left out (skip_mount.cfg in the image already stops them being mounted; leaving them out
#                frees their space for ColorOS)
# The super metadata is built for the phone's own super layout (size, groups, alignment read from the phone).
# Boot side (step 1b, BOOTSIDE=0 leaves it out): boot + vendor_kernel_boot with the phone's own kernel (SULTAN=1: the
# SULTAN17 nightly instead), vendor_boot with
# OrangeFox, init_boot, dtbo and vbmeta of the active slot - all-in-one, flashable from any Android build.
# The installer turns off AVB verification in vbmeta and clears DSU / OTA snapshot state. With the boot side it also
# carries the firmware read with the vendor (bootloader parts + modem, FIRMWARE=0 leaves it out) and writes it only
# when the phone's bootloader is older (never a downgrade), so any bootloader works; without the boot side, it refuses
# other vendor partitions (rename the zip to *force* to override).
# Settings (environment):
#   PULL=1        read the vendor partitions from the phone again (default: only if $WORK/flashable has none)
#   SYSIMG=path   system image (default ~/coloros-port/system.img)
#   SUPER_IMG=1   also write a raw super.img (for "fastboot flash super super.img") next to the zip
#   FLASH_DROP="my_stock/del-app/X ..."  apps to leave out when system.img does not fit (default list below;
#                 FLASH_DROP="" packs everything with only the stronger compression)
#   OUT=path      zip path (default Downloads\ColorOS-port-<device>-<version>-flashable.zip)
#   BOOTSIDE=0 | SULTAN=1 | SULTAN_VARIANT=ksu-next-susfs | SULTAN_ZIP=path | OFOX=0 | OFOX_TAG=tag | OFOX_ZIP=path
#                 boot side choices, see step 1b
# Output: the zip (~9 GB). Copy it to the phone, or flash it with "adb sideload" from OrangeFox (Advanced > ADB Sideload).
set -euo pipefail
WORK="$HOME/coloros-port"; DL="/mnt/c/Users/Asus/Downloads"; REPO="$DL/coloros-port"
ADB="${ADB:-$DL/platform-tools-latest-windows/platform-tools/adb.exe}"
VERSION="${VERSION:-$(grep -m1 '^VERSION=' "$REPO/fix_boot.sh" | cut -d'"' -f2)}"
SYSIMG="${SYSIMG:-$WORK/system.img}"
FW="$WORK/flashable"; mkdir -p "$FW"
LP="python3 -I $REPO/devtools/lpsuper.py"
# The zip packs the system again from the fix_boot.sh tree ($WORK/root) anyway (step 2), so the DSU system.img is
# not needed: without it, the tree is packed directly.
[ -f "$SYSIMG" ] || [ -f "$WORK/root/system/build.prop" ] || { echo "No $SYSIMG and no $WORK/root tree - run fix_boot.sh first."; exit 1; }
WIN_TMP="$DL/.colorport_pull"            # adb.exe cannot write into the WSL file system: stage through C:

rsh() { "$ADB" shell "su -c '$1'" | tr -d '\r'; }
# Apps left out of the flashable image when it does not fit (see step 2). All are ColorOS "del-app" apps (the user
# can uninstall them anyway) or China-only services; installable again from an app store where they exist.
# v42: with Pixel Camera built in (~500 MB) system.img no longer fits; these China-only services / stores free ~740 MB.
FLASH_DROP_DEFAULT="my_stock/del-app/Health my_stock/del-app/OPPOStore my_stock/del-app/BrowserVideo my_stock/del-app/KeKeThemeSpace my_stock/del-app/FamilyGuard my_stock/del-app/KeKeUserCenterMember my_stock/del-app/Gamecenter my_stock/del-app/OplusQuickGame"

# ---------------------------------------------------------------- 1. read the vendor side from the phone
if [ "${PULL:-auto}" = 1 ] || [ ! -s "$FW/info.prop" ]; then
  echo "== 1/4 Reading super layout and vendor partitions from the phone"
  "$ADB" wait-for-device
  [ "$(rsh 'id -u')" = 0 ] || { echo "No root over adb (su). Root is needed to read the partitions."; exit 1; }
  SLOT=$(rsh 'getprop ro.boot.slot_suffix'); DEVICE=$(rsh 'getprop ro.product.vendor.device')
  SUPER=$(rsh 'readlink -f /dev/block/by-name/super')
  echo "  device $DEVICE, slot $SLOT, super $SUPER ($(rsh "blockdev --getsize64 $SUPER") bytes)"
  rm -rf "$WIN_TMP"; mkdir -p "$WIN_TMP"; rm -f "$FW"/*.img "$FW"/info.prop
  P=/sdcard/Download/.colorport_pull
  rsh "rm -rf $P; mkdir -p $P; dd if=$SUPER of=$P/super_meta.img bs=1048576 count=1 2>/dev/null"
  "$ADB" pull "$P/super_meta.img" "$(wslpath -w "$WIN_TMP")" >/dev/null
  mv "$WIN_TMP/super_meta.img" "$FW/super_meta.img"
  idx=$([ "$SLOT" = _b ] && echo 1 || echo 0)
  # partitions of the active slot in the phone's metadata, minus the ones ColorOS replaces
  PARTS=$(python3 -I -c "
import sys; sys.path.insert(0, '$REPO/devtools'); import lpsuper
d = lpsuper.parse('$FW/super_meta.img', $idx)
for p in d['parts']:
    n = p[0]
    if n.endswith('$SLOT') and n[:-2] not in ('system', 'system_ext', 'product') and p[3]: print(n[:-2])")
  [ -n "$PARTS" ] || { echo "No vendor partitions found in the phone's super metadata"; exit 1; }
  {
    echo "device=$DEVICE"
    echo "super_size=$(rsh "blockdev --getsize64 $SUPER")"
    echo "vendor_fingerprint=$(rsh 'getprop ro.vendor.build.fingerprint')"
    echo "vendor_parts=$(echo $PARTS)"
    echo "pulled_slot=${SLOT#_}"
  } > "$FW/info.prop"
  for n in $PARTS; do
    m="/dev/block/mapper/$n$SLOT"
    rsh "dd if=$m of=$P/$n.img bs=1048576 2>/dev/null"
    want=$(rsh "sha1sum $P/$n.img" | cut -d' ' -f1)
    "$ADB" pull "$P/$n.img" "$(wslpath -w "$WIN_TMP")" >/dev/null
    mv "$WIN_TMP/$n.img" "$FW/$n.img"
    got=$(sha1sum "$FW/$n.img" | cut -d' ' -f1)
    [ "$got" = "$want" ] || { echo "  $n: copy is damaged (sha1 differs) - run again"; exit 1; }
    echo "size_$n=$(stat -c%s "$FW/$n.img")" >> "$FW/info.prop"; echo "sha1_$n=$got" >> "$FW/info.prop"
    echo "  $n$SLOT: $(( $(stat -c%s "$FW/$n.img") / 1048576 )) MiB"
  done
  rsh "rm -rf $P"; rm -rf "$WIN_TMP"
  # the vendor fstab must be able to mount an EROFS /system (ColorOS is EROFS)
  if ! rsh 'cat /vendor/etc/fstab.*' | grep -qE '^[^#]*[[:space:]]/system[[:space:]]+erofs'; then
    echo "  WARNING: the vendor fstab has no erofs line for /system - the phone may not boot this image."
  fi
else
  echo "== 1/4 Using the vendor partitions read earlier from $FW (PULL=1 reads them again)"
fi
prop() { grep "^$1=" "$FW/info.prop" | head -1 | cut -d= -f2-; }
DEVICE=$(prop device); PARTS=$(prop vendor_parts)
echo "  vendor: $(prop vendor_fingerprint)"

# ---------------------------------------------------------------- 1b. boot side: kernel (SULTAN17), OrangeFox, vbmeta
# Base: boot, init_boot, vendor_boot, vendor_kernel_boot, dtbo, vbmeta of the phone's active slot (read over adb, the
# set that boots this ColorOS: its vendor_boot has the erofs /system line in the first-stage fstab). On top:
#   SULTAN17 kernel (github.com/Ante0/SULTAN17, Nightly): Image.lz4 -> boot, dtb -> vendor_kernel_boot, as its
#     AnyKernel3 zip does. Asset Sultan_17.0.0-<build>_<family>_<SULTAN_VARIANT>.zip, build = cp2a/cp3a from the
#     vendor build id. SULTAN_ZIP=path uses a local zip. Only with SULTAN=1 (or SULTAN_ZIP): by default the zip keeps
#     the phone's kernel. v42 lesson: the cp2a ksu-susfs nightly was an OLDER kernel (6.1.162, Jun 5) than the test
#     phone's Sultan (6.1.177, Sep 26), with a KernelSU build the phone's manager/ksud didn't match -> apps lost root
#     and no module mounted. The script now prints both kernel versions and stops when the download is an
#     older build unless SULTAN_FORCE=1.
#   OrangeFox (github.com/leegarchat/twrp_device_google_pixels) into vendor_boot's recovery fragment with its own
#     builder (bin/linux/install-linux-x86_64 install --file, + bin/modules/<device>.lgz touch drivers).
#     OFOX_TAG / OFOX_ZIP=path choose the release, OFOX=0 keeps the phone's vendor_boot.
#   vbmeta: verification flags off (byte 123 = 3).
# BOOTSIDE=0 leaves the boot side out of the zip (old behaviour: super only, vendor must match the phone).
BS="$FW/bootside"; SRC="$FW/src"; BOOTPARTS="boot init_boot vendor_boot vendor_kernel_boot dtbo vbmeta"
# Firmware of the active slot (what a Pixel OTA / "fastboot flash bootloader + radio" writes): the bootloader parts and
# the modem. Not dram_train (this phone's own DRAM training data) or dpm (not slot-updated). FIRMWARE=0 leaves it out.
FWPARTS="abl bl1 bl2 bl31 gcf gsa gsa_bl1 ldfw pbl tzsw modem"
SULTAN_VARIANT="${SULTAN_VARIANT:-ksu-susfs}"     # ksu-susfs | ksu-next-susfs | ksu-susfs-vpnhide | ksu-next-susfs-vpnhide
OFOX_TAG="${OFOX_TAG:-OrangeFox-R12.0-16_beta_3_3-aio}"   # v44: beta 3 patch 3 (erofs /system mounts in recovery)
BOOTIMGS=""
fetch() { # <repo> <tag> <asset> -> path of the cached download
  local f="$SRC/$3"; mkdir -p "$SRC"
  if [ ! -s "$f" ]; then
    echo "  downloading $3" >&2
    curl -fL --retry 3 -o "$f.part" "https://github.com/$1/releases/download/$2/$3" >&2 && mv "$f.part" "$f" \
      || { rm -f "$f.part"; echo "  download failed: $1 $2 $3" >&2; return 1; }
  fi
  echo "$f"
}
if [ "${BOOTSIDE:-1}" != 0 ]; then
  echo "== 1b/4 Boot side: kernel, OrangeFox, vbmeta"
  if [ "${PULL:-auto}" = 1 ] || [ ! -s "$BS/bootside.prop" ]; then
    "$ADB" wait-for-device
    [ "$(rsh 'id -u')" = 0 ] || { echo "No root over adb (su). Root is needed to read the boot partitions."; exit 1; }
    SLOT=$(rsh 'getprop ro.boot.slot_suffix'); rm -rf "$BS" "$WIN_TMP"; mkdir -p "$BS" "$WIN_TMP"
    P=/sdcard/Download/.colorport_boot; rsh "rm -rf $P; mkdir -p $P"
    for n in $BOOTPARTS; do
      rsh "dd if=/dev/block/by-name/$n$SLOT of=$P/$n.img bs=1048576 2>/dev/null"
      want=$(rsh "sha1sum $P/$n.img" | cut -d' ' -f1)
      "$ADB" pull "$P/$n.img" "$(wslpath -w "$WIN_TMP")" >/dev/null; mv "$WIN_TMP/$n.img" "$BS/$n.img"
      [ "$(sha1sum "$BS/$n.img" | cut -d' ' -f1)" = "$want" ] || { echo "  $n: copy is damaged - run again"; exit 1; }
    done
    rsh "rm -rf $P"; rm -rf "$WIN_TMP"
    rm -rf "$BS/fw"
    { echo "bootloader=$(rsh 'getprop ro.bootloader')"; echo "baseband=$(rsh 'getprop gsm.version.baseband' | cut -d, -f1)"
      echo "kernel=$(rsh 'uname -r')"; } > "$BS/bootside.prop"
  fi
  bprop() { grep "^$1=" "$BS/bootside.prop" | head -1 | cut -d= -f2-; }
  # the firmware that goes with the vendor: read from the same slot, with the bootloader version it belongs to
  # (abl carries it as text). A zip built on an older pull without firmware fetches it now (phone needed).
  if [ "${FIRMWARE:-1}" != 0 ] && [ ! -s "$BS/fw/firmware.prop" ]; then
    "$ADB" wait-for-device
    [ "$(rsh 'id -u')" = 0 ] || { echo "No root over adb (su). Root is needed to read the firmware partitions."; exit 1; }
    SLOT=$(rsh 'getprop ro.boot.slot_suffix'); FBL=$(rsh 'getprop ro.bootloader')
    [ "$FBL" = "$(bprop bootloader)" ] || { echo "  the phone's bootloader is now $FBL, the boot images were read on $(bprop bootloader): run with PULL=1"; exit 1; }
    rm -rf "$BS/fw" "$WIN_TMP"; mkdir -p "$BS/fw" "$WIN_TMP"
    P=/sdcard/Download/.colorport_fw; rsh "rm -rf $P; mkdir -p $P"
    for n in $FWPARTS; do
      rsh "[ -b /dev/block/by-name/$n$SLOT ]" || { echo "  firmware: no $n$SLOT on the phone"; exit 1; }
      rsh "dd if=/dev/block/by-name/$n$SLOT of=$P/$n.img bs=1048576 2>/dev/null"
      want=$(rsh "sha1sum $P/$n.img" | cut -d' ' -f1)
      "$ADB" pull "$P/$n.img" "$(wslpath -w "$WIN_TMP")" >/dev/null; mv "$WIN_TMP/$n.img" "$BS/fw/$n.img"
      [ "$(sha1sum "$BS/fw/$n.img" | cut -d' ' -f1)" = "$want" ] || { echo "  $n: copy is damaged - run again"; exit 1; }
    done
    rsh "rm -rf $P"; rm -rf "$WIN_TMP"
    LC_ALL=C grep -aqF "$FBL" "$BS/fw/abl.img" || { echo "  firmware: abl$SLOT does not carry $FBL - not used"; rm -rf "$BS/fw"; exit 1; }
    { echo "fw_bootloader=$FBL"; echo "fw_parts=$FWPARTS"; } > "$BS/fw/firmware.prop"
  fi
  FWIMGS=""
  if [ "${FIRMWARE:-1}" != 0 ]; then
    for n in $FWPARTS; do FWIMGS="$FWIMGS fw:$n=$BS/fw/$n.img"; done
    echo "  firmware: bootloader $(grep -m1 '^fw_bootloader=' "$BS/fw/firmware.prop" | cut -d= -f2-) + modem ($(du -cm "$BS"/fw/*.img | tail -1 | cut -f1) MiB), written only over an older bootloader"
  fi
  echo "  base: the phone's boot partitions (kernel $(bprop kernel), bootloader $(bprop bootloader))"
  OUTB="$FW/boot_out"; rm -rf "$OUTB"; mkdir -p "$OUTB"
  for n in $BOOTPARTS; do cp "$BS/$n.img" "$OUTB/$n.img"; done
  BI="python3 -I $REPO/devtools/bootimg.py"
  if [ "${SULTAN:-0}" = 1 ] || [ -n "${SULTAN_ZIP:-}" ]; then
    if [ -n "${SULTAN_ZIP:-}" ]; then SZ="$SULTAN_ZIP"
    else
      case "$DEVICE" in shiba|husky) fam=zuma;; panther|cheetah|lynx|felix|tangorpro) fam=gs201;;
        tokay|caiman|komodo|comet) fam=zumapro;; *) echo "  no SULTAN17 build for $DEVICE"; exit 1;; esac
      bid=$(prop vendor_fingerprint | cut -d/ -f4 | cut -c1-4 | tr 'A-Z' 'a-z')
      SZ=$(fetch Ante0/SULTAN17 Nightly "Sultan_17.0.0-${bid}_${fam}_${SULTAN_VARIANT}.zip")
    fi
    X="$SRC/x_sultan"; rm -rf "$X"; mkdir -p "$X"; unzip -oq "$SZ" Image.lz4 dtb -d "$X"
    # compare with the phone's kernel: a different KernelSU build loses the manager (root) and all modules
    kver() { strings -n 20 "$1" | grep -m1 -oE 'Linux version [^ ]+ .* #1 SMP PREEMPT [A-Za-z]{3} [A-Za-z]{3} +[0-9]+ [0-9:]+ [A-Z]+ [0-9]{4}'; }
    lz4 -dcf "$X/Image.lz4" > "$X/Image" 2>/dev/null || true
    NEWK=$(kver "$X/Image" || true)
    python3 -I -c "import struct,sys; b=open(sys.argv[1],'rb').read(); n,=struct.unpack_from('<I',b,8); open(sys.argv[2],'wb').write(b[4096:4096+n])" "$BS/boot.img" "$X/old.lz4"
    lz4 -dcf "$X/old.lz4" > "$X/old" 2>/dev/null || cp "$X/old.lz4" "$X/old"
    OLDK=$(kver "$X/old" || true)
    echo "  phone's kernel:   ${OLDK:-unknown}"; echo "  SULTAN17 kernel: ${NEWK:-unknown}"
    kdate() { date -d "$(echo "$1" | grep -oE '[A-Za-z]{3} [A-Za-z]{3} +[0-9]+ [0-9:]+ [A-Z]+ [0-9]{4}$')" +%s 2>/dev/null || echo 0; }
    if [ "${SULTAN_FORCE:-0}" != 1 ] && [ "$(kdate "$NEWK")" -lt "$(kdate "$OLDK")" ]; then
      echo "  STOP: the SULTAN17 kernel is older than the phone's. Its KernelSU may not match the phone's manager"
      echo "  (root and modules lost). Use SULTAN=0 (keep the phone's kernel), or SULTAN_FORCE=1 if you are sure."; exit 1
    fi
    $BI kernel "$BS/boot.img" "$X/Image.lz4" "$OUTB/boot.img"
    $BI dtb "$BS/vendor_kernel_boot.img" "$X/dtb" "$OUTB/vendor_kernel_boot.img"
    KDESC="SULTAN17 $(basename "$SZ" .zip)"
  else KDESC="kernel from the phone ($(bprop kernel))"; fi
  if [ "${OFOX:-1}" != 0 ]; then
    OZ="${OFOX_ZIP:-$(fetch leegarchat/twrp_device_google_pixels "$OFOX_TAG" "$OFOX_TAG-minimal.zip")}"
    X="$SRC/x_ofox"; rm -rf "$X"; mkdir -p "$X"; unzip -oq "$OZ" -d "$X"
    PAY=$(grep -m1 '^RECOVERY_IMG=' "$X/export.txt" | cut -d= -f2- | tr -d '\r"')
    chmod +x "$X/bin/linux/install-linux-x86_64"
    inj=(); [ -f "$X/bin/modules/$DEVICE.lgz" ] && inj=(--inject-lgz "$X/bin/modules/$DEVICE.lgz")
    (cd "$OUTB" && "$X/bin/linux/install-linux-x86_64" install --file -i "$BS/vendor_boot.img" -c "$X/$PAY" \
       -o "$OUTB/vendor_boot.ofox.img" --log "$OUTB/ofox_install.log" --device "$DEVICE" "${inj[@]}" \
       --partition-size "$(stat -c%s "$BS/vendor_boot.img")" --min-free-mb 10 > "$OUTB/ofox_console.log" 2>&1) \
      || { tail -20 "$OUTB/ofox_console.log"; echo "  OrangeFox rebuild of vendor_boot failed"; exit 1; }
    mv "$OUTB/vendor_boot.ofox.img" "$OUTB/vendor_boot.img"
    truncate -s "$(stat -c%s "$BS/vendor_boot.img")" "$OUTB/vendor_boot.img"     # zero-filled to the partition size
    FDESC="OrangeFox ${PAY%.ramdisk.lz4}"
  else FDESC="recovery from the phone's vendor_boot"; fi
  # ColorOS's system is EROFS: the first-stage fstab must have an erofs /system line, and OrangeFox's recovery.fstab /
  # twrp.flags must know it too, or the recovery can't mount System ("No OS installed"). Exit 2 = all already there.
  rc=0; python3 -I "$REPO/devtools/patch_vendor_boot.py" "$OUTB/vendor_boot.img" "$OUTB/vendor_boot.fstab.img" \
    > "$OUTB/fstab_patch.log" 2>&1 || rc=$?
  case "$rc" in
    0) mv "$OUTB/vendor_boot.fstab.img" "$OUTB/vendor_boot.img"
       echo "  vendor_boot: /system set to erofs in $(grep -c -E ': (added|set):' "$OUTB/fstab_patch.log") fstab/twrp.flags files (first stage + recovery)";;
    2) grep -q "already has an erofs" "$OUTB/fstab_patch.log" && echo "  vendor_boot: erofs /system line present" \
         || { cat "$OUTB/fstab_patch.log"; echo "  vendor_boot has no /system fstab line to patch"; exit 1; };;
    *) cat "$OUTB/fstab_patch.log"; echo "  vendor_boot fstab patch failed"; exit 1;;
  esac
  printf '\003' | dd of="$OUTB/vbmeta.img" bs=1 seek=123 count=1 conv=notrunc status=none
  echo "  $KDESC; $FDESC"
  for n in $BOOTPARTS; do BOOTIMGS="$BOOTIMGS boot:$n=$OUTB/$n.img"; done
  { echo "bootside=1"; cat "$BS/bootside.prop"; echo "kernel_zip=$KDESC"; echo "recovery=$FDESC"
    if [ -n "$FWIMGS" ]; then cat "$BS/fw/firmware.prop"; fi; } > "$FW/bootside.out.prop"
  BOOTIMGS="$BOOTIMGS $FWIMGS"
else
  rm -f "$FW/bootside.out.prop"
fi

# ---------------------------------------------------------------- 2. make system fit, super metadata for slot a and b
echo "== 2/4 Fitting ColorOS into super and building the super metadata"
MIB=1048576; SUPER_SIZE=$(prop super_size)
room=$(( SUPER_SIZE - MIB - MIB ))                  # metadata region + 1 MiB of alignment slack
for n in $PARTS; do room=$(( room - ( $(stat -c%s "$FW/$n.img") + MIB - 1 ) / MIB * MIB )); done
if [ -f "$SYSIMG" ]; then echo "  room for system: $((room / MIB)) MiB; system.img: $(( $(stat -c%s "$SYSIMG") / MIB )) MiB"
else echo "  room for system: $((room / MIB)) MiB; no system.img - packing the system from $WORK/root"; fi
if [ ! -f "$SYSIMG" ] || [ "$(stat -c%s "$SYSIMG")" -gt "$room" ] || [ -n "${FLASH_DROP+x}" ]; then
  # The DSU image (lz4hc, 4 KiB clusters) is too big for super (Pixel 8: 8136 MiB for everything). Pack the same
  # tree again: lz4hc level 12 with 64 KiB physical clusters (big pcluster: kernel 5.13+, readable by the Pixel 8's
  # 5.15 kernel; no ztailpacking/fragments/lzma, which need newer kernels or extra config), and leave out the apps
  # in FLASH_DROP (paths in the tree; removable ColorOS apps, most of them China-only services).
  FLASH_DROP="${FLASH_DROP-$FLASH_DROP_DEFAULT}"
  FIT="$WORK/system_super.img"
  ex=""; dropped=0
  for a in $FLASH_DROP; do
    [ -e "$WORK/root/$a" ] || continue
    ex="$ex --exclude-path=$a"; dropped=$((dropped + 1))
  done
  echo "  repacking system for super: lz4hc level 12, 64 KiB clusters, $dropped apps left out (sudo)"
  if [ "$(sudo getfattr -n security.selinux --only-values "$WORK/root/system/bin/init" 2>/dev/null)" != "" ]; then
    sudo mkfs.erofs --quiet -zlz4hc,level=12 -C65536 $ex "$FIT.tmp" "$WORK/root"
  else
    sudo mkfs.erofs --quiet -zlz4hc,level=12 -C65536 $ex --file-contexts="$WORK/file_contexts" --mount-point=/ "$FIT.tmp" "$WORK/root"
  fi
  sudo chown "$USER" "$FIT.tmp"; mv "$FIT.tmp" "$FIT"; SYSIMG="$FIT"
  echo "  system_super.img: $(( $(stat -c%s "$SYSIMG") / MIB )) MiB"
fi
# system first, as in a stock Pixel's super: OrangeFox maps the super partitions in metadata order
# (fs_mgr CreateLogicalPartitions) and stops at the first error. In recovery vendor_a is already mapped (for the touch
# modules) -> "DM_DEV_CREATE failed for [vendor_a]: Device or resource busy" -> with system last it was never mapped
# -> OrangeFox: "No OS installed" (and System not mountable), though Android boots fine.
specs="system=$SYSIMG"; for n in $PARTS; do specs="$specs $n=$FW/$n.img"; done
if ! $LP make "$FW/super_meta.img" a "$FW/meta_a.img" $specs > "$FW/make_a.log" 2>&1; then
  cat "$FW/make_a.log"
  echo
  echo "ColorOS still does not fit into this phone's super partition. Leave out more apps, e.g.:"
  echo "  FLASH_DROP=\"\$FLASH_DROP_DEFAULT my_stock/del-app/Health my_stock/del-app/OppoNote2\" bash $0"
  exit 1
fi
cat "$FW/make_a.log"
$LP make "$FW/super_meta.img" b "$FW/meta_b.img" $specs > "$FW/make_b.log"
diff <(cut -d' ' -f2- "$FW/meta_a.img.layout") <(cut -d' ' -f2- "$FW/meta_b.img.layout") >/dev/null \
  || { echo "slot a and b layouts differ"; exit 1; }

# ---------------------------------------------------------------- 3. zip
OUT="${OUT:-$DL/ColorOS-port-$DEVICE-$VERSION-flashable.zip}"
echo "== 3/4 Writing $(wslpath -w "$OUT" 2>/dev/null || echo "$OUT")"
{ echo "version=$VERSION"; echo "built=$(date '+%Y-%m-%d %H:%M')"; cat "$FW/info.prop"; cat "$FW/bootside.out.prop" 2>/dev/null || true; } > "$FW/colorport.prop"
VFP=$(prop vendor_fingerprint); VBUILD=$(echo "$VFP" | cut -d/ -f4)
BL=$(grep -m1 '^bootloader=' "$FW/bootside.out.prop" 2>/dev/null | cut -d= -f2-)
if [ -f "$FW/bootside.out.prop" ]; then
  R_WHAT="  The whole super partition of the active slot: ColorOS 17 (system) plus the Pixel vendor, vendor_dlkm and
  system_dlkm, and the boot partitions of that slot:
    boot, vendor_kernel_boot  $(grep -m1 '^kernel_zip=' "$FW/bootside.out.prop" | cut -d= -f2-) (KernelSU root)
    vendor_boot               $(grep -m1 '^recovery=' "$FW/bootside.out.prop" | cut -d= -f2-) recovery, erofs /system fstab
    init_boot, dtbo           Pixel $VBUILD
    vbmeta                    Pixel $VBUILD, AVB verification turned off"
  R_NEED="  2. Any Android build and any bootloader version work: the zip brings its own kernel, vendor, recovery
     and vbmeta as one set, plus the firmware made for that vendor (bootloader $BL and its modem,
     Pixel $VBUILD). The installer compares your bootloader with it:
       older (e.g. Android 15 or 16): the zip's bootloader + modem are written too, as an OTA update does;
       the same or newer: your firmware is kept (a bootloader is never downgraded - that can brick a Pixel).
     After a firmware update your phone cannot go back to an older bootloader than $BL.
  3. A custom recovery that can flash zips, for the first install: e.g. OrangeFox for Pixel
     (github.com/leegarchat/twrp_device_google_pixels/releases). The zip installs OrangeFox itself afterwards."
else
  R_WHAT="  The whole super partition of the active slot: ColorOS 17 (system) plus the Pixel vendor, vendor_dlkm and
  system_dlkm it was built against. boot, init_boot, vendor_boot and dtbo are NOT touched."
  R_NEED="  2. The phone must be on this exact stock Pixel build (its boot / vendor_boot images are kept):
       $VBUILD   ($VFP)
     The installer compares the phone's vendor partitions with the ones in this zip and stops on a mismatch.
  3. A custom recovery that can flash zips (OrangeFox or TWRP for $DEVICE), whose vendor_boot has an erofs
     /system line in the first-stage fstab."
fi
cat > "$FW/README.txt" <<EOR
ColorOS 17 (OPPO Find X9) port for the Google Pixel - $VERSION, all-in-one flashable zip
Device: $DEVICE only.   Built: $(date '+%Y-%m-%d')

What it installs
$R_WHAT
  Includes the Dynamic Island fit for the Pixel hole by teozazaa (SystemUIPlugin capsule size, hole width and
  padding; hole position $(grep -m1 'SCREENHOLE:-' "$REPO/fix_boot.sh" | sed 's/.*SCREENHOLE:-\([^}]*\)}.*/\1/')).
  Google Play: the full Play Store is built in (ColorOS's Chinese build ships only a stub); Google Play
  Services come with ColorOS. ColorOS switches Google apps off with a Chinese SIM and on with any other.
  Keyboard: Gboard is built in and is the default; ColorOS's OPPO Keyboard, Sogou and Baidu keyboards are left out
  (OPPO's Secure Keyboard for password fields stays).
  Pixel Camera (Google Camera) is built in next to OPPO Camera. To make room, these China-only ColorOS apps
  are left out: Health, OPPO Store, Browser Video, Theme Store, Family Guard, member center, Game Center,
  Quick Games.

Before flashing
  1. Unlocked bootloader.
$R_NEED
  4. Back up your data: the phone must be formatted.

Flashing
  1. In the recovery: Install > this zip   (or Advanced > ADB Sideload, then on the PC: adb sideload <this zip>)
  2. Wipe > Format Data > type yes
  3. Reboot > System. The first boot takes a few minutes.
  4. Root (if the zip carries the kernel): install the KernelSU manager app (github.com/tiann/KernelSU releases;
     KernelSU-Next manager for a ksu-next kernel).

Going back
  Flash the stock factory image (with wipe).

Known limits
  Experimental port: SELinux is permissive; see CHANGELOG.md in github.com/3kierz/coloros_tensor for what works.

Credits
  ColorOS port: 3kierz.   Dynamic Island patch and thermal polling tweak: teozazaa
  (Pixel 8 ColorOS 17 Native Engine, Tensor G3 Thermal Tweak).
  Kernel: SULTAN17 by Ante0 (github.com/Ante0/SULTAN17, source there; Sultan kernel by kerneltoast).
  Recovery: OrangeFox for Pixel by leegarchat and the OrangeFox Pixel group.
  ColorOS is (c) OPPO; Pixel vendor and firmware images are (c) Google.
EOR
python3 -I "$REPO/devtools/flashzip.py" "$OUT" "$REPO/patches/flash_update-binary.sh" "$FW/colorport.prop" \
  "$FW/meta_a.img" "$FW/meta_b.img" "$FW/meta_a.img.layout" "README.txt=$FW/README.txt" $BOOTIMGS
python3 -I - "$OUT" <<'PY'
import sys, zipfile
z = zipfile.ZipFile(sys.argv[1]); bad = z.testzip() if len(sys.argv) > 2 else None
names = z.namelist(); assert "META-INF/com/google/android/update-binary" in names
print("  zip entries: " + ", ".join(names))
PY

# ---------------------------------------------------------------- 4. optional raw super.img
if [ "${SUPER_IMG:-0}" = 1 ]; then
  slot=$(prop pulled_slot); S="${OUT%.zip}-super_$slot.img"
  echo "== 4/4 Raw super image for slot $slot: $S"
  rm -f "$S"; truncate -s "$(prop super_size)" "$S"
  dd if="$FW/meta_$slot.img" of="$S" conv=notrunc status=none
  while read -r name off size img; do
    [ "$size" -gt 0 ] && dd if="$img" of="$S" bs=1M seek=$((off / 1048576)) conv=notrunc,sparse status=none
  done < "$FW/meta_$slot.img.layout"
  echo "  fastboot flash super \"$(wslpath -w "$S")\"   then   fastboot --disable-verity --disable-verification flash vbmeta vbmeta.img"
  echo "  (only for slot $slot: the metadata names the ${slot} partitions)"
else
  echo "== 4/4 (SUPER_IMG=1 also writes a raw super.img for fastboot)"
fi
echo
echo "Install: OrangeFox > Install > the zip (or Advanced > ADB Sideload, then: adb sideload \"$(wslpath -w "$OUT" 2>/dev/null || echo "$OUT")\")"
echo "         then Wipe > Format Data > yes, Reboot > System."
