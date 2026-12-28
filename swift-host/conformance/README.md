# Score the host against Apple

See how many of Apple's recorded screens and printed lines this host reproduces. From the repository root:

```sh
./swift-host/conformance/run                      # swiftc on PATH
./swift-host/conformance/run --docker             # pinned Swift image
./swift-host/conformance/run --engine web         # the second engine, in its own image
./swift-host/conformance/run StateID ListRows     # only these cases
```

The first run downloads [swiftui-reference](https://github.com/tobygodat/swiftui-reference) at a pinned commit. It holds small Swift programs and what they did in Apple's iOS Simulator. A full run takes about two minutes. One of them is CombineTiming, which waits in real time.

To show what a change does, save a result on `main`, then compare on your branch:

```sh
./swift-host/conformance/run --json > /tmp/before.json
./swift-host/conformance/run --compare /tmp/before.json
```

Exit codes: 0 when every chosen case matches, 1 when one does not, 2 when nothing could be measured. With `--compare`, 1 means that a match was lost, with or without its colors.

## Read the result

| Result | Meaning |
| --- | --- |
| match | Every compared screen, color and printed line agrees |
| matches, colors not compared | The same, but the recording also has colors, and at least one was not read here. Not a full match, so the exit code is 1 |
| differs | The line names the step, the item, our value and Apple's. A second line means that both the screens and the printed lines differ |
| does not compile | Starts with the first name that the host lacks. `--json` lists every name the compiler reported |
| crashed, timed out | Never a match, even if everything before it agreed |
| not comparable | What could be compared agrees, but it is less than half of the recording. Most are layout cases, where Apple recorded positions of labelled shapes |

The comparison is the reference's own `compare.py`. Lines that start with `~` have no fixed order on Apple either. Everything else must be equal. Text, buttons, toggles and fields are compared. Navigation titles are not.

**Frames have a separate score.** It counts the elements whose position and size are each within 1 point of Apple's, in the cases that ran. It never changes a case's result. The window is 402 by 874 points with a safe area of 62 above and 34 below. The web engine writes a `rect` for each element. For the default host, [layout.py](../layout.py) computes them from the trace, so apps pay nothing. If a screen has no positions, the run says so and names its recording. Its [text widths](../font/README.md) are close but not exact. Most of the scored elements are in text cases, and TextStyles, TextSizes and TextScripts were used to fit those widths, so read them apart from the rest. The web engine measures text by the same rules.

Each run that includes Studio also plays a step that is wrong on purpose. If the host accepts it, the command stops with exit code 2.

## What it does to a case

- The Swift language mode is the one Apple's compiler needed, given in the recording. Time zone and locale are UTC and US English, as in the recordings.
- Programs without a view run by themselves. Our Combine moves its timers only while a check waits, so `Clock.swift` keeps them moving in these programs. A program that needs more than Foundation and Combine is built with our other modules, such as UIKit or SwiftData.
- On screens with positions, elements are put in the recorder's order, top to bottom and then left to right. Text that is drawn but missing from the accessibility tree is left out, because Apple's recordings come from that tree. Without positions, elements stay in source order. In a stack whose children overlap or differ in height, that order can differ from Apple's without a real difference.
- A case with no app at all, such as ColorValues, gets the web engine's default profile instead of iOS. Its primary, secondary, accent and dark gray colours differ for that reason only.
- Some recordings hold colors, each read from one point of the iPhone's screen or from the letters of a text. With `chromium` on PATH, `colors.py` draws our screen at the same 3 pixels per point and reads the same place with the recorder's own code. A color may be off by 8 of 255, because iOS darkens glass towards its edges, and that of letters by 16. A point also counts as right if the color is there within 1 point, as for positions. On an edge, where one pixel holds a part of both sides, so does a mix of two colors that are there within 1 point. Colors after the first other difference are not judged.
- Without Chromium, and with the web engine, colors are left out. Such a recording never counts as a full match, and the result says how many colors were left out.
- A check that touches a disabled view or one without hit testing fails here, and so does `adjust` on a slider without steps. On iOS nothing happens then. If the recording shows no change after such a step, it counts as done.
- `["tap", "Add", "2"]` taps the second control with that name. Checks of your own can't do that: they need one control with the name.
- Apple's recordings hold what VoiceOver reads. So symbols without a label, views with `accessibilityHidden(true)` and the label of a stepper are left out, a switch without its label counts as a button and a toggle, and the buttons of a disabled stepper count as enabled.
- A recording that doesn't belong to its source and steps files is refused.

`--keep DIR` saves every trace and printed line. `--reference DIR` uses your own copy of the recordings.

Run the tests with `python3 tests/test_vphone_dswift_conformance.py -v`. They need `swiftc` on `PATH` and, the first time, a network.
