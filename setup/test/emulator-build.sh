#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
# shellcheck disable=SC1091
source ./setup/lib/common.sh
# shellcheck disable=SC1091
source ./setup/lib/emulator.sh

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
VSETUP_SRC="$tmp/source checkout"
mkdir -p "$VSETUP_SRC"/{qemu,reims-vgpu}
printf '#!/bin/sh\ntouch config.status build.ninja\necho configure >> ../calls\n' > "$VSETUP_SRC/qemu/configure"
chmod +x "$VSETUP_SRC/qemu/configure"
unset VPHONE_CCACHE VPHONE_BUILD_JOBS VPHONE_LINKER VPHONE_BUILD_PROFILE

cargo() {
  local dist=${!#}
  [[ $* == *"xtask dist --static-only --profile"* ]]
  mkdir -p "$dist/include" "$dist/lib/pkgconfig"
  touch "$dist/include/reims_vgpu.h" "$dist/lib/pkgconfig/reims-vgpu.pc"
  if [ ! -f "$dist/lib/libreims_vgpu.a" ]; then
    echo first > "$dist/lib/libreims_vgpu.a"
  fi
}
ninja() {
  if [ ! -f "$2/qemu-system-aarch64" ]; then
    echo link >> "$2/../calls"
    cp "$(printenv PKG_CONFIG_PATH)/../libreims_vgpu.a" "$2/qemu-system-aarch64"
  fi
}

dist="$VSETUP_SRC/reims-vgpu/target/dist-release"
calls="$VSETUP_SRC/qemu/calls"
build_emulator
build_emulator
[[ $(<"$calls") == $'configure\nlink' ]]
echo second > "$dist/lib/libreims_vgpu.a"
build_emulator
[[ $(<"$calls") == $'configure\nlink\nlink' ]]
[[ $(<"$VSETUP_SRC/qemu/build/qemu-system-aarch64") == second ]]
echo flags > "$dist/lib/pkgconfig/reims-vgpu.pc"
build_emulator
echo api > "$dist/include/reims_vgpu.h"
build_emulator
[[ $(<"$calls") == $'configure\nlink\nlink\nconfigure\nlink\nconfigure\nlink' ]]
VPHONE_BUILD_PROFILE=dev build_emulator
[[ $(<"$VSETUP_SRC/.build/qemu-dev/qemu-system-aarch64") == first ]]
[[ $(<"$VSETUP_SRC/qemu/build/qemu-system-aarch64") == second ]]
echo 'OK: unchanged builds, static relinks, reconfiguration and profile isolation'
