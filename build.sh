#!/usr/bin/env bash
# ColorOS (OPPO Find X9 CN, PLJ110_17.0.0.101 CN01) -> GSI-style system.img for Pixel 8 (DSU)
# Run inside WSL Ubuntu:  bash /mnt/c/Users/Asus/Downloads/coloros-port/build.sh
# Optional: FS=ext4 bash .../build.sh   (default FS=erofs)
set -euo pipefail

FW_ZIP="/mnt/c/Users/Asus/Downloads/4a82e5e608484b37b48ea2a599962639.zip"
OUT_WIN="/mnt/c/Users/Asus/Downloads/coloros-port/out"
WORK="$HOME/coloros-port"          # Linux filesystem: keeps symlinks, owners, SELinux xattrs
FS="${FS:-erofs}"
LOG="$WORK/build.log"

mkdir -p "$WORK" "$OUT_WIN"
exec > >(tee -a "$LOG") 2>&1
step(){ echo; echo "==== $* ===="; }
die(){ echo "ERROR: $*"; echo "Log: $LOG (copy also in $OUT_WIN)"; cp "$LOG" "$OUT_WIN/" 2>/dev/null || true; exit 1; }

# ---------------------------------------------------------------- 0. checks
step "0/7 Checks"
[ -f "$FW_ZIP" ] || die "Firmware zip not found: $FW_ZIP"
FREE_GB=$(df -BG --output=avail "$WORK" | tail -1 | tr -dc 0-9)
echo "Free space in WSL: ${FREE_GB} GB"
[ "$FREE_GB" -ge 45 ] || die "Need ~45 GB free inside WSL (have ${FREE_GB} GB)."

# ---------------------------------------------------------------- 1. tools
step "1/7 Installing tools (asks for your Ubuntu password)"
sudo apt-get update -y
sudo apt-get install -y unzip erofs-utils e2fsprogs attr file python3 curl xz-utils
if ! command -v payload-dumper-go >/dev/null; then
  curl -fL -o /tmp/pdg.tgz \
    https://github.com/ssut/payload-dumper-go/releases/download/1.3.0/payload-dumper-go_1.3.0_linux_amd64.tar.gz \
    || die "Could not download payload-dumper-go - check internet in WSL" 
  sudo tar -xzf /tmp/pdg.tgz -C /usr/local/bin payload-dumper-go
fi
# Ubuntu's erofs-utils 1.7 can't extract xattrs (SELinux labels + file capabilities). Build 1.8.x from source.
if ! fsck.erofs --help 2>&1 | grep -q 'xattrs'; then
  echo "Building newer erofs-utils from source..."
  sudo apt-get install -y git build-essential autoconf automake libtool pkg-config \
       liblz4-dev liblzma-dev zlib1g-dev uuid-dev libselinux1-dev
  rm -rf /tmp/erofs-utils
  git clone https://github.com/erofs/erofs-utils.git /tmp/erofs-utils || die "Could not clone erofs-utils"
  ( cd /tmp/erofs-utils
    TAG=$(git tag -l 'v1.8*' | sort -V | tail -1); echo "Using erofs-utils $TAG"; git checkout -q "$TAG"
    ./autogen.sh && ./configure --prefix=/usr/local --enable-lz4 --enable-lzma --with-selinux \
      && make -j"$(nproc)" && sudo make install ) || die "erofs-utils build failed"
  hash -r
fi
fsck.erofs --help 2>&1 | grep -q 'xattrs' || die "fsck.erofs still has no --xattrs (which: $(command -v fsck.erofs))"
echo "fsck.erofs: $(command -v fsck.erofs) $(fsck.erofs -V 2>&1 | head -1)"

# ---------------------------------------------------------------- 2. payload
step "2/7 Getting payload.bin from the firmware zip"
cd "$WORK"
unzip -l "$FW_ZIP" | tee zip-listing.txt | tail -n 25
if [ ! -f payload.bin ]; then
  grep -q ' payload.bin$' zip-listing.txt || die "No payload.bin in zip - not a standard OTA package. Send me zip-listing.txt."
  unzip -o "$FW_ZIP" payload.bin payload_properties.txt META-INF/com/android/metadata 2>/dev/null || unzip -o "$FW_ZIP" payload.bin
fi

# ---------------------------------------------------------------- 3. dump partitions
step "3/7 Dumping hardware-independent partitions"
payload-dumper-go -l payload.bin | tee partitions.txt
WANT="system system_ext product"
for p in $(grep -oE '\bmy_[a-z_]+' partitions.txt | sort -u); do WANT="$WANT $p"; done
echo "Will extract: $WANT"
mkdir -p imgs
LIST=$(echo $WANT | tr ' ' ',')
[ -f imgs/system.img ] || payload-dumper-go -o imgs -p "$LIST" payload.bin

# ---------------------------------------------------------------- 4. unpack
step "4/7 Unpacking images (as root, keeping xattrs)"
sudo rm -rf root parts; mkdir -p parts
unpack(){ # img dest
  local t; t=$(file -b "$1" || true)
  sudo mkdir -p "$2"
  if sudo fsck.erofs "$1" >/dev/null 2>&1; then
    sudo fsck.erofs --extract="$2" --xattrs --preserve --force "$1" >/dev/null
  else  # ext4 fallback
    sudo debugfs -R "rdump / $2" "$1" >/dev/null 2>&1 || die "Cannot unpack $1 ($t)"
  fi
}
unpack imgs/system.img root
for p in $WANT; do [ "$p" = system ] && continue; unpack "imgs/$p.img" "parts/$p"; done

# ---------------------------------------------------------------- 5. merge
step "5/7 Merging system_ext / product / my_* into one system image"
merge_into_system(){ # name
  local n=$1
  [ -d "parts/$n" ] || return 0
  sudo rm -rf "root/system/$n"             # stock: symlink /system/$n -> /$n
  sudo cp -a "parts/$n" "root/system/$n"
  sudo rm -rf "root/$n"; sudo ln -s "/system/$n" "root/$n"
  echo "  merged $n -> /system/$n"
}
merge_into_system system_ext
merge_into_system product
for p in $WANT; do
  case $p in my_*)
    sudo rm -rf "root/$p"; sudo cp -a "parts/$p" "root/$p"   # ColorOS expects /my_* at root
    echo "  placed $p at /$p" ;;
  esac
done

# ---------------------------------------------------------------- 6. GSI fixes
step "6/7 Applying GSI fixes"
BP=root/system/build.prop
sudo tee -a "$BP" >/dev/null <<'EOF'

# ---- Pixel 8 DSU port tweaks ----
ro.control_privapp_permissions=log
persist.sys.disable_rescue=true
ro.adb.secure=0
persist.sys.usb.config=adb
ro.debuggable=1
ro.boot.dynamic_partitions=true
ro.oplus.image.my_product.type=0
EOF
# Find X9 is MediaTek; the Pixel 8 is Tensor. Disable MTK-only system services so init doesn't crash-loop on them.
sudo find root/system/etc/init root/system/system_ext/etc/init -name '*.rc' 2>/dev/null \
  | { grep -iE 'mtk|mediatek' || true; } | while read -r rc; do sudo mv "$rc" "$rc.disabled"; echo "  disabled $rc"; done
# Report what's left that may need work
grep -rlis 'mediatek\|mtk' root/system/etc/permissions 2>/dev/null | sed 's/^/  review: /' || true

# Merge SELinux file_contexts for the rebuilt image
FC=$WORK/file_contexts
sudo cat root/system/etc/selinux/plat_file_contexts \
         root/system/system_ext/etc/selinux/system_ext_file_contexts \
         root/system/product/etc/selinux/product_file_contexts 2>/dev/null > "$FC" || true
for p in $WANT; do case $p in my_*) echo "/$p(/.*)?  u:object_r:system_file:s0" >> "$FC";; esac; done

# ---------------------------------------------------------------- 7. repack
step "7/7 Building system.img ($FS)"
rm -f system.img
if [ "$FS" = ext4 ]; then
  SZ=$(( $(sudo du -sb root | cut -f1) * 115 / 100 / 1048576 + 256 ))
  sudo mkfs.ext4 -F -L / -O ^has_journal -d root system.img "${SZ}M"
else
  sudo mkfs.erofs -zlz4hc --file-contexts="$FC" --mount-point=/ system.img root
fi
sudo chown "$USER" system.img
ls -lh system.img
cp system.img "$OUT_WIN/ColorOS16-FindX9-PLJ110-Pixel8-system.img"
cp "$LOG" "$OUT_WIN/"
echo
echo "DONE -> C:\\Users\\Asus\\Downloads\\coloros-port\\out\\ColorOS16-FindX9-PLJ110-Pixel8-system.img"
echo "Load it in DSU Sideloader (userdata 16 GB+). Reboot = back to MistOS."
