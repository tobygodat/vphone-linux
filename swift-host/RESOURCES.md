# Use an app's images, colors, strings and data files

`./vphone swift App.xcodeproj` loads the files its app target copies. The app's source stays unedited. For plain Swift files, name them:

```sh
./vphone swift "tests/fixtures/ResourceApp/Bird Log.xcodeproj" \
  --checks tests/fixtures/ResourceApp/checks.json --output runs/birds

./vphone swift App.swift --resources Assets.xcassets --resources data.json --resources es.lproj \
  --language es --checks checks.json
```

`--resources` takes a file, an `.xcassets`, `.lproj` or `.bundle` folder, or a plain folder. Repeat it as needed. The same options work with `explore`, `--pack` and [`./swift-host/preview`](PREVIEW.md). An app that uses none of this builds exactly as before.

| Files | What works | Limits |
| --- | --- | --- |
| Color sets | `Color("Brand")`, `Color(.brand)`, `Color.brand`. sRGB, Display P3, linear and gray, converted to sRGB. | `--dark` picks the dark variant of catalog colors and images for the whole run. The page and the host's own colors stay light. |
| Image sets | `Image("logo")`, `Image(.logo)`, `Label(_:image:)`, `resizable`, `scaledToFit`, `scaledToFill`, `aspectRatio(contentMode:)`, `renderingMode`. PNG, JPEG and SVG at the highest scale. Loose image files also work. | No PDF, custom symbols, slicing or clipping shapes. The image's name is its text in `expect`. |
| Data files | `Bundle.main` lookups by name, type and folder reference | Localized files use the run's language. No `Bundle.module` or other bundles. |
| `Info.plist` | Version, name and identifier from the project settings, when the source reads them | No other build settings |
| `.strings`, `.stringsdict`, `.xcstrings` | `Text`, buttons, titles, `String(localized:)`, `LocalizedStringKey`, `LocalizedStringResource`, `NSLocalizedString`. Arguments, positions, plurals and substitutions. | One language per run: `--language`, or the project's. Missing translations use the project's language, then the key. `NSLocalizedString` returns only the *other* plural form. |
| `URLSession` | Types resolve in files that import only Foundation | [Offline](#requests-stay-offline) |

Bundled fonts load as data files, but `Font.custom` isn't available and nothing draws with them.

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

## Project files are data

The reader never runs project scripts or fetches anything. It refuses symlinks and paths outside the project. Limits: 64 MiB per file, 32 MiB per strings file, 1 MiB per `Contents.json`, 16,384 pixels per image side, 20,000 files and 512 MiB in total.

Run `python3 tests/test_vphone_dswift_resources.py -v` to check all of this with the Bird Log app.
