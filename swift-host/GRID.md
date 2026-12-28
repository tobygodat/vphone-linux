# Watch and drive many live apps in one page

From the repository root, run:

```sh
./vphone swift grid swift-host/examples/Market.swift swift-host/examples/Darkroom --sessions 16
```

Open the printed `http://127.0.0.1:…/` URL on the same machine. Press Ctrl+C to stop every app.

Each source is one app: a Swift file, a folder of Swift files, or an `.xcodeproj`. `--sessions` is the total, shared out evenly. It defaults to 8, or one per app if you pass more apps. The limit is 256. The other options, such as `--view` and `--responses`, apply to every app. This needs Swift for Linux, glibc and Python 3.10+, as [checks](README.md) do.

- **Tiles** show each app's screen after its last step, its state and its memory. An app that failed keeps its last screen and says why, including what a crash wrote to stderr. A source that does not compile gets failed tiles with the first error.
- **Select a tile** to open it full size, then tap its controls and type in its fields. Each edit runs once in that app. The address, such as `…/#3`, opens the same session in another tab. Several tabs can drive one session. A step that was meant for an older screen is refused.
- **Stop app** ends one session. The others go on.

Apps run only during a step, as with [`preview --live`](PREVIEW.md#run-each-action-once), so a timer doesn't change a tile by itself. Text or controls that share a title can't always be told apart. Those without a unique name can't be tapped here.

## Memory

The page shows what Linux reports now. Sessions of one app are forked from one launcher and have most of their memory in common. Each tile counts its proportional share (PSS), so the tiles, the launcher and the page server add up to what is in use. The browser is not included.

The server draws a screen when a tile in view needs it, and only once for all sessions that show the same screen.

The first run of an app takes longer than with `./vphone swift`, because sessions share a build with Swift linked into the app. That build is kept separately. Runs without `grid` don't use it.

## Safety

The server listens on 127.0.0.1 only and refuses requests from other sites. Don't expose or proxy it. The apps are native code with your permissions, not in a sandbox, so use only code you trust.
