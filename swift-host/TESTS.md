# Run an app's own tests

If your Xcode project has unit tests or UI tests, run them on Linux with one command:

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
- **Every test target of the app**, or only those you name with `--tests NAME`. If one doesn't compile, the others still run. Unit tests run first, then [UI tests](#ui-tests).
- **A Debug build.** `#if DEBUG` and your other Debug conditions are set, as when Xcode tests.
- **Unit tests inside the started app.** The command starts the app, waits for its first screen, and runs the tests in the same process. If the app crashes first, or shows something the host can't, no test passes.
- **In Xcode's order:** XCTest classes by name, then their methods by name, then Swift Testing, which runs its tests side by side.
- **With the app's resources and [packages](PACKAGES.md).** Files of the test target lie in the app's bundle, where `Bundle(for:)` finds them. If both have a file of one name, the app's counts, and the command says so.

After a crash, the rest runs in a new process that keeps the app's files. So does it after `--timeout` seconds without progress, 60 unless you set it.

**After an edit, only what changed compiles again.** An edit to a test file compiles its target. An edit inside a function of the app compiles that file, and leaves the test targets alone. A new or changed declaration in the app compiles them too.

Nothing reaches a network. A test that needs one fails or is skipped as its own code decides, or gets its answers from [`--responses`](RESOURCES.md#answer-requests-from-a-file).

## UI tests

UI tests run in a process of their own. Each `launch()` starts the app again, with the test's `launchArguments` and `launchEnvironment`, and keeps the app's files. The tests then find, tap and type as in Xcode:

```swift
let app = XCUIApplication()
app.launch()
app.buttons["Add"].tap()
app.textFields["Name"].typeText("Earl Grey")
XCTAssertTrue(app.staticTexts["Earl Grey"].waitForExistence(timeout: 2))
```

| Works | |
| --- | --- |
| The app | `launch`, `terminate`, `activate`, `state`, `wait(for:timeout:)` |
| Finding | queries by type, name, predicate, place, `children`, `descendants`, `containing` and `firstMatch` |
| Reading | `exists`, `label`, `identifier`, `value`, `placeholderValue`, `isEnabled`, `isSelected`, `isHittable`, `hasFocus`, `frame`, `snapshot()`, `debugDescription`, and waiting for each |
| Touching | `tap`, `doubleTap`, `press(forDuration:)`, the four swipes, `typeText`, sliders, picker wheels, and taps at a coordinate |
| Reports | `XCTAttachment`, screenshots, `XCTContext.runActivity`, and `measure` with `XCTClockMetric` and `XCTApplicationLaunchMetric` |

**A call that isn't supported fails its test and names itself.** These are other apps by bundle identifier, `XCUIDevice`, `typeKey`, dragging one element to another, two fingers, `pngRepresentation`, and other metrics.

Attachments lie in `swift-host/attachments` of the results directory. A screenshot is an SVG drawing, not a PNG.

### Differences from a simulator

- **What the system draws around an app isn't there**, such as the status bar, permission alerts and the share sheet. The keyboard has only its Return key.
- **Rows that a list has out of view don't exist**, as on iOS. In a `ScrollView` they exist but aren't hittable.
- `isHittable` tells whether the middle of an element is on the screen and not scrolled away. It doesn't see what lies on top.
- **A tap on a toggle by its label changes nothing**, as on iOS 27.2: it touches the middle of the row, not the switch. `app.switches["Gift"].switches.firstMatch.tap()` flips it.
- **An alert, a sheet, a full-screen cover, a menu or a confirmation dialog leaves the elements below it findable**, as on iOS: `exists` is true for them and `isHittable` false.
- **An alert closes when a test touches an element below it**, as on iOS: with its only button, or with Cancel. If it has several buttons and no Cancel, the test fails, because what iOS taps then is not recorded. A handler from `addUIInterruptionMonitor` is never called.
- **Sheets and other screens open at once, without an animation**, so a test looks at them sooner than on iOS. What the app does half a second later may not be there yet.
- `hasFocus` is false for every element, as on an iPhone without a hardware keyboard. The field with the keyboard has `value(forKey: "hasKeyboardFocus")`.
- How far a swipe scrolls is recorded for a swipe up over a whole screen at 500, 1000 and 2000 points a second. Other swipes use the same shares.
- An SF Symbol without a label goes by the name that iOS 27.2 speaks, recorded for 1,421 symbols: `plus` is "Add". Any other goes by its symbol's name.
- A launch takes milliseconds here, so a launch time can't be compared with one from a device.

## Differences from Xcode

These come from XCTest on Linux:

- **After `continueAfterFailure = false`, a failure ends the process of the test.** `tearDown` runs, but not an async one, and the next test starts in a new process.
- **A second `fulfill()` of an expectation isn't a failure**, unless you set `assertForOverFulfill`.
- `XCTExpectFailure` and `XCTIssue` don't exist. A target that uses them doesn't compile.
- `name` is `CartTests.testAdd`, not `-[CartTests testAdd]`.
- A test that throws names its first line, not the one that threw.

And these from this host:

- The screen isn't redrawn while a unit test runs. Models, timers, Combine and tasks work in real time.
- Texts come in one [language](RESOURCES.md) per run. In another language's folder, tests find its strings but no other files.
- Test targets that belong only to a Swift package don't run, nor do tests in Objective-C.
