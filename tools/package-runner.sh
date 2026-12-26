#!/usr/bin/env bash
set -euo pipefail

dest=${1:?usage: QEMU=/path/to/qemu-system-aarch64 tools/package-runner.sh FILE.tar.gz}
root=$(cd "$(dirname "$0")/.." && pwd)
qemu=${QEMU:-$root/qemu/build/qemu-system-aarch64}
[[ -f "$qemu" && -x "$qemu" ]] || { echo "Missing QEMU executable: $qemu" >&2; exit 1; }
[[ ! -e "$dest" && ! -L "$dest" ]] || { echo "Already exists: $dest" >&2; exit 1; }
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
install -Dm755 "$qemu" "$tmp/qemu/build/qemu-system-aarch64"
install -m644 "$root/tools/runner.Dockerfile" "$tmp/Dockerfile"
tar -czf "$dest" -C "$root" LICENSE docs/{APP-DEVELOPMENT,HEADLESS,LICENSING}.md vphone run-vphone.sh \
    tools/vphone_{debug,dev,frida,guest,mcp,snapshot,ssh,test,vsock}.py \
    -C "$tmp" Dockerfile qemu/build/qemu-system-aarch64
