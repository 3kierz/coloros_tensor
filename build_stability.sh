#!/usr/bin/env bash
# build_stability.sh - fetches Xia-s-Projekt/oplus-stability-hal v1.0.0 (prebuilt, pure Rust), a service for
# vendor.oplus.hardware.stability.oplus_project.IOplusProject V1 (same interface hash 8717717... as ColorOS's
# V1 Java stub). The Find X9 ships this HAL in its vendor partition; the Pixel has none, so framework.jar,
# oplus-services, Bluetooth, EngineerMode and the power-key monitor in lib_inputflingerEx.so find nothing.
# Output for fix_boot.sh:  ~/coloros-port/stability/vendor.oplus.hardware.stability.oplus_project-V1-service
# The prebuilt only needs libc/libdl/liblog/libbinder_ndk; every libbinder_ndk symbol it uses is exported by
# ColorOS's /system/lib64/libbinder_ndk.so (checked 2026-11-22).
set -euo pipefail
TAG=v1.0.0
SHA256=a2640c9df93b1f63dee25ab7eace2a04d7668219dcdf9d68d936e034d53653f3
URL="https://github.com/Xia-s-Projekt/oplus-stability-hal/releases/download/$TAG/oplus-stability-odm.zip"
OUT="$HOME/coloros-port/stability"; BIN=vendor.oplus.hardware.stability.oplus_project-V1-service
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
curl -fsSL -o "$T/hal.zip" "$URL"
echo "$SHA256  $T/hal.zip" | sha256sum -c --quiet - || { echo "ERROR: checksum mismatch for $URL"; exit 1; }
unzip -q "$T/hal.zip" "odm/bin/hw/$BIN" -d "$T"
mkdir -p "$OUT"; install -m 0755 "$T/odm/bin/hw/$BIN" "$OUT/$BIN"
echo "fetched: oplus-stability-hal $TAG -> ~/coloros-port/stability/$BIN"
