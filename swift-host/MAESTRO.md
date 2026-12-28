# Run Maestro flows

[Maestro](https://github.com/mobile-dev-inc/Maestro) is a YAML format for mobile UI tests. Run a flow you already have against Swift source on Linux:

```sh
./vphone swift swift-host/examples/Market.swift --checks swift-host/examples/market.yaml
./vphone swift swift-host/examples/Market.swift --checks swift-host/examples/market.yaml -e BUYER=Ari
```

You get the same report, SVG screens, [offline replay](README.md#inspect-a-finished-run-offline) and exit codes as JSON checks. Each step in `report.json` names its file and line, such as `["maestro", "market.yaml:8", "assertVisible \"The garden box\""]`.

- **A folder** runs every `.yaml` file directly inside it except `config.yaml`, each as its own scenario.
- **`-e NAME=VALUE`** sets a variable. Shell variables that start with `MAESTRO_` work too. As in Maestro, a flow's own `env` wins over `-e`; write `NAME: ${NAME || 'default'}` to allow both.
- **`--timeout`** limits each command, on top of the time that command may wait.
- **Reading a flow needs PyYAML**: `sudo apt install python3-yaml` or `python3 -m pip install pyyaml`. JSON checks don't need it.

**An unsupported command or option stops the run before the app is built.** The command exits `2` and lists every problem with its file and line. Blocks for another platform (`when: platform: Android`) are skipped and not checked.

`--pack`, `--engine web`, `explore` and the browser recorder take JSON steps only.

## Matching and waiting

These follow Maestro's source at [0d41142](https://github.com/mobile-dev-inc/Maestro/tree/0d4114241c437a476bd0ae873bc3d219842cc225):

- `text` and `id` are regular expressions that must match completely, ignoring case. An invalid expression, or one equal to the text, matches literally.
- A text field matches by its content and by its placeholder. An `id` also matches the part after the last `/`.
- If several elements match, the first in reading order is used. `index` picks another, and `-1` is the last.
- `tapOn`, `assertVisible` and `assertNotVisible` wait up to 17 seconds, counted from the last command that acted. Optional taps and `when` or `while` conditions wait 7 seconds.
- An element counts as gone once it could not be found for half a second.

`inputText` and `eraseText` change the end of the text in the field you tapped last, or in the field the app focuses with `@FocusState`. They fail if there is none, or if the screen changed so that the field can't be identified.

## Where this differs from Maestro on an iPhone

A step that behaves differently or does nothing has an entry under `notes` in the report.

| Command | Here |
|---|---|
| `back` | Taps the navigation Back button, or fails if there is none. Maestro does nothing on iOS |
| `scroll`, vertical `swipe` | Move the largest list or lazy stack by 400 points, or by the distance between `start` and `end`. Without one, or at its end, they do nothing |
| `scrollUntilVisible` | Scrolls down, or up for `direction: UP`, 400 points at a time. At the end it waits for the element, up to 20 seconds in all. `LEFT` and `RIGHT` only wait |
| `tapOn` text or a disabled control | Passes and does nothing. The note says so |
| `inputText` | Arrives as one edit, not one per character |
| `hideKeyboard` | Takes the focus from the field |
| `pressKey: Enter` | Runs the `onSubmit` actions around the field and takes its focus, unless an action moved it. In a text editor or a vertical field it adds a line |
| `launchApp` | The first one uses the app that is already open. Later ones restart it and keep its files, unless `clearState` is set. Permissions do nothing |
| `takeScreenshot` | Each step already has an SVG. No PNG is written |
| `waitForAnimationToEnd` | Does not wait |
| `onFlowComplete` | Runs only if the flow passed |

Text comes from what the host draws, not from an iPhone's accessibility tree. An image matches by its symbol name, a text-and-image button by its text only, and a closed picker by its title but not its value.

These selectors are refused because the host lacks the data: `selected`, `traits`, `below`, `above`, `leftOf`, `rightOf`, `childOf`, `containsChild`, `containsDescendants`, `point` and sizes.

Inside `${}`, only a name, `NAME || 'text'` and comparisons with `==` or `!=` work. Other JavaScript is refused.

## What real flows use

On December 27, 2026 we counted commands in 7,995 different mobile flows, subflows included, from 363 public GitHub repositories with permissive licenses. GitHub search caps its results, so this is a sample. Few of these apps are written in Swift.

| Command | Repositories | Uses | Runs here |
|---|---:|---:|---|
| `tapOn` | 95.9% | 37,492 | Not `point` or relative positions |
| `launchApp` | 94.5% | 4,648 | Not `arguments` |
| `assertVisible` | 91.2% | 22,328 | Yes |
| `inputText` | 75.5% | 4,828 | Yes |
| `extendedWaitUntil` | 74.4% | 18,921 | Yes |
| `runFlow` | 69.7% | 15,541 | Yes |
| `assertNotVisible` | 55.9% | 4,234 | Yes |
| `scrollUntilVisible` | 52.3% | 4,454 | Yes |
| `waitForAnimationToEnd` | 47.4% | 5,894 | Yes |
| `hideKeyboard` | 39.7% | 1,314 | Yes |
| `swipe` | 36.9% | 1,381 | Vertical only |
| `takeScreenshot` | 36.4% | 6,175 | Yes |
| `back` | 33.1% | 1,177 | Yes |
| `pressKey` | 32.2% | 1,510 | Enter, Backspace and Back |
| `eraseText` | 31.4% | 664 | Yes |
| `stopApp` | 30.9% | 826 | Yes |
| `repeat` | 29.5% | 777 | Yes |
| `openLink` | 26.4% | 1,159 | No |
| `longPressOn` | 19.3% | 468 | No |
| `evalScript` | 17.6% | 1,006 | No |
| `clearState` | 16.3% | 184 | Yes |
| `scroll` | 16.0% | 319 | Yes |
| `runScript` | 13.8% | 469 | No |
| `retry` | 12.1% | 486 | Yes |
| `copyTextFrom` | 11.8% | 285 | No |
| `assertTrue` | 10.2% | 243 | No |
| `setOrientation` | 5.8% | 215 | No |
| `startRecording` | 5.2% | 158 | No |
| `stopRecording` | 5.2% | 158 | No |
| `setAirplaneMode` | 4.4% | 62 | No |
| `doubleTapOn` | 4.4% | 61 | Yes |

**This host accepts 39% of those flows as written**, or 54% averaged by repository. That means every command and option is supported, not that the app compiles here or the flow passes. The most common blockers are `openLink`, `tapOn` with a `point`, JavaScript and `launchApp` with `arguments`.
