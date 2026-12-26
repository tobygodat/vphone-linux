# Record a Swift view test on Linux

From the repository root, run:

```sh
./swift-host/preview
```

Open the printed `http://127.0.0.1:…/` URL on the same machine. The command uses [Swift for Linux](https://www.swift.org/install/linux/) and Python 3.10+. The browser needs no extensions or external assets. Press Ctrl+C to stop.

This is the [Linux Swift subset](README.md#compatibility), not an iOS runtime. By default, the preview compiles the selected app once. The screen comes from the same approximate SVG renderer as `swift-host/run`. Swift executes the actions and verifies the checks. The browser positions controls over the drawing and records the steps.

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
7. Choose **JSON** to review the steps. **Export JSON** downloads `checks.json` once the recording includes an `expect` or `value` check.

Run the downloaded file on another Linux machine with the same sources, or locally:

```sh
./vphone swift swift-host/examples/Market.swift \
  --checks ~/Downloads/checks.json --output runs/checkout
```

Use a new output directory each time. To see a failure, copy `Market.swift` and change `delivery ? 6 : 0` to `delivery ? 9 : 0`. Run the same checks against that copy. Step 4 should report `$57` instead of `$54` and exit with status 1.

## Choose another view

Pass trusted Swift files with an `@main App`, or add `--view` for a root view with a zero-argument initializer:

```sh
./swift-host/preview swift-host/examples/Notebook.swift --view Notebook
```

Type a new note, choose **Save note**, then select its text. Use those same source arguments with `swift-host/run --checks … --output …`. Without `--watch`, restart the preview after source edits. Reloading discards the recording in this mode.

## Limits and privacy

- Use deterministic, side-effect-free samples. Each update replays the entire recording in a new process, including previous button actions. File writes or network calls can repeat. **This is not a sandbox.**
- Watch mode follows only the selected files, not directories or imports. It detects replacements at those paths and waits briefly for rapid saves to settle. It compiles private copies of the files, so `#filePath` differs. The [build cache](README.md#check-your-own-code) reuses the host and unchanged app builds. A change to any selected source rebuilds the app as one module.
- The server binds only to `127.0.0.1`. `--port NUMBER` picks a port instead of requesting a free one. The browser cannot change the app, supply paths, or upload code. Host and origin checks guard against unrelated websites, not other local programs. Don't expose or proxy the server.
- A recording supports 128 steps and a 32 KiB request body. `--timeout SECONDS` changes the five-second limit per replay. Use unique control titles or accessibility identifiers. **Inspect** lists the visible text and controls, not arbitrary Swift variables.
- Downloaded checks contain the recorded inputs and expected text. Use test data and keep the files private.

## Verify the recorder

Run `python3 swift-host/test_preview.py -v` for the API tests. With the Python Playwright package and `chromium` on `PATH`, the same command also drives both examples, downloads and runs their checks, and tests saves, build errors, refresh, and recovery. For example, with `uv` and a locally installed Chromium:

```sh
uv run --with playwright python swift-host/test_preview.py -v
```
