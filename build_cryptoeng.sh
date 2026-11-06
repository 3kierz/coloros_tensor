#!/usr/bin/env bash
# build_cryptoeng.sh - builds cyberphantom52/oplus_cryptoeng_stub (GPL-3.0), a Rust ICryptoeng service
# (vendor.oplus.hardware.cryptoeng V1, same interface hash as ColorOS 17's client). ColorOS's privacy password
# (app lock, hide apps, vault) stores its password through this service; the Pixel has none.
# Needs ~2 GB in ~/build: rustup (user-local), cargo-ndk, Android NDK r29. Output for fix_boot.sh:
#   ~/coloros-port/cryptoeng/vendor-oplus-hardware-cryptoeng-service
set -euo pipefail
B="$HOME/build"; mkdir -p "$B" "$HOME/coloros-port/cryptoeng"; cd "$B"
[ -d oplus_cryptoeng_stub ] || git clone https://github.com/cyberphantom52/oplus_cryptoeng_stub.git
command -v cargo >/dev/null || [ -f "$HOME/.cargo/env" ] || { curl -sSf https://sh.rustup.rs -o rustup-init.sh; sh rustup-init.sh -y --profile minimal; }
. "$HOME/.cargo/env"
rustup target add aarch64-linux-android
command -v cargo-ndk >/dev/null || cargo install cargo-ndk
[ -d android-ndk-r29 ] || { curl -fL -o ndk.zip https://dl.google.com/android/repository/android-ndk-r29-linux.zip; unzip -q ndk.zip; rm ndk.zip; }
cd oplus_cryptoeng_stub
ANDROID_NDK_HOME="$B/android-ndk-r29" cargo ndk -P 35 -t arm64-v8a build --release
cp target/aarch64-linux-android/release/vendor-oplus-hardware-cryptoeng-service "$HOME/coloros-port/cryptoeng/"
echo "built: $(git log --oneline -1) -> ~/coloros-port/cryptoeng/vendor-oplus-hardware-cryptoeng-service"
