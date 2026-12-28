# Run headless checks

## Check Swift views on Linux

Use trusted Swift source and JSON interaction checks. This path tests a
[SwiftUI-compatible subset](../swift-host/README.md#compatibility).
It does not run iOS, load an IPA or reproduce Apple's rendering.

### Run the demo

From a plain Linux checkout with Bash, Python 3.10+ and local Docker access, run:

```sh
./vphone swift --demo --docker
```

Open `000.svg` and `008.svg` in the printed screens directory to compare the shop with the receipt.
If you have `swiftc` on `PATH`, omit `--docker` in any example to run natively without a download.
If your app uses SwiftUI that this host can't compile, try `--engine web` instead of `--docker`. See [the second engine](../swift-host/README.md#run-apps-the-default-host-cant-compile).
To move the demo and CLI without a checkout, use `tools/package-runner.sh --linux-only /tmp/runner.tar.gz`.
That archive excludes the browser recorder and TrailKit.

### Record and replay TrailKit

Does a packing note stay with the right item when the list reverses?
From the fork root, copy both Swift files and the [recording](../swift-host/examples/TrailKit/reorder.json) into a fresh directory:

```sh
kit=$(mktemp -d)
cp swift-host/examples/TrailKit/*.swift "$kit/"
cp swift-host/examples/TrailKit/reorder.json "$kit/checks.json"
echo "$kit"
```

**Optional: make your own recording.** The [preview](../swift-host/PREVIEW.md) needs [Linux Swift and Clang](../swift-host/README.md#try-the-examples) on `PATH`, not Docker.
Use trusted code only. Each save reruns it.

```sh
./swift-host/preview "$kit/TrailKit.swift" "$kit/GearRow.swift" --watch
```

1. Open the printed loopback URL on the same machine. Enter `Outer pocket` under **Rain jacket**.
2. Tap **Reverse order**, then **Log** on the jacket row, now last.
3. Select **Rain jacket: Outer pocket** below the list to check the result.
4. Choose **Export JSON**. Replace `checks.json` in the printed directory with the download.
   Try the edit below to see the check fail and recover on save. Press Ctrl+C to stop the preview.

**Replay without a browser.** In the same shell, run:

```sh
./vphone swift "$kit"/*.swift --checks "$kit/checks.json" --docker --parallel 1
```

Expect `1/1 passed`. In the copy of `GearRow.swift`, replace the **Log** button's assignment with `log = item.name`.
Run the same command again. Step 4 fails with exit `1`: the log omits the note.
Open the reported `003.svg` and the [trace.json](#read-the-evidence) beside it.
Undo the edit and rerun. Each replay creates fresh results.

**Move the passing test to a small worker.** On x86-64 or Arm64 Linux, build a [private bundle](#pack-checks-for-an-offline-worker):

```sh
./vphone swift "$kit"/*.swift --checks "$kit/checks.json" --docker --pack "$kit/trail.tar.xz"
```

Packing compiles the app but runs no checks. Repack after source edits using a new archive path.
Transfer `trail.tar.xz` privately to an empty directory on an Ubuntu 24.04 worker with the same processor type, Python 3 and `xz-utils`.
Compare `sha256sum trail.tar.xz` with the printed digest. Run there without Swift, Docker or a network:

```sh
tar xf trail.tar.xz && ./vphone-check/run --jobs 1 --repeat 8
```

On one CPU, start with one job. `--repeat 8` runs the whole suite eight times, here eight fresh processes in sequence.
With two CPUs and enough memory, try `--jobs 2` to run two at a time.
To rerun, repeat only the `./vphone-check/run` command.

### Replay your checks

Pass your `.swift` files together and use `--checks` for the exported JSON file.
Include one `@main App`, or name a zero-argument root view with `--view`.

```sh
./vphone swift swift-host/examples/Market.swift --checks swift-host/examples/market.json \
  --docker --parallel 2 --repeat 64 --output runs/shop --json
./vphone swift swift-host/examples/Notebook.swift --view Notebook \
  --checks swift-host/examples/notes.json --docker
```

The Market command runs 128 scenarios, **two at a time**, from one build.
Each scenario starts in a fresh process with its own directory, `HOME` and temporary files.
The defaults are two workers, one run of each scenario and a ten-second timeout per scenario.
Use `--parallel 1` to run serially.

The [check format](../swift-host/README.md#check-your-own-code) is a JSON object of named step lists.
Each step is an array of strings. `tap` and `enter` drive controls.
`expect`, `absent` and `value` check results immediately. To wait up to two seconds for visible text
after a main-actor task, use [`["eventually","Sent","2000"]`](../swift-host/README.md#check-a-delayed-update).
Each scenario needs at least one `expect`, `value` or `eventually`.
For example, save this as `checkout.json` and pass it in place of `market.json`:

```json
{"delivery":[["tap","more"],["tap","delivery"],["value","delivery","on"],["expect","$54"]]}
```

### Run checks from an Xcode app project

Pass one trusted local `.xcodeproj` instead of a file list. Keep your usual `--checks` file.

```sh
./vphone swift "My Store.xcodeproj" --checks checkout.json --json
```

Check `project.target` and `project.sources` in the JSON result.
The paths are relative to the directory that contains the project.
You can also use `--docker` or `--pack`. The CLI resolves the files locally before either step.

To discover controls before writing checks, use [explore](../swift-host/README.md#explore-a-screen-without-a-browser) with local Swift:

```sh
./vphone swift explore "My Store.xcodeproj" --record checkout.json
```

Use a new recording path. Restart exploration after an edit to the project, source files, or target membership.

This runs **Swift source on Linux**, not an Xcode build.
The CLI reads `project.pbxproj` without changing it. It applies two build settings to the app: `SWIFT_VERSION` (from 5 on, only its first number counts) and `SWIFT_DEFAULT_ACTOR_ISOLATION`.
The JSON result reports them as `project.swift_version` and `project.default_isolation`. Without them,
the app uses Swift 6 and `nonisolated`. The CLI rejects per-SDK values and build configurations that disagree.
It [loads images, colors, strings and data files](../swift-host/RESOURCES.md) and can [answer `URLSession` requests from a file](../swift-host/RESOURCES.md#answer-requests-from-a-file).
It does not apply other Xcode build settings, run scripts or plugins from the project, or build the test targets.
The selected Swift code runs with the same [trust requirements](#toolchain-and-storage) as explicit files.

The project needs one iPhone app target. With several, choose one with `--target NAME`.
Test targets are ignored. App extensions, watch apps and apps for other systems are left out, and `project.left_out` lists them.
The app must use group-relative paths inside the project directory and one of these layouts:

- **Explicit sources:** The Sources phase lists Swift files without per-file settings or platform filters.
- **Synchronized folder:** The app owns one folder and its Sources phase is empty.
  The CLI includes nested Swift files and resources, and honors the app's file exclusions (`membershipExceptions`).
  It rejects overlapping folders, other packages, custom file types, and other exception sets.
  It accepts only [known resource extensions](../tools/xcode_sources.py) alongside Swift files.

Mixed layouts, symlinks in source paths, configuration-based file filters, `.xcconfig` files,
dependencies on framework targets, third-party binary frameworks, and custom build phases return exit `2`.
Apple's own linked frameworks, phases that embed frameworks or extensions, and scripts that only run SwiftLint are accepted. No script ever runs.
For a standalone view from an unsupported project, pass its Swift files with `--view` instead.

### Read the evidence

`--output` must be a new directory. The default is `runs/swift-<timestamp>`.
`summary.json` contains the host summary, which `--json` also prints to stdout.
Its `output` points to `swift-host/` inside the results directory.
`swift-host/report.json` lists the results, steps and SVG names for each numbered directory.
Each directory contains `app.log`, a `trace.json` tree and SVGs after startup, actions and eventual assertions.
Crashes and process timeouts may leave only the log.

Exit `0` means all scenarios passed. Exit `1` means a scenario failed.
Exit `2` signals an input, build or host error.
To see a real failure, change `delivery ? 6` to `delivery ? 9` in a copy of `Market.swift`.
Run that file with the original `market.json` and a new output directory.
Step 6 expects `$54`. The message and `0001/004.svg` show `$57`, and pickup still passes.

### Toolchain and storage

`vphone swift` invokes `swift-host/run` once per batch. It caches builds across runs.
Native mode uses the [host cache](../swift-host/README.md#check-your-own-code) and your environment.
Both modes run your code. **Use trusted files only and keep the results private.**

`--docker` uses the digest-pinned `swift:6.4.4-jammy` image. On x86-64, the first pull
transfers 1.35 GB and used 5.71 GB on disk with Docker 29's containerd image store.
Docker runs the whole batch without networking, as your numeric user and group.
It mounts `swift-host/` and external input files read-only, plus the new output directory
and a writable build cache at `$XDG_CACHE_HOME/vphone-swift-docker` (default `~/.cache/vphone-swift-docker`).
The host time in the summary excludes the image pull and container startup.

### Pack checks for an offline worker

Use this for **trusted, private tests**. The bundle runs native Linux code with
your permissions. It is not a sandbox, an iOS runtime or a signed build.

From a plain checkout on x86-64 or Arm64 Linux, build Market and its checks with the
same pinned Docker toolchain as the demo:

```sh
./vphone swift --demo --docker --pack runs/market.tar.xz
```

For your own app, pass the Swift files and a [recorded JSON suite](../swift-host/PREVIEW.md).
Add `--view MyView` if you have a root view instead of an `@main App`.

```sh
./vphone swift Shop.swift Cart.swift --checks checkout.json --docker --pack runs/shop.tar.xz
```

`--pack` validates the suite and compiles the app. **It does not run the checks.**
Use a new archive name each time. Repack after a Swift edit.
To build without Docker or a download, omit `--docker`. Install the full
Linux Swift 6 toolchain with static libraries, Clang, GNU `strip` and `readelf`,
plus Python 3.10+ with `lzma`. We tested Swift 6.2.3 and 6.4.4.

Transfer the archive privately. Check `sha256sum market.tar.xz` against the
builder's digest. Extract it in a new directory on the worker:

```sh
tar xf market.tar.xz && ./vphone-check/run
```

To repeat the checks or replace the suite without compiling again, run:

```sh
./vphone-check/run --repeat 64 --jobs 2 --output runs/batch --json
./vphone-check/run --checks another.json
```

The worker uses the [same results and exit codes](#read-the-evidence) as `vphone swift`.
It accepts `--parallel` or `--jobs` (1–64), up to 10,000 scenarios including repeats,
and `--timeout` in positive seconds per scenario. It supports `eventually` even
if the original suite had no waits.

**Record or review on the worker.** New bundles include two optional commands.
Neither `run` nor `run explore` starts a server. Older bundles still run their
checks. Pack again from source to add the viewers.

```sh
./vphone-check/preview
```

Open the printed loopback URL on the same machine. The [recorder](../swift-host/PREVIEW.md)
starts with a blank test and runs the bundled app, not the saved checks.
Tap a control, select text to add a check, then choose **Export JSON** before
reloading. Stop the server with Ctrl+C. Pass the downloaded file to `run`:

```sh
./vphone-check/run --checks ~/Downloads/checks.json --output results
./vphone-check/replay results
```

Open `results/replay.html` offline, even if a check failed. The
[private report](../swift-host/README.md#inspect-a-finished-run-offline)
needs no running app or server. To save just the first failed run from a large
batch, use `./vphone-check/replay results --run first-failure --output failure.html`.
Replace `first-failure` with a run number, starting at 1, to inspect a specific repeat.

Use only deterministic apps without external side effects. Each interaction
repeats earlier actions. Don't expose or proxy the server. Packed preview
accepts `--port` and `--timeout` (1–86400 seconds), not source files or `--watch`.

**Worker requirements.** Use Ubuntu 24.04 on the same processor type as the builder, x86-64 or Arm64, with Python 3.10+ (standard library),
`libc6`, `libstdc++6` and `libgcc-s1`. Extraction uses `tar` and `xz-utils`.
The worker needs an executable filesystem and writable temporary and results directories.
It needs no Swift installation, checkout, Docker engine, GPU, network or root access.
The pinned builder's Market binary requires glibc 2.35 and GLIBCXX 3.4.30.
Native builds can require newer libraries. Check `manifest.json` for the actual
ELF dependencies, symbol versions, compiler, ordered source hashes and file hashes.

**Contents and privacy.** The bundle contains the stripped executable, unredacted
checks, Python runner, renderer, browser tools and notices. It excludes Swift files, compiler
caches and run results. The `#Preview` plugin runs only on the builder.
Executables can retain strings and paths such as `#filePath`.
Keep secrets out of code and recordings. Checksums detect changes, not authorship.
The packer includes the app's [resources](../swift-host/RESOURCES.md) in `App.app/`. It rejects extra shared libraries,
except `libcurl.so.4` for apps that use `URLSession` types.
The Swift license comes from the builder. The accompanying notices cover
[Foundation](https://github.com/swiftlang/swift-foundation/blob/swift-6.4.4-RELEASE/NOTICE.txt)
and [ICU](https://github.com/unicode-org/icu/blob/release-76-1/LICENSE) for the pinned toolchain.
Review your own dependencies and notices before sharing.

## Try the Linux demo without a phone

Run these commands with Bash and Python 3.10+ on Linux. This synthetic example tests a bill splitter, **not iOS**.

```sh
./vphone test --demo --parallel 2 --output runs/pass
SPLIT_DEMO_BUG=1 ./vphone test --demo --parallel 2 --output runs/fail
```

The first command exits 0. The second exits 1 because the app drops a cent on worker 2.
`runs/fail/2/checks.log` shows `Wrong total: expected 1000 cents, got 999`.

To check your own command-line app instead, run:

```sh
./vphone test --backend linux ./app ./checks --parallel 2 --output runs/local
```

Each worker runs the executable to completion and saves stdout and stderr in `app.log`.
If the app exits 0, the worker runs `checks` in the same directory. Use a wrapper for arguments.
The Linux backend does not run IPAs, boot a phone or simulate iOS APIs.
To take it to another Linux host without QEMU, run `tools/package-runner.sh --linux-only /tmp/runner.tar.gz`.

## Test an iOS app on a saved phone

Give `vphone test` an IPA and an executable host script. It returns zero only if every phone passes.
Each worker resumes a fresh copy of the same private save. There is no cold boot fallback.

```sh
export VPHONE_GOLDEN=/private/phone/saves/ready
./vphone test App.ipa ./checks --output runs/first
./vphone test App.ipa ./checks --parallel 2 --output runs/pair
```

For a local [xtool project](APP-DEVELOPMENT.md), replace `App.ipa` with its directory.
The runner calls `xtool dev build --ipa` once. It expects one `xtool/*.ipa`.
You need Swift, xtool and your own matching Darwin SDK only for a source build.

## Write the checks

Save this as `checks` and run `chmod +x checks`. Replace the labels with text from your app.

```bash
#!/usr/bin/env bash
set -euo pipefail
vphone wait "Welcome" --timeout 30
vphone tap "Continue"
vphone wait "Home" --timeout 30
vphone shot home.jpg
```

The script runs on the host in its phone's output directory. Use trusted scripts and inputs only.
`vphone` on `PATH` targets that phone.

## Read the results

Both backends set `VPHONE_BACKEND`, `VPHONE_ARTIFACTS` (absolute worker directory),
`VPHONE_INDEX` (starting at 1) and `VPHONE_COUNT`. Use the index to split checks across workers.

`--output` must name a new directory. The default is `runs/test-<timestamp>`.
`summary.json` has `backend`, `demo`, elapsed `seconds` and a `phones` array for both backends.
Each item includes `index`, `seconds`, `exit_code` and an `error` on failure.
The corresponding numbered directory holds `result.json`, `app.log` and `checks.log` if checks ran.
`--timeout` defaults to 600 seconds per worker. A timeout has exit code 124 in the summary.

Phone runs also record `ready_seconds`, `serial.log`, `final.jpg`, and new app reports in `crashes/`.
Allow up to 20 seconds for final diagnostics. They require a responsive guest. Keep results private.
The iOS app must stay alive. A crash fails the run even if the checks pass.

## Prepare the private input

Start with an authorized, unlocked x86 TCG phone with `GFX=1`, `VSOCK=uds`, a raw disk, and working vphoned.
If you use `vphone start --trim`, let the phone settle before saving.
Run `./vphone save ready --vm myphone --stop` once. On a filesystem without reflinks, add `--full` for this one copy.
Use the same QEMU build and launcher on both machines.

To inventory the private files before a move, run:

```sh
./vphone test --golden /private/phone/saves/ready --manifest
```

The paths are relative to `/private/phone`. `bytes` is the logical length. `allocated` counts disk blocks in bytes.
Preserve sparse files, resolve links to files, and retain the directory layout on the test host.
Keep that copy read-only. Never publish it or include it in a build context, CI artifact or runner archive.
The save contains device identity, files and memory in clear text.

| Relative path | Size |
| --- | --- |
| `config.plist`, `ecid`, both ROM files named by `romImages` | Varies by phone. Typically `OpenAVB.bin` and `OpenSEP.bin`, or `AVPBooter.vresearch1.bin` and `AVPSEPBooter.vresearch1.bin`. |
| `serial`, `gfx-res` | Include each if present. Sizes vary. |
| `saves/ready/how.json`, `saves/ready/state.zst` | Variable metadata and compressed CPU, device and RAM state |
| `saves/ready/Disk.img` | Sparse, 64 GiB logical by default |
| `saves/ready/nvram.bin` | Normally 32 MiB + 16 KiB |
| `saves/ready/SEPStorage` | 512 KiB if present |

No live disk, restore tree, IPSW or SDK belongs in that copy.
`vphone clone` skips saves. `vphone resume` expects the original launch paths.
The test runner reads the save directly and compares the new command with the saved one before loading state.
It allows different paths, control sockets, guest CID, translation cache size and the read-only base with a writable overlay.
It rejects hardware changes and existing overlay chains.

## Set up the runner

Use x86-64 Linux with Python 3.10+, Bash, procps, `qemu-img` (qemu-utils), zstd and Mesa's lavapipe.
Set `QEMU` to your matching `qemu-system-aarch64` or place it under `qemu/build/`.
The binary must include the `vresearch101` machine, apple-gfx and `virtio-vsock-uds-pci`.
The test command needs no root, GPU, desktop, host TCP ports, kernel vsock, KVM, APFS or USB/IP.

For a private runner without a checkout, package the supplied QEMU and runner files:

```sh
QEMU=/path/to/qemu-system-aarch64 tools/package-runner.sh /tmp/runner.tar.gz
```

Extract the archive on a host with the runtime dependencies, or build the IPA-only container from the archive.
The archive supports `test` and guest commands, not VM creation or cold boot.
The archive does not contain a phone, an SDK or the build tools. See [binary distribution terms](LICENSING.md).

```sh
docker build -t vphone-check - < /tmp/runner.tar.gz
mkdir -p runs
docker run --rm --init --network none --user "$(id -u):$(id -g)" \
  -v /private/phone:/phone:ro -v "$PWD/App.ipa:/app.ipa:ro" \
  -v "$PWD/checks:/checks:ro" -v "$PWD/runs:/results" \
  vphone-check /app.ipa /checks --golden /phone/saves/ready --output /results/first
```

## Size the host

Start with one phone. Each worker has its own qcow2 disk overlay, writable NVRAM, SEP storage,
vsock CID and private Unix sockets. Only the disk base and compressed save are shared across phones.
The GPU helpers share the worker's RAM through a sealed memfd, not `/dev/shm`.
The compressed save streams into a new mapping per phone. Budget the saved `MEM` per phone plus room for
the emulator, translation cache, lavapipe and host. `MEM` and `SMP` must match the save.
To try a smaller configuration, save a phone that already runs with those settings.

The runner divides available RAM across workers, respecting visible cgroup v2 limits.
It caps the default TCG cache at half the space left after guest RAM and records `tb_size_mib`.
Set `TB_SIZE` in MiB to override it. This check cannot predict how much memory your app or driver will use.

The runner defaults to `LP_NUM_THREADS=1` and picks lavapipe unless you set `VK_DRIVER_FILES`.
The container pins Mesa 26.0.8 with LLVM 21. Ubuntu 26.04 updates can select a different version.
[Upstream issue 70](https://github.com/YahiaAngelo/vphone-linux/issues/70)
reports a successful first boot with that pair and crashes with Mesa 26.2.4 and 26.2.7.
Thread limits did not fix those crashes. No version is known to work for every app:
[issue 71](https://github.com/YahiaAngelo/vphone-linux/issues/71) reports black frames with Mesa 26.0.8 on a video feed.
Check a screenshot or UI state, not just the guest's health.
