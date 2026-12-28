# Run an app's own unit tests

If your Xcode project has a unit test target, run it on Linux with one command:

```sh
./vphone swift test "Tea Shop.xcodeproj"
./vphone swift test path/to/project       # a folder that holds one .xcodeproj
```

It needs [Swift for Linux](https://www.swift.org/install/linux/) on `PATH`, or add `--docker`. The toolchain brings XCTest and Swift Testing. Your sources and tests stay as they are.

```
PASS CartTests/testAdd (Tea ShopTests/CartTests.swift:18) 1 ms
FAIL CartTests/testPrices (Tea ShopTests/CartTests.swift:31) 2 ms
     Tea ShopTests/CartTests.swift:32: XCTAssertEqual failed: ("4") is not equal to ("5") -
SKIP CartTests/testSkipped (Tea ShopTests/CartTests.swift:47) 0 ms: needs a kettle
12/14 passed · 1 failed · 1 skipped · built · 1498 ms in Swift host
```

Exit `0` means that every test passed or was skipped. Exit `1` means that a test failed, one of several test targets didn't compile, the app didn't start, or there were no tests. Exit `2` is an input, build or host error, such as an app that doesn't compile, or tests of which no target does.

The results directory holds `summary.json`, which `--json` also prints, `swift-host/report.json` with every test, and `swift-host/app.log` with what the app and the tests printed.

## What runs

- **XCTest and Swift Testing**, with `@testable import`, async tests, tests on the main actor, and every form of `setUp` and `tearDown`. The compiler lists the tests, so a subclass also runs the ones it inherits.
- **Every unit test target of the app**, or only those you name with `--tests NAME`. If one doesn't compile, the others still run. UI test targets are named but don't run.
- **A Debug build.** `#if DEBUG` and your other Debug conditions are set, as when Xcode tests.
- **Inside the started app.** The command starts the app, waits for its first screen, and runs the tests in the same process. If the app crashes first, or shows something the host can't, no test passes.
- **In Xcode's order:** XCTest classes by name, then their methods by name, then Swift Testing, which runs its tests side by side.
- **With the app's resources and [packages](PACKAGES.md).** Files of the test target lie in the app's bundle, where `Bundle(for:)` finds them. If both have a file of one name, the app's counts, and the command says so.

After a crash, the rest runs in a new process that keeps the app's files. So does it after `--timeout` seconds without progress, 60 unless you set it.

Nothing reaches a network. A test that needs one fails or is skipped as its own code decides, or gets its answers from [`--responses`](RESOURCES.md#answer-requests-from-a-file).

## Differences from Xcode

These come from XCTest on Linux:

- **`continueAfterFailure = false` doesn't stop a test.** The code after a failed assertion still runs, so one mistake can show as several failures or a crash.
- **A second `fulfill()` of an expectation isn't a failure**, unless you set `assertForOverFulfill`.
- `XCTAttachment`, `XCTMeasureOptions`, `XCTMetric`, `XCTExpectFailure` and `XCTIssue` don't exist. A target that uses them doesn't compile.
- `name` is `CartTests.testAdd`, not `-[CartTests testAdd]`.
- A test that throws names its first line, not the one that threw.

And these from this host:

- The screen isn't redrawn while a test runs. Models, timers, Combine and tasks work in real time.
- `Bundle.main.localizations` is empty, and there are no `.lproj` folders to look up. Strings come in one [language](RESOURCES.md).
- Test targets that belong only to a Swift package don't run, nor do tests in Objective-C.
