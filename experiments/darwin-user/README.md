# Run Swift checkout tests without a phone

This experiment runs the same six checks on Linux twice. One executable uses
native Swift. The other uses Embedded Swift compiled for `arm64-apple-ios18.0`
and runs inside a small Unicorn process. Neither build needs an Apple SDK,
runtime, firmware, or a GPU.

**Use only the fixtures built here.** This is not a sandbox, an app loader,
or an iOS simulator. An ordinary Swift app needs a different ABI, dynamic
libraries, and system services. See [Embedded Swift's ABI](https://docs.swift.org/latest/documentation/embeddedswift/abi/).

## Run the demo

On Ubuntu 24.04, install `build-essential clang lld libunicorn-dev qemu-user
python3`. Put a [Linux Swift toolchain](https://www.swift.org/install/linux/)
on `PATH` for the Swift targets. The tested versions are Swift 6.2.3, LLVM
18, Unicorn 2.0.1 and qemu-user 8.2.2. Use the distribution's `ld64.lld-18`.
The linker bundled with this Swift release does not support iOS.

From this directory:

```sh
make demo
./build/runner --fork 8 build/checkout
```

Expect `checkout: 6/6 passed` twice from `make demo`, then once per child.
`Checkout.swift` calculates discounts and shipping in cents. `Checks.swift`
tests the threshold, rounding, and coupon cap. A failure exits with its
1-based case number. `--fork N` maps the fixture once, then starts up to 32
children before any guest code runs. The parent waits for all children and
propagates a failure. Children share standard streams.

For a build-once Linux worker, use `make -C experiments/darwin-user
build/runner build/checkout` from the repository root. Use
`experiments/darwin-user/run-checkout` as the app, or build and run
`experiments/darwin-user/build/native` for native Swift. Capture combined
output in each worker's `app.log`, check the app exit code, then run
`experiments/darwin-user/check-output` with `VPHONE_ARTIFACTS` set to
that worker's absolute output directory. Do not nest `--fork` inside worker
fanout.

## Verify and measure

```sh
make check               # no Swift required
make bench               # assembly fixtures, 15 samples per configuration
make bench-swift         # also measure the prebuilt checkout tests
python3 -B bench.py --runs 30 --swift  # after make bench-swift
```

`verify.py` checks exact output, propagated failures and malformed or
unsupported images. The assembly in `guest.S` builds as both Mach-O and
Linux ELF. `qemu-aarch64` runs the ELF, not the Mach-O. `compute` executes
the same five-instruction loop 33,554,432 times and prints the result.
`start` does one iteration. The two targets use different syscall sequences.

`bench.py` rotates execution order after an unreported warmup. Times include
process creation through output collection and exit, not compilation. Memory
is a separate sample after output, while workers wait for input. The JSON
lines give the median, range, and individual samples. Use summed proportional
set size (`Pss_KiB`), not summed RSS, for shared pages. Fork totals include
the parent. Memory does not represent a peak or a loaded app. A wrong
result, missing worker, or unexpected exit fails the benchmark.

## What runs

The loader accepts a thin, little-endian arm64 test executable with one
read-only executable `__TEXT` mapping, a fixed base, and `LC_MAIN`. It
supplies a 64 KiB stack. LLD emits `LC_LOAD_DYLINKER`, but these fixtures
have no imports or fixups and enter `_start` directly. There is no dyld,
Objective-C runtime, full Swift runtime, signing service, or framework layer.
Images with dependencies, signatures, encrypted content, or arm64e CPU
subtype are unsupported.

The runner handles `svc #0x80` with the Darwin call number in `x16`.
It supports `exit`, a one-byte stdin `read`, short stdout and stderr
`write` calls, and `getpid`. A bad descriptor tests the BSD carry flag
and error number. Thread and task self return distinct synthetic names.
The timebase trap writes a 1:1 ratio. There are no port rights, messages,
or kernel clock implementation. Unknown calls fail instead of succeeding
silently. Each guest has a 15-second wall clock limit.

References: XNU's [BSD calls](https://github.com/apple-oss-distributions/xnu/blob/main/bsd/kern/syscalls.master),
[Mach traps](https://github.com/apple-oss-distributions/xnu/blob/main/osfmk/mach/syscall_sw.h)
and [arm64 trap ABI](https://github.com/apple-oss-distributions/xnu/blob/main/osfmk/mach/arm/syscall_sw.h).
This directory ships source only. [Unicorn](https://github.com/unicorn-engine/unicorn)
and [QEMU](https://www.qemu.org/docs/master/user/main.html) are external
GPL dependencies. Review their licenses before redistributing binaries.
