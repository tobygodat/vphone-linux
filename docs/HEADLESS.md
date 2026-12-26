# Run headless checks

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
