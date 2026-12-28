#!/usr/bin/env bash
set -euo pipefail

linux_only=0
if [[ ${1:-} == --linux-only ]]; then linux_only=1; shift; fi
dest=${1:?usage: tools/package-runner.sh [--linux-only] FILE.tar.gz}
root=$(cd "$(dirname "$0")/.." && pwd)
[[ ! -e "$dest" && ! -L "$dest" ]] || { echo "Already exists: $dest" >&2; exit 1; }
if [[ $linux_only == 1 ]]; then
    extra=(
        swift-host/Batch.c
        swift-host/Combine
        swift-host/CoreData
        swift-host/CoreGraphics
        swift-host/GRID.md
        swift-host/LivePool.c
        swift-host/MAESTRO.md
        swift-host/OneLauncher.c
        swift-host/OneLibrary.c
        swift-host/PACKAGES.md
        swift-host/PREVIEW.md
        swift-host/README.md
        swift-host/RESOURCES.md
        swift-host/TESTS.md
        swift-host/UIKIT.md
        swift-host/UIKit
        swift-host/app_tests.py
        swift-host/appfont.py
        swift-host/broken_previews.py
        swift-host/cache
        swift-host/cells.py
        swift-host/coverage/sample.py
        swift-host/examples/Market.swift
        swift-host/examples/Notebook.swift
        swift-host/examples/market.json
        swift-host/examples/market.yaml
        swift-host/examples/notes.json
        swift-host/fetch.py
        swift-host/font/Inter.woff2
        swift-host/font/OFL-SourceSerif.txt
        swift-host/font/OFL.txt
        swift-host/font/README.md
        swift-host/font/SourceSerif.woff2
        swift-host/font/fitted.json
        swift-host/font/metrics.json
        swift-host/font/serif.json
        swift-host/frameworks
        swift-host/packages
        swift-host/gauges.py
        swift-host/grid.py
        swift-host/icons.py
        swift-host/icons/LICENSE.txt
        swift-host/icons/README.md
        swift-host/icons/icons.json
        swift-host/layout.py
        swift-host/lists.py
        swift-host/live_pool.py
        swift-host/maestro/Flow.swift
        swift-host/maestro/flow.py
        swift-host/mesh.py
        swift-host/motion.py
        swift-host/notices/Foundation.txt
        swift-host/notices/ICU.txt
        swift-host/notices/SwiftUIWeb.txt
        swift-host/one_library.py
        swift-host/pack.py
        swift-host/paint.py
        swift-host/prebuilt.json
        swift-host/preview
        swift-host/preview_macro.py
        swift-host/recorder/film.js
        swift-host/recorder/grid.css
        swift-host/recorder/grid.html
        swift-host/recorder/grid.js
        swift-host/recorder/index.html
        swift-host/recorder/preview.css
        swift-host/recorder/preview.js
        swift-host/recorder/screen.js
        swift-host/render.py
        swift-host/rendered.py
        swift-host/replay
        swift-host/replay.html
        swift-host/resources.py
        swift-host/responses.py
        swift-host/run
        swift-host/shades.py
        swift-host/support
        swift-host/support.py
        swift-host/text.py
        swift-host/testing
        swift-host/thirdparty.py
        swift-host/adapted.py
        swift-host/typeset.py
        swift-host/web/Adapter.swift
        swift-host/web/Dockerfile
        swift-host/web/Locale.swift
        swift-host/web/Start.c
        swift-host/web/Start.h
        swift-host/web/additions
        swift-host/web/build.py
        swift-host/web/engine.py
        swift-host/web/modules
        swift-host/web/packages.py
        swift-host/web/patches.py
        swift-host/web/project.py
        swift-host/web/reports.py
        swift-host/web/shims.py
        swift-host/web/source.py
        swift-host/web/symbols.py
        tools/app_resources.py
        tools/swift_tests.py
        tools/vphone_swift.py
        tools/xcode_sources.py
    )
    for source in "$root"/swift-host/*.swift; do
        extra+=("swift-host/${source##*/}")
    done
else
    qemu=${QEMU:-$root/qemu/build/qemu-system-aarch64}
    [[ -f "$qemu" && -x "$qemu" ]] || { echo "Missing QEMU executable: $qemu" >&2; exit 1; }
    tmp=$(mktemp -d)
    trap 'rm -rf "$tmp"' EXIT
    install -Dm755 "$qemu" "$tmp/qemu/build/qemu-system-aarch64"
    install -m644 "$root/tools/runner.Dockerfile" "$tmp/Dockerfile"
    extra=(
        run-vphone.sh
        -C "$tmp"
        Dockerfile
        qemu/build/qemu-system-aarch64
    )
fi
common=(
    LICENSE
    docs/APP-DEVELOPMENT.md
    docs/HEADLESS.md
    docs/LICENSING.md
    examples/headless/checks.py
    examples/headless/split.py
    tools/vphone_debug.py
    tools/vphone_dev.py
    tools/vphone_frida.py
    tools/vphone_guest.py
    tools/vphone_mcp.py
    tools/vphone_snapshot.py
    tools/vphone_ssh.py
    tools/vphone_test.py
    tools/vphone_vsock.py
    vphone
)
tar -czf "$dest" -C "$root" "${common[@]}" "${extra[@]}"
