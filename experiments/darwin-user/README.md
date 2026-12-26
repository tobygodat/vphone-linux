# Compare a Swift function on Linux and arm64

Give `compare` a pure Swift function and some expected results. It runs
each input natively on Linux and in a self-built arm64 Mach-O. The latter
uses Embedded Swift for `arm64-apple-ios18.0` inside a small Unicorn process.
Neither build needs an Apple SDK, Apple runtime, firmware, or GPU.

**Use only trusted source you wrote.** The native program runs with your
permissions. This is not a sandbox, an app loader, or an iOS simulator.
An ordinary Swift app needs a different ABI, dynamic libraries, and system
services. See [Embedded Swift's ABI](https://docs.swift.org/latest/documentation/embeddedswift/abi/).

## Try a function

On Ubuntu 24.04, install `build-essential clang lld libunicorn-dev python3`
and put a [Linux Swift toolchain](https://www.swift.org/install/linux/) on
`PATH`. The assembly benchmarks also need `qemu-user`. Tested with Swift
6.2.3, LLVM 18, Unicorn 2.0.1 and qemu-user 8.2.2. The Makefile prefers
Ubuntu's `ld64.lld-18` because Swift 6.2.3's bundled linker rejects iOS.

From the repository root:

```sh
cd experiments/darwin-user
./compare Shipping.swift 0=0 4999=499 5000=0
```

The last pair means that shipping is free on a $50 order. Try the wrong
answer to see both results:

```text
$ ./compare Shipping.swift 5000=499
FAIL input=5000 expected=499 native=0 arm64=0
```

To test your own rule, save one freestanding file as `Points.swift`.
Use this signature, or wrap your existing pure function in `evaluate`:

```swift
func evaluate(_ cents: UInt32) -> UInt32 {
    cents / 100
}
```

```sh
./compare Points.swift 99=0 100=1 4294967295=42949672
```

Each run reads the source once and builds both targets in a new temporary
directory. It reuses those executables for the remaining cases in that
invocation, then removes them. An old executable cannot stand in for a
failed build. Each case starts fresh processes.

| Exit | Meaning |
|---|---|
| 0 | Both targets match every expected result. |
| 1 | At least one mismatch. The output shows the input, expected result and both actual values. |
| 2 | Invalid arguments, build error, or execution failure. Inputs and expected values must be unsigned decimal integers from 0 to 4294967295, at most ten digits. |

Use integer calculations and value types that need no external runtime.
An `import Foundation` fails with `no such module 'Foundation'` in the
Embedded build. An unsupported signature produces a Swift compiler error.
Neither runs the tests. A trap or timeout is an execution error, not a
passing comparison.

## Run the checkout demo in parallel

From `experiments/darwin-user`:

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

To run the same demo under the [Linux test launcher](../../docs/HEADLESS.md),
start at the **repository root**. Build once, then let the launcher start
one process per worker:

```sh
p=experiments/darwin-user
make -C "$p" demo
./vphone test --backend linux "./$p/run-checkout" "./$p/check-output" --parallel 2 --output runs/arm64
./vphone test --backend linux "./$p/run-native" "./$p/check-output" --parallel 2 --output runs/native
```

Use fresh output directories on each run. Each wrapper verifies the source
and executable checksums before running. After edits, rebuild with `make
demo`. `check-output` compares each worker's `app.log` with the expected
line. Don't nest `--fork` inside this launcher.

## Verify and measure

```sh
make check               # no Swift required
make check-swift         # comparison, invalid input, import and stale-source tests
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

For reference, on an Ubuntu 24.04 AMD EPYC cloud VM (four logical CPUs,
15 GiB visible RAM), eight waiting checkout workers used the following
total PSS. These are medians and ranges over 30 interleaved trials on
the original experiment (`bfe995d`), with the tool versions above.

| Configuration | Median | Range |
|---|---:|---:|
| Native Swift | 11.30 MiB | 11.21–11.34 MiB |
| Separate Mach-O runners | 41.96 MiB | 41.95–41.97 MiB |
| Mach-O loaded once, then forked | 12.39 MiB | 12.35–12.40 MiB |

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
