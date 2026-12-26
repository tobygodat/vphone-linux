#!/bin/bash
# Build everything: reims-vgpu (with metal2vulkan), then QEMU linked against it.
# Run it again after pulling changes; it only rebuilds what changed.
set -euo pipefail
cd "$(dirname "$0")"
# shellcheck source=setup/lib/common.sh
source ./setup/lib/common.sh
source ./setup/lib/swift.sh
source ./setup/lib/emulator.sh
VSETUP_SRC=$PWD
fetch_emulator
PATH=$(path_without_swiftly) build_emulator

echo "   (vphone-cli's firmware tools for creating a VM: linux-create/build.sh)"
