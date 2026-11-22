#!/usr/bin/env bash
# make_module.sh - KernelSU test module with every file fix_boot.sh changed since the last full image.
#   (called by fix_boot.sh with MODULE=1; can also be run on its own after fix_boot.sh)
# fix_boot.sh records a manifest of /system (path, size, mtime, link target) whenever it builds system.img.
# This script compares the tree with that manifest and packs the differences into a KernelSU module:
#   changed/new files -> copied, files gone (e.g. stale oat moved out) -> whiteouts created at install time.
# Limits (these still need a full image): SELinux policy, init .rc files (init reads them before modules mount),
# /my_product (not a KernelSU overlay partition), anything outside /system.
# First time with an image built before v30:  bash make_module.sh --baseline   (no fix_boot.sh run since it)
# Output: Downloads\ColorOS-port-test-module-<version>.zip  -> install in KernelSU Manager, reboot.
set -euo pipefail
WORK="$HOME/coloros-port"; ROOT="$WORK/root"; SYS="$ROOT/system"
DL="/mnt/c/Users/Asus/Downloads"; VERSION="${VERSION:-dev}"
MAN="$WORK/image_manifest.txt"
# scan: one line per file/link under /system: path, size, link target, and an md5 for files up to 4 MB
# (fix_boot.sh rewrites many small files with the same content each run) or the mtime for larger ones.
scan() {
  sudo find "$SYS" -xdev \( -type f -o -type l \) -printf '%P\t%s\t%T@\t%l\t%y\n' | sudo python3 -I -c '
import hashlib, sys
root = sys.argv[1]
for line in sys.stdin:
    p, size, mt, link, kind = line.rstrip("\n").split("\t")
    key = mt
    if kind == "f" and int(size) <= 4 << 20:
        with open(root + "/" + p, "rb") as f: key = "md5:" + hashlib.md5(f.read()).hexdigest()
    print("%s\t%s\t%s\t%s" % (p, size, link, key))' "$SYS" | LC_ALL=C sort
}
[ "${1:-}" = --scan ] && { scan; exit 0; }
if [ "${1:-}" = --baseline ]; then
  # Record the manifest now, for an image that was built (and flashed) before fix_boot.sh recorded one.
  # Only valid if fix_boot.sh has not run since that image was built.
  newer=$(sudo find "$SYS" -xdev -newer "$WORK/system.img" \( -type f -o -type l \) 2>/dev/null | wc -l)
  [ "$newer" = 0 ] || { echo "$newer files changed after system.img was built - the tree no longer matches the flashed image. Build a full image instead."; exit 1; }
  scan > "$MAN"
  echo "Baseline manifest recorded from the tree of $(date -r "$WORK/system.img" '+%m-%d %H:%M'): $(wc -l < "$MAN") files"; exit 0
fi
[ -f "$MAN" ] || { echo "No $MAN - build and flash one full image with fix_boot.sh first (it records the manifest)."; exit 1; }
M="$WORK/module_build"; sudo rm -rf "$M"; mkdir -p "$M/system"
CUR="$WORK/module_current.txt"
if grep -q $'\tmd5:' "$MAN"; then scan > "$CUR"
else   # manifest from before content hashes (v30 first baseline): compare size + mtime
  sudo find "$SYS" -xdev \( -type f -o -type l \) -printf '%P\t%s\t%T@\t%l\n' | LC_ALL=C sort > "$CUR"; fi
LC_ALL=C sort "$MAN" > "$WORK/module_base.txt"
# changed or new
LC_ALL=C comm -13 "$WORK/module_base.txt" "$CUR" | cut -f1 > "$WORK/module_changed.txt"
# gone: path in the base, absent now
LC_ALL=C comm -23 <(cut -f1 "$WORK/module_base.txt" | LC_ALL=C sort -u) <(cut -f1 "$CUR" | LC_ALL=C sort -u) > "$M/whiteouts.txt"
n=0
while IFS= read -r p; do
  [ -n "$p" ] || continue
  mkdir -p "$M/system/$(dirname "$p")"
  sudo cp -P --preserve=mode "$SYS/$p" "$M/system/$p"; n=$((n+1))
done < "$WORK/module_changed.txt"
sudo chown -R "$USER" "$M"
# v42: a NEW file in a bin/ or etc/init/ directory makes post-fs-data.sh merge that whole directory from /data and
# bind it over /system during boot. With /system/bin merged (the stability HAL binary), Pixel's insmod_sh_shiba
# (init.shiba.rc, early-boot) exited 1 -> vendor.all.modules.ready never set -> no vibrator HAL -> system_server
# waited forever in VibratorManagerService (stuck boot animation). New files there are kept out of the mount:
# bin/ ones go to $MODDIR/unmounted/ (service.sh runs them from there), etc/init/ ones are useless in a module anyway.
: > "$M/unmounted.txt"
while IFS= read -r p; do
  case "$p" in bin/*|*/bin/*|etc/init/*|*/etc/init/*) ;; *) continue;; esac
  grep -q "^$(printf '%s' "$p" | sed 's/[][\.*^$]/\\&/g')"$'\t' "$WORK/module_base.txt" && continue   # replaces an existing file: plain bind, no merge
  mkdir -p "$M/unmounted/$(dirname "$p")"; mv "$M/system/$p" "$M/unmounted/$p"; echo "$p" >> "$M/unmounted.txt"; n=$((n-1))
done < "$WORK/module_changed.txt"
find "$M/system" -type d -empty -delete 2>/dev/null || true
w=$(grep -c . "$M/whiteouts.txt" || true)
myp=$(sudo find "$ROOT/my_product" -xdev -newer "$MAN" -type f 2>/dev/null | wc -l)
cat > "$M/module.prop" <<EOP
id=colorport_dev
name=ColorOS port test files ($VERSION)
version=$VERSION
versionCode=$(date +%s)
author=coloros_tensor
description=Files changed since the flashed image: $n changed/new, $w removed. Remove after flashing a new full image.
EOP
cat > "$M/customize.sh" <<'EOP'
# KernelSU: permissions (post-fs-data.sh mounts the files and applies whiteouts.txt itself)
set_perm_recursive "$MODPATH/system" 0 0 0755 0644
set_perm "$MODPATH/post-fs-data.sh" 0 0 0755
[ -f "$MODPATH/service.sh" ] && set_perm "$MODPATH/service.sh" 0 0 0755
[ -d "$MODPATH/unmounted/bin" ] && set_perm_recursive "$MODPATH/unmounted/bin" 0 2000 0755 0755
for d in system/bin system/system_ext/bin system/product/bin; do [ -d "$MODPATH/$d" ] && set_perm_recursive "$MODPATH/$d" 0 2000 0755 0755; done
ui_print "- $(grep -c . "$MODPATH/whiteouts.txt") removed paths, files: $(find "$MODPATH/system" -type f | wc -l)"
EOP
# KernelSU Next 3.x mounts nothing by itself (that is left to a separate "metamodule"), so the module mounts
# its own files; skip_mount keeps a metamodule from mounting them a second time.
touch "$M/skip_mount"
cat > "$M/post-fs-data.sh" <<'EOP'
#!/system/bin/sh
# ColorOS port test module: bind its files over /system (runs before zygote).
#  - a file that exists in /system: bind-mounted over it
#  - a directory that gains or loses files: merged copy in /data/adb/colorport_merge, bind-mounted over it
MODDIR=${0%/*}; SRC=$MODDIR/system; MERGE=/data/adb/colorport_merge; LOG=$MODDIR/mount.log
exec > $LOG 2>&1
echo "$(date) colorport_dev mounting"
rm -rf $MERGE; mkdir -p $MERGE
# directories that need merging: parents of new files and of whiteouts
{ (cd $SRC && find . -type f) | while read -r f; do r=${f#./}; [ -e "/system/$r" ] || dirname "$r"; done
  while read -r w; do [ -n "$w" ] && dirname "$w"; done < $MODDIR/whiteouts.txt; } | sort -u > $MODDIR/merge_dirs.txt
while read -r d; do
  [ -n "$d" ] || continue
  if [ ! -d "/system/$d" ]; then echo "skip $d (no such directory in /system)"; continue; fi
  ctx=$(ls -Zd "/system/$d" | awk '{print $1}')
  mkdir -p "$MERGE/$d"; cp -a "/system/$d/." "$MERGE/$d/"
  while read -r w; do case "$w" in "$d"/*) rm -rf "$MERGE/$w"; echo "removed $w";; esac; done < $MODDIR/whiteouts.txt
  [ -d "$SRC/$d" ] && cp -a "$SRC/$d/." "$MERGE/$d/"
  chcon -R "$ctx" "$MERGE/$d"
  for f in $(cd "/system/$d" && ls -A); do       # keep per-file labels of the originals
    [ -e "$MERGE/$d/$f" ] && chcon "$(ls -Zd "/system/$d/$f" | awk '{print $1}')" "$MERGE/$d/$f" 2>/dev/null
  done
  mount --bind "$MERGE/$d" "/system/$d" && echo "merged $d ($ctx)"
done < $MODDIR/merge_dirs.txt
(cd $SRC && find . -type f) | while read -r f; do
  r=${f#./}; d=$(dirname "$r")
  grep -qx "$d" $MODDIR/merge_dirs.txt && continue
  case "$d" in */*) p=$d; while [ "$p" != . ] && [ -n "$p" ]; do grep -qx "$p" $MODDIR/merge_dirs.txt && continue 2; p=$(dirname "$p"); done;; esac
  if [ -e "/system/$r" ]; then
    chcon "$(ls -Z "/system/$r" | awk '{print $1}')" "$SRC/$r" 2>/dev/null
    mount --bind "$SRC/$r" "/system/$r" && echo "bound $r"
  fi
done
echo "done"
EOP
# v42: init reads .rc files before the module mounts, so a service added by fix_boot.sh never starts from a test
# module. service.sh (KernelSU late_start, as root) starts the ones it can by hand. Not the same as a full image:
# the service runs in KernelSU's su domain (permissive builds only), starts later than 'class hal', and
# servicemanager may have loaded the VINTF manifests before post-fs-data merged the new fragment in - then
# addService fails with "not declared in VINTF". service.log says which happened.
if [ -f "$M/unmounted/bin/colorport-stability-service" ]; then
cat > "$M/service.sh" <<'EOP'
#!/system/bin/sh
MODDIR=${0%/*}; LOG=$MODDIR/service.log
exec > $LOG 2>&1
echo "$(date) colorport_dev service.sh"
until [ "$(getprop sys.boot_completed)" = 1 ]; do sleep 2; done
BIN=$MODDIR/unmounted/bin/colorport-stability-service
NAME=vendor.oplus.hardware.stability.oplus_project.IOplusProject/default
if [ ! -x $BIN ]; then echo "stability: $BIN missing"; exit 0; fi
if service check $NAME | grep -q ': found'; then echo "stability: already registered"; exit 0; fi
# run as system (uid 1000) like the image's colorport_stability.rc. /data/adb is root-only (0700), so system
# can't exec it from the module folder -> copy to /dev (tmpfs, gone at reboot). KernelSU's su takes a user/uid.
mkdir -p /dev/colorport && cp $BIN /dev/colorport/ && chmod 0755 /dev/colorport /dev/colorport/${BIN##*/} \
  && chcon u:object_r:system_file:s0 /dev/colorport/${BIN##*/} && BIN=/dev/colorport/${BIN##*/}
for u in system 1000; do
  su $u -c "nohup $BIN </dev/null >/dev/null 2>&1 &" && break
done
sleep 3
ps -A -o user,pid,label,args | grep '[c]olorport-stab' || { echo "stability: as system failed, starting as root"; nohup $BIN </dev/null >/dev/null 2>&1 & sleep 3; ps -A -o user,pid,label,args | grep '[c]olorport-stab'; }
service check $NAME
logcat -d -b all | grep -iE 'oplus_project|IOplusProject' | tail -20
echo "done"
EOP
fi
cat > "$M/uninstall.sh" <<'EOP'
rm -rf /data/adb/colorport_merge
EOP
OUT="$DL/ColorOS-port-test-module-$VERSION.zip"; rm -f "$OUT"
python3 -I - "$M" "$OUT" <<'PY'
import os, stat, sys, zipfile
src, out = sys.argv[1], sys.argv[2]
with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED, compresslevel=6) as z:
    for d, dirs, files in os.walk(src):
        dirs.sort()
        for f in sorted(files):
            p = os.path.join(d, f); a = os.path.relpath(p, src); st = os.lstat(p)
            zi = zipfile.ZipInfo(a); zi.create_system = 3; zi.external_attr = (st.st_mode & 0xFFFF) << 16
            if stat.S_ISLNK(st.st_mode): z.writestr(zi, os.readlink(p))
            else:
                zi.compress_type = zipfile.ZIP_DEFLATED
                with open(p, "rb") as fh: z.writestr(zi, fh.read())
PY
echo "Module: $(wslpath -w "$OUT")  ($n changed/new files, $w removed, $(du -h "$OUT" | cut -f1))"
[ "$myp" -gt 0 ] && echo "  WARNING: $myp files under /my_product changed - a module cannot overlay /my_product (needs a full image)"
grep -E '^etc/init/|/etc/init/' "$WORK/module_changed.txt" | grep -v 'colorport_stability.rc' | sed 's/^/  NOTE: init file needs a full image: /' || true
grep -vE 'etc/init/|colorport-stability-service$' "$M/unmounted.txt" | sed 's/^/  NOTE: new binary not mounted (would merge a bin directory), needs a full image: /' || true
[ -f "$M/service.sh" ] && echo "  stability HAL: started by the module's service.sh after boot (result: /data/adb/modules/colorport_dev/service.log)"
grep -E 'etc/selinux/' "$WORK/module_changed.txt" | head -3 | sed 's/^/  NOTE: SELinux policy needs a full image: /' || true
