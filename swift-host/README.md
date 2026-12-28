# Check Swift views on Linux

Run real Swift actions without a phone, GPU, or Apple SDK. This tool compiles your source against a small, independent `SwiftUI` module. **It does not run iOS or an IPA.** Use it for logic and interaction tests, not pixel comparisons.

To [discover controls from the shell](#explore-a-screen-without-a-browser), run `./vphone swift explore --demo`.

To [record checks in a local browser](PREVIEW.md), run `./swift-host/preview` and open the printed URL.

To [watch and drive many live apps in one page](GRID.md), run `./vphone swift grid --demo` and open the printed URL.

To [inspect a finished run offline](#inspect-a-finished-run-offline), run `./swift-host/replay` with its output directory.

## Try the examples

Install [Swift for Linux](https://www.swift.org/install/linux/) and Python 3.10+. Put the toolchain's `swiftc` and `clang` on `PATH`. The batch launcher uses glibc 2.32 or newer and a linker that supports `--wrap`. We tested Swift 6.2.3 and 6.4.4 on Ubuntu 22.04 and 24.04 x86-64. Run from the repository root:

```sh
./swift-host/run swift-host/examples/Market.swift \
  --checks swift-host/examples/market.json --jobs 2 --output runs/market

./swift-host/run swift-host/examples/Notebook.swift --view Notebook \
  --checks swift-host/examples/notes.json --output runs/notes

./vphone swift swift-host/examples/TrailKit/*.swift \
  --checks swift-host/examples/TrailKit/checks.json --output runs/kit

./vphone swift swift-host/examples/Mixer.swift \
  --checks swift-host/examples/mixer.json --output runs/mixer

./vphone swift swift-host/examples/Rally.swift \
  --checks swift-host/examples/rally.json --output runs/rally

./vphone swift swift-host/examples/Darkroom/*.swift \
  --checks swift-host/examples/Darkroom/checks.json --output runs/prints
```

Open `runs/market/0001/000.svg` and `008.svg` to compare the initial screen with the receipt. To reproduce a regression, change the delivery charge from `6` to `9` in a copy of `Market.swift`. Run the first command with that copy and a **new** output directory. Step 6 expects `$54` and reports `$57`.

## Explore a screen without a browser

Use a trusted, deterministic app without external side effects. **By default, each new step starts the app again and replays every prior step.** Writes, requests, and waits can repeat. This is Linux source testing, not a sandbox.

Inspect the first screen with local Swift, or use an [extracted worker](../docs/HEADLESS.md#pack-checks-for-an-offline-worker) without a compiler:

```sh
./vphone swift explore --demo </dev/null
./vphone-check/run explore </dev/null
```

For your own source, replace `--demo` with [an app project](../docs/HEADLESS.md#run-checks-from-an-xcode-app-project) such as `Store.xcodeproj`, `App.swift Cart.swift`, or `Notes.swift --view Notes`. Leave stdin open to send steps. For example, let a Python agent find Market's input and the button it enables:

```sh
python3 - <<'PY'
import json, subprocess

with subprocess.Popen(["./vphone", "swift", "explore", "--demo", "--record", "order.json"],
                      stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as app:
    def screen(*step):
        if step:
            print(json.dumps(step), file=app.stdin, flush=True)
        reply = json.loads(app.stdout.readline())
        if not reply["ok"]:
            raise SystemExit(reply["error"])
        return reply["items"]

    start = screen()
    field, = [i for i in start if i.get("action") == "enter"]
    blocked = {i["target"] for i in start if i.get("disabled")}
    edited = screen(field["action"], field["target"], "Ari")
    buy, = [i for i in edited if i.get("action") == "tap" and i["target"] in blocked]
    screen(buy["action"], buy["target"])
    screen("expect", "For Ari")
    app.stdin.close()
    print(app.stdout.read(), end="")
    raise SystemExit(app.wait())
PY
./vphone swift swift-host/examples/Market.swift --checks order.json
```

For a packed Market worker, replace the command in `Popen` with `["./vphone-check/run", "explore", "--record", "order.json"]`. Replay with `./vphone-check/run --checks order.json`. Use a new recording path each time.

### Run each action once

Add `--live` after `explore` to keep one Swift process for this session. Add `--verify DIR` to check the recording in a fresh process before the command exits:

```sh
printf '%s\n' '["tap","more"]' '["expect","$48"]' |
    ./vphone swift explore --live --demo --record boxes.json --verify boxes
```

With a newly packed Market worker, use `./vphone-check/run explore --live --record boxes.json --verify boxes`. Neither mode starts a server. Each session has its own temporary directory. The shell discards app logs and exchanges steps and screens over private pipes.

Live mode keeps app state, **including globals**, until EOF or the first error. The host evaluates the view again before each step. If the visible content or controls changed independently, the host rejects a stale action and returns the current items. Only `eventually` services the main run loop. Clocks and background work can still advance between lines. A live recording captures your steps, not the timing or proof of reproducibility. Verify it before relying on it.

`--verify` needs `--live`, `--record`, and a directory that does not exist. After EOF, the command stops the live app, saves the recording, then runs the saved steps **once** in a new process of the same build. The directory has the same files as an ordinary check, so `./swift-host/replay boxes` works. Without `--verify`, nothing runs again. To check later or more than once, pass the recording to `./vphone swift swift-host/examples/Market.swift --checks boxes.json`.

### Edit the app while it runs

Add `--hot` to `explore --live`. Edit the sources, then send `["reload"]`. When only the bodies of functions or computed properties changed, the running app loads the new code and keeps its state:

```sh
./vphone swift explore --live --hot MyApp/*.swift --record checks.json --verify results
```

```json
["reload"]
{"ok":true,"step":3,"items":[…],"reload":"patched","ms":130}
```

`reload` in the reply says what happened:

- `patched`: the app runs the new code. The step number and `@State` stay.
- `restarted`: the edit needed a normal rebuild. `reason` says why. The new app starts at step 0 and the recording starts again.
- `unchanged`: only comments or spacing changed. The reply has no `items`.
- `failed`: the code does not compile, and `error` has the message. The old app keeps running, but takes no steps until you fix the code and reload.
- `needed`: you sent a step after saving a file, without a `reload`. The step did not run.

**A patched app keeps values that the old code computed.** Change `count += 1` to `count += 5` after one tap, and the count stays at 1 until the next tap. A value that your code caches while drawing also stays. `--record` and `--verify` use a fresh build of the saved files, so verify before you rely on a result.

These edits rebuild: a stored property or its initial value, a type, a signature, an import, a new function or file, project settings, and resources. So do functions that may call themselves, have overloads, use a macro, contain a local type, return `some View` with an explicit `return`, or may have run to create the first state, and changes to the actions of `.onAppear`, `.onReceive`, `.task` and `.onPreferenceChange`. **An edit that moves a child view with its own state also rebuilds**, for example a new `Text` above it or a view in its `.background`, because the app finds that state by position. So does an edit inside your own `extension View`. So does an edit to a value that decides whether such a child exists: a helper, local constant or argument behind an `if`, `switch` or `ForEach`. Lines below the child are fine. If a view makes a model object for its child or its environment, each reload restarts the app, because a redraw would replace the model. So does an edit after which an action would run again, for example a new value in `.onChange(of:)`. The check goes by name, so it sometimes rebuilds an edit that was safe.

After a patch, every body runs once, also those whose inputs did not change. So a patch can refresh text that [stays old in a normal run](#what-redraws), for example from a model that the view does not observe.

Apps built with `--hot` are not optimized and are separate from normal builds. Checks, packed workers and `explore` without `--hot` never use them. They share one library with Swift and the host, which takes about 90 MB in the cache and is built once. If that fails, or an app can't use it, the app gets its own copy and rebuilds take longer. Each patch stays in memory until the app stops. `--hot` needs the `SwiftParser` library of a Swift 6.2 or newer toolchain and `ld`. We tested 6.2.3 and 6.4.4 on x86-64.

### JSON lines protocol

`explore` emits one JSON object at startup (`step: 0`) and one per input line. Each input is a single [check step](#check-your-own-code), not a scenario or command wrapper. For example:

```json
["tap","more"]
```

- `ok` reports whether the current prefix ran, **not** whether you have a test. `items` lists semantic leaves in screen order. Each has a `kind` and `title`. For a nonempty field, `expect` sees its `value` rather than its placeholder. A switch's `value` is `"on"` or `"off"`. A text-and-image button's `value` is its symbol name.
- Controls have `disabled` (including disabled ancestors) and `target`. The host matches identifiers, accessibility labels and titles across all controls. The reply prefers a unique identifier, then a unique label, then a unique title. A `null` target means no unambiguous selector. Only actionable controls have `action`. Send `[action,target]` for `tap`, or append a string for `enter` or `enterEnabled`. The latter target is unique **only among enabled controls**, so `value` and plain `enter` remain ambiguous.
- The most recent screen replaces the previous one. `expect`, `value`, and `absent` never wait. Only `eventually` runs the main loop and reports `waited_ms`.
- On clean EOF, `--record FILE` saves the exact steps as one scenario named `Recording`, then emits a `recorded` reply. It requires at least one `expect`, `value`, or `eventually`. Without `--record`, EOF ends inspection without saving a test.
- `--verify DIR` adds one last reply after `recorded`. `verification` is the directory and `ok` is the fresh result. If the fresh run fails, the reply has `error`, `evidence` and the failed `step`, and the command exits `1`. A `null` step means that the app crashed or timed out, or that the check could not run. If the check could not run, for example because a source changed, the command exits `2`. The recording stays in every case. A reply without `verification` means no fresh check ran.
- The first failure stops the session without an export. A failed action or assertion exits `1` with `ok: false`, `step`, `error`, and the last items. Invalid input, a changed source or replay prefix, a build error, or a process timeout exits `2`. Restart after errors. Successful inspection or recording exits `0`.
- Limits: 128 steps, 32 KiB per UTF-8 line, and 32 KiB for the compact step list. `--timeout` allows 1–86400 seconds per complete replay (default 10). With `--live`, the limit applies separately to app startup, each response, and shutdown, not to time waiting for your input. No server or shared session. Only `--verify` writes SVGs. Keep replies and recordings private.

### Steer several live sessions from one command

Use `explore --live --sessions N` to keep 1–64 independent copies of the same app open. One local command supervises all the apps. Each has its own Linux process, state, and working directory. This requires Linux pidfd support (kernel 5.3+ and Python with `os.pidfd_open`). The limit is not a memory guarantee. Start small for large apps.

Try two Market sessions from the checkout. The script reads the controls from each screen, gives the two buyers different names, and checks both receipts.

```sh
python3 - <<'PY'
import json, subprocess
cmd = ["./vphone", "swift", "explore", "--demo", "--live", "--sessions", "2", "--record", "buyers.json"]
with subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as p:
    for _ in range(8):
        row = json.loads(p.stdout.readline())
        if not row["ok"]:
            raise SystemExit(row)
        i, step = row["session"], row["step"]
        name = f"Buyer {i}"
        if step == 3:
            print(i, "checked", name)
            continue
        if step == 2:
            action = ["expect", f"For {name}"]
        else:
            title = "First name" if step == 0 else "Place order"
            item, = [x for x in row["items"] if x["title"] == title]
            action = [item["action"], item["target"]]
            if step == 0:
                action.append(name)
        print(json.dumps([i, step + 1, action]), file=p.stdin, flush=True)
    p.stdin.close()
    print(p.stdout.read())
    raise SystemExit(p.wait())
PY
./vphone swift swift-host/examples/Market.swift --checks buyers.json
```

For a newly packed Market worker, use `["./vphone-check/run", "explore", "--live", "--sessions", "2", "--record", "buyers.json"]` and verify with `./vphone-check/run --checks buyers.json`.

To save memory on a newly packed Linux worker, add `--compact`. For example:

```sh
./vphone-check/run explore --live --sessions 128 --compact --record orders.json
```

This opt-in mode accepts 1–256 sessions. It starts a single-threaded launcher before Swift, the app, or its global initializers run. Each child gets the loaded executable pages by copy-on-write, then initializes Swift and the app independently. The children share the initial address layout, not writable app state. They use private pipes and directories. As with regular sessions, use only trusted apps.

Use the system libraries without `LD_PRELOAD`, `LD_AUDIT`, or `LD_LIBRARY_PATH`. The launcher refuses to fork if another executable initializer ran first or glibc reports threads. Allow at least `3 × sessions + 12` open files and room for two supervisors in addition to your apps. Start with a small count. Screens, histories, and app data also consume memory. Without `--compact`, the 64-session limit and separate executable launches still apply.

- Each screen adds `session` (1 through N). Read step 0 before sending the first command for that session. Replies across sessions may arrive in any order.
- Send `[session, next_step, check_step]` followed by a newline. For example, `[2,1,["tap","more"]]` sends the first action to session 2. Wait for its reply before sending step 2 to that session. You can steer another session during a wait.
- An app failure ends that session. You can keep using the others until EOF. A malformed command, wrong step number, or changed input file ends the whole command with `session: null`. Any failure prevents export.
- The step and history limits apply per session. The line limit includes the envelope. The internal Swift reply limit is 1 MiB per screen. Keep reading stdout: the command stops if output stalls for `--timeout` seconds.
- Close stdin to finish all sessions. `--record` saves one ordinary suite (`Session 1`, `Session 2`, …) only after clean exit, with an assertion in every session. The final `recorded` message reports the session count. Run the suite separately to verify it.

## Inspect a finished run offline

Pass the output directory from `./vphone swift`, a packed worker, or `./swift-host/run`. From a checkout, run:

```sh
./swift-host/replay runs/kit
```

With a new [packed worker](../docs/HEADLESS.md#pack-checks-for-an-offline-worker), use `./vphone-check/replay runs/kit` instead. No checkout is required.

Open `runs/kit/replay.html` in a browser with JavaScript enabled. To save elsewhere, add `--output review.html`. Choose a new filename each time.

By default, the file contains all runs and opens on the first failure. Choose a numbered run to inspect a repeat.

If the whole suite won't fit in one page, export one saved result instead:

```sh
./swift-host/replay runs/kit --run first-failure --output failure.html
./swift-host/replay runs/kit --run 2 --output second.html
```

`--run` counts from 1 in report order, including repeats. `first-failure` selects the first failed run in that order, not the first to finish. A missing position or an all-pass report with `first-failure` produces an error and no file. The exporter validates the full report but reads evidence only for the selected run. Its page shows the original position and that run’s verdict, not a suite verdict.

Select a step to see the last recorded screen at that point. **Before** and **After** compare consecutive captures. An immediate assertion reuses the preceding screen. A failed tap may have no new screen.

Complete recordings open in the recorder’s [Phone layout](PREVIEW.md). Clear **Phone layout** for the original 390-wide semantic drawing. Switching keeps the same run, step and side of the comparison. Neither drawing is a device screenshot. Checks use recorded values, not the drawing.

The command needs Python 3.10+, not Swift or a server. It reads `report.json` and redraws the recorded `trace.json` trees with the Linux host renderer. It ignores SVG files and absolute paths in the report. The browser runs no app code. Missing or inconsistent traces leave the worker verdict visible. A gap shows no screen until the next capture. A crash or timeout can leave only an error and a log.

**Keep the HTML private.** It contains scenario names, steps, entered values, screens, and error messages. For failures without a completion count, it includes up to the last 4 KiB of `app.log`. Review these before sharing. The command neither uploads results nor collects sources or environment variables.

Identical runs and screens share storage. Limits: 10,000 runs, 4,096 steps per run, 16 MiB each for the report and HTML, and 512 MiB of trace and log input. The replay skips individual traces over 2 MiB. The same limits apply with `--run`, including the size of the original `report.json`.

The page explains when only the semantic drawing is available. Phone layout needs a complete, supported trace with at most 4,096 nodes and 32,768 label and value characters per screen. The exporter omits the optional layouts if their decoded data exceeds 16 MiB or the page would exceed its limit. Browsers without `DecompressionStream` can still show the semantic drawings.

## Check your own code

Pass one or more trusted `.swift` files. Include one `@main App` with `WindowGroup { MyView() }`, or omit the app and pass `--view MyView`. The root must be a custom view with a zero-argument initializer for `--view`.

To select files from a [single-app Xcode project](../docs/HEADLESS.md#run-checks-from-an-xcode-app-project), use `./vphone swift App.xcodeproj --checks checks.json` or [record in the browser](PREVIEW.md#open-a-local-xcode-app-project) with `./swift-host/preview App.xcodeproj --watch`. The host runs Swift source without rewriting files, resolving packages, or invoking Xcode.

Write a JSON object with a nonempty list of steps per scenario. Each scenario needs at least one `expect`, `value`, `eventually` or [`did`](UIKIT.md#see-what-the-app-did) assertion.

```json
{
  "two boxes": [
    ["tap", "more"],
    ["expect", "$48"],
    ["enter", "First name", "Mara"],
    ["value", "First name", "Mara"],
    ["tap", "Place order"],
    ["absent", "Place order"]
  ]
}
```

- `tap` invokes a button, toggles a switch, follows a [link or Back](#navigate-between-screens), or calls a [single-tap handler](#list-rows-and-taps). `enter` replaces the whole text field value. `["submit", "Name"]` presses Return in a field: every `onSubmit` around it runs, the innermost first, and the field then loses its focus unless an action set it. Select a unique control by exact title, accessibility label or identifier. A missing, ambiguous, disabled, or incompatible target fails the action.
- An accessibility label adds a name and does not hide the title. `expect` and `absent` check visible text and labels, so an icon button labeled "Delete" passes both `["expect", "trash"]` and `["expect", "Delete"]`. On iOS, UI tests see only the label.
- If an input and a disabled result share a placeholder, write `["enterEnabled", "$0", "80"]` in your JSON. This requires exactly one **enabled** match, and it must be a text field. A disabled container also disables its children. Plain `enter`, `tap`, and `value` still count disabled matches. The recorder uses `enterEnabled` for this case and `enter` for unique fields.
- `["swipe", "Welcome", "left"]` turns a [page of a `TabView`](#tabs-and-tool-bars). `["swipe", "Night ferry", "left"]` shows a list row's trailing actions, and `"right"` its leading ones. Then tap one, such as `["tap", "Delete"]`. `["move", "Night ferry", "Harbor fog"]` drags a row to another row's place. See [Lists and forms](#lists-and-forms).
- `["scroll", "Row 90"]` scrolls a list or lazy stack until a text shows, and `["scroll", "300"]` by that many points. Rows out of view can't be tapped or checked. See [Scrolling and appearing](#scrolling-and-appearing).
- `["slide", "Volume", "0.5"]` moves a slider to a place on its track, from 0 to 1. `["adjust", "Guests", "up"]` presses a stepper or moves a slider that has a step, and `"down"` goes back. `["pick", "Due", "2026-09-25"]` sets a date picker, and `["pick", "Color", "#ff8000"]` a color picker. See [Sliders, steppers and pickers](#sliders-steppers-and-pickers).
- `["taps", "Photo", "2"]` taps a view several times quickly, `["press", "Photo", "0.8"]` holds a finger on it for that many seconds, and `["drag", "Card", "60 20"]` drags it that many points right and down. `["drag", "Card", "60 20 0.5"]` holds it for half a second first. If the view has no drag gesture, the scroll view around it follows the finger, less the 10 points a finger loses first on iOS, and a list with `.refreshable` that is pulled down far enough refreshes. See [Gestures](#gestures).
- `["appearance", "dark"]` switches the phone to [dark mode](#dark-mode), and `"light"` back.
- `expect` and `absent` check exact visible strings, including control titles and text field content or placeholders. `value` checks a field, a switch (`on` or `off`), a slider, stepper or picker, or the symbol name on a text-and-image button.
- `--repeat 32 --jobs 2` runs the suite 32 times, at most two app workers at once. The defaults are one run, one worker, and `--timeout 10` seconds per app process. The limits are 64 workers and 10,000 scenarios including repeats.

The command prints a JSON summary. Exit `0` means all checks passed. Exit `1` means a scenario failed. Exit `2` means a usage, input, build, or host error. `report.json` indexes the steps, outcomes, and captures. Each numbered directory has `app.log`, a `trace.json` tree after startup, actions, and eventual assertions, and SVGs named by step. Crashes and process timeouts may leave only the log.

Each scenario gets a fresh process, working directory, `HOME`, `TMPDIR`, and `XDG_CACHE_HOME`. **This is not a sandbox.** Code can access the network, environment, and host files. Keep outputs private. The build cache lives in `$XDG_CACHE_HOME/vphone-swift-host` (default `~/.cache/vphone-swift-host`). Delete it when no runs or prepared wrappers need it.

When the host needs rebuilding, it uses two Swift compiler jobs if Linux allows the process to use multiple CPUs. This can use more memory during compilation. With one CPU in the affinity mask, the host uses one compiler job. Each mode has its own cache entry. The host stays optimized.

After an edit to an app with two or more files, Swift recompiles the changed files and the files that depend on them, then links a new app. The host compares file contents, not timestamps. A new file list, compiler or host starts from scratch. Files with warnings compile again each time, so the warnings stay visible. After an error, the next build starts from the last good one.

Ordinary checks use `-Onone` for your app with release assertions, so `assert` stays off. Swift uses the same flags from the first check so that it can reuse unchanged files on an edit. The Clang importer keeps `-Os` so the app can reuse the host's C modules. CPU-heavy app code may run slower. Prepared apps, [packed workers](../docs/HEADLESS.md#pack-checks-for-an-offline-worker) and the grid use `-O`.

### Download a verified Linux host

On a fresh Linux cache, `./vphone swift` and `./swift-host/run` can download the compiled host from [this fork’s GitHub releases](https://github.com/tobygodat/vphone-linux/releases). Your app still compiles locally. No app file or name goes into the request. To skip the network and compile everything locally:

```sh
VPHONE_HOST_DOWNLOAD=0 ./vphone swift --demo
```

The runner looks for an exact match in [prebuilt.json](prebuilt.json): host sources and build script, compiler version and executable hashes, Linux target and CPU mode. An empty file list means no release is pinned. Each release covers the pinned Swift 6.4.4 Linux toolchain on x86-64 and Arm64 with two or more CPUs. A single CPU or another build variant still works from source. Docker keeps its network disabled. The web engine uses its own build.

Before opening the archive, the runner checks its SHA-256 against the checkout. The cache importer checks the module set, identity and individual files before installing either host. A missing match, failed download or failed check prints one line on standard error and the runner builds locally. A cached host needs no connection.

#### Refresh the release

Use a clean Linux checkout of a commit already on the fork. Docker needs two CPUs and support for both `linux/amd64` and `linux/arm64` (native or emulated). Run `./tools/release-swift-host --check /tmp/host-check` with a new directory to build and test both archives locally without publishing.

For a release, sign in to GitHub CLI and run `./tools/release-swift-host --publish`. It builds from the committed files with the pinned Docker image, imports into an empty cache, checks an app against both hosts, creates a release tagged `swift-host-<commit>` on `tobygodat/vphone-linux` and writes the checksums to `swift-host/prebuilt.json`. Review and commit that file. A change to the host or compiler disables the old match automatically.

Each zip has a manifest, the project and dependency notices, and two copies (ordinary and waiting) of `SwiftUI.a`, `Batch.o`, `Combine.o`, `include/SwiftUI.swiftmodule` and `include/Combine.swiftmodule`. The Swift toolchain, app, static runtime and Apple SDKs are not included. Keep the two previous releases (four older zip files) for rollbacks. Older checkouts compile locally if their release is gone.

### Start a fresh Linux worker with a compiled host

On the build machine, run `./swift-host/cache export hosts.zip`. This builds any missing modules for ordinary checks and for preview or `eventually`. Keep the archive private. It contains native code, not your app, app sources, Swift toolchain or a complete build cache.

Copy the archive to a trusted worker. **Import only archives you built and kept under your control.** The compatibility checks do not authenticate code.

```sh
./swift-host/cache import hosts.zip
./vphone swift --demo
```

Use the same host sources, target, Swift toolchain and CPU mode (one or multiple CPUs). The checkout, compiler and cache paths may differ. The first run still compiles your app. Other variants, such as Combine publishers, `@Observable`, `--hot`, packed workers and Maestro, build as usual. This does not populate the Docker or web engine caches.

The apps of a [grid](GRID.md) share one library instead, which holds the host, Combine and Swift itself. To take it along with the most common support modules, such as UIKit and Core Data, make a second archive:

```sh
./swift-host/cache export --grid grid.zip
./swift-host/cache import --grid grid.zip
```

It also has to match the static Swift libraries and the linker. A single check doesn't use it. No release has this archive yet, so `./vphone swift grid` builds the library on its first start.

### Platform checks

In your app's own files, `#if os(iOS)` and `targetEnvironment(simulator)` are true and `os(Linux)` is false, so the build takes the code you wrote for the iPhone. Swift packages still see Linux.

### Language mode

Swift files compile in Swift 6 mode. For a declared Swift 5 app, pass `--swift-version 5` to `./swift-host/run`. If the app target sets **Default Actor Isolation** to `MainActor`, add `--default-isolation MainActor`. An [Xcode project](../docs/HEADLESS.md#run-checks-from-an-xcode-app-project) supplies both settings itself.

**Use Swift 6.4 or newer to match Apple's Swift 6 errors for `@StateObject`.** Swift 6.4 rejects a memberwise initializer when a struct declares `@StateObject var model = Model()` and adds `View` in an extension. Apple Swift 6.4.4 gives the same error, and so does `--docker`, which uses Swift 6.4.4. A local Swift 6.2.3 or 6.3.3 accepts that code. To fix it, declare `View` on the struct itself or mark the struct `@MainActor`.

**Code outside the main actor can use views and state, as in older apps.** The host marks `View`, `App`, `Scene`, `ViewModifier`, `PreviewProvider`, `@StateObject`, `@ObservedObject`, `@EnvironmentObject`, `DismissAction` and `OpenURLAction` as Apple does. A call from code without an actor compiles in Swift 5 mode and gives a warning in Swift 6 mode.

- **Some warnings do not appear on Apple.** Apple ties `@State`, `Binding`, `@ViewBuilder`, `@Environment`, `@FocusState`, `@SceneStorage`, `@Bindable`, `PresentationMode`, `ToolbarItemGroup`, `@ToolbarContentBuilder`, `Alert`, `ActionSheet` and the binding of `@AppStorage` to no actor. Here they belong to the main actor, so Swift 6 mode warns about code that Apple accepts silently.
- **Using state from a background thread stops the app.** Apple updates the screen when `DispatchQueue.global().async { count = 1 }` sets a `@State`. Here `app.log` says "@State was set from a background thread". The same goes for reading it, for setting it through a `Binding`, and for `@SceneStorage`, `@FocusState`, `dismiss` and `openURL`. Move the change into `DispatchQueue.main.async` and check it with [`eventually`](#check-a-delayed-update).

## Run the app's own unit tests

`./vphone swift test Store.xcodeproj` runs the project's XCTest and Swift Testing tests in the started app. See [Run an app's own unit tests](TESTS.md) for what runs and what differs from Xcode.

## Run Maestro flows

If you already have [Maestro](https://github.com/mobile-dev-inc/Maestro) flows, pass the YAML file to `--checks`:

```sh
./vphone swift swift-host/examples/Market.swift --checks swift-host/examples/market.yaml
```

The report, screens and exit codes are the same as for JSON checks. A command this host can't run stops the flow before the app is built. See [Run Maestro flows](MAESTRO.md) for the supported commands and the differences from an iPhone.

## Check a delayed update

If a button starts a main-actor task, add `eventually` to the JSON you pass to `./vphone swift`. For example, check a message that starts as a draft:

```json
{
  "send": [
    ["expect", "Draft"],
    ["tap", "Send"],
    ["eventually", "Sent", "2000"],
    ["tap", "Clear"],
    ["expect", "Draft"]
  ]
}
```

`eventually` checks exact visible text like `expect`. The last string limits the wait in milliseconds of app time (`"1"` to `"60000"`, no leading zeros). A match returns immediately. Otherwise the host services the main run loop and rebuilds the same root until it sees a match or reaches the deadline. It never repeats the tap. A brief intermediate state can escape observation.

**Checks skip time between timers.** After ready work runs, the host advances to the next deadline, runs the work due there and checks the screen again. It includes work due exactly at the limit. For example, a task that sleeps for two seconds can pass the check above without spending two real seconds asleep. A limit of `"1999"` fails that check.

These calls in your Swift sources share the check clock:

- `Task.sleep(nanoseconds:)` and `Task.sleep(for:)` or `Task.sleep(until:)` with the continuous or suspending clock.
- `DispatchQueue.asyncAfter`, including work items and wall-clock deadlines.
- `Timer.scheduledTimer(withTimeInterval:repeats:block:)` on the main thread and timers added to the main run loop in default or common mode.
- [Combine timing operators](#combine).

In these checks, direct reads of `Date()`, `Date.now`, `ContinuousClock.now`, `SuspendingClock.now`, `DispatchTime.now()` and `DispatchWallTime.now()` advance with the timers. Each run starts at the current time, not a fixed date. The host compiles extra overloads alongside the app. It does not change the system clock, other modules, custom clocks or code already compiled into libraries.

The browser preview, live sessions, grid and Maestro flows keep real time. So do checks with `--responses`, and checks of an app with a wait that the host can't move: `Thread.sleep`, `sleep`, a wait with a timeout, `DispatchSource.makeTimerSource`, a `Timer` with a selector, a `CADisplayLink`, sound or video playback, or a Swift package with timers of its own. A jump could otherwise pass a pending answer or a sleeping worker. With no timer to advance to, the host waits for real work. A jump does not unblock a thread or finish external I/O.

Only this step waits. `expect`, `value`, and `absent` still check the current tree immediately. With [`--responses`](RESOURCES.md#answer-requests-from-a-file), the host also finishes started work after each action. In the browser, choose [**Inspect** → **Wait for text**](PREVIEW.md#wait-for-a-delayed-update) to record `eventually`.

The first suite that uses `eventually` builds a separate cached variant with Foundation's run loop. Apps with `@Observable` also get their own variant, so that others don't load the Observation library. Ordinary CLI suites keep the smaller host. The browser preview and prepared wrappers include wait support because you can change their checks without rebuilding.

The assertion's frame includes `waited_ms` in `trace.json`. It counts app time, including any jump. On an assertion timeout, the command exits `1` and reports the last visible strings and SVG. Set `--timeout` in **real seconds** above the wall time needed for the scenario. That independent process limit can stop a blocked app before it writes a trace.

Run `python3 tests/test_vphone_dswift_eventually.py -v` to check delayed updates, cancellation, and failures through the CLI.

## Run a batch

For multiple scenarios, the command loads the compiled executable once. A single-threaded supervisor forks each worker **before** the Swift app enters `main`. The workers share loaded library pages, not app state. Each worker runs the actions and assertions, then writes its trace. The command draws every SVG from that trace and exits after the workers finish. No daemon stays running.

Shared libraries can run initializers at load time. Keep per-scenario setup in your app, not in a native library constructor. The host launches separate executables for single scenarios, prepared wrappers, and runtimes that start threads before `main`.

To measure a warm batch, run `python3 swift-host/bench_fanout.py` from the checkout. The script times three complete commands, each with 128 scenarios and two workers. It checks each trace and all 576 SVGs against a serial run after the timer stops. Pass `--reference /path/to/other/checkout/swift-host/run` to compare outputs with another revision.

## Use the Linux backend of `vphone test`

If your checkout includes `vphone test --backend linux`, prepare the executable once on the same machine. The wrapper runs the checks itself, so `/usr/bin/true` suffices as the outer post-check.

```sh
mkdir -p runs
./swift-host/run swift-host/examples/Market.swift \
  --checks swift-host/examples/market.json --prepare runs/market-app
./vphone test --backend linux ./runs/market-app /usr/bin/true --parallel 2 --output runs/fanout
```

Each worker runs the suite serially under `$VPHONE_ARTIFACTS/swift-host`. The wrapper references this checkout, the checks file, and the cached app. Prepare a new wrapper after editing Swift.

## Compatibility

For apps that use third-party packages, see [PACKAGES.md](PACKAGES.md).

| Supported | Limits |
| --- | --- |
| Custom `View` bodies, `if`, `if let`, `Group`, `List`, `ForEach`, `VStack`, `HStack`, `Spacer`, `Divider` | One window. Views rebuild synchronously after actions. |
| [`ScrollView`, `ScrollViewReader`, `LazyVStack`, `LazyHStack`, `LazyVGrid`, `LazyHGrid`, `onAppear`, `onDisappear`](#scrolling-and-appearing) | `defaultScrollAnchor` sets where one starts and stays. `scrollPosition` follows and sets the place, and `scrollTargetBehavior` says where one rests. No pinned headers. |
| [`GeometryReader`, `GeometryProxy`, `coordinateSpace`, `onGeometryChange`](#read-a-views-size-and-position) | Phone layout, even when the picture uses the default layout. No 3D transforms. |
| [`ZStack`, `frame`, `aspectRatio`, `fixedSize`, `background`, shapes, colors as views](#layers-frames-and-shapes) | Rectangle, plain and uneven rounded rectangle, circle, capsule, ellipse and [`Path`, shapes of your own and `Canvas`](#paths). |
| `safeAreaInset`, `safeAreaBar`, `safeAreaPadding` | Places follow recordings from an iPhone simulator. A flexible bar takes its ideal size, which is a guess. No blur behind `safeAreaBar`. |
| `Grid`, `GridRow`, `ViewThatFits` | Places as recorded from Apple. |
| `alignmentGuide`, `AlignmentID` | In stacks, `ZStack`, frames, overlays and backgrounds. Not in `Grid`, lazy stacks or list rows. |
| `Layout`, `LayoutValueKey`, `AnyLayout`, `HStackLayout`, `VStackLayout`, `ZStackLayout`, `GridLayout` | The app's code runs while the app does. `sizeThatFits` is also asked for a width or height of 0, where iOS doesn't always ask. The cache is made anew after each change. No `explicitAlignment`. |
| `glassEffect`, `GlassEffectContainer`, `.buttonStyle(.glass)`, `.glassProminent` | Glass takes the color that Apple gives it over what is behind it, without blur, bent edges or shadow. Colors of clear and tinted glass in dark mode, and of translucent tints, are estimates. Glass shapes never merge. |
| [`overlay`, `shadow`, `opacity`, `clipShape`, `mask`, `offset`, `scaleEffect`, `rotationEffect`, `rotation3DEffect`, `blur`, `saturation` and other color effects, `blendMode`, gradients, strokes](#effects-and-styles) | No inner shadows. |
| `Table` | As recorded on an iPhone: only the first column, as a plain list without headers. A touch selects a row, and a sort order set from code calls `onChange`. |
| `ToolbarTitleMenu`, `toolbarRole`, `listItemTint` | An inline title opens the menu under `Title, Actions Menu`; a large one stays plain text. `listItemTint` tints controls in the rows too. `toolbarRole` changes nothing. |
| [`NavigationStack`, `NavigationSplitView`, `NavigationView`, `NavigationLink`, Back](#navigate-between-screens) | A split view is one stack, as on an iPhone. |
| Root and child `@State`, `$` projections, `@Binding`, `Binding(get:set:)` | Declare state directly on a view, not on the app. State lasts only within a scenario. |
| `@StateObject`, `@ObservedObject`, `ObservableObject`, `@Published` | [Root and child models](#child-state), created when the view is installed. `$model.name` is a binding. A view [runs again](#what-redraws) when a model it observes changes. |
| [`import Combine`](#combine), `.onReceive` | Subjects, operators, `Timer`, `NotificationCenter` and `URLSession` publishers. Timing operators run only during `eventually`. |
| Foundation through `import SwiftUI` | Linux Foundation. Apps that use only its basic types do not load the full library. |
| [`Color`, `Font`](#colors-and-fonts) | Named, RGB, HSB and gray colors with opacity. Text styles, exact sizes, weights and designs. |
| [`lineLimit`, `multilineTextAlignment`, `minimumScaleFactor`, `lineSpacing`, `truncationMode`, `textCase`, `underline`, `kerning`, `Text + Text`](#text-and-progress) | `allowsTightening` has no effect. No text inside interpolations, dates or timers. |
| [Markdown in string literals](#markdown-in-string-literals) | Bold, italic, code, strikethrough, links and entities. Links can't be opened. |
| [`ProgressView`](#text-and-progress) | Bar and spinner. No movement, own styles or timer intervals. |
| `Gauge`, `gaugeStyle`, `GaugeStyle` | The system styles for iPhone and your own. Frames follow recordings from an iPhone simulator; bar thickness and the text size inside rings are estimates. |
| [`Animation`, `withAnimation`, `animation`, `transition`](#animation) | Checks that [`pump`](#animation) see the moments in between. Others go straight to the final screen. [`preview --live`](PREVIEW.md#watch-animations) plays them. No symbol effects. |
| [`TimelineView`, `matchedGeometryEffect`, `KeyframeAnimator`, `PhaseAnimator`](#timelines-keyframes-and-phases) | They move with the clock of `pump`, and in `preview --live`. |
| String `Text`, `Image(systemName:)`, `Button`, `Toggle`, `TextField`, `onTapGesture`, `disabled`, `accessibilityIdentifier`, `accessibilityLabel`, `accessibilityElement` | Symbols draw as [open stand-in icons](icons/README.md), not Apple's. No gesture recognition, keyboard events, coordinate hit testing, or accessibility service. |
| [`Slider`, `Stepper`, `DatePicker`, `ColorPicker`, `labelsHidden`](#sliders-steppers-and-pickers) | A check sets the value. No calendar or color panel opens. No `format:` or `CGColor` forms. |
| [`List`, `Form` and `Section` styles, row insets, separators, backgrounds, `onDelete`, `onMove`, `swipeActions`, `EditButton`, `List(selection:)`](#lists-and-forms) | No full swipe. |
| [`Form`, `Section`, `Picker`, `@FocusState`, currency fields](#forms) | A currency field takes a `Double`. `Text(_:format:)` takes any `FormatStyle`; numbers follow [the locale of the environment](#forms). `Bool` focus. |
| [`onTapGesture`, `onLongPressGesture`, `DragGesture`, `MagnifyGesture`, `RotateGesture`, `TapGesture`, `LongPressGesture`, `@GestureState`, `gesture`, `highPriorityGesture`, `simultaneousGesture`, `allowsHitTesting`](#gestures) | Touches go to the middle of a named view. Pinches and rotations have no velocity. |
| `font`, `bold`, `foregroundStyle`, `foregroundColor`, `background`, `padding`, `cornerRadius`, `buttonStyle`, `tint` | They apply [in the order you wrote them](#layers-frames-and-shapes). |
| [Color and image sets, strings, data files, fonts, `URLSession` types](RESOURCES.md) | One language per run. Requests stay offline, or get [answers from a file](RESOURCES.md#answer-requests-from-a-file). No PDF images. |
| [`import CoreData`](#core-data) | Managed objects, relationships, predicates, `@FetchRequest` and classes from the model file. Stores live in memory. No migrations, undo or iCloud. |
| [`import SwiftData`](#swiftdata) | `@Model`, `@Query`, `#Predicate`, relationships, unique values and model actors, on the Core Data above. No migrations, history, undo or iCloud. |
| [`import CoreLocation`, `CoreLocationUI`, `MapKit`](#locations-and-maps) | Coordinates, distances, regions, and maps with markers on a plain ground. No location, map pictures, search or directions. |
| [`import Charts`](#charts) | Bars, lines, areas, points, rules, rectangles and pies with axes, legends, annotations and selection. No 3D, scrolling or function plots. |
| `import os`, `OSLog` | `Logger` and `os_log` write to the app log, private values too. Locks work. Signposts do nothing. No `OSLogStore`. |
| [`import AVFoundation`, `AVKit`, `AudioToolbox`, `Speech`](#sounds-films-and-speech) | Players, the audio engine, speech and the audio session, all silent. No recording, and an app finds no camera. |
| [`import WebKit`](#web-pages) | `WKWebView` names the page. No page is loaded and no script runs. |
| `import AuthenticationServices` | Web sign-in, Sign in with Apple, saved passwords and passkeys. Nothing is shown, and every request ends as if the person had closed it. No security keys or credential extensions. |
| `import Accelerate` | vDSP, vForce, and the BLAS and LAPACK calls that Swift packages make, with real results. No eigenvalues, vImage, BNNS or sparse matrices. |
| `import Vision` | Requests run and find nothing: no text, rectangles, faces or barcodes. |
| `import VisionKit` | No camera scans. `isSupported` is `false`, and a document camera names itself and has a Cancel button. |
| `import QuickLook` | `QLPreviewController` and `quickLookPreview` name the file and don't open it. Done closes them. |
| `import ActivityKit` | Live Activities start, update and end, and `["did", "activity", "start OrderAttributes"]` finds one. Nothing is shown and no push token comes. No alerts for updates. |
| `import BackgroundTasks`, `backgroundTask` | Requests are taken and can be listed. No task starts, because the app is always in front. |
| `import EventKit`, `EventKitUI` | Events, reminders, alarms and repeat rules as values. Access is always refused, so nothing is found and saving fails. The event editor is a placeholder with Cancel. |
| `import Photos` | Access is always refused, so saving fails with `PHPhotosError.accessUserDenied` and the block of `performChanges` never runs. Albums and photos can't be fetched. |
| `import Network` | `NWPathMonitor` reports Wi-Fi, once. No socket is opened: a connection waits with `ENETDOWN`, a listener fails with it, and a browser finds nothing. |
| `import WeatherKit` | All the values and queries. Every request fails with `WeatherError.unknown`, and a check prints a `Not real:` line. |
| [`import CoreBluetooth`, `MultipeerConnectivity`, `MessageUI`](#bluetooth-nearby-devices-and-mail) | Bluetooth is unsupported, no device is nearby, and mail and messages can't be sent. |
| [`import UserNotifications`](#notifications) | Requests, triggers, categories and settings. Permission is refused and nothing is shown. |
| [`import AppIntents`, `CoreSpotlight`](#app-intents-and-spotlight) | Buttons and toggles run intents in the app. No Siri, Shortcuts or Spotlight, no schemas, and no `EntityPropertyQuery`. |
| [`import CloudKit`](#cloudkit) | Records, references, shares and queries as values. Every request fails as on an iPhone that is signed out. No `CKSyncEngine`. |
| `import Security` | Passwords in a keychain that is empty when a run starts. One saved with access control is given without asking the person. No keys, certificates or passwords shared with a website. |
| `import LocalAuthentication` | `LAContext` on a device where no Face ID or passcode is set up, so every request fails. No `evaluateAccessControl`. |
| `import UniformTypeIdentifiers`, `MobileCoreServices` | `UTType` with its names, tags and parents. [`fileImporter`, `fileExporter` and `fileMover`](#files-and-health-data) open no file browser. |
| `import HealthKit` | [An empty store that refuses the app](#files-and-health-data). |
| `import simd` | Vectors of 2 to 4 numbers and their usual functions. No matrices or quaternions. |
| [`UIColor`, `UIFont`, `UIImage`, `UIScreen`, `UIDevice`, `UIPasteboard`, haptics, opening URLs](UIKIT.md) | Values, services, app and scene delegates, and [common UIKit views](UIKIT.md#show-uikit-views-in-swiftui) through `UIViewRepresentable` and `UIViewControllerRepresentable`. |
| Semantic tree and 390-unit-wide SVG | Text in [Inter](font/README.md), at widths close to an iPhone's. The [browser recorder](PREVIEW.md) and [offline replay](#inspect-a-finished-run-offline) also offer **Phone layout**. Assertions inspect the tree, not text clipping or pixels. |

To see how much of the SwiftUI in 131 real apps this covers and what to add next, run [`./swift-host/coverage/run --docker`](coverage/README.md).

Unsupported APIs normally fail at compile time. No frames between animated states, other lifecycle callbacks, persistence emulation, or Apple services. Linux conditional compilation and Linux Foundation behavior apply.

### Color-backed stacks

Run `./swift-host/preview swift-host/examples/Rally.swift`. Tap **Bay +1**, then **Moss +1**. The score goes from 0 : 0 to 0 : 1 to 1 : 1. The court and the serving team's button turn blue, then green.

`edgesIgnoringSafeArea(.all)` lets a background fill the canvas. A gradient mixes its colors as Apple does, with stops or without.

`trace.json` stores what modifiers do as `steps` on each node, in the order you wrote them. The padded area of a button with a colored label is its tap target. Text checks don't assert colors.

### Layers, frames and shapes

```swift
ZStack(alignment: .bottomTrailing) {
    Color.mint.ignoresSafeArea()
    Text("Card").padding().background(RoundedRectangle(cornerRadius: 12).fill(.white))
    Button("Add") { count += 1 }.padding().background { Circle().fill(.yellow) }
}
```

[layout.py](layout.py) places every screen by SwiftUI's rules: each view gets a proposed size, answers with its own, and modifiers apply in the order you wrote them. In Phone layout, frames match those recorded on an iPhone 17 Pro with iOS 27.2 to within a point. [Text](font/README.md) is measured with the open font Inter, corrected toward iOS: most labels up to 22 points are within a point too, and large titles are often a little further off. `tests/fixtures/layout` has the recorded apps. `tests/fixtures/lists` has those for [lists](#lists-and-forms). Navigation bars and controls were not compared.

Runs saved by older versions of the host may hold screens without `"ordered": true`. They keep their simpler drawing.

In a scroll view, where no height is proposed, `.frame(minHeight: 60)` makes a color, a chart or a `GeometryReader` 60 high, as recorded.

A background's controls and texts come before those of the view in front of it, in `trace.json` and in checks. A check can tap a control that another view covers. Materials are flat translucent colors without blur. `firstTextBaseline` aligns bottoms.

### Effects and styles

```swift
Circle().trim(from: 0, to: 0.7)
    .stroke(LinearGradient(colors: [.pink, .indigo], startPoint: .top, endPoint: .bottom),
            style: StrokeStyle(lineWidth: 8, lineCap: .round))
    .rotationEffect(.degrees(-90))
    .overlay(alignment: .bottomTrailing) { Text("70%").foregroundStyle(.secondary) }
    .shadow(color: .black.opacity(0.2), radius: 6, y: 3)
```

These work:

- **Effects:** `opacity`, `hidden`, `shadow`, `blur`, `offset`, `position`, `scaleEffect`, `rotationEffect`, `rotation3DEffect`, `transformEffect`, `projectionEffect` and a `GeometryEffect` of your own, `clipShape`, `clipped`, `mask`, `overlay`, `zIndex`
- **Color effects:** `colorMultiply`, `saturation`, `brightness`, `contrast`, `grayscale`, `hueRotation`, `colorInvert`
- **Blending:** `blendMode` except `.destinationOver` and `.destinationOut`, which stop the app with a message, and `compositingGroup`. `.plusDarker` draws as `.multiply`
- **Shapes:** `fill`, `stroke` and `strokeBorder` with any style or `StrokeStyle`, `trim`, `inset`, `UnevenRoundedRectangle`. A `ContainerRelativeShape` gets the corners of the `containerShape` around it, less the distance to its nearest edge, as recorded; its `path(in:)` is always a rectangle
- **Styles:** linear, radial, elliptical, angular and [mesh](#mesh-gradients) gradients, `.tint`, `.tertiary` and fainter levels, `.primary` and `.secondary` over another style, `.red.shadow(.drop(radius: 4))`, `.background(.shadow(.drop(radius: 4)))`, `.fill` and `.fill.tertiary`

The Phone layout agrees with 190 samples drawn by SwiftUI on iOS 27.2: every fifth pixel, within 8 of 255 in each color channel and one pixel at edges. `tests/fixtures/drawing` has the samples. A few results may surprise you, and all of them are Apple's:

- `opacity` and `shadow` on a stack apply to each view in it. Where two views overlap, the lower one shows through, and each casts its own shadow on the one below. A clipped view counts as one.
- Gradients mix colors by how they look, not by their RGB values.
- `.foregroundStyle(.secondary)` in a red stack is a faint red. `Color.secondary` is always gray.
- An effect never changes layout. An `offset` view leaves its old place empty.
- Checks can't see or tap a view with `opacity(0)` or `hidden()`. They can with any higher opacity, off the screen or scaled to nothing.

An overlay's texts and controls come after those of the view below it. `Color.gradient` is a guess at Apple's shades. The color effects are within 1 of 255 of Apple's colors at every sampled pixel of 23 recorded samples. `.rotation3DEffect` draws a view that is not parallel to the screen in up to 150 thin strips. Of 16 recorded samples, 7 have Apple's pixels and 9 differ only along edges, where the two colors are blended differently. `.blur` on overlapping views blurs them as one picture, which is not checked against Apple. Neither is `opaque: true`, which keeps the edges solid, nor what a `blendMode` mixes with when other effects are around it. `buttonBorderShape` changes bordered buttons. The size of a `.circle` and the corners of a plain `.roundedRectangle` are guesses.

### Paths

```swift
Path { path in
    path.move(to: CGPoint(x: 50, y: 10))
    path.addLine(to: CGPoint(x: 90, y: 90))
    path.addQuadCurve(to: CGPoint(x: 10, y: 90), control: CGPoint(x: 50, y: 60))
    path.closeSubpath()
}
.stroke(.indigo, style: StrokeStyle(lineWidth: 4, lineJoin: .round))
```

`Path` has SwiftUI's drawing commands, `applying`, `trimmedPath`, `strokedPath`, `boundingRect`, `contains`, its elements and its text form. Fill or stroke it, use it as a view, or give it to `clipShape`. `FillStyle(eoFill: true)` leaves holes where a path crosses itself. `CGAffineTransform` is included, because Foundation on Linux has none. As on Apple:

- A path takes all the room it is offered, whatever it draws, and can draw outside its frame.
- A line or curve needs a point to start from. One that comes first, or right after `closeSubpath()`, is not drawn.
- `clockwise: false` runs clockwise on the screen, because it is meant for axes that point up.

`strokedPath` gives the area that the line covers, as Apple does: scaling, trimming or stroking it again changes that area, not the line in its middle. Its text form has Apple's points for straight lines, while curves become short straight lines. `contains` ignores dashes and pointed corners.

Your own `Shape` and `InsettableShape` types work wherever a built-in shape does. The host asks for the path once the shape's size is known, and again when the size or the view around it changes. `transform`, `scale`, `rotation` and `offset` change the path, so you can still fill the result.

```swift
Canvas { context, size in
    context.fill(Path(ellipseIn: CGRect(x: 0, y: 0, width: size.width, height: 40)), with: .color(.mint))
    context.draw(Text("Total").bold(), at: CGPoint(x: size.width / 2, y: 20))
}
```

`Canvas` fills and strokes paths and draws texts, images and `symbols`, with transforms, opacity, blend modes, clips, layers, blurs and shadows. As on Apple, it does not cut off what is drawn outside it, its gradients mix colors by RGB values, and checks can't find the texts in it. Texts in a canvas and conic gradients were not compared with Apple.

Closures of shapes and canvases can run more often than on Apple when the view around them changes, which only shows if they print or count.

### Mesh gradients

`MeshGradient` takes points or Bézier points, a background and `smoothsColors`. It agrees with 150 colors of an iPhone simulator: within 3 of 255 with `smoothsColors: false`, and within 13 otherwise. The picture has at most 160 pixels a side and is enlarged smoothly, so an edge inside the gradient looks soft on a large view. Bézier points and what lies outside the view were not compared with Apple.

### Text and progress

```swift
VStack(alignment: .leading) {
    (Text("Ferry ").bold() + Text("to the north island")).lineLimit(1).minimumScaleFactor(0.8)
    ProgressView("Boarding", value: 0.4).tint(.green)
}
```

What Apple's recordings show, and the host does too:

- The inner `lineLimit` and `multilineTextAlignment` win, and the views inside inherit them. `.environment(\.multilineTextAlignment, .center)` aligns text too. A view reads that value only if it was set with `.environment`. `lineLimit(nil)` lifts a limit around it.
- `lineLimit(3, reservesSpace: true)` keeps room for three lines, and `lineLimit(2...4)` for two.
- `lineLimit` and `@Environment(\.lineLimit)` don't know about each other yet: reading the value gives nil, and setting it doesn't shorten text.
- `lineSpacing` starts from the height of a line. Body lines are 20.33 points high and normally 22 apart, so `lineSpacing(6)` puts them 26.33 apart.
- `HStack(alignment: .firstTextBaseline)` puts a view without text on the line with its lower edge. A symbol stands with its middle at half the height of a capital letter.

A cut text keeps its whole title, so `["expect", "..."]` needs all of it. `textCase` changes the title, so after `.textCase(.uppercase)` a check needs `["tap", "SAVE"]`.

`ProgressView` is one element, as for UI tests on iOS. Its name joins its labels: `["value", "Boarding", "40%"]`. A spinner has the value `1`. `expect` also finds each label alone. The sizes are Apple's. The spinner always shows the same position, and its colors are not checked against Apple.

`baselineOffset`, the thickness of underlines and the widths of joined texts over several lines are not checked against Apple either. `controlSize` changes only spinners.

### Animation

Without `pump`, every change goes straight to its final screen, and a check costs what it did before. The closure after `completion:` runs after the action and the screen it leads to, even if nothing changed. With `repeatForever` it never runs. If each end starts another animation, the scenario fails.

**`["pump", 250]` moves a clock by 250 milliseconds and shows that moment.** The clock stands still otherwise, so every run gives the same picture. A change keeps its start if `pump` comes before any other action:

```json
[["tap", "Open"], ["pump", 250], ["expect", "25 %"], ["pump", 750], ["expect", "100 %"]]
```

The trace, the picture and the offline replay show the views where they are then. A number in a view that is `Animatable` counts up, and a shape of your own is drawn again from its `animatableData`. If its size moves too, the path for the last size is stretched, where iOS asks the shape for a path of each size. Completions run when the clock reaches them, and `onDisappear` runs when a view has left. Any other action ends the animations first, except those with `repeatForever`. `pump` takes 0 to 60000. It works in checks and in `explore`, but not with `--live`, and it moves no other clock, such as that of `Task.sleep`.

**What matches iOS 27.2:** the linear, ease, timing and spring curves; position, size, offset, padding, alignment, scale and rotation; views that change places; the usual transitions; a second change that interrupts the first; colors, opacity, trim, corners and line widths; and which animation applies. These follow recordings of animations that stand still part of the way. A `.spring`, `.smooth`, `.snappy` or `.bouncy` that interrupts another of them takes over its place and speed, up to 5 of 300 points from the recording. One that interrupts any other animation stops it and starts at rest from there, up to 6 points from it. As on iOS, a change without an animation doesn't stop what still moves, but shifts it.

**What is not checked against Apple:** the picture of a text that changes, which fades from the old to the new here, and the cards of a list. **`.contentTransition(.numericText())` rolls the digits** as filmed on iOS 27.2 with one digit: always for 0.9 seconds, whatever the animation of the change, but not without one. How a number of several digits rolls is a guess: digits that stay the same stand still, counted from the end. The other content transitions fade. A repeated animation starts each round without the one frame of pause that iOS adds. Springs end when a way of 50 points would.

### Timelines, keyframes and phases

These follow the clock of [`pump`](#animation). Without it:

| View | What a check sees without `pump` |
| --- | --- |
| `TimelineView` | The first date of its schedule. `eventually` waits in real time, and the dates go on with it |
| `KeyframeAnimator`, `keyframeAnimator` | The end of its keyframes after `trigger` changes. Without a trigger, the initial value |
| `PhaseAnimator`, `phaseAnimator` | Its first phase. After `trigger` changes, one whole round has gone by |
| `matchedGeometryEffect` | Views with `isSource: false` stand where their source does. Nothing moves |

```json
[["tap", "Shake"], ["pump", 200], ["expect", "angle 45"], ["tap", "Open"], ["pump", 125], ["expect", "Details"]]
```

`TimelineView` takes `.animation`, `.periodic`, `.everyMinute`, `.explicit` and schedules of your own. `.animation` gives 60 dates a second, or fewer with `minimumInterval`.

**What matches iOS 27.2:** the values of linear, cubic, spring and move keyframes in `KeyframeTimeline`, to four decimals; where matched views are half way, and the views that follow them; and the order of phases. A `KeyframeAnimator` that starts again starts from its initial value, as there.

**What differs:** the view inside an animator can be built more often than on iOS, which only shows if its body prints something. Whether the two views of a pair fade into each other just as here hasn't been compared.

### Read a view's size and position

```swift
GeometryReader { proxy in
    Rectangle().fill(.blue).frame(width: proxy.size.width / 2)
}
.frame(height: 12)
```

The reader takes all the space its parent offers. When the parent leaves one dimension open, the reader takes 10 points along that axis. This happens inside a `ScrollView` in the direction it scrolls. The reader puts its children on top of each other at the top leading corner.

`proxy.frame(in:)` takes `.local`, `.global`, `.scrollView`, or `.named("deck")`. Put `.coordinateSpace(name: "deck")` on an enclosing view to measure from its origin. A missing name means the whole screen. `proxy.safeAreaInsets` reports the space above and below the safe area for a reader that touches those edges.

To watch a size without taking more space, use `.onGeometryChange(for: CGSize.self, of: { $0.size }) { size in ... }`. The action runs on arrival and when the value changes. The two-argument form gets the old and new values. They start equal.

The app uses the same Swift layout pass as [visible rows](#scrolling-and-appearing). It builds the reader's content after it knows the size, before appearance actions. Nested readers take another pass per level. Sizes always refer to the 402 × 874 point phone. The Swift text measurements omit kerning, so a reader beside text can disagree with the drawing. Rotation and scale do not change the reported frame.

### Markdown in string literals

`Text("**Ferry** at 55&deg;")` shows "**Ferry** at 55°", as on iOS. So do the titles of buttons, toggles, links, sections, alerts and other controls, and text from the app's string tables. A `String` variable and `Text(verbatim:)` show every character as written, and so does a value in `\(...)`. Checks see the text without the marks: `["expect", "Ferry at 55°"]`.

This follows a recording from iOS 27.2 for bold, italic, code, strikethrough, links, entities, lists (which stay as written) and values. The recording holds no styles, so those are checked only by text and width. Fields, pickers and navigation titles show their text without styles. A link has the accent color and does nothing when tapped. Of the named entities, the common ones of HTML 4 work; others, such as `&bigstar;`, stay as written. `&#9733;` always works.

`Text` also takes an `AttributedString`, with the font, colors, underline, strikethrough, kerning and offset of each part. `AttributedString(markdown:)` reads the same inline Markdown. With the default `.full` syntax, headings, list items and paragraphs follow each other without a break, as `Text` shows them on iOS. A part's background color isn't drawn, and `NSAttributedString` isn't converted.

### Numbers in string literals

`Text("\(count) \(price)")` writes 1234567 and 0.25 as "1,234,567 0.250000" in English, as on iOS. So do the titles of buttons, toggles, fields, links, sections and other controls. A `String` variable and `Text(verbatim:)` keep Swift's own form, "1234567 0.25".

Plain numeric literals use English separators by default. They don't need ICU. Set the view's locale to use other grouping and decimal separators.

Use `specifier:` for a fixed number of places, `format:` for a price or percentage, or `formatter:` for a `Formatter` of your own. For example, `Text("\(price, specifier: "%.2f")")` shows "1,234.50" for 1234.5. With `.environment(\.locale, Locale(identifier: "de_DE"))`, the same view shows "1.234,50", and `Text(price, format: .currency(code: "EUR"))` shows "1.234,50 €". Changing the view's locale does not change `Locale.current` or a `String` the app has already made.

### Scrolling and appearing

**A `List`, `Form` or lazy stack builds only the rows near the visible part, so a check has to scroll to the others first**, as a user would:

```json
[["absent", "Row 90"], ["scroll", "Row 90"], ["tap", "Row 90"],
 ["scroll", "-300"]]
```

- `["scroll", "Row 90"]` scrolls until this text or identifier shows. It looks down to the end, then from the top, and fails if it finds nothing. If the text shows already, nothing moves.
- `["scroll", "300"]` moves by that many points: down or right, or back with a minus sign. It stops at the ends.
- Both move the largest list or scroll view on the screen. Without a list, lazy stack or `ScrollViewReader`, there is nothing to scroll: checks see and tap all of a plain `ScrollView`.

| Rows of | Built |
| --- | --- |
| `List`, `Form` | those that touch the visible part |
| `LazyVStack`, `LazyHStack`, `LazyVGrid`, `LazyHGrid` in a `ScrollView` | also those within one more length of the scroll view on each side |

The closure of a `ForEach` also runs only for these rows, and once for each run of the `body` around it. A row that scrolls away runs `onDisappear` and leaves the screen, but keeps its `@State`. It runs `onAppear` again when it comes back. These rows and their places agree with recordings from iOS 27.2, with these differences:

- A list whose rows all have the usual height runs `onDisappear` for rows that leave before it builds the new ones, as on iOS. Lists with other rows build the new ones first here.
- Rows written one by one, not in a `ForEach`, run their `body` even while out of view. So do all rows of a `ForEach` whose elements are sections, or inside a stack in a row. Their `onAppear` waits.
- iOS sometimes runs the `body` of a few more rows without showing them.
- iOS guesses the length of sections it has not shown in a lazy stack. After a jump past them, their rows can be at other places here.

`ScrollViewReader` finds rows that are not built yet, by the `ForEach` ID or `.id`. `proxy.scrollTo(id, anchor:)` puts the anchor of the row at the same anchor of the view. Without an anchor it moves as little as shows the row.

`.scrollPosition($position)` with a `ScrollPosition` goes to a view, an edge or a point. After a scroll by hand, `isPositionedByUser` is true and `viewID` names the first view of the `scrollTargetLayout`. `.onScrollGeometryChange` and `.onScrollPhaseChange` report the numbers and phases recorded on iOS 27.2: margins and bars count as `contentInsets`, so the offset at the start is negative with them. A `scroll` step runs all phases at once and has no velocity, and a scroll that the app asks for has no `animating` phase. `.containerRelativeFrame` follows the scroll view around, or the screen without its bars.

`.defaultScrollAnchor(.bottom)` starts a scroll view at its end and keeps it there while its content grows, until a check scrolls away. With `.center` or `for: .initialOffset` it goes back to that anchor too, whenever its content changes its length before the first scroll. Content shorter than the scroll view stands at the anchor too. The form with `for:` sets the anchor for one of these roles. These places are those recorded on iOS 27.2. After a finger or `scrollTo` has moved it, it stays where it is, unless it is at its anchor for changes of size, as recorded.

In **Phone layout**, the picture of a list with rows out of view is one phone screen. The other layout is up to 874 points longer. When a plain `ScrollView`, or a list that shows all its rows, reaches the bottom of the screen, the picture grows to show all of it.

`.onAppear` runs its action when a view was not on the previous screen, then builds the screen again. A view that stays, moves in a `ForEach` or gets new values does not appear again. Going Back makes the screen below appear again. The first frame in a trace comes after these actions. If each build shows another new view, the scenario fails.

Actions run in the order recorded on iOS 27.2: later siblings first, and a view after what it holds, unless that includes an `if` or a `ForEach`. When a screen is covered, and after Back, its views go in the order in which they first appeared. Views that an `if` brought in later take the place of those they replaced, and new rows follow the views around them. After an `if` switched, the views behind the last `if` or `ForEach` go last.

`.onDisappear` runs when a view was on the previous screen and no longer is, such as after an `if`, a removed row, Back or a link to another screen. On each screen change, new views appear first, then old ones disappear from first to last. Screens that a navigation stack closes go one after another, each with its tasks.

The first values of an `.onReceive` arrive before any `.onAppear`, except in two places: inside an `if` or a `ForEach`, and around a view that has an `.onAppear` and holds others with actions. There they arrive after the `.onAppear` of the views around them. These orders are those recorded on iOS 27.2. Apple documents none of this, so don't rely on it.

One difference is known: iOS runs the `body` of views in a `ScrollView` before those of its siblings, from last to first. Here they run in the order of the code.

### The keyboard

While a field with `.focused` has the focus, a keyboard covers the lower 328 points of the phone. The safe area ends above it, so the content moves up, a `GeometryReader` gets less room, and `.keyboard` toolbar items stand on top. These places were recorded on iOS 27.2 with the default keyboard; other kinds take the same room here. A tap on the field or `enter` opens it, and clearing the `@FocusState` closes it.

`.scrollDismissesKeyboard` decides what a `drag` step or a finger or wheel on a page does to it:

| Mode | The keyboard closes |
| --- | --- |
| `.immediately` | as soon as the list or scroll view starts to move |
| `.interactively` | when the finger lifts at or below the top of the keyboard |
| `.automatic`, `.never`, or none | never |

A page adds `keyboard` to the `end` of a `pan` step if the finger lifts over the keyboard: `["pan", "1", "end keyboard"]`. The `scroll` step leaves the keyboard open.

A field without `.focused` never opens it, and a field low in a list or scroll view does not scroll into view.

Text with `.textSelection(.enabled)` keeps a long press for itself, as on iOS, so an `onLongPressGesture` on it doesn't run. Taps still reach the gestures and buttons around it. Nothing shows a selection or the Copy menu.

### Scroll as a finger does

A `pan` step moves one scroll view as a finger, wheel or trackpad does. The [preview](PREVIEW.md) and an open [grid](GRID.md) app record these steps when you scroll:

```json
[["pan", "2", "by 0 40 0 60"], ["pan", "2", "end"],
 ["pan", "1", "to 0 30 0 90"], ["pan", "1", "end 0 400"]]
```

- **The number** is that of the innermost scroll view there. The outermost first one on the screen is 1, and those inside it come next. Lists count, and views with scrolling disabled don't.
- **`by`** adds distances to the right and down, one pair after another, as a wheel does. **`to`** gives the whole distance from where the finger came down, so moving past the end and back works as on a phone. Positive numbers have the same direction as in `scroll`. The screen follows after each pair.
- **`end`** lets go. Paging and aligned views then come to rest and update `scrollPosition(id:)`. An optional speed in points a second lets a short flick turn a page. A scroll view without such a rule stays where it is.

The first movement decides which view moves until `end`: the innermost that scrolls in that direction and has room, or the one around it. As recorded on iOS 27.2, an exact diagonal goes to the one that scrolls sideways, and a view at its end passes nothing on until the next touch. Pulling a view with `.refreshable` down by 120 points at its top runs the action once, before the finger lifts. A page takes 10 points off what a finger moves, so that is 130 for a finger. On iOS it lies between 120 and 140. This works in every `ScrollView`, also in one that `scroll` can't move.

A drag on a view with a gesture scrolls too, unless the gesture takes the finger within its first 10 points. A `DragGesture` does, also with `.simultaneousGesture`; a tap or a long press doesn't. The scroll view doesn't move by those 10 points.

### Navigate between screens

Run `./swift-host/preview swift-host/examples/Darkroom/*.swift`. Enter `Mira` to enable the links. Open **Night ferry**, select **Add copy**, enter `Matte`, then tap **Queue prints**. Select **On file: 2 × Matte** to record a check. Tap **Back** and check both frame summaries. Open **Night ferry** again. The order stays on file, but the new draft starts at one copy. Choose **Export JSON** to [replay the recording](PREVIEW.md).

Use `NavigationStack` in a view body or directly inside `WindowGroup`. For example:

```swift
NavigationStack {
    List {
        NavigationLink("Frames") { FrameList() }
        NavigationLink { Settings() } label: { Text("Settings") }
    }
    .navigationTitle("Library")
}
```

`NavigationLink` also accepts `destination: SomeView()` with a title or a button-style label. Links and Back are ordinary buttons in the trace. Use `["tap", "Frames"]`, `["tap", "Back"]`, or `["tap", "vphone.back"]` if your app has another **Back** control. Only the top screen participates in actions and assertions.

Set `.navigationTitle` or `.navigationBarTitle` on the content inside the stack. The title appears as text for `expect`. If a screen sets several, the first and innermost one counts, as on iOS. `NavigationView` supports one root.

In **Phone layout**, a top-level stack reserves space above the body for its title and a leading Back chevron on pushed screens. Automatic and large titles appear below the controls. Use `.navigationBarTitleDisplayMode(.inline)` for a compact title beside Back. A `List` can take up the remaining height unless `.frame(height:)` sets its own. This approximates the initial layout, not scrolling or title collapse.

New captures mark the stack with `navigationBar` (`large` or `inline`). Recordings made before lists had [styles](#lists-and-forms) mark their lists with `navigationList` or not at all, and replay with the row layout of their time.

In Phone layout, a plain text `NavigationLink` in a `List` takes the available row width, with a trailing disclosure mark when it fits. The label and mark share one target. Other controls keep their own targets. A list under a navigation bar groups these rows and separates them with fine lines. Links with explicit button styles, backgrounds, frames or symbols keep their own presentation. New traces distinguish links inside lists with `navigationLink: true` on the existing button; older traces never infer links from button names.

The host rebuilds covered views and follows the selected links by structural position and collection ID. Keep those identities stable until Back. A disappearing link fails the scenario. Popping drops that screen's local state, not changes written through bindings. Going back with a swipe is unsupported.

A `NavigationStack` inside another container belongs to the screen around it, as recorded on iOS 27.2. There is one bar, with the title and items of the inner stack; the outer items stand before the inner ones. A screen that the inner stack opens covers both. In a tab of a `TabView` that is inside a stack, the outer title shows and the inner items don't. Only a `NavigationView` has a bar of its own, below the outer one. A `NavigationSplitView` inside another container is unsupported.

**iOS doesn't open every inner stack, and neither does this host.** On a screen that something opened, a `NavigationStack` stays only if a `NavigationLink` with a destination led there and the stack has no `path:`. After a value link, or with a path of its own, its views appear and leave at once and the screen below stays, as in all seven recorded variants. The value stays in the outer path. Leave the inner stack out, and use the outer path for its screens.

#### Paths, values and bindings

```swift
NavigationStack(path: $path) {
    List(orders) { order in NavigationLink(order.name, value: order) }
        .navigationDestination(for: Order.self) { OrderPage(order: $0) }
        .navigationDestination(isPresented: $showsHelp) { Help() }
}
```

- `path` is a `NavigationPath` or an array of one type. A link appends its value, and Back, `dismiss` and `presentationMode` remove it. Your code can append or remove several values at once.
- A link whose type has no `navigationDestination` does nothing. If your code appends such a value, a yellow warning sign shows, as on iOS. A link whose value is `nil` is disabled.
- `navigationDestination(isPresented:)` and `(item:)`, and links with `isActive:` or `tag:selection:`, open a screen while their binding says so and reset it on Back. A link with an `EmptyView` as label stays invisible.
- Screens that values open always lie below those that bindings and plain links open. So a value link on such a screen changes the path, but its screen shows only after Back. iOS does the same.
- `NavigationPath.codable` saves and restores the path. Types and values are stored as text that only this host is sure to read.

The screens, titles and most of the order of `onAppear`, `onChange` and `onDisappear` match recordings from iOS 27.2. When several values open at once, the screens between appear too, but iOS runs them in another order.

A `NavigationSplitView` shows its columns as one stack, as an iPhone in portrait does:

- It starts with the sidebar. Selecting a row of a `List(selection:)` in a column opens the next column, also when your code sets the selection. Back empties it.
- A value link in such a list selects its value if it has the type of the selection. Other links open their own screen.
- `preferredCompactColumn` opens that column. Back changes it, but opening a column by a selection does not.
- A column can hold a `NavigationStack` with a path of its own.
- The last column is built and appears while it is still behind the others, as on iOS.
- `columnVisibility`, `.navigationSplitViewStyle` and `.navigationSplitViewColumnWidth` change nothing here.

Two of three recordings from iOS 27.2 match. In the third, your code sets the selection while the list shows. iOS then runs `onAppear`, `onDisappear` and `onAppear` of the last column, and this host runs `onAppear` once.

### Lists and forms

```swift
List {
    Section("People") {
        ForEach(names, id: \.self) { Text($0) }
            .onDelete { names.remove(atOffsets: $0) }
            .onMove { names.move(fromOffsets: $0, toOffset: $1) }
    }
    Section {
        Text("Mail").swipeActions { Button("Flag") { flagged = true } }
    } footer: {
        Text("Swipe to flag")
    }
}
.listStyle(.plain)
```

A check deletes, moves and swipes these rows by any text or identifier in them:

```json
[["swipe", "Bo", "left"], ["tap", "Delete"], ["absent", "Bo"],
 ["move", "Ada", "Cy"],
 ["swipe", "Mail", "left"], ["tap", "Flag"]]
```

- A swipe shows the row's actions as buttons until the next tap, text entry, swipe or move. It never runs one by itself. A row without actions on that side fails the step.
- `onDelete` adds **Delete**, unless the row has trailing `swipeActions` or `deleteDisabled`.
- `move` needs two rows of one `ForEach` with `onMove`. The first row takes the place of the second. A row with `moveDisabled` can't be moved.

**In edit mode, each row shows what can be done with it.** `EditButton` switches between **Edit** and **Done**, or your code sets `.environment(\.editMode, $mode)`. A row that can be deleted then has the label `Remove, Bo`, and one that can be moved also has a button `Reorder Bo`, as on iOS. Checks still delete and move with `swipe` and `move`: tapping the handle does nothing. A `NavigationLink` in the list doesn't open until **Done**, and one with a destination is disabled, with paler text; buttons still work. Each screen has its own edit mode, which `@Environment(\.editMode)` reads and sets. A view outside a `NavigationStack` doesn't see the mode of the views in it.

**Tapping a row of a `List(selection:)` selects it** by its `.tag`, or by its ID in the `ForEach`. The type must be exactly that of the selection. A tap on the only selected row leaves it selected. With a `Set`, a tap selects one row, and in edit mode it adds or removes one. **Edit** and **Done** empty the `Set`. A row that holds a button or link runs that instead. In a bar, **Done** is drawn as a checkmark. All this and the frames follow recordings from iOS 27.2. The round signs, the place of the text beside them and the gray of a selected row are estimates.

Rows, headers and footers have the frames recorded on iOS 27.2 for the `plain`, `inset`, `grouped`, `insetGrouped` and `sidebar` styles and for `Form`, to within a point, or two for text widths. Where a line of text only just fits, a row can have a line more or less than on Apple. These were compared too: `listRowInsets`, `listRowBackground`, `listSectionSpacing`, `headerProminence`, `contentMargins`, `defaultMinListRowHeight` and `defaultMinListHeaderHeight`, which sets footers too. These follow Apple's documentation and were not compared: separators and their tints, `listRowSpacing`, `scrollContentBackground`, the side insets of `grouped` rows, the space between a footer and a header after it, and the look of swipe actions.

`List(_:children:)` and `OutlineGroup` show an element with children as a button that opens them, and one whose children are nil as a plain row. Groups inside a closed one are still open when it opens again. The rows of a `Section(isExpanded:)` leave the list while it is closed. Its header is a button in the `sidebar` style, and in other styles only your code can close it. Nothing inside a closed group or section is built. Apple's three recordings of these agree. The rows inside a group start 20 points further in for each level, as recorded.

The cards of a list stay 16 points off the edges of the screen, and at least 8 off the edges of a list that doesn't reach them, as recorded.

`contentMargins` puts space around the content of a scroll view, or takes the place of a list's own margins and the space above its first section. A row that is scrolled to stops short of it. The margin nearest to the scroll view counts, and one around several views reaches the first scroll view in each, not those inside that one. Apple's recordings cover the side and top margins of a list and those above and below a scroll view; the rest follows its documentation. The host draws no scroll indicators, so margins for them change nothing.

Modifiers on rows and lists count [in the order you wrote them](#layers-frames-and-shapes).

### List rows and taps

Run `./swift-host/preview swift-host/examples/Mixer.swift`. Tap **Vocals**, then **Reverse**. In **Inspect**, choose `channel-0 = "speaker.slash"`. Tap **Vocals** again and check `channel-0 = "speaker.wave.2"`. Checking the channel title alone would miss a broken tap.

`List` and `ForEach` accept an integer range (`0..<n`), `Identifiable` elements, or an explicit `id:` key path. `List { ... }` also accepts a view builder. See [Lists and forms](#lists-and-forms) for sections, styles and editing.

`.toolbar` puts items in the bars of the `NavigationStack` around it: see [tabs and tool bars](#tabs-and-tool-bars). **Without one, only `.bottomBar` items show**, at the bottom of the screen or tab, and `.keyboard` items while a field has the focus, as on iOS. A sheet needs its own stack. Earlier versions drew the other items above the content, so a check that taps one now fails and says why. Put the screen in a `NavigationStack`. The buttons run their Swift callbacks.

The labels of `Button`, `NavigationLink` and `Toggle` hold any views. The label of a button or link may also hold other controls, which take the touches on them, as on iOS. In a `List`, a button without a `.buttonStyle` in the label of a link opens the link instead. The label of a `Toggle` may not hold any. Checks know such a control by its texts, joined with commas: `Button { } label: { VStack { Text("Top"); Text("under") } }` is `"Top, under"`, as in Apple's accessibility. `expect "under"` finds the text too. A label without any text or symbol has no title, so give the control an `accessibilityLabel` or an `accessibilityIdentifier`.

`.onTapGesture { ... }` on a text, a symbol, or an `HStack` of one of each makes it one button. On any other view, its texts stay elements of their own, a tap on any of them runs the action, and controls inside keep their own actions. A button with a gesture on it runs only its own action, and of two gestures the inner one runs. A tap on a text field with a gesture focuses the field and runs the action, while `enter` only types. Checks tap by name. A finger on iOS also hits a small button or tappable text about 12 points away before the view around it. Shapes need an `accessibilityIdentifier` to be tapped.

`.buttonStyle` takes `.bordered`, `.borderedProminent`, `.plain`, `.borderless`, `.automatic` and your own `ButtonStyle` and `PrimitiveButtonStyle` types. They also apply to `NavigationLink`. `configuration.isPressed` is always false, because a check taps at once. With a `PrimitiveButtonStyle`, everything it shows is one button, as on Apple. `.controlSize` does not change buttons.

`Menu` shows its items over the screen when a check taps it. Tapping an item runs its action and closes the menu; `["tap", "vphone.dismiss"]` closes it without a choice. A `Picker`, a `Toggle`, a `Section` and another `Menu` work inside. The chosen item has the value `selected`. `.menuStyle` takes the system's styles and your own `MenuStyle`; `.menuIndicator` changes nothing on an iPhone. Order, sizes and places are those recorded on iOS 27. With a `primaryAction`, a tap runs that and the items can't be reached, because checks have no long press. For the same reason, the items of `.contextMenu` never show.

`Link` calls the nearest `openURL` action. Without one, a tap changes nothing on the screen, as when iOS leaves the app. `SecureField` works like `TextField`: the drawing shows dots, but **traces hold the text itself**, so don't put real passwords in checks. `TextEditor` has no title, so give it an `accessibilityLabel`. `TextField(axis: .vertical)` grows with its lines. `selection:` tells where the insertion point is, which `enter` leaves at the end of the text. A selection isn't drawn. `.onSubmit` runs when a check presses Return with `["submit", "Name"]`. `.submitLabel`, `.autocorrectionDisabled`, `.textInputAutocapitalization` and `.contentShape` compile and change nothing. `.allowsHitTesting(false)` hides the controls inside from checks.

`.searchable` puts a search field at the bottom of a navigation stack's screen. With the placement `.navigationBarDrawer`, it is under the title. Entering text in the field, which has the prompt as its title or `Search` without one, starts a search. Then the title goes away, a button named `close`, or `Close` with that placement, appears beside the field, and `isSearching` is true. The button and `dismissSearch` empty the text and end the search. As on iOS, nothing appears without a navigation stack. `.automatic` and `.navigationBarDrawer(displayMode: .always)` were recorded. In a tab of a `TabView`, the field of `.automatic` is hidden above the content until someone pulls it down, as recorded; entering text in it works at once, and pulling doesn't show it. The other placements look like `.automatic`. On iOS the first screen can start with the small title; here it starts with the large one. Scopes, suggestions and tokens are unsupported.

`.redacted(reason: .placeholder)` draws gray bars instead of text and `.unredacted()` undoes it.

`LabeledContent` is one element, such as `Version, 1.2`, unless a part of it holds a control. `DisclosureGroup` is a button with its views below it while it is open; in a list they are rows. `GroupBox` puts its views on a gray card, with the places recorded on iOS 27.2. Its corners and color are estimates. `.labelsHidden()` leaves a toggle its switch and a picker its value, and checks still find them by the label. `.navigationViewStyle` accepts every style and shows a stack, as an iPhone does. These compile and never do anything, because a check can't open a URL in the app, continue an activity or press a key: `.onOpenURL`, `.onContinueUserActivity`, `.userActivity` and `.keyboardShortcut`. The action of `.refreshable` runs when a [`pan` step](#scroll-as-a-finger-does) pulls a list or scroll view down, or a view inside calls `refresh` from its environment. `.statusBarHidden` changes nothing, because the drawing has no status bar.

An image alone goes by its symbol name in checks. With both text and an image, the text selects the button and the symbol name is its `value`. The recorder exposes the name as the button description and as a check in **Inspect**.

Symbols draw as open icons that stand in for Apple's, which this project does not have: they show what is meant, not how it looks on an iPhone. The size of the font, its weight, the color, `.resizable()`, `.imageScale`, `.symbolVariant` and `.symbolRenderingMode` apply to them. A name without an icon draws as a plate with the name on it, and `symbols_without_icon` in the report lists these names. That does not say whether Apple has the symbol. `symbols_missing_on_ios` lists names that iOS 27.2 is known to lack; they draw nothing, as there. [icons/README.md](icons/README.md) has the source of the icons and how to add one.

`.symbolEffect`, `.contentTransition(.symbolEffect(...))` and `.transition(.symbolEffect(...))` compile, but nothing moves: the symbol draws as it looks at rest. While `.symbolEffect(.disappear)` is active the symbol is invisible and keeps its place. An active `.scale` does not change the size.

`Label` takes any views as its title and icon. `.labelStyle` sets `.titleAndIcon`, `.titleOnly`, `.iconOnly` or a `LabelStyle` of the app for all labels inside. With `.iconOnly`, checks find the label by its title and by its symbol name. As the label of a button, a `Label` still needs one text and at most one image.

`TextField` also takes a `NumberFormatter` or `DateFormatter`. Text it can't read leaves the value as it was. The older `onEditingChanged` runs only when the value changes, and `onCommit` when a check presses Return with `["submit", "Name"]`. When iOS writes the value of a field with a formatter isn't recorded yet.

`Text(date, style: .date)` and `.time` follow the locale. `.relative`, `.offset` and `.timer` count from the moment the view is built and stand still afterwards. Their English words follow Apple's documentation, not a recording.

`.dynamicTypeSize` takes a size or a range, and `.environment(\.dynamicTypeSize, ...)` sets one too. `\.sizeCategory` is the same under its older name. The size starts as `.large`. Text styles, `Font.custom` with `size:`, `@ScaledMetric`, and list rows and text fields follow it, with the sizes of [Apple's recording](conformance/README.md). `.system(size:)` and `fixedSize:` keep their size. Sheets take the size of the view that opens them, which is not recorded yet. Alerts, dialogs, menus and controls with a fixed height don't grow.

`scenePhase` is `.inactive` until the first screen is there, then `.active`, as on an iPhone. It doesn't change after that.

`.toggleStyle` takes `.switch`, `SwitchToggleStyle(tint:)`, `.button` and your own `ToggleStyle`.

`.accessibilityValue("3 of 5")` is checked with `["value", "Rating", "3 of 5"]`. A field, a switch and a picker keep the value they have. Checks see every view on the screen, so `.accessibilityHidden`, traits and accessibility actions change nothing.

`ShareLink` draws its button. A tap opens no share sheet: check it with `["did", "share", "https://example.com"]`. It shares text and web addresses, not your own `Transferable` types. `requestReview` from the environment is checked with `["did", "review", "request"]`. `ContentUnavailableView` has the sizes and spacing of Apple's recording. Checks see its picture and title as two elements, where Apple makes them one.

`.onChange`, `.environment` and `.environmentObject` also work on a `WindowGroup`. An app may have several scenes; an iPhone opens the first. `.commands`, `.defaultSize` and `.windowResizability` change nothing there, because it has no menu bar and its windows fill the screen. `.scrollIndicators`, `.scrollBounceBehavior`, `.onHover` and `.hoverEffect` compile and change nothing, because the drawing has no indicators, nothing bounces and an iPhone has no pointer. `.scrollEdgeEffectStyle`, `.scrollClipDisabled` and `.flipsForRightToLeftLayoutDirection` change nothing either. Neither do `.formStyle(.grouped)`, which an iPhone uses anyway, and `.accessibilityAdjustableAction`. `.scrollDisabled` and `.environment(\.isScrollEnabled, false)` stop [`pan` steps](#scroll-as-a-finger-does), but not `scroll` steps.

`.sensoryFeedback` is checked like a UIKit haptic, with `["did", "haptic", "notification success"]`. `.increase`, `.decrease`, `.start`, `.stop`, `.alignment` and `.levelChange` play nothing on an iPhone, so they leave no entry.

`.textContentType`, `.help`, `.persistentSystemOverlays` and `.drawingGroup` compile and change nothing that a check sees.

`TextField(text: $name) { Text("Rider") }` uses the same string selector and binding as `TextField("Rider", text: $name)`. The label closure accepts one plain `Text`. A `Binding.constant` always reads back its original value, including after an edit.

### Child state

Try `./swift-host/preview swift-host/examples/TrailKit/*.swift`. Pack the jacket, enter a note, then reverse the list. The note moves with the jacket. Hide it and show it again: only the jacket resets. **Log** writes a row's note to the parent through a binding.

The host matches children by view type, builder position and conditional branch. An `AnyView` counts as the view inside it: one that holds another type starts with new state. Inside `ForEach`, use stable, unique IDs, not offsets into a changing list. If several elements have the same ID, iOS shows the first of them in place of each, and only once in a lazy stack, and so does the host. A row keeps its `@State` when its inputs change under the same ID. A missing row or replaced branch loses its state at the next rebuild. Accessibility identifiers select controls; they do not identify state.

`@StateObject private var ledger = Ledger()` creates the `ObservableObject` when the view is installed, before its first `body`, even if the view never reads it. The object lasts as long as `@State`. Later initializers for the same view identity do not replace it. As on Apple platforms, `@Published` does not trigger `withObservationTracking`. `@Observable` does.

### What redraws

As in SwiftUI, a view's `body` runs again only when something it depends on changes:

| The body | Runs again when |
| --- | --- |
| declares `@State` that it has read at least once, also through a closure it passed on | the value changes. Passing on `$value` is not a read, and setting an equal value changes nothing |
| reads `@FocusState` or a `@Binding` | the value changes |
| reads a property of an `@Observable` model | that property changes |
| belongs to a view with `@StateObject` or `@ObservedObject` | the object sends `objectWillChange`, whichever property changed |
| belongs to a view with `@Environment` | that value changes, also if the body doesn't use it |
| belongs to a view with `@EnvironmentObject` | the object sends `objectWillChange`, or a view further out passes another object |
| belongs to a view with `@AppStorage` or `@SceneStorage` | its parent ran again, or the stored value changes, also through `UserDefaults` itself |
| belongs to a child view | its parent ran again and passed different values. `Equatable` values are compared with `==`, other structs field by field, classes by identity, and closures count as different unless they are the same one. Another first value for its `@State` also counts, although the state keeps its value |

With `.equatable()`, only `==` decides, and until it finds a difference the view keeps the values and closures it had.

The first time two values of a type differ in memory, Apple counts them as different without asking `==`, and so does the host. A child can therefore run once more than its values explain.

**Text from a global, a static counter, a file, the clock or a plain class doesn't update by itself.** It keeps its old value until the body runs again for another reason, as on Apple platforms. The same goes for a property of an `ObservableObject` without `@Published`, except that a text field or toggle bound to it shows a new value at once. Keep values you check in `@State`, `@StateObject` or `@Observable`. An `@ObservedObject` that a view creates itself is replaced when its parent runs again; use `@StateObject` instead.

**A body can miss a change that another thread makes while it runs.** If it has already read a property of an `@Observable` model, and the change comes before it returns, the screen keeps the old value until the body runs again for another reason. iOS 27.2 did the same in all 15 recorded runs. Make a change that a check waits for on the main thread, for example in `DispatchQueue.main.async`.

The host runs every body when you set `VPHONE_REBUILD=1`. If a check passes only that way, the screen depends on a value SwiftUI doesn't track.

A list or lazy stack only builds the rows [near its visible part](#scrolling-and-appearing).

SwiftUI does not document the order in which it creates sibling rows. The host goes from first to last. In one recorded Apple run, the last row's model was created first. Do not check numbers that depend on this order.

The same view value may show in several places or several times, each with state of its own. The host rejects duplicate IDs, unless the repeated rows show nothing, child views with custom mirrors and reads of child state before the view is attached. It does not emulate a platform list or persist removed rows.

### State shared between views

```swift
@main struct Shop: App {
    @StateObject private var cart = Cart()
    var body: some Scene { WindowGroup { ContentView().environmentObject(cart) } }
}
```

These follow [recordings of Apple's simulator](conformance/README.md):

- `@EnvironmentObject`, `@Environment` and custom `EnvironmentKey`s. The nearest value wins. An environment object that nobody passed stops the app with Apple's message. Built-in values are those of an iPhone in portrait. `colorScheme` follows [dark mode](#dark-mode). `editMode` is always nil.
- `@Environment(\.dismiss)` and `presentationMode` close a pushed screen. On the first screen they do nothing.
- `ShaderLibrary` with `.colorEffect`, `.distortionEffect` and `.layerEffect`, also inside `.visualEffect`. The host can't run Metal: the view shows without the shader, and the report names it under `reached`.
- `DynamicProperty`: property wrappers of your own, with `@State` or `@ObservedObject` inside. `update()` runs before each body of the view.
- `ViewModifier`, with its own `@State`. `.id(value)` starts the view again when the value changes.
- `$binding.member`, `$items[0].name`, `Binding($optional)`, `@Bindable` and `ForEach($items) { $item in ... }`.
- `PreferenceKey` with `.preference`, `.transformPreference` and `.onPreferenceChange`. Values join in view order.
- `Anchor` with `.anchorPreference` and `.transformAnchorPreference`. `proxy[anchor]` gives the place in a `GeometryReader`'s own coordinates.
- `@AppStorage`. Each scenario starts with empty `UserDefaults`. `@SceneStorage` lasts as long as the process.

`.onChange` runs after the new screen is built: first the last sibling, then the view that holds it, and at the end what an `if` or `ForEach` holds. The older one-argument form still sees the values from before the change, as on iOS.

**`.task` runs in plain checks, but clocks don't.** After each step the host lets tasks run until they all wait for something. `Task.sleep` and other timers then need [`eventually`](#check-your-own-code). A `Task { ... }` started by a button also waits for `eventually`, unless a `.task` is still running. A task is cancelled when its view goes away or its `id` changes.

### Core Data

An app that imports `CoreData` gets managed objects, contexts, stores, predicates and `@FetchRequest`. Other apps don't compile or link any of it.

- **Models:** an `.xcodeproj` brings its `.xcdatamodeld` along. Without a project, pass it with `--resources Shop.xcdatamodeld`. The host generates the same classes as Xcode, unless the entity's codegen is off. `@NSManaged` properties in your own classes work too. A model built in code needs no file.
- **Stores last as long as the process**, whatever their type or URL, so each scenario starts with an empty one.
- `@FetchRequest`, `@SectionedFetchRequest` and `FetchedResults` follow every change in the context. An action still sees the results from before its own change, so `items.count` right after an insert is the old count.
- Saving, `rollback`, delete rules, inverse relationships and the order of the change notifications follow a [recording of iOS](https://github.com/tobygodat/swiftui-reference/blob/main/recordings/CoreDataStack.main.json).
- Merge policies, uniqueness constraints, child contexts, sums, batch inserts and batch deletes follow [another](https://github.com/tobygodat/swiftui-reference/blob/main/recordings/CoreDataContexts.main.json).

These differ from iOS:

- `perform` and `performBackgroundTask` run their block at once, on the calling thread. As on iOS, `NSFetchRequest.execute()` inside a block fetches from the context that runs it. Outside any block, it takes the main-queue context made last.
- A fetched object already holds its values, so `isFault` is false until you refresh it.
- A fetch gives objects without unsaved changes the values that other contexts saved. On iOS, a context that doesn't merge changes automatically keeps the old ones until you refresh them.
- There are no migrations between launches, no undo manager and no iCloud sync. `NSPersistentCloudKitContainer` keeps its data in memory.

The code in [`CoreData`](CoreData) is adapted from [SwiftUIWeb](https://github.com/iamcgn/swiftui-web), which the [web engine](#run-apps-the-default-host-cant-compile) also uses. See its [license and our changes](notices/SwiftUIWeb.txt).

### SwiftData

An app that imports `SwiftData` gets models, containers, contexts, `@Query` and `@ModelActor` on top of [Core Data](#core-data). Other apps don't compile, load or link any of it. Try it with the [Greenhouse example](examples/Greenhouse.swift):

```sh
./vphone swift swift-host/examples/Greenhouse.swift --checks swift-host/examples/greenhouse.json
```

- **The first build of such an app also compiles a compiler plugin** for `@Model`, in about a second. Later builds reuse it.
- Relationships with their delete rules and inverses, `@Attribute(.unique)`, `#Unique`, `rollback` and `#Predicate` follow a [recording of Apple's SwiftData](https://github.com/tobygodat/swiftui-reference/blob/main/recordings/SwiftDataModels.main.json). `@Query` shows the same results as [on iOS](https://github.com/tobygodat/swiftui-reference/blob/main/recordings/SwiftDataQuery.main.json), but iOS runs a view's `body` twice after a save and we run it once.
- **Stores last as long as the process**, as with Core Data, so each scenario starts with an empty one. Several configurations share the first one's store.
- **A fetch reads every object of its type**, then filters and sorts in Swift. With 10,000 objects, one fetch took about 0.07 s on a busy desktop.
- **The main context saves by itself** 15 seconds after a change, unless `autosaveEnabled` is off. iOS does it between 10 and 20 seconds after one. In a check, only [`eventually`](#check-your-own-code) lets that time pass, and the scenario then needs a longer `--timeout`.
- A `let` property of a model is kept like a `var`, as on iOS. Xcode refuses it in Swift 6 mode.

Migration plans and `cloudKitDatabase` compile, but there is never an old store to migrate, and nothing goes to iCloud. `@Query` changes its results at once, without its animation. Setting an `undoManager` stops the app with a message. History (`fetchHistory`) doesn't compile.

### Locations and maps

An app that imports `CoreLocation`, `CoreLocationUI` or `MapKit` gets their values and stand-ins for the rest. Other apps don't compile or link any of it. A check that reaches a stand-in prints a `Not real:` line that says what the app got.

- **The location is always refused.** `requestWhenInUseAuthorization` changes the status to denied, and `requestLocation` and `startUpdatingLocation` end in `CLError.denied`. Wait for the delegate with [`eventually`](#check-your-own-code).
- **A map is a plain ground** that shows the whole region. `Marker`, `Annotation`, `MapCircle` and the older `MapMarker`, `MapPin` and `MapAnnotation` stand at their places. A tap on one with a `tag` sets the map's selection. `MKMapView` shows its annotations and asks its delegate for their views.
- Lines, polygons, overlays, map controls and styles are left out of the drawing. The camera never moves by itself, so `onMapCameraChange` never runs.
- `CLGeocoder` and `MKGeocodingRequest` fail as they do without a network. `openInMaps` records the web link, which `["did", "open", url]` checks.
- Distances and map points follow a [recording of iOS](https://github.com/tobygodat/swiftui-reference/blob/main/recordings/LocationValues.main.json). `MKMapPoint.distance(to:)` gives the distance on the ground, 0.2% more than iOS between Paris and London.
- There is no `MKLocalSearch`, `MKDirections`, `MKMapSnapshotter`, `MKDistanceFormatter` or `CLLocationUpdate`. A `MapProxy` converts points in the reader's own space or the screen's, not in a named one.

The code in [`frameworks/CoreLocation`](frameworks/CoreLocation) and most of [`frameworks/MapKit`](frameworks/MapKit) is adapted from [SwiftUIWeb](https://github.com/iamcgn/swiftui-web). See its [license and our changes](notices/SwiftUIWeb.txt).

### Charts

An app that imports `Charts` gets a module of its own that draws with the host's shapes. Other apps don't compile or link any of it. Try it with the [Orchard example](examples/Orchard.swift):

```sh
./vphone swift swift-host/examples/Orchard.swift --checks swift-host/examples/orchard.json
```

- **Checks find a mark** that has an `accessibilityIdentifier`, `accessibilityLabel` or `accessibilityValue` of its own. As on iOS, the texts of axes and legends are not part of the screen's elements. Unlike iOS, a mark without a name isn't one either.
- **Selection** (`chartXSelection`, `chartAngleSelection`, `chartGesture`) lasts as long as the touch. Give the chart an `accessibilityLabel` and use `["press", "Sales", "1"]` for its middle or `["drag", "Sales", "60 0"]`.
- Every value of `foregroundStyle(by:)`, `symbol(by:)` and `lineStyle(by:)` gets its own look, numbers too. iOS blends colors between numbers.
- **Axis numbers, dates, plot sizes and default colors** follow recordings of iOS. The others, such as bar widths and grid colors, are numbers that [SwiftUIWeb](https://github.com/iamcgn/swiftui-web) measured on macOS.
- Names on the y axis take no room beside the plot. As on iOS, they stand inside it at the left, on the line above their band. `AxisValueLabel(centered: true)` puts them in the middle of the band.
- A short tap selects nothing on iOS. Here it does.
- `chartScrollableAxes` and the other scrolling modifiers, `Chart3D`, `LinePlot` and the other plots of functions or whole collections don't compile.

### Web pages

An app that imports `WebKit` gets a `WKWebView` that shows the page's address on a gray area. It loads no page and runs no script. A check that reaches it prints a `Not real:` line. The delegate and observers hear what happened after the call returns, so wait for it with [`eventually`](#check-your-own-code).

- **A page from the web fails** with "not connected to the internet", as on a phone without a network. The delegate can refuse it first.
- **A page that the app has itself finishes**: `loadHTMLString`, a file or data. `title` comes from its `<title>`, and going back and forward works between such pages.
- `evaluateJavaScript` always fails, and script message handlers are never called.
- `observe` works for every property, and `addObserver(_:forKeyPath:)` for the usual ones.
- There is no `WebView` or `WebPage` of SwiftUI, no cookies and no snapshots.

### Sounds, films and speech

An app that imports `AVFoundation`, `AVKit`, `AVFAudio`, `AudioToolbox`, `CoreMedia` or `Speech` gets silent stand-ins. Other apps don't compile or link any of them. A check that reaches one prints a `Not real:` line. Wait for what they report with [`eventually`](#check-your-own-code).

- **`AVAudioPlayer` ends when the sound would.** The length comes from WAV and M4A files; any other sound counts as one second. A missing file throws, as on iOS.
- **`AVPlayer` runs its time** for local WAV, MP4 and M4A files, and posts `AVPlayerItemDidPlayToEndTime`. A film from the web never starts, like on a phone without a network. `VideoPlayer` and `AVPlayerLayer` are black, without controls.
- `AVSpeechSynthesizer` calls its delegate for the start and the end of each utterance. The time in between is a guess from the number of letters.
- `AVAudioSession` keeps what you set. The microphone is refused, and there are no inputs or voices.
- **`AVAudioEngine` plays in silence.** `AVAudioPlayerNode` calls each handler when its buffer or file would end, away from the main thread. A tap is never called, on the microphone or on any other node.
- `AVAudioPCMBuffer` holds real samples, `AVAudioConverter` changes their rate, channels and type, and `AVAudioFile` reads and writes WAV. Other files read as silence. A converter to or from AAC is nil.
- There are no audio units: no `AVAudioUnitTimePitch`, `AVAudioUnitReverb`, `AVAudioUnitEQ` or `AVAudioSourceNode`.
- **Speech recognition is refused.** `SFSpeechRecognizer` answers `denied`, isn't available, and its tasks fail. There is no `SpeechAnalyzer` or `SpeechTranscriber`.
- **There is no camera.** `AVCaptureDevice` refuses permission and has no device, so code for focus, exposure, zoom, photos and movies compiles and is never reached. `AVCaptureSession` runs without ever delivering a picture, code or photo, and its preview layer is black.
- `AVMutableComposition` adds up the lengths of the films put into it. It has no tracks.
- There is no `AVAudioRecorder`, `AVAssetExportSession` or `AVAssetImageGenerator`.

`AVAudioSession` is adapted from [SwiftUIWeb](https://github.com/iamcgn/swiftui-web). See its [license and our changes](notices/SwiftUIWeb.txt).

### Notifications

An app that imports `UserNotifications` gets a stand-in. Other apps don't compile or link it. A check that reaches it prints a `Not real:` line.

- **Permission is refused**, as if the person had tapped Don't Allow. The answer comes on the main thread after the call has returned, so wait for what it changes with [`eventually`](#check-your-own-code).
- **`["did", "notification", "Drink water"]` checks that an app scheduled one**, by its title, or by its text if it has no title. No notification is shown, so the delegate is never called.
- Requests with a trigger stay pending until the app removes them, also after their time. `add` gives no error, although permission is refused.
- `registerForRemoteNotifications` gets no answer, and there are no notification extensions.

### App Intents and Spotlight

An app that imports `AppIntents` or `CoreSpotlight` gets a stand-in. Other apps don't compile or link it. A check that reaches Siri, Shortcuts or Spotlight prints a `Not real:` line.

- **`Button(intent:)` and `Toggle(isOn:intent:)` run the intent in the app**, and then the intent it opens. `OpenURLIntent` counts as `["did", "open", "https://…"]`. An intent works after the tap has returned, so wait for what it changes with [`eventually`](#check-your-own-code). If it throws, the error is in the app log.
- **Nothing outside the app runs an intent.** App shortcuts, phrases, summaries, widget configurations and Focus filters compile and are never asked for.
- **Nobody answers a question.** `requestValue`, `requestConfirmation` and `requestChoice` throw. A dialog or a snippet that an intent returns is not shown, and `SiriTipView` shows nothing.
- Reading a parameter that has neither a value nor a default stops the app with a message that names it.
- `CSSearchableIndex` takes every item without an error and keeps none.
- Without `@AppIntent(schema:)` and the other App Intents macros, `EntityPropertyQuery`, and `@Dependency` values that are made asynchronously.

### CloudKit

An app that imports `CloudKit` gets a stand-in for an iPhone where nobody is signed in to iCloud. Other apps don't compile or link it. A check that reaches iCloud prints a `Not real:` line.

- **Every request fails with `CKError.notAuthenticated`**, with `async`, completion handlers and operations. `accountStatus` gives `.noAccount`. Nothing is stored, not even for one run.
- The answers of completion handlers and operations come after the call, away from the main thread, so wait with [`eventually`](#check-your-own-code).
- Records, IDs, references, assets, zones, shares, queries and subscriptions work as values. What the server would set, such as `creationDate`, is `nil`.
- `UICloudSharingController` shows a placeholder and invites nobody. No push arrives, so `CKNotification(fromRemoteNotificationDictionary:)` gives `nil`.
- Without `CKSyncEngine`.

### Files and health data

Apps that import `UniformTypeIdentifiers` or `HealthKit` get a stand-in. Other apps don't compile or link them. A check that reaches a file browser or the health store prints a `Not real:` line.

- **No file browser opens.** `fileImporter`, `fileExporter` and `fileMover` close at once, as if the person had tapped Cancel.
- **`HKHealthStore` has no data and allows nothing.** As on iOS, asking for permission gives no error, queries find nothing, and only saving fails with `errorAuthorizationDenied`. The answers come after the call, away from the main thread, so wait with [`eventually`](#check-your-own-code).
- Units, quantities, samples and workouts work as values. Predicates take everything. An `HKWorkoutBuilder` takes a workout's times, but its samples and the workout itself are refused. There are no workout sessions, live builders, characteristics or clinical records.

### Bluetooth, nearby devices and mail

These stand-ins are the web engine's own. Apps that don't import one don't compile or link it.

- **`CoreBluetooth`:** the state is `unsupported`, so a scan finds nothing.
- **`MultipeerConnectivity`:** there are no nearby devices. Advertising fails, and `MCSession.send` throws.
- **`MessageUI`:** `canSendMail()` and `canSendText()` are false. Making a mail or message controller anyway stops the app.

A check that reaches Bluetooth or nearby devices prints a `Not real:` line.

### The App Store

An app that imports `StoreKit` gets a store that sells nothing. Other apps don't compile or link it. A check that reaches the store prints a `Not real:` line.

- **No product loads.** `Product.products(for:)` returns an empty list, and `StoreView`, `ProductView` and `SubscriptionStoreView` say that nothing is available. Their texts are guesses, not Apple's.
- **Nothing was bought.** `Transaction.currentEntitlements` and `all` end without an element. `updates` waits forever, as on an iPhone where nothing happens. `AppTransaction.shared` throws.
- **No App Store sheet opens.** `manageSubscriptionsSheet`, `offerCodeRedemption` and `refundRequestSheet` close at once. `SKStoreReviewController` shows nothing either: check it with `["did", "review", "request"]`.
- `SKCloudServiceController` answers as if the person refused access to Apple Music.
- **No message from the App Store arrives.** `Message.messages` waits forever, and `storeMessagesDeferred` does nothing.
- Without the older `SKProduct`, `SKPaymentQueue` and receipts.

### Widgets

An app that imports `WidgetKit` can ask for its widgets to be reloaded. Other apps don't compile or link it. The home screen has no widgets, so nothing happens and a check prints a `Not real:` line. `["did", "widgets", "all"]` checks a call to `reloadAllTimelines()`, and `["did", "widgets", "steps"]` one to `reloadTimelines(ofKind: "steps")`. There are no timelines, widget families or Live Activities, so a widget's own code doesn't compile here.

### Link previews

An app that imports `LinkPresentation` gets a stand-in. Other apps don't compile or link it. `LPMetadataProvider` always fails with `metadataFetchFailed`, as on an iPhone without a network. `LPLinkView` shows a card with the title and site that the app gave it, without a picture. The card's look is a guess. A check that reaches either prints a `Not real:` line.

### MediaPlayer and Compression

- **`MediaPlayer`:** `MPNowPlayingInfoCenter` keeps what the app gives it, and handlers of `MPRemoteCommandCenter` are never called, because there is no lock screen. `MPVolumeView` shows a slider that doesn't change the volume. The music library is refused and `MPMusicPlayerController` stays stopped. There are no media queries, collections or playlists.
- **`Compression`:** zlib really works, through `compression_decode_buffer`, `compression_encode_buffer`, `InputFilter` and `OutputFilter`. Other algorithms fail and print a `Not real:` line. The `compression_stream` functions are missing.

### zlib and SQLite3

`import zlib` and `import SQLite3` use the real libraries of the computer that builds the app, and other apps don't link them. Swift's Docker image has both. The names are those of SQLite 3.37, so later functions are missing. iOS has a newer SQLite, which may be built with other options. A packed app contains zlib, but needs SQLite (`libsqlite3-0`) on the computer that runs it.

### Core Foundation and iCloud

Linux has no toll-free bridging, so Core Foundation's types are Foundation's or Swift's: `CFString` is `String`, `CFDictionary` is `[AnyHashable: Any]`. An app that names them also gets `noErr`, `kCFAllocatorDefault`, `CFGetTypeID` with the ids of the common types, text encodings and `autoreleasepool`, which only calls its body. `CFNotificationCenterGetDarwinNotifyCenter()` tells only the app itself, and prints a `Not real:` line.

Nobody is signed in to iCloud: `ubiquityIdentityToken` and `url(forUbiquityContainerIdentifier:)` are nil, and downloading a file from there fails. `NSUbiquitousKeyValueStore` keeps values for one run and prints a `Not real:` line.

`import Darwin` gives Linux's C library, also as `Darwin.close(file)`. Inside a text, as in `"\(Darwin.close(file))"`, that name isn't found.

Of what Darwin's library has and Linux's lacks, these work: `mach_absolute_time`, `clock_gettime_nsec_np`, `renamex_np`, `getxattr`, `setxattr` and `removexattr`, `memset_s`, `sysctlbyname` for a few names of the hardware and system, `task_info` with `TASK_VM_INFO`, the lengths in socket addresses, and `SOCK_STREAM` and `IPPROTO_TCP` as numbers. `SO_NOSIGPIPE` turns the signal off for the whole app. These don't tell the truth: `os_proc_available_memory` is always 1 GB, `kern.osversion` is `0A000`, and `task_threads` fails.

### CryptoKit

An app that imports `CryptoKit` gets hashes (SHA-2, SHA-1, MD5), `HMAC`, `HKDF`, `AES.GCM`, `ChaChaPoly`, `Curve25519` and `P256`, all of which really compute. Other apps don't compile or link it. The code is for checks: nobody has reviewed it for secrets that matter. Without `P384`, `P521`, SHA-3, `HPKE` and the Secure Enclave.

### CommonCrypto

An app that imports `CommonCrypto` gets MD5, SHA-1, SHA-2, HMAC, PBKDF2, `CCRandomGenerateBytes` and AES in the ECB, CBC, CTR, CFB, CFB8 and OFB modes, all of which really compute. Results, lengths and errors are the same as Apple's in a comparison of 14,880 results, also where Apple is lenient: decrypting with a wrong key gives bytes and no error. DES, 3DES, RC4, Blowfish and CAST return `kCCUnimplemented`. The code is for checks: nobody has reviewed it for secrets that matter. Other apps don't compile or link it.

### Sheets, alerts and dialogs

`.sheet`, `.fullScreenCover` and `.popover` (a sheet, as on an iPhone, unless its content asks for `.presentationCompactAdaptation(.popover)`; it then stands above its view, or below or beside it where it fits), `.alert` and `.confirmationDialog` in their current and older forms, `Alert` and `ActionSheet`. **Only the top screen takes part in actions and checks**, so `["absent", "Open"]` holds while a sheet covers **Open**. The drawing still shows what is behind it.

- `dismiss`, `presentationMode` and the binding all close a sheet. `onDismiss` runs before the content's `onDisappear`. A sheet for a new item closes the old one first.
- An alert's button runs its action and then clears the binding. The older `Alert` clears it first. An alert without buttons gets **OK**, and one with only destructive buttons gets **Cancel**.
- A confirmation dialog shows neither its Cancel button nor, unless `titleVisibility` is `.visible`, its title. iOS 27 does the same.
- `["tap", "vphone.dismiss"]` stands for swiping a sheet down or tapping outside a dialog. It runs a dialog's Cancel action, and fails for an alert, a cover or a sheet with `interactiveDismissDisabled()`.

Order, elements and places follow recordings of Apple's simulator. A sheet below its full height is drawn at 96% of its size, as there. Its grabber is drawn but is no button here. An alert with a field stands higher, above the keyboard.

### Tabs and tool bars

`TabView` with `.tabItem` and `.tag`, or with `Tab("Home", systemImage: "house", value: 1) { ... }`. A tab with `role: .search` stands last in the bar, and is called `Search` unless it has a label. With `selection:`, a value can be written as `.home`. `tabViewCustomization` and `customizationID` compile and change nothing, because an iPhone has no sidebar. Tap a tab by its title. A tab's content is built on its first visit, keeps its state afterwards and appears again on each visit. When a tab is hidden or comes back, `onDisappear` and `onAppear` run from the innermost view outwards, as recorded. A selection that names no tab shows the first one. The selected tab has `"selected": true` in the trace.

`.toolbar` takes `ToolbarItem`, `ToolbarItemGroup`, plain views, `if`, and your own `ToolbarContent`. Leading, trailing, `.principal`, `.bottomBar`, `.cancellationAction` and `.confirmationAction` items stand where iOS puts them, also in a sheet. `.keyboard` items show while a field has the focus. With `.sharedBackgroundVisibility(.hidden)`, an item stands on its own without glass behind it. A `Label` in a bar shows only its icon, unless it has `.labelStyle(.titleAndIcon)`, and its title still names it. `.secondaryAction` items and those of a `ToolbarOverflowMenu` stand in a menu named `More`, right of the others. iOS also moves items that do not fit into that menu. Here they all stay in the bar, and `visibilityPriority` changes nothing. `.navigationBarItems`, `.navigationBarBackButtonHidden` and `.toolbar(.hidden, for:)` work too.

`.badge(3)` or `.badge("New")` puts a red badge on a tab and a gray text at the end of a list row. 0 or `nil` shows none. Check it as iOS reads it aloud: `["value", "Inbox", "3"]` for a row and `["value", "Mail", "3 items"]` for a tab. A tab without one has the value `selected` while it is on show. The place and size of the badge on a tab are estimates from a few recorded pixels.

`.tabViewStyle(.page)` shows one page at a time, and each row of a `ForEach` directly in the `TabView` is a page, unless its `if` shows nothing. A page without a `.tag` is selected by its `ForEach` ID, or in a bare range by its position from zero, as on iOS. `["swipe", "Welcome", "left"]` turns the page that shows this text, unless the text is in a list row with actions on that side. `["drag", "Welcome", "-190 0"]` turns it too, if no gesture there takes the drag and it goes at least 100 points sideways. iOS stays on the page after 30 points and turns it after 190; the limit between them is a guess. At the last page nothing happens, as on iOS. `["value", "page dots", "2 of 3"]` checks the dots, which `indexDisplayMode: .never` removes. A symbol in a page's `.tabItem` is drawn as a dot too, where iOS shows the symbol. The dots are white, so a white page hides them unless `PageIndexViewStyle(backgroundDisplayMode: .always)` puts a background behind them. A swipe brings `onAppear` of the new page before the selection changes. On iOS, the first swipe can also bring that of the page after the new one, but not always, and the recordings don't show what decides it. Here each page waits until it is swiped to.

Places follow recordings of Apple's simulator. Tapping the selected tab does nothing. Apple's recorder selects tabs without a touch, so that is not confirmed. The widths of three and of five tabs are recorded. Those of four, and of five long names, are estimates, like the gaps around symbols in a tool bar.

### Combine

Apps that `import Combine` build unchanged against [an independent module](Combine). It has `@Published` with `$`, subjects, `Just`, `Future`, `sink`, `assign`, `store(in:)`, and the joining, sharing, error and timing operators. A model announces `objectWillChange` before its value changes. Subscribers get values in the order they subscribed.

`.onReceive(publisher) { ... }` subscribes when its view first appears and stops when the view goes away. It keeps its subscription while the view passes the same publisher, and starts again when the view passes a new one. A publisher that has finished, such as `Just`, is heard again each time the body that holds its `.onReceive` runs, except inside an `if` or a `ForEach`. Values sent by a button action or a timer arrive once that action has ended. A view whose publisher sends something new after every rebuild fails the scenario.

**Timing operators run only during `eventually`.** `debounce`, `throttle`, `delay`, `timeout` and `Timer.publish` share a clock that stands still between steps, so a slow machine cannot make a debounce fire early. During `eventually`, due work runs in order of its due time and reads that time as now. In [checks that skip time](#check-a-delayed-update), the next deadline can also come from a task, queue or run-loop timer. `receive(on: DispatchQueue.main)` also needs `eventually`, because plain checks do not run the main queue.

```json
[["tap", "Search"], ["eventually", "Results Oslo", "2000"]]
```

As on Apple platforms, `import SwiftUI` or `import Foundation` is enough for `ObservableObject`, `@Published` and `@Observable`. Every other Combine name needs `import Combine`. Apps that use neither Combine nor `.onReceive` compile only its small core. An app that uses `dataTaskPublisher` also gets `FoundationNetworking`. Its [requests stay offline](RESOURCES.md#requests-stay-offline) and finish with a `URLError`, unless `--responses` answers them.

The order of values, completions, requests and cancellations matches recordings from an iPhone simulator in [swiftui-reference](https://github.com/tobygodat/swiftui-reference/tree/main/recordings): `CombineOrder`, `CombineEdges` and `CombineEdges2` for about 40 operators, `CombineTiming` for the timing operators, and `ReceiveOrder` and `ReceiveLoops` for `.onReceive`. These differences are known. Some internal type names in `print()` output are shorter here, and the module sends nothing for a request of zero values, where Apple stops the app.

### Forms

This view edits an amount and a percentage, then recalculates the total:

```swift
struct Bill: View {
    @State private var amount = 0.0
    @State private var tip = 10
    @FocusState private var editing: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section("Amount") {
                    TextField("Bill", value: $amount, format: .currency(code: "USD")).focused($editing)
                    Picker("Tip", selection: $tip) {
                        ForEach([0, 10, 20], id: \.self) { Text($0, format: .percent) }
                    }.pickerStyle(.segmented)
                }
                Section("Total") {
                    Text(amount * (1 + Double(tip) / 100), format: .currency(code: "USD"))
                }
            }.toolbar {
                if editing { Button("Done") { editing = false } }
            }
        }
    }
}
```

`["enter", "Bill", "80"]` focuses the field, updates `amount` and shows **Done**. `["tap", "Bill"]` only focuses it. The field keeps the text you entered until focus moves or `amount` changes elsewhere, then shows the formatted value. Input that isn't one complete number or currency amount, such as `80x`, stays visible as a draft and leaves `amount` alone. Without `.focused`, the field reformats after each `enter`, so paste the whole amount in the recorder. Pushing a screen or removing the field clears its focus. Clicking a field in the recorder does not run a focus action until you type. The recorder joins consecutive edits into one `enter`, so typing `80` and then `80x` replays only `80x` against the earlier amount. `--live` keeps both edits.

One `@FocusState` can name several fields: `@FocusState var focus: Field?` with `.focused($focus, equals: .name)` on each. Setting it moves the focus, `nil` leaves the field, and a child view can take `$focus` as `@FocusState.Binding`. A value whose field is not on screen goes back to `nil`.

A picker matches its selection to the option's `.tag`, or else to its `ForEach` ID. As in SwiftUI, a bare range uses zero-based positions instead: with `ForEach(2..<100)`, a selection of `2` picks the option for `4`. Add `id: \.self` to select by value. An option can be a `Text`, a `Label`, an `Image` or a stack of them, without controls inside. As recorded on iOS 27.2, a closed picker and its menu show the first image and the first text of an option, a segment shows only the title of a label, and a stack gives one segment for each text and image. A wheel and an `.inline` picker show everything. Use the option's text with `tap`, or the symbol's name if it has none. If two visible options share a title, neither can be tapped.

`.pickerStyle` also works on a view around several pickers, and the innermost one counts:

| Style | What it shows | Check |
|---|---|---|
| `.automatic`, `.menu` | A button with the chosen value, and the title in a list. A tap opens the options as a `Menu` over the screen. | `["value", "Tip", "20%"]` |
| `.navigationLink` | A link that pushes a screen and returns after a choice | `["value", "Tip", "20%"]` |
| `.segmented`, `.palette` | Every option, without the title, as on iOS | `["value", "20%", "selected"]` |
| `.inline` in a list | A section with the title and a row for each option. Inside a `Section`, the title is its first row, which is a guess. | `["value", "20%", "selected"]` |
| `.wheel`, and `.inline` elsewhere | The chosen option and up to three on each side. A tap chooses one. | `["value", "20%", "selected"]` |

Places follow recordings of Apple's simulator. Text sizes, the width of a segmented picker that may choose its own, and wheel rows more than one away from the middle are estimates.

`DateComponentsFormatter` takes its words from ICU, as Apple's does, in every language. Zero units, padding, signs and rounding follow Apple's recording DurationTexts. Without `collapsesLargestUnit`, `allowsFractionalUnits` and the "about" and "remaining" phrases, which do not compile.

`Measurement.formatted()`, `.measurement(width:usage:)` and `MeasurementFormatter` have English unit names. As on Apple, a length, temperature, speed, mass or volume is shown in the unit that the locale's region uses, unless you ask for `.asProvided`. They aren't compared with a recording from Apple.

**The device is set to the United States**, like a new iPhone simulator: `Locale.current` is `en_US`, prices from a `NumberFormatter` are in dollars, and weeks start on Sunday. For another region, set `LC_ALL` or `LANG`, as in `LC_ALL=de_DE.UTF-8 ./vphone swift ...`. `LC_ALL` wins, and `C` or `POSIX` counts as none. Formats without a locale of their own also follow `LC_MONETARY` for currency, `LC_NUMERIC` for percentages and `LC_TIME` for `Text(date, style:)`, ahead of `LANG`. Set `LC_ALL=en_US.UTF-8` if a worker may have another `LANG`, or pin the format with `.locale(...)`. App texts keep [their own language](RESOURCES.md).

### Control labels and form metadata

`Button` and `Toggle` accept a title or a closure that produces a single `Text`. For example, in a root view with `@State var editing = false`:

```swift
Toggle(isOn: $editing) { Text("Edit") }
Button(action: { editing = false }) { Text("Finish") }
    .disabled(!editing)
```

The label becomes the control's visible title and updates after each action. `Toggle` requires one `Text`. `.fontWeight` draws all nine weights. As on iOS, the choice closest to the text wins, and it beats the weight of the font. `.fontWeight(nil)` and `.bold(false)` are choices too: they keep out a weight from around the text. As on iOS, `.font(nil)` goes back to the body font, also inside a view with another one.

Use `.frame(width:height:)` on text, fields, buttons and horizontal or vertical stacks. Supply one or both dimensions, each at most 100,000. [Other views and alignments](#layers-frames-and-shapes) work too. The frame counts from the inside out, as on iOS: `.padding().frame(width: 100)` includes the padding. A fixed height reserves space but does not clip overflowing content.

`navigationTitle` and `navigationBarTitle` (string or `Text`), `keyboardType`, and edge-specific `padding` appear in `trace.json` as `navigationTitle`, `keyboardType`, and `edgePadding`. Outside [navigation](#navigate-between-screens), titles remain metadata only. The host does not show a keyboard or filter input. Plain `.padding()` and `.padding(12)` still affect the SVG.

`.textFieldStyle(RoundedBorderTextFieldStyle())` (or `.roundedBorder`), `.textFieldStyle(.plain)`, `.autocapitalization(...)` and `.frame(maxWidth: ...)` also set trace metadata. `maxWidth` is a number or `"infinity"` for `.infinity`. Only **Phone layout** uses rounded fields and flexible width for `.infinity`. These hints do not change entered text.

`.frame(maxWidth: ..., maxHeight: 200)` caps the layout height without clipping content. Use a finite, nonnegative height. A `List` instead shows its rows from the top and clips the rest.

### Colors and fonts

```swift
Text("Sold out")
    .font(.system(.title3, design: .rounded, weight: .semibold))
    .foregroundColor(Color(red: 0.8, green: 0.2, blue: 0.1).opacity(0.9))
```

Custom colors are stored as 8-bit sRGB, such as `#cc331ae6` in `trace.json`. Named colors keep their name, so each layout draws its own shade: `red@80` is `Color.red.opacity(0.5)`. In Phone layout the shades are Apple's own. A color with a light and a dark shade is stored as both, such as `#2f6b4f|#9ae0b8`. Controls without a tint and `Color.accentColor` use the color that the build setting `ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME` names, which is `AccentColor` in a new Xcode project. Without the setting, with an empty color and for plain Swift files they are blue. The inner of two `.tint`s wins, and `.tint(nil)` goes back to the control's own color. `.accentColor(...)` changes `Color.accentColor` and every control without a tint, and `.accentColor(nil)` goes back to the app's own color or blue.

### Dark mode

Pass `--dark` to start a run, `explore` or the preview in dark mode. A check can switch the phone at any point:

```json
[["expect", "Good morning"], ["appearance", "dark"], ["expect", "Good night"], ["appearance", "light"]]
```

- `.preferredColorScheme` changes the whole screen, and wins over the phone's setting. If several views ask, the first one wins. On a sheet it changes only the sheet.
- `.colorScheme` and `.environment(\.colorScheme, .dark)` change what the views inside read and how they are drawn. The inner one wins.
- Named colors, [`UIColor`s](UIKIT.md), catalog colors and images, controls, lists and materials all have a dark look, in Phone layout. The default layout draws everything in light mode.

What views read matches [Apple's recordings](conformance/README.md). So do the shades of colors, label levels, list rows, bordered buttons and separators. In Phone layout the colors of alerts, dialogs, sheets and switches that are off come from light and dark recordings. Bars and materials take their color from what is behind them, as recorded over plain colors and gradients. Over a picture, and in alerts, dialogs and menus, the colors are fixed. On a dark sheet, lists and the system's background colors are one shade lighter than on the screen, as on iOS. A rounded text field has a hairline around the plain background. The dark shades of other fields are estimates.

`.font(.system(size: 19, weight: .semibold))` sets an exact size (1–1024) and weight. A text style alone uses each layout's own size for it. `Font.custom` draws in a [font file that the app ships](RESOURCES.md#fonts). The rounded design is drawn only if your browser has a rounded system font, and otherwise in Inter.

When two `.font` or `.foregroundColor` calls apply to the same view, the inner one wins, as on Apple platforms.

### Sliders, steppers and pickers

```json
[["slide", "Volume", "0.5"], ["value", "Volume", "50%"],
 ["adjust", "Guests", "up"], ["value", "Guests", "3"],
 ["pick", "Due", "2026-09-25 14:30"], ["value", "Due", "Sep 25, 2026 2:30\u202fPM"]]
```

These controls follow [Apple's recordings](conformance/README.md) in values, order of actions, sizes and places. Name a control by its label, accessibility label or identifier. One without any goes by its type: `Slider`, `Stepper`, `DatePicker` or `ColorPicker`, with a number such as `Slider 2` if there are several.

- **`Slider`** reads as a percentage from 0 to 1, and as a number in any other range. A drag is one jump: `onEditingChanged` runs with `true`, the value changes, and it runs with `false`. A value outside the range stays until someone moves the slider. The look of the track and knob is an estimate, and steps have no marks.
- **`Stepper`** has two buttons, so `["tap", "Guests, Increment"]` works too. A step past the range stops at its end.
- **`DatePicker`** takes a day, a time, both, or seconds since 1970. What you leave out stays as it was. A date outside the range becomes the nearest one inside. In the graphical style you can also tap `Friday, September 25`, `Next Month` and `Previous Month`. **A compact picker does not open its calendar.** Dates are written in English, whatever the language.
- **`ColorPicker`** takes `#rrggbb` or `#rrggbbaa`. Its panel does not open.
- `.labelsHidden()` leaves out the label. Checks still find the control by it.

### Gestures

```json
[["tap", "Card"], ["taps", "Photo", "2"], ["press", "Photo", "0.8"], ["drag", "Card", "60 20"],
 ["pinch", "Photo", "1.5"], ["pinch", "Photo", "1.5 45"], ["rotate", "Photo", "45"]]
```

Name any text, symbol or control inside the view with the gesture, or give the view an accessibility label or identifier. A gesture without a name inside, such as one on a `Circle`, goes by its number: `Gesture 1`. The finger touches the middle of what you name.

Who hears a touch follows [Apple's recordings](conformance/README.md):

- The innermost gesture or button wins. `.highPriorityGesture` comes before those inside, and `.simultaneousGesture` runs beside them, first.
- With `.onTapGesture` and `.onTapGesture(count: 2)` on a view, in either order, one tap goes to the first and two go to the second only.
- A finger held for 0.8 seconds is a long press if a gesture around it wants one, and otherwise still a tap.
- `@GestureState` changes before `onChanged` runs, and has its first value again when `onEnded` runs.
- A drag after a long press starts from where the finger first moves to, so it is a little shorter than the finger's way.
- `Text("A").disabled(true).onTapGesture { }` hears a tap, since only what is inside is disabled. In a list or lazy stack the host keeps a disabled row button disabled, even with a tap handler outside it.
- A tap on a disabled gesture or control, or on a view with `.allowsHitTesting(false)`, fails the scenario. A touch that no gesture recognizes, such as a drag of 4 points, does nothing.

A `pinch` moves two fingers around the middle of the view until they are 1.5 times as far apart, and with a second number turns them clockwise by that many degrees. A `rotate` only turns them. Gestures of one finger don't hear either, and gestures of two fingers hear nothing else. `MagnifyGesture().simultaneously(with: RotateGesture())` gets both in one change and one end; if both have actions of their own, those of the second gesture run first. After a pinch without a turn, iOS doesn't run `onEnded` of the two together, and the next pinch or turn does nothing. That may come from how Apple's test makes its fingers, so here both work.

A written `drag`, `pinch` or `rotate` moves in nine steps, and the screen follows each. You see only the last one. The finger rests before it lifts, so `velocity` is zero and `predictedEndLocation` is where the finger is. A tap next to a view does not reach it, although iOS gives near misses to a close neighbor. `press` does not let time pass for tasks and timers. Use `eventually` for those.

In the [preview](PREVIEW.md) and an open [grid](GRID.md) app you can hold and drag with the mouse. The browser sends one `pointer` step at a time. For example:

```json
[["pointer", "1", "begin 12 7 0"], ["pointer", "1", "move 65 19 45"], ["pointer", "1", "end 65 19 80"]]
```

The number identifies the gesture area in the starting picture, not a label that might change as you move. The last argument gives the phase, x and y in points from that area's original top left, and milliseconds since the press. A move at the same position lets Swift recognize a hold. `cancel` ends the contact without a drop, as does starting another action. Two fingers are a `spread` step. Hold Alt (Option on a Mac) and drag to move them around the middle of the view, or pinch on a trackpad:

```json
[["spread", "1", "begin 100 100 0"], ["spread", "1", "move 1.2 0 20 1.4 15 40"], ["spread", "1", "end 1.4 15 60"]]
```

`begin` takes the point between the fingers in the view. The later phases take the scale, the degrees and the milliseconds, and a `move` holds as many of these as the pinch had movements. Views with these gestures have numbers of their own.

Use named `press`, `drag`, `pinch` and `rotate` steps for checks that should survive changes to the order of views.

### Preview declarations

Leave `PreviewProvider`, `#Preview { MyView() }`, `#Preview("Name") { MyView() }` and `@Previewable @State` in your files. Swift type-checks the preview bodies against the same view subset. The host runs only the app or `--view` root. It does not run previews, apply `.previewLayout`, `.previewDevice`, `.previewDisplayName` or `.previewInterfaceOrientation`, or implement preview traits.

For top-level `#Preview`, `swiftc` calls a [declaration macro plugin](preview_macro.py) that emits no runtime declarations. It uses Swift compiler plugin protocol v7, not a source filter. A preview that doesn't compile doesn't stop your app: if every error of a build is inside top-level `#Preview` blocks, the host builds once more without the broken ones, and names each with its file, line and first error under `warnings` in the result. An app without such errors builds as before. A preview that Swift can't parse, such as one without its closing brace, still stops the build, because nothing tells where it ends. If your compiler is incompatible, try `./vphone swift --docker` with the same sources and checks.

## Run apps the default host can't compile

`--engine web` runs your checks on a pinned build of [swiftui-web](https://github.com/iamcgn/swiftui-web) (Apache-2.0), which covers far more of SwiftUI and UIKit than this host. It is opt-in and needs Docker:

```sh
./vphone swift --demo --engine web
./vphone swift --engine web Shop.xcodeproj --checks shop.json
```

The first run downloads the toolchain and builds the engine, which takes several minutes. Allow at least 4 GiB of memory for Docker. The build runs one compiler job per 4 GiB, up to the available CPU count. If the compiler runs out of memory, increase Docker’s memory limit and retry.

After that, a changed app of a few files takes about two seconds. You get the same `report.json`, numbered SVG screens, `trace.json` and exit codes as the default host. The report also names the engine. Dates, numbers and currency use US formats.

For system symbols the engine keeps its own drawings first, then uses the default host's [open icons and recorded frames](icons/README.md). A SwiftUI image with no drawing shows a plate with the name, listed in `symbols_without_icon`. A name recorded as absent on iOS gets no frame and is listed in `symbols_missing_on_ios`.

For `Font.custom`, list the app’s TrueType or OpenType files in `UIAppFonts` in the target’s `Info.plist`. For plain Swift files, pass them with `--resources`. Both engines choose a file by its PostScript name, full name or family, and use the nearest available weight and style. The web engine draws the glyphs as outlines. It reports missing named fonts under `reached`. When the app doesn't supply Futura or Futura-CondensedExtraBold, it measures and draws with the open fonts Jost or Barlow Condensed ExtraBold respectively. Other unknown names and missing characters fall back to the system font.

### Xcode projects

With this engine an `.xcodeproj` may have several targets, linked frameworks, Swift packages and Core Data models. The app target with the most Swift files is used, or name one with `--target`. The command copies the sources, makes these changes to the copy, and leaves yours alone:

- `os(iOS)` and `targetEnvironment(simulator)` are true, and `@UIApplicationMain` becomes `@main`.
- `#selector`, `@objc`, `@NSManaged` and delegate classes work through generated Swift, because Linux has no Objective-C runtime. A selector that no generated code can call stops the app and says so.
- Core Data classes are generated from the model.

[Images, colors, strings and data files](RESOURCES.md) load as they do for the default host.

**Swift packages** are fetched once, at the commits in `Package.resolved`, or at the newest version the project allows. They are then built offline and never copied into your project. Only packages with a permissive license are used. Packages with binaries, macros or Objective-C sources are not. If the app imports one, the build error gives the reason.

**CocoaPods and Carthage** dependencies are fetched the same way, from their own repositories, at the versions in `Podfile.lock` or `Cartfile.resolved`. Without those files, the newest version the project allows is used. No install step or script runs, and a pod that has only a binary download is left out. Kingfisher, Alamofire and Lottie 3 build from their own source, with the small edits listed in `web/packages.py`.

**Check `stand_ins` in the report.** It lists the modules your app imports that compile but have no device, account or service behind them, such as `HealthKit`, `StoreKit` or `Network`. A pass says nothing about those features. `reached` lists the calls a check actually made to them and what the app got instead, such as `NWPathMonitor: the network always reads as offline`. If the app stops, the same lines are in its `app.log`. Mail and message composers report that they can't send, and stop the app if it opens one anyway.

Requests stay offline. Pass [`--responses FILE.json`](RESOURCES.md#answer-requests-from-a-file) to give `URLSession` local answers, just as on the default host. `eventually` advances delayed answers. The report lists requests without answers under `unanswered`. The web engine masks common credential fields and long URL components in those messages, not in the match. Use made-up credentials and data.

By default, reachability checks still report offline. If the app checks for a connection before requesting data, set `VPHONE_WEB_REACHABILITY=local` alongside `--responses`. `NWPathMonitor` and `SCNetworkReachability` then report a simulated path for all targets. This opens no network connections. Only matching requests get answers, and the report marks the simulated path under `reached`.

For `AsyncImage`, give the HTTP or HTTPS URL a local PNG answer, for example `"GET https://gallery.example/photo": {"file": "photo.png"}`. The web engine also draws PNG data passed to `UIImage`. Both paths accept up to 16,777,216 pixels. Without `--responses`, `AsyncImage` stays in its loading phase.

### More controls

| Control | Steps |
|---|---|
| Slider | `["enter", "Speed", "7"]`, then `["value", "Speed", "7"]` |
| Stepper | `["tap", "Guests, Increment"]` or `["tap", "Guests, Decrement"]` |
| Menu picker | `["tap", "Size"]`, then `["tap", "Large"]`. Check it with `["value", "Size", "Large"]` |
| Segmented picker, tab bar | `["tap", "Two"]` |

**Check `lenient` in the report.** A step is listed there if it passed only because the text was drawn but missing from the accessibility tree, or because `tap` pressed the middle of an element that isn't a control. Such a pass doesn't show that a person using VoiceOver could do the same.

Before each check, the engine finishes animations, such as a navigation push, and work that is ready to run, such as `.task` or a detached task, for up to 2 seconds. A screen that another one covers gets `onDisappear`, and its `.task` is cancelled until it shows again. Timers move only during an `eventually` step. An app that needs a timer to run between two taps can't be checked past that point.

If the app changes `@State` on a background thread, the web engine stores the value, schedules a redraw on the main queue and reports the change under `warnings`. This also applies to a binding made with `$` from that state. It doesn't make a read followed by a write atomic or protect an object held in the state.

### Differences between the engines

The web engine's window is 402 by 874 points. The safe area leaves 62 points at the top and 34 at the bottom, as in the iPhone recordings. For the previous layout, run `VPHONE_WINDOW=390x844,0,0 ./vphone swift --demo --engine web` (width × height, top, bottom).

`CLLocationManager` normally reports no location. To test a screen with a fixed position, set `VPHONE_WEB_LOCATION=48.5,-2.25` (latitude,longitude in decimal degrees). The web engine simulates when-in-use authorization, caches that position and sends it once per request or watch. The report marks the simulated location. Use test coordinates: the app can read them. There is no device location, route or geocoding service.

SwiftUI navigation and tab bars use the colors set through `UINavigationBar.appearance()` and `UITabBar.appearance()`. A background set by the active tab with `toolbarBackground` takes precedence. Only the standard appearance and explicit colors are read, not a separate scroll-edge appearance, a transparent-background preset or settings limited to a particular container.

| | Default host | `--engine web` |
|---|---|---|
| `Mixer` example | Passes. The row is `Vocals` and its value is the symbol name | Fails at step 1. The row is `Speaker Vocals`, with no value |
| `Darkroom` example | Passes | Passes, with 6 lenient steps: list titles and rows are drawn but not exposed as controls |
| Picker over a bare range, such as `ForEach(2..<100)` | A selection of `2` picks the option at position 2 | A selection of `2` picks the option `2` |
| A button with a picture and text | Named by its text. The picture is its value | Named by both, such as `Icons/feather Add one` |
| Trace | Nested tree | Flat list with a `rect` for each element |
| An asset that is missing or damaged | Fails the scenario | Draws nothing |
| Fonts | SVG text in Inter, at [widths close to an iPhone's](font/README.md) | Outlines of Inter at the same widths and line breaks. Serif and monospaced text, and scripts that Inter lacks, use DejaVu, Droid Sans Fallback and Noto Color Emoji outlines |
| Optimization | `-Onone` with release assertions for ordinary checks; `-O` for prepared apps | `-Onone` for the app, for faster builds |

`--pack`, `--docker`, `explore` and the recorder use the default host only.

App, package and engine code run without a network, as your user, on a read-only root. No engine or package source is in this repository. `web/patches.py` lists every change to the engine. It uses this host's own [Combine](Combine) module. Read the engine's `LICENSE` and `NOTICE`, and each package's license, before you share a binary built with them.

## Verify the host

Run `./tests/run` from the repository root for `tests/test_*.py`, `swift-host/test_*.py` and `experiments/arm-restore/test_swift.py`. The log in `runs/` starts with the commit and tree and ends with each skip or failure. A test without a result fails the run.

```sh
./tests/run --jobs 2 --log runs/suite.log
./tests/run tests/test_vphone_dswift_frames.py 'swift-host/test_preview*.py'
```

By default, one class runs per CPU. Tests with tight time limits run alone at the end. Matching native builds share compiled host modules in `$XDG_CACHE_HOME/vphone-tests` (default `~/.cache/vphone-tests`). Use `--fresh` for an empty module store. The usual `unittest` switches apply: set `VPHONE_TEST_WEB_ENGINE=1` for the web engine or `VPHONE_TEST_SWIFT_DOCKER=1` for Docker builds. The real Arm guest run is separate.

The `linux tests` workflow runs the same tests on GitHub's machines. It starts by hand, for a commit that has been pushed:

```sh
gh workflow run linux-tests.yml -f commit=$(git rev-parse HEAD) -f what=full
```

`what` is `full` (eight machines), `files` with `-f files="tests/test_vphone_dswift_frames.py"`, `docker` or `arm-guest`. Add `-f machine=arm64` for Arm machines, which skip the app size limits. The summary fails if any test has no result, and each machine's log is an artifact for 14 days. The web engine tests don't run there. Logs are public, so only this repository's own tests and examples belong in it.

Run `./swift-host/conformance/run` to [compare the host with recordings of Apple's simulator](conformance/README.md).

Run `python3 tests/test_vphone_dswift_controls.py -v` for control behavior and `python3 tests/test_vphone_dswift_declarations.py -v` for the packaged preview plugin through `./vphone swift`.

Run `python3 -m unittest discover -s tests -p test_vphone_dswift_frames.py -v` for framed controls, gradients, bindings and replay.

Run `python3 tests/test_vphone_dswift_layout.py -v` to compare screens with frames recorded on iOS.

Run `python3 tests/test_vphone_dswift_values.py -v` for colors, fonts, model bindings and Foundation names.

`tests/test_vphone_dswift_app_sizes.py` limits the stripped size of Market and of an app with one text, on x86-64 with Swift 6.4.4. When one is over its limit, the failure names the object files that grew. An app should only link what it uses, so first look for a small type or function that brings a whole file in. If the growth is meant, run `python3 tests/test_vphone_dswift_app_sizes.py record` and say why in the pull request.

`tests/test_vphone_dswift_speed.py` notices when the host gets slower. It runs ten small screens from `tests/fixtures/Speed.swift`, each of which stresses one thing, such as 1,000 list rows or a fetch of 2,000 objects. It fails if one takes over 15% more instructions or memory than `tests/speed.json` says, and names the screen and by how much. Instructions hardly depend on what else the machine does: runs of the same build stay within 1% of each other, and those of the Core Data screen within 3%. The test takes the median of three. The count leaves out the Python side, which draws the screens. The kernel has to let a process count its own instructions, which Docker forbids unless the container runs with `--security-opt seccomp=unconfined`; otherwise the test is skipped and says so. If a screen is meant to get slower, or got faster, run `python3 tests/test_vphone_dswift_speed.py record [CASE ...]` and say why in the pull request.

Run `python3 swift-host/test_host.py -v` for the integration tests. Run `python3 tests/test_vphone_dswift_edits.py -v` to check edits, errors and warnings across files. Run `python3 swift-host/bench.py` to time a fresh edit after a priming build. The benchmark checks both scenarios and verifies the edited label in every SVG.
