# Watch and drive many live apps in one page

From the repository root, run:

```sh
./vphone swift grid swift-host/examples/Market.swift swift-host/examples/Darkroom --sessions 16
```

Open the printed `http://127.0.0.1:…/` URL on the same machine. Press Ctrl+C to stop every app.

Each source is one app: a Swift file, a folder of Swift files, or an `.xcodeproj`. `--sessions` is the total, shared out evenly. It defaults to 8, or one per app if you pass more apps. The limit is 256. The other options, such as `--view` and `--responses`, apply to every app. This needs Swift for Linux, glibc and Python 3.10+, as [checks](README.md) do.

- **Tiles** show each app's screen after its last step, its state and its memory. An app that failed keeps its last screen and says why, including what a crash wrote to stderr. A source that does not compile gets failed tiles with the first error.
- **Select a tile** to open it full size, then tap its controls, type in its fields, scroll with the wheel, a trackpad or a finger, hold a long press, drag, pinch or rotate a view. The open view follows the mouse. The tile underneath catches up when you release the button or close the view, which cancels the drag. Each edit runs once in that app, and its animation [plays](PREVIEW.md#watch-animations). Tiles go straight to the last screen. The address, such as `…/#3`, opens the same session in another tab. Several tabs can drive one session. A step that was meant for an older screen is refused.
- **Stop app** ends one session. The others go on.

## Find the app that behaves differently

Pass versions of one app, because every tile is compared with every other. Offer recorded [checks](README.md) in the page with `--checks`:

```sh
./vphone swift grid Before.swift After.swift --checks swift-host/examples/market.json
```

- **Run in all apps** starts every app again and runs the chosen steps in all of them, one step at a time. The run stops at the first step after which the screens differ, or an app fails. It marks the sessions that differ from what most show and says how. If no screen is in the majority, the earliest one counts. The apps stay at that step, so you can open and drive them.
- **Run these steps in all apps** does the same with the steps you ran in the open session.
- **Restart** replaces one app with a fresh one, also after a crash. The others go on.
- **Steps** lists what ran in the open session. Select one to start the app again and run the steps up to there. The later steps stay in the list until you do something else.

A step can't be undone, so each of these runs the steps again from the start, including their effects outside the app. A recording has up to 128 steps. Content that is different in each run, such as the time or a random number, counts as a difference. So does a list in the order of a `Set` or `Dictionary`, because each session has its own order, as on an iPhone.

## What runs when

Apps run only during a step, as with [`preview --live`](PREVIEW.md#run-each-action-once), so a timer doesn't change a tile by itself. Text or controls that share a title can't always be told apart. Those without a unique name can't be tapped here.

## Memory

The page shows what Linux reports now. If you pass more than one app, they share one library with Swift, Foundation and our SwiftUI, and all sessions are forked from one launcher. A single app has a launcher that contains all of that, which takes less memory for many sessions. Either way, sessions have most of their memory in common. Each tile counts its proportional share (PSS), so the tiles, the launcher and the page server add up to what is in use. The browser is not included.

The server draws a screen when a tile in view needs it, and only once for all sessions that show the same screen.

The first run takes longer than with `./vphone swift`, because the grid has builds of its own. They are kept, and runs without `grid` don't use them. The library is built once for all apps and takes about 90 MB of disk space. After that the page opens as soon as the first app is ready, and the other tiles say **Building…** until theirs is. With two CPUs and enough free memory, two apps are built at a time, the smallest first. If the library can't be built or loaded on your machine, or an app can't use it, the grid says so and gives each app its own copy.

Every session is still a process of its own, so a crash in one app or a setting it changes doesn't reach the others. If the launcher itself stops, all its apps stop with it. The tiles say so, and **Restart** starts the app again with a new launcher.

## Safety

The server listens on 127.0.0.1 only and refuses requests from other sites. Don't expose or proxy it. The apps are native code with your permissions, not in a sandbox, so use only code you trust.
