#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $(uname -sm) == "Linux x86_64" ]] || { echo "Build on x86-64 Linux" >&2; exit 1; }
if [[ -n $(git status --porcelain --ignore-submodules=none) || -e qemu/build || -e reims-vgpu/target ]]; then
  echo "Use a clean checkout without prior build products" >&2
  exit 1
fi
env -i HOME="$HOME" PATH="$PATH" \
  CARGO_HOME="${CARGO_HOME:-$HOME/.cargo}" RUSTUP_HOME="${RUSTUP_HOME:-$HOME/.rustup}" \
  VPHONE_BUILD_JOBS="${VPHONE_BUILD_JOBS:-$(nproc)}" ./build.sh
git diff --exit-code --ignore-submodules=none
out=$PWD/.build
mkdir -p "$out"
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
name="vphone-qemu-$(git rev-parse --short=12 HEAD)-linux-x86_64"
dir=$stage/$name
mkdir -p "$dir/bin" "$dir/licenses"/{qemu,reims-vgpu,metal2vulkan}
exe=$dir/bin/qemu-system-aarch64
strip -o "$exe" qemu/build/qemu-system-aarch64
if readelf -d "$exe" | grep -E '\((RPATH|RUNPATH)\)' >/dev/null; then
  echo "Unexpected runtime search path; use distribution packages" >&2
  exit 1
fi
python3 tools/smoke-emulator.py "$exe"
cp LICENSE docs/LICENSING.md "$dir/licenses/"
cp qemu/{LICENSE,COPYING,COPYING.LIB,COPYING_AGPL-3.0,COPYING_GPL-3.0} "$dir/licenses/qemu/"
cp -r reims-vgpu/{LICENSE,LICENSES} "$dir/licenses/reims-vgpu/"
cp metal2vulkan/{LICENSE,LICENSE-GPL-2.0,LICENSE-GPL-3.0,LICENSE-LGPL-3.0} "$dir/licenses/metal2vulkan/"
{
  for repo in . qemu qemu/util/mlib qemu/subprojects/keycodemapdb reims-vgpu metal2vulkan; do
    printf '%s ' "$repo"
    git -C "$repo" rev-parse HEAD
  done
  cc --version
  (cd reims-vgpu && rustc -vV)
  meson --version
  readelf -d "$exe" | grep NEEDED
} > "$dir/build.txt"
tar -C "$stage" --zstd -cf "$out/$name.tar.zst" "$name"
(cd "$out" && sha256sum "$name.tar.zst" > "$name.tar.zst.sha256")
echo "Local build: $out/$name.tar.zst. Do not distribute without corresponding source."
