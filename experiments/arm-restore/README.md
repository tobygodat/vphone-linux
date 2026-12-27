# Warm Arm Linux guests on a small x86 host

By default each check runs in a fresh `qemu-system-aarch64` on x86-64 Linux. Each process resumes a full Linux guest, not a userspace emulator. All workers start from the same stopped state. The experiment never reads an existing VM or saved state.

**The private RAM path needs a cooperative guest.** The catalog reserves a 16 MiB bank for shared writes with another process. The Swift lab needs no shared bank. A renderer that maps private guest pages would read stale data. Do not apply this configuration to the normal launcher.

## Run the experiment

Use Docker on x86-64 Linux with two available CPUs, 4 KiB pages, and access to the container's `/proc`. Allow network access for the initial image build. The build uses the pinned QEMU fork, Debian's arm64 cloud kernel, and an AArch64 cross-compiler. The kernel package follows Debian security updates. No KVM, GPU, system configuration, or guest disk is required.

```sh
cd experiments/arm-restore
./run > trials.jsonl
```

The container runs as a non-root user, without networking, with two CPUs and a 2 GiB memory limit, including tmpfs. The image build is separate. Set `ARM_CPUS=2,3` if CPUs 0 and 1 aren't available.

To reproduce specific checks:

```sh
./run --workers 2 --trials 1 --workloads c
./run --methods zstd raw anon raw-anon cow --trials 6 > matrix.jsonl
./run --methods raw-anon cow --workers 4 --workloads d --trials 6 > dirty.jsonl
ARM_MEMORY=1g ./run --methods cow --workers 8 --trials 6 > eight.jsonl
ARM_MEMORY=768m ARM_CPUS=0 ./run --methods cow --workers 4 --trials 6 > small.jsonl
./run --methods cow --workers 2 --workloads f --trials 1  # must exit nonzero
python3 -B -m unittest -v test_bench  # Python 3.11+
```

The default compares `zstd` and `cow` at 1, 2, and 4 workers. It reverses method order each round and runs five rounds per workload. Each worker gets a fresh seed, identical across methods in a round. A wrong result, failed migration, timeout, idle worker, or failed isolation check stops the run. Eight workers require `--methods cow`. Eight full copies would exceed the default RAM budget.

## Run your own recorded Swift checks

From `experiments/arm-restore`, use Python 3.11+ and local Docker with BuildKit on x86-64 Linux.
You don't need a Swift installation or submodules.

```sh
kit=../../swift-host/examples/TrailKit
./run-swift "$kit"/*.swift --checks "$kit/checks.json" --parallel 4 --output kit.json
```

To check your own app:

1. Pass your trusted `.swift` files to the [browser recorder](../../swift-host/PREVIEW.md).
2. Record actions and at least one `expect` or `value` assertion. Export the JSON.
3. Pass the same files and export to `run-swift`. Include one `@main App`, or use `--view` with a zero-argument root view.

```sh
./run-swift /path/to/Mine/*.swift --checks /path/to/export.json
./run-swift /path/to/Screen.swift --view Screen --checks /path/to/export.json
```

### Run a suite once

Put the named scenarios in one JSON object. For example, run the two Market scenarios from `experiments/arm-restore`:

```sh
examples=../../swift-host/examples
./run-swift "$examples/Market.swift" --checks "$examples/market.json" --jobs 2
```

For many trusted checks, add `--reuse-guests` to avoid translating the same Linux and Swift code in a fresh emulator for every test:

```sh
./run-swift "$examples/Market.swift" --checks /path/to/orders.json --jobs 2 --reuse-guests
```

| Options for 64 scenarios | App launches per architecture | Arm guests for checks | Maximum active checks |
| --- | ---: | ---: | ---: |
| No options | 64 | 64 | 1 |
| `--parallel 2` | 128 | 128 | 2 |
| `--jobs 2` | 64 | 64 | 2 |
| `--jobs 2 --reuse-guests` | 64 | 2 | 2 |

Use `--parallel N` for N independent **copies per scenario** or `--jobs N` for one copy and up to N concurrent checks. Don't combine them.
Start with one job per available CPU. With reuse, the controller assigns scenarios round-robin to at most N guests in input order.
If you have no more scenarios than jobs, no guest runs a second check.

### Results and isolation

Every check starts a new native x86-64 process and a new Arm process.
By default, each Arm process also has its own guest.
**Only use `--jobs N --reuse-guests` for trusted, synchronous apps that don't depend on isolation between kernels.**
The Arm app gets a fresh temporary filesystem, including `/tmp`, and read-only `/proc`. The guest removes that filesystem after the app exits.
The native process gets its own working directory, `HOME`, `TMPDIR`, and `XDG_CACHE_HOME`, as usual.
Don't use background processes, shared IPC, kernel settings, or files outside those directories to store state.
Tests on one guest share its kernel, clock, and PID space. No worker survives the command.

The controller boots Linux once per command and stops it before any app runs.
It saves device state separately from the two RAM banks (256 MiB and 16 MiB).
Each worker maps both read-only files privately. Linux copies pages as the guest writes to them.
The controller checks all three files again after all workers exit.

The Swift guest exchanges steps and complete traces over a dedicated virtio serial port.
The Linux driver moves blocks instead of sending each byte through an emulated UART.
Each QEMU has its own socket. The app's stdout and stderr stay in the guest.
The catalog still uses the UART.

The command prints one JSON report. `--output` also saves it to a **new file**.
`results` lists the original steps, copy number (`worker`), container-local `qemu_pid`, process exits, and decoded Arm `trace` in input order.
With `--jobs`, `parallel` and `worker` stay at one. `jobs` is the requested concurrency limit.
With reuse, `sequence` counts launches within each QEMU and `arm_pid` identifies the app process inside that guest.
App failures don't skip subsequent checks. Infrastructure errors such as a timeout abort the command.
`native_match` compares that trace to the native result. On a mismatch, inspect `native_trace` too.
Matching failed checks still fail. Look for `error` and `failed_step` (one-based), then inspect `trace.frames`.
The first frame is step 0. Each action adds a frame.

Exit 0 requires every guest to complete every check and match native Linux.
Exit 1 means a failed check, missing trace, or mismatched result. Input, build, and infrastructure errors return 2.
Nonzero app exits take precedence, starting with the first failed process pair and preferring Arm within that pair.
Signals appear as negative numbers in the report and as `128 + signal` on the command line.

### Limits and costs

- Use deterministic, synchronous code in the [Linux Swift subset](../../swift-host/README.md#compatibility).
  This tests app logic, not iOS, IPAs, or pixels. There is no package resolution or Apple SDK.
- `eventually` and common async work such as `Task` are rejected. The compiler check cannot detect all background work.
  Use `./vphone swift` from the repository root for delayed checks.
- `ObservableObject` and `@Published` work. The rest of Combine, `.onReceive`, `import UIKit` and recorded network responses are not built here.
- Each scenario fits in 32 KiB of JSON-encoded steps and a 1 MiB trace. The native timeout and guest console inactivity limit are 30 seconds.
- The runtime container defaults to the first two available CPUs and 1 GiB without additional swap.
  Set `ARM_CPUS=0 ARM_MEMORY=1g` for one CPU. Choose 1–20 workers according to memory.
  Start with four. With a 1 GiB runtime cap, 16 copies of a 17-step TrailKit recording left about 200 MiB free.
  At 20 copies there was little headroom. Longer traces and apps that write more RAM can exhaust the limit earlier.
  Reduce `--parallel` or `--jobs`, or raise `ARM_MEMORY` on memory errors. **These limits exclude Docker builds.**
- Allow several minutes and about 10 GB of free space for first setup.
  BuildKit downloads the compiler, static SDK, Linux kernel, and QEMU sources.
  It caches the Swift host and app separately. Changed Swift files or `--view` rebuild the app. Checks are runtime input.
  `build_ms` includes Docker builds and binary export. `setup_ms` includes guest boot. `replay_ms` includes both targets.
- Use a trusted local Docker daemon. Only explicitly selected regular Swift files and build support files enter the compiler context.
  The app compiles without networking. The runtime has no network and mounts only the temporary lab directory, read-only.
  Docker can retain source and binaries in its local build cache. Reports contain your inputs and view contents.
  Keep them private. This is not a sandbox for untrusted apps.

## Check the Market fixture

Run these commands from `experiments/arm-restore` in a full checkout of this fork. This optional check uses Docker BuildKit. It needs no local Swift installation.

```sh
./run-market > checkout.json
ARM_WORKERS=4 ./run-market > receipts.jsonl
./run-market --regression  # must exit 1: both targets expect $54 and see $57
python3 -B -m unittest -v test_swift test_market test_bench test_density test_jobs
```

The first build downloads the pinned Swift 6.2.3 compiler image and the [Static Linux SDK](https://www.swift.org/documentation/articles/static-linux-getting-started.html). Allow several GB of local Docker storage. The build checks the SDK archive against the [published checksum](https://github.com/swiftlang/swift-org-website/blob/main/_data/builds/swift_releases.yml). It compiles the same [Market.swift](../../swift-host/examples/Market.swift) and [Swift host](../../swift-host/) for x86-64 and Arm64. Both executables use musl. The compiler maps the host's `Glibc` import to `Musl` without editing the sources.

1. The controller boots the same Linux kernel and QEMU machine as the catalog test. A new initramfs contains the Arm executable and a small `/init`.
2. The controller checks the initial $24 view on both architectures. It stops Linux between app launches and prepares the private RAM base once.
3. Each restored worker receives the [recorded steps](market.json) over its virtio port. Its `/init` runs a fresh Arm process and returns `trace.json`. The controller compares every decoded frame and assertion with a fresh native process, then checks the receipt independently.

`ARM_WORKERS` accepts 1 (default), 2, 4 or 8. The first worker replays Mara's order. Other workers use distinct names and matching receipt expectations. Each output line contains a worker number, seven steps, and five view trees. `--regression` changes only the delivery fee calculation in a temporary source copy. Both apps must still return the same trace, but the fourth step fails.

Use this for trusted **Linux** app logic. It does not use an Apple runtime, verify screen pixels, or emulate iOS. It uses `cow`, not the optional translated-code cache. Each invocation builds its own guest state and removes it on exit. The end-to-end command includes setup, not just warm restore.

## What the catalog runs

Linux boots directly on QEMU `virt` with one Cortex-A72 vCPU, TCG, and 272 MiB of RAM. The static `/init` program builds a 64 MiB catalog of 8,388,608 products. It prices a cart **before** the save. The host verifies the total and stops the VM. Every new worker must observe the saved sequence number and both saved mailbox values.

- `c` prices 8,192 requested items subject to stock limits.
- `s` scans the full catalog for the value of low stock in one department. The host checks an independent sum over stock levels.
- `d` writes, checks, and restores a price on every 4 KiB catalog page before pricing a cart. The host requires all 16,384 writes. Restoring the old value does not undo a page copy.
- `f` adds one cent to the guest's cart total. The host still checks the correct total.

| Method | What a fresh QEMU receives | Main bank |
| --- | --- | --- |
| `zstd` | Standard migration stream via `zstd -dc` | New shared memfd |
| `raw` | Same stream without compression | New shared memfd |
| `anon` | Compressed stream | New anonymous RAM |
| `raw-anon` | Uncompressed stream | New anonymous RAM |
| `cow` | Device state and the small shared bank | Private mapping of a read-only file |

For `cow`, a staging QEMU loads the compressed stream once into a named, shared 256 MiB file and a separate, sealed 16 MiB memfd. It stays paused. QEMU's experimental `x-ignore-shared` migration option omits the named shared file but still transfers the memfd. The host releases zero-filled extents and makes the files read-only. Fresh workers open the main bank with `share=off,readonly=on,rom=off`. Linux faults in pages on demand and copies pages on write. No QEMU patches or migration-stream parsing are involved.

The guest places one locked page in each bank. After the first total, the Python controller maps the available pages from outside QEMU. It reads the guest's seed and writes a distinct reply through the worker's memfd. The guest must read its own reply even after every sibling has written. A private mapping of the main file must still show the saved value. A write through that private mapping must **not** reach the guest. Anonymous main RAM has no helper mapping. The harness checks the file digests again after all trials.

## Read the JSON lines

1. The first row reports one-time guest compilation, boot through a checked result, save, compression, optional conversion, and initial hashing. `sizes` lists logical and allocated bytes. The harness keeps all comparison files in tmpfs until exit.
2. Each trial reports `ms` from before worker creation through the last verified guest total. This includes process startup, migration, guest execution, and the host calculation. `launch_restore_ms` lists startup and incoming migration per worker. Concurrent times overlap.
3. After that first result, every guest prices more carts until the host releases it. The host samples each QEMU's `smaps_rollup` during this work and verifies CPU progress, counts, totals, and mailbox replies. `pss_kb` and `private_kb` sum resident KiB across QEMUs. Private includes both clean and dirty pages. RSS double-counts shared pages. `group_current` includes the controller and cached comparison files, even unused ones. `through_exit_ms` also includes this extra work, the 100 ms sampling interval, and cleanup.
4. Use only runs with a final `errors: 0`, `unchanged: true`, and the expected `completed` count. The default completes 140 checks. On cgroup v2, the final row also reports peak bytes across the run and memory events.

The data favors read-heavy checks. Each guest pays for pages it modifies. The experiment measures warm local files, not cold disk, full-system rendering, iOS, or a shared translation cache.

## Example results

Four simultaneous cart checks on an AMD EPYC cloud VM, two pinned host CPUs, 2 GiB cgroup, Debian Linux 6.12.122 guest, QEMU fork `5e20777`. Medians (minimum–maximum), six rounds per method with the same inputs and snapshot:

| Restore | Start to all verified totals, ms | Active QEMU PSS, MiB |
| --- | ---: | ---: |
| `zstd` | 1,088 (1,061–1,212) | 1,198 (1,194–1,202) |
| `raw` | 588 (546–640) | 1,199 (1,196–1,200) |
| `anon` | 981 (749–1,037) | 615 (610–618) |
| `raw-anon` | 217 (191–259) | 615 (611–618) |
| `cow` | 184 (163–195) | 249 (243–253) |

The initial boot and pre-save check took 2.02 seconds. Conversion from the compressed state cost 424 ms once. The sparse base and device stream used 112 MiB together. The separate eight-worker command completed all 96 checks and peaked at 642 MiB for the entire container, including setup.

Uncompressed input alone did not solve the memory problem. In a separate profile, both `zstd` and `raw` populated all 272 MiB of memfd RAM. QEMU [reads even zero pages](https://github.com/tobygodat/qemu-vphone/blob/5e2077710e9aaaaf2aa273e8f4cab1a08e594ab9/migration/ram.c#L3558-L3563) during stream restore. Anonymous memory avoided much of that cost. With `cow`, only the small bank needed a full copy.

The write-heavy check raised four-worker `cow` PSS to 443 MiB (434–445). Its latency of 244 ms (230–276) overlapped `raw-anon` at 228 ms (210–269). There was no clear latency win on this workload.
