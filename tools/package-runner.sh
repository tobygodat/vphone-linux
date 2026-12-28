#!/usr/bin/env bash
set -euo pipefail

linux_only=0
if [[ ${1:-} == --linux-only ]]; then linux_only=1; shift; fi
dest=${1:?usage: tools/package-runner.sh [--linux-only] FILE.tar.gz}
root=$(cd "$(dirname "$0")/.." && pwd)
[[ ! -e "$dest" && ! -L "$dest" ]] || { echo "Already exists: $dest" >&2; exit 1; }
if [[ $linux_only == 1 ]]; then
    extra=(tools/{vphone_swift,xcode_sources,app_resources}.py swift-host/{resources,responses,support,appfont}.py swift-host/support/{Assets.swift,Strings.swift,MarkdownStrings.swift,Numbers.swift,Title{Button,ColorPicker,DatePicker,Field,Label,Link,Menu,Picker,Progress,Prompt,Role,Section,Stepper,Tab,Toggle,URL,View}.swift,ScreenStrings.swift,Storage.swift,RelativeDates.swift,Responses.swift,Offline.c}
           swift-host/{README.md,run,cache,live_pool.py,render.py,layout.py,lists.py,paint.py,shades.py,typeset.py,text.py,icons.py,preview_macro.py,Combine,Batch.c}
           swift-host/examples/{Market.swift,market.json,Notebook.swift,notes.json})
    extra+=($(cd "$root" && echo swift-host/*.swift))
    extra+=(swift-host/{UIKIT.md,CoreGraphics,UIKit,frameworks})
    extra+=(swift-host/{grid.py,GRID.md,recorder/grid.html,recorder/grid.css,recorder/grid.js})
    extra+=(swift-host/{pack.py,LivePool.c,notices/Foundation.txt,notices/ICU.txt})
    extra+=(swift-host/{preview,PREVIEW.md,RESOURCES.md,recorder/index.html,recorder/preview.css,recorder/preview.js,recorder/screen.js,replay,replay.html})
    extra+=(swift-host/font/{README.md,OFL.txt,OFL-SourceSerif.txt,Inter.woff2,metrics.json,serif.json,fitted.json})
    extra+=(swift-host/icons/{README.md,LICENSE.txt,icons.json})
    extra+=(swift-host/{MAESTRO.md,maestro/flow.py,maestro/Flow.swift,examples/market.yaml})
    extra+=(swift-host/web/{engine,build,fetch,packages,patches,project,reports,shims,source,symbols}.py swift-host/web/{additions,modules}
           swift-host/web/{Dockerfile,Adapter.swift,Locale.swift,Start.c,Start.h} swift-host/coverage/sample.py)
else
    qemu=${QEMU:-$root/qemu/build/qemu-system-aarch64}
    [[ -f "$qemu" && -x "$qemu" ]] || { echo "Missing QEMU executable: $qemu" >&2; exit 1; }
    tmp=$(mktemp -d)
    trap 'rm -rf "$tmp"' EXIT
    install -Dm755 "$qemu" "$tmp/qemu/build/qemu-system-aarch64"
    install -m644 "$root/tools/runner.Dockerfile" "$tmp/Dockerfile"
    extra=(run-vphone.sh -C "$tmp" Dockerfile qemu/build/qemu-system-aarch64)
fi
tar -czf "$dest" -C "$root" LICENSE docs/{APP-DEVELOPMENT,HEADLESS,LICENSING}.md vphone \
    examples/headless/{split,checks}.py \
    tools/vphone_{debug,dev,frida,guest,mcp,snapshot,ssh,test,vsock}.py \
    "${extra[@]}"
