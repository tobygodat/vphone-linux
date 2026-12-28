# Use an app's images, colors, strings and data files

`./vphone swift App.xcodeproj` loads the files its app target copies. The app's source stays unedited. For plain Swift files, name them:

```sh
./vphone swift "tests/fixtures/ResourceApp/Bird Log.xcodeproj" \
  --checks tests/fixtures/ResourceApp/checks.json --output runs/birds

./vphone swift App.swift --resources Assets.xcassets --resources data.json --resources es.lproj \
  --language es --checks checks.json
```

`--resources` takes a file, an `.xcassets`, `.lproj` or `.bundle` folder, or a plain folder. Repeat it as needed. The same options work with `explore`, `--pack` and [`./swift-host/preview`](PREVIEW.md). An app that uses none of this builds exactly as before. `--engine web` loads the same files. There, a missing or damaged asset draws nothing instead of failing the scenario.

| Files | What works | Limits |
| --- | --- | --- |
| Color sets | `Color("Brand")`, `Color(.brand)`, `Color.brand`. sRGB, Display P3, linear and gray, converted to sRGB. | Colors and images keep their dark variant too, and follow [dark mode](README.md#dark-mode). |
| Image sets | `Image("logo")`, `Image(.logo)`, `Label(_:image:)`, `resizable`, `scaledToFit`, `scaledToFill`, `aspectRatio(contentMode:)`, `renderingMode`, `interpolation`, `antialiased`. PNG, JPEG and SVG at the highest scale. Loose image files also work. `--engine web` also rasterizes single-page PDF image sets offline, up to 1,200 pixels on the long edge. | No PDF on the default host, custom symbols, slicing, tiles or clipping shapes. Pictures are always drawn smooth, also with `.interpolation(.none)`. The image's name is its text in `expect`. |
| Data files | `Bundle.main` lookups by name, type and folder reference | Localized files use the run's language. No `Bundle.module` or other bundles. |
| `Info.plist` | Version, name and identifier from the project settings, when the source reads them | No other build settings |
| `.strings`, `.stringsdict`, `.xcstrings` | `Text`, buttons, titles, `String(localized:)`, `LocalizedStringKey`, `LocalizedStringResource`, `NSLocalizedString`. Arguments, positions, plurals and substitutions. | One language per run: `--language`, or the project's. Missing translations use the project's language, then the key. `NSLocalizedString` returns only the *other* plural form. An app whose code names `localizations` or `"lproj"` can also list its languages and open the folder of each. |
| `URLSession` | Types resolve in files that import only Foundation | [Offline](#requests-stay-offline), or [answered from a file](#answer-requests-from-a-file) |

TrueType and OpenType files draw the text that names them with `Font.custom`. See [Fonts](#fonts).

## Fonts

`Font.custom` finds a `.ttf` or `.otf` file by its PostScript, full or family name, in any case, as iOS does. Text gets the file's own widths, kerning and line height, and the drawing uses the file. Bold and italic text use the family's file for it. If there is none, the text keeps its plain look: iOS makes no bold or slant of its own either.

- In a project, only files under `UIAppFonts` in `Info.plist` count. With `--resources` all of them do.
- A name that no file has is drawn in the system font. iOS uses a slightly wider one.
- A variable font is drawn in its default style. Joined letters, such as "fi", are measured as separate ones, which is up to 0.7 points off in the recorded cases.
- A list or lazy stack chooses the rows to build by the sizes of the system font. With a font of other sizes, a row at the edge of the screen can be missing until the list scrolls further.
- An offline replay leaves out fonts too large for its page. Their text keeps its place but changes its look.

## When something is missing

A name that isn't in the catalog fails the scenario and says so:

```
No color named "marsh" in the app's assets. Did you mean "Marsh"?
Cannot load image "hero": the PNG file is damaged or incomplete
```

The command lists every file it left out under **Not loaded**. A damaged asset fails only the scenarios that use it. A damaged strings file stops the build and names the line.

Results keep each drawn image once, in `assets/` beside the numbered folders. Move them together. An [offline replay](README.md#inspect-a-finished-run-offline) includes up to 8 MiB of images and shows a gray box for the rest.

## Requests stay offline

Apps that name a `URLSession` type get no internet access. Name lookups and connections, including to `localhost`, fail at once with an ordinary `URLError`. This keeps checks repeatable. It isn't a sandbox: use only trusted apps.

A packed app that uses these types also needs `libcurl4` on the worker.

## Answer requests from a file

`--responses FILE.json` gives an app's requests known answers, so you can check the screens that need data. The app's source stays unedited.

```sh
./vphone swift swift-host/examples/Ferries/Ferries.swift \
  --responses swift-host/examples/Ferries/responses.json --checks swift-host/examples/Ferries/checks.json
```

Each key is a method and a full URL:

```json
{
  "GET https://api.example.com/birds?day=today": {"file": "birds.json", "headers": {"Content-Type": "application/json"}},
  "POST https://api.example.com/birds": {"status": 201, "json": {"id": 7}},
  "GET https://api.example.com/news": [{"error": "timedOut"}, {"text": "All quiet", "wait": 400}]
}
```

| Field | Meaning |
| --- | --- |
| `status`, `headers` | 200 and none by default. Only the headers you list are sent. |
| `file`, `text` or `json` | The body, empty by default. `file` is a path inside the folder of the responses file. Symlinks are refused. |
| `error` | Fail with a `URLError` instead: `timedOut`, `notConnectedToInternet`, `cannotFindHost`, `networkConnectionLost` and others. A wrong name lists them all. |
| `wait` | Delay in milliseconds |

A list answers repeated requests in order, and the last answer repeats. The order of query items doesn't matter. End a URL with `?*` to accept any query. Request headers and bodies aren't compared.

**A request that isn't in the file fails as if offline.** The report, a failed check and `explore` list it under `unanswered`, written as the key to add:

```
Not in the responses file: GET https://api.example.com/birds?day=monday
```

### Pictures from the network

`AsyncImage` loads its picture through `URLSession.shared`, so give the picture as a `file`:

```json
{"GET https://api.example.com/heron.png": {"file": "heron.png"}}
```

The first screen of a check already shows the loaded picture. To check the placeholder, add a `wait`. Without an answer, or with data that isn't a picture, the phase is `.failure` and the placeholder stays. The host reads PNG and JPEG. The gray of `AsyncImage(url:)` without a placeholder of its own is an estimate, and `transaction` animates nothing.

`import SDWebImageSwiftUI` gives `WebImage`, which takes the same answers. It is this host's own view with the name of that package, not the package itself, with `resizable`, `renderingMode`, `placeholder`, `indicator(.activity)`, `onSuccess` and `onFailure`. A picture is requested once and then comes from a cache that starts empty at each launch. `KFImage` comes from [Kingfisher itself](PACKAGES.md), and takes the same answers too.

### When answers arrive

After each action, the host hands over answers one at a time and lets the app finish its work before it draws the screen. Answers that are due together follow the order of the file. So `["tap", "Load"]` can be followed directly by `["expect", "Heron"]`.

An answer with `wait` arrives only during [`eventually`](README.md#check-a-delayed-update), in order with Combine's [timing operators](README.md#combine). Use it to check a loading screen:

```json
[["tap", "Load"], ["expect", "Loading…"], ["eventually", "Heron", "1000"]]
```

### Try other orders

On a phone, two requests can finish in either order. If someone taps North and then South, North's answer may come last and replace South's list. `--orders 20` runs the suite in 20 orders to find such bugs:

```sh
./vphone swift Ferries.swift --responses answers.json --checks steps.json --orders 20
```

Order 1 is the usual one. Each other number stands for a fixed order, and `--order 7` repeats only that one. A failure names its order, and `first_answers` in `report.json` lists which answer came first each time.

Only answers that are due at the same time change places, so give both requests the same `wait`. Without it, the first answer arrives before the next tap:

```json
{
  "GET https://api.example.com/sailings?harbor=north": {"file": "north.json", "wait": 100},
  "GET https://api.example.com/sailings?harbor=south": {"file": "south.json", "wait": 100}
}
```

```json
[["tap", "North"], ["tap", "South"], ["eventually", "No sailings today", "500"]]
```

The command says so if no two answers were due together. Work on background queues and tasks keeps its usual order. Maestro flows and `--engine web` don't have these options.

`--responses` works with `explore`, `--live`, recordings and [`./swift-host/preview`](PREVIEW.md). A pack includes its answers. To change them, build a new pack.

### Limits

- `data(from:)`, `data(for:)`, `dataTask`, `dataTaskPublisher`, uploads, delegates and `Data(contentsOf:)` work, with `URLSession.shared` or your own sessions. Downloads to a file fail and are listed. Web sockets fail as before.
- Redirects reach the app as plain 3xx answers. Cookies aren't stored. `WWW-Authenticate` is refused.
- An answer with `wait` can't reach code that blocks the main thread for it. The scenario times out.
- `--engine web` refuses the option.
- `Task.sleep`, `asyncAfter` and timers use the real clock.
- An app that never stops loading fails with "its screen never settles".

## Project files are data

The reader never runs project scripts or fetches anything. It refuses symlinks and paths outside the project. Limits: 64 MiB per file, 32 MiB per strings file, 1 MiB per `Contents.json`, 16,384 pixels per image side, 20,000 files and 512 MiB in total.

Run `python3 tests/test_vphone_dswift_resources.py -v` to check all of this with the Bird Log app, and `python3 tests/test_vphone_dswift_responses.py -v` to check the answers with the [Ferries](examples/Ferries/Ferries.swift) app.
