# Record a Swift view test on Linux

From the repository root, run:

```sh
./swift-host/preview
```

Open the printed `http://127.0.0.1:…/` URL on the same machine. The command uses [Swift for Linux](https://www.swift.org/install/linux/) and Python 3.10+. The browser needs no extensions or external assets. Press Ctrl+C to stop.

Have a new [packed worker](../docs/HEADLESS.md#pack-checks-for-an-offline-worker)? Run `./vphone-check/preview` instead. It uses the bundled executable without Swift, Docker, or source files. Only the source preview supports `--watch`.

This is the [Linux Swift subset](README.md#compatibility), not an iOS runtime. By default, the preview compiles the selected app once. The screen comes from the same approximate SVG renderer as `swift-host/run`. Swift executes the actions and verifies the checks. The browser positions controls over the drawing and records the steps.

Select **Phone layout** by the view name for a light, 402 × 874 preview with centered content, compact controls and wrapping labels. The drawing grows vertically for long screens. Fields show one line; focus a field or use **Inspect** to see its full value. The preview draws text in [Inter](font/README.md), an open font, at widths close to those on an iPhone. It has no device fonts and no native layout engine.

When a list or lazy stack has rows out of view, **Scroll down** and **Scroll up** move it by 600 points and record a `scroll` step.

Use the wheel, a trackpad or a finger over a list or scroll view to scroll it, also sideways. The view under the pointer moves. Drag with the mouse to do the same as a finger. A button still gets its tap if you move less than 10 points. As on iOS, the view doesn't move by the first 10. At the end of the view, the wheel scrolls the browser's page. Each scroll is one [`pan` step](README.md#scroll-as-a-finger-does) with all its movements, however long it takes, and ends when the wheel rests for 150 ms.

Hold the mouse button on a view with a long press, or drag a view with a `DragGesture`. The screen follows your pointer, even outside the view. Changing windows cancels the gesture. In `--live` the same app takes each movement once. The default preview keeps an app open while you drag and replays the whole recording when you release. With `--watch` or a recorded wait, each movement replays the whole recording.

To pinch or rotate, hold Alt (Option on a Mac) and drag on a view with a `MagnifyGesture` or `RotateGesture`. Two dots show the fingers. A pinch on a trackpad, or Ctrl and the wheel, works too, but browsers report no rotation from a trackpad.

The recorder writes [`pointer` steps](README.md#gestures) for the press, moves and release. While Swift draws, the recorder keeps the newest waiting position. These steps count toward the 128-step limit. Use **Inspect** to check text covered by a gesture.

Switch layouts at any time in the recorder, including with `--watch`. Switching redraws the same Swift state without replaying actions or changing exported checks. The default recorder view, CLI captures and packed runs keep the 390-wide semantic drawing. The [offline HTML replay](README.md#inspect-a-finished-run-offline) opens complete captures in Phone layout and lets you switch back.

## Run each action once

Use `--live` to record in one running Swift app. Open the printed loopback URL in one tab.

```sh
./swift-host/preview --live swift-host/examples/Darkroom/*.swift
```

1. Enter `Mira` in **Your name**. Open **Night ferry** and select **Proof 18** to check the title.
2. Tap **Add copy**, enter `Matte` in **Paper finish**, and tap **Queue prints**.
3. Tap **Back** and select **Frame 18  ·  2 × Matte** to check the saved order.
4. Choose **Export JSON**. To verify the download in a fresh app, run:

```sh
./vphone swift swift-host/examples/Darkroom/*.swift --checks ~/Downloads/checks.json
```

A live check describes the running app, not a fresh test. The command above runs all the recorded actions again. Use only trusted code and test data. With a newly packed worker, use `./vphone-check/preview --live`, then `./vphone-check/run --checks ~/Downloads/checks.json` for the same app.

- Each edit runs once and gets its own step, including each keystroke that changes a field. Paste longer values as one edit. A later tap doesn't repeat earlier waits. **Wait for text** still drives the Swift run loop.
- **End session** stops the app and keeps the recording in the tab. **New recording** starts a fresh app and clears the steps. Export first. Closing or reloading the tab discards the recording. The server stops the app after two minutes without an action, even if the tab disappears.
- A failed check ends the session. You can export the failed step. After a crash, timeout, or lost connection, only steps with a Swift response remain. An interrupted action may have run. The recorder never retries it or replays the prefix.
- `--timeout` applies per live response. The same 128-step and 32 KiB limits apply to the recording. Use the default mode for **Undo** and **Replay**. Use `--watch` instead of `--live` to reload sources or import checks.

### Watch animations

After a tap, the live preview plays the app's animations and transitions at 60 frames a second. The app itself is already at the end, so you can tap again right away. The server sends each movement once, with only the parts of the picture that change. An endless animation, such as a pulsing dot, repeats its last round until your next action. A movement plays for at most 4 seconds, or 8 with an endless one. A `TimelineView` plays nothing more once it has built the same screen at least 30 times in a row and for more than 1.1 seconds. Nothing plays if your system asks for reduced motion.

The recording doesn't change: exported checks go straight to the final screens. To check a moment in between, add [`pump`](README.md#animation) to them by hand.

### Edit while you record

Add `--hot` to load your edits into the running app:

```sh
./swift-host/preview --live --hot swift-host/examples/Darkroom/*.swift
```

Save a change to the body of a function or computed property. **Patched** means that the running app has the new code and kept its state. Any other edit, such as a new `@State` property, [needs a restart](README.md#edit-the-app-while-it-runs). With no recorded steps, the app restarts by itself. Otherwise the session ends with **Restart needed** and the reason. Export the steps, then choose **New recording** to run the new code. If the code doesn't compile, the screen is locked until you fix it.

Values that the old code computed stay in the app, so check the exported steps in a fresh app as above. With `--hot`, the session ends after 30 minutes without an action.

## Open a local Xcode app project

Pass one [supported project](../docs/HEADLESS.md#run-checks-from-an-xcode-app-project) with a trusted, deterministic app. Record a flow, select **Export JSON**, then replay the download unchanged:

```sh
./swift-host/preview "My Store.xcodeproj" --watch
./vphone swift "My Store.xcodeproj" --checks ~/Downloads/checks.json
```

The preview reads the app target's Swift sources. It doesn't build with Xcode, run project scripts, resolve dependencies, or apply build settings. It [loads images, colors, strings and data files](RESOURCES.md). With `--watch`, editing one of those files, editing `project.pbxproj` or changing membership in the app's synchronized folder rechecks the recording. If the project becomes invalid, fix it and save again. Use `--view` only with explicit Swift files.

## Recheck on save

Use `--watch` only for **trusted, deterministic samples without external side effects**. Each open tab reruns the code on save and refresh.

```sh
./swift-host/preview --watch
```

Open the printed URL and record the checkout below. Leave the tab open while you edit `swift-host/examples/Market.swift`.

1. Change `delivery ? 6 : 0` to `delivery ? 9 : 0` and save. **Step 4 failed** marks the `$54` check. The new Swift screen shows `$57`. The last three steps did not run.
2. Replace `9` with `missingFee` and save. **Build failed** replaces the screen with the Swift diagnostic. The terminal shows the full compiler output.
3. Restore `6` and save. The receipt for Mara returns with **3 checks passed**. The seven steps stay intact.

If the price change was intentional, select **$57** on the failed screen instead. This replaces only the failed `expect` step and replays the entire recording. **Export JSON** saves the current test, even when it fails. It never updates your input file.

To start from an earlier export, pass one named recording. The preview reads the JSON once at startup:

```sh
./swift-host/preview --watch swift-host/examples/Market.swift --checks ~/Downloads/checks.json
```

Each tab keeps its own steps in session storage for this server session. Reloading replays them. Export before you close the tab, stop the server, or switch ports.

## Record and replay a checkout

1. Tap **+** and switch on **Local delivery**.
2. Type `Mara` in **First name**. Consecutive edits of one field become a single `enter` step.
3. Select **$54** on the screen. This checks the exact text with `expect`.
4. Choose **Inspect**, then select `delivery = "on"` to check the switch with `value`.
5. Tap **Place order** and select **For Mara** on the receipt.
6. Choose **Replay** to run every step from a fresh start. **Undo** removes the last step. **Reset** clears the recording.
7. Choose **JSON** to review the steps. **Export JSON** downloads `checks.json` once the recording includes an `expect`, `value`, or `eventually` check.

Run the downloaded file on another Linux machine with the same sources, or locally:

```sh
./vphone swift swift-host/examples/Market.swift \
  --checks ~/Downloads/checks.json --output runs/checkout
```

Use a new output directory each time. To see a failure, copy `Market.swift` and change `delivery ? 6 : 0` to `delivery ? 9 : 0`. Run the same checks against that copy. Step 4 should report `$57` instead of `$54` and exit with status 1.

## Wait for a delayed update

Try the [proof press fixture](fixtures/Press.swift). Its **Print proof** button starts a main-actor task that sleeps for 450 ms.

```sh
./swift-host/preview swift-host/fixtures/Press.swift --watch
```

1. Type `North Wind` in **Book title**. The disabled **Last print** field has the same `Title` placeholder. **Steps** shows one `enterEnabled` edit.
2. Tap **Print proof**. Select **Queued** on the screen to check the immediate result.
3. Choose **Inspect**. Type `Printed` in **Exact text**. Leave **Limit (ms)** at `2000` and choose **Wait for text**.
4. Check that **Last print** shows `North Wind`. **Steps** shows how long Swift waited and the limit.
5. Tap **Reset press** on the Swift screen. Select **Draft**, then choose **Export JSON**.

Run the downloaded test or reopen it in the recorder:

```sh
./vphone swift swift-host/fixtures/Press.swift --checks ~/Downloads/checks.json
./swift-host/preview swift-host/fixtures/Press.swift --watch --checks ~/Downloads/checks.json
```

To see a failure at step 4, choose **Check now** instead, or set a wait limit of `20` ms. The check fails with **Queued** still visible. **Inspect** lets you replace that check explicitly and replay the remaining steps. You can also export the failure unchanged.

### What the recording checks

- Selecting screen text, selecting a row in **Inspect**, and choosing **Check now** all check the current frame. Time spent in the browser doesn't advance the Swift task.
- **Wait for text** records `["eventually","Printed","2000"]`. Swift checks for the exact visible text and services the main run loop only if needed. It doesn't repeat the tap during the wait. Each subsequent replay starts over, including the wait.
- The limit is 1 to 60000 milliseconds, without leading zeros. The separate `--timeout` limit covers the entire replay in seconds. Allow time for all the waits. If the process times out, there's no final frame.
- The recorder uses `enter` for unique fields. For a shared title or identifier, it uses `enterEnabled` only when exactly one matching control is enabled. Two enabled matches still fail. A disabled parent counts. A `value` check can't disambiguate a shared target, so that row is unavailable in **Inspect**.

## Choose another view

Pass trusted Swift files with an `@main App`, or add `--view` for a root view with a zero-argument initializer:

```sh
./swift-host/preview swift-host/examples/Notebook.swift --view Notebook
```

Type a new note, choose **Save note**, then select its text. Use those same source arguments with `swift-host/run --checks … --output …`. Without `--watch`, restart the preview after source edits. Reloading discards the recording in this mode.

## Limits and privacy

- Use deterministic, side-effect-free samples. Without `--live`, each completed interaction replays the entire recording in a new process, including previous button actions. File writes or network calls can repeat. **This is not a sandbox.**
- With explicit files, watch mode follows only those paths, not directories or imports. It detects replacements and waits briefly for rapid saves to settle. It compiles private copies of the files, so `#filePath` differs. The [build cache](README.md#check-your-own-code) reuses the host and unchanged app builds. After an edit, it recompiles [only the affected files](README.md#check-your-own-code) of an app with several files.
- The server binds only to `127.0.0.1`. `--port NUMBER` picks a port instead of requesting a free one. The browser cannot change the app, supply paths, or upload code. Host and origin checks guard against unrelated websites, not other local programs. Don't expose or proxy the server.
- A recording supports 128 steps and a 32 KiB request body. `--timeout SECONDS` changes the five-second limit per replay. Use unique control titles or accessibility identifiers. **Inspect** lists the visible text and controls, not arbitrary Swift variables.
- Downloaded checks contain the recorded inputs and expected text. Use test data and keep the files private.

## Verify the recorder

Run `python3 swift-host/test_preview.py -v` for the API tests. With the Python Playwright package and `chromium` on `PATH`, the same command also drives Market, Notebook, and Press. It checks downloads, waits, timeouts, saves, build errors, refresh, and recovery. For example, with `uv` and a locally installed Chromium:

```sh
uv run --with playwright python swift-host/test_preview.py -v
uv run --with playwright python swift-host/test_preview_live.py -v
```
