# Run a compiled UIKit interaction on Linux

Drip calculates pour-over water from a coffee dose and brew ratio. Its Objective-C code runs as an ARMv6 Mach-O executable in [touchHLE v0.3.0](https://github.com/touchHLE/touchHLE/tree/v0.3.0). Linux sends clicks to the emulator and reads the resulting pixels. No Mac, Apple SDK, firmware, GPU, or phone image is required.

This example targets **iPhone OS 3.1 APIs**, not a current iPhone. touchHLE implements part of UIKit and Foundation in Rust. This does not boot iOS or run arbitrary apps, modern SwiftUI binaries, IPAs, or XCUITest.

## Run once

On x86-64 Ubuntu 24.04, install a current stable Rust toolchain with Cargo and these packages:

```sh
sudo apt install build-essential git cmake clang libboost-dev libsdl2-dev libopenal-dev \
    xvfb libgl1-mesa-dri libglx-mesa0 python3-xlib python3-pil
```

From the repository root, choose a new output directory:

```sh
./examples/Drip/demo runs/drip
```

The first run downloads and builds the optional emulator under `examples/Drip/.build`. Allow several minutes and a few GB of free space. Set `CARGO_BUILD_JOBS=1` on a small builder. Later runs reuse touchHLE and recompile Drip.

Compare `before.png` (288 g) with `after.png` (323 g). The worker presses **−**, **Reset**, **+**, then **1:17**. `checks.py` compares all five sets of label values, the final preferences, the selection and gauge pixels, and both label regions. A failed launch, missing transition, or failed check exits nonzero. Inspect `app.log`, `display.log`, and `checks.log` in the output directory.

## Run in parallel

With the `vphone test` Linux runner, build once before fanout:

```sh
./examples/Drip/demo --prepare
./vphone test --backend linux ./examples/Drip/app.py ./examples/Drip/checks.py \
    --parallel 2 --output runs/drip-pair
```

Each process has a fresh Xvfb display, an X11 authorization cookie, and a separate touchHLE sandbox. Odd workers finish at 19 g and 1:17 (323 g water). Even workers take the opposite path to 17 g and 1:15 (255 g). Each numbered directory holds its own captures, emulator log, and `preferences.plist` saved by the guest on exit. Do not rebuild during a run.

## Check a regression

In a scratch copy, change `int water = dose * ratio;` in `Drip.m` to `int water = dose * ratio + 1;`. Run the demo again with a new output directory. It should render 324 g but exit nonzero because the check expects 323 g.

## What runs

Clang uses local declarations for the public methods Drip calls. `link.py` lays out this one non-PIC ARMv6 object, resolves its local pointers and branches, and emits external relocations for touchHLE. It is not a general linker or a device toolchain. The resulting `Drip.app` contains an executable and an `Info.plist`.

The demo pins the unmodified [MPL-2.0 emulator source](https://github.com/touchHLE/touchHLE/tree/8eb3418b3343bc1e3d1a330b55cb1d708a015721) and its Cargo lockfile. It uses system SDL2 and OpenAL, the release's open fonts, and Mesa software rendering. The sparse checkout omits the guest dylib directory and upstream tests. No emulator binaries or SDK files ship here. Run trusted inputs only: separate displays and working directories are not a security boundary.
