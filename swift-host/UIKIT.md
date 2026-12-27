# UIKit in SwiftUI apps

Many SwiftUI apps use a few pieces of UIKit: a system color, a picture from bytes, the screen size, the pasteboard, a haptic. `import UIKit` works on the default host for these. As on Apple, `import SwiftUI` alone is enough too, and UIKit brings Foundation and `CGColor` with it.

**This is not UIKit's view system.** There is no `UIView`, `UIViewController`, app delegate, window or `UIViewRepresentable`. Code that uses them does not compile here.

Apps that name none of this are built and linked as before. Other apps link only the files of the module that they use.

## See what the app did

Some calls leave the screen. The host records them, and a check can ask for them:

```json
{
  "share a link": [
    ["tap", "Open site"],
    ["did", "open", "https://example.com"],
    ["tap", "Copy link"],
    ["did", "copy", "https://example.com"],
    ["did", "haptic", "impact light"]
  ]
}
```

`did` passes if it happened since the last `tap`, `enter`, `swipe` or `move`. `report.json` lists everything under `effects`, with its step.

| Step | Recorded by |
| --- | --- |
| `["did", "open", URL]` | `UIApplication.shared.open` |
| `["did", "copy", text]` | Setting `UIPasteboard.general.string`, `.url`, `.strings` or `.urls`. A picture is `image`. |
| `["did", "haptic", kind]` | `impact light`, `medium`, `heavy`, `soft` or `rigid`, `notification success`, `warning` or `error`, `selection` |

`--engine web` does not have this step.

**Some calls are accepted and ignored.** The command prints them as `Ignored:` and the report lists them under `ignored`. Today these are the keyboard notifications, because the host shows no keyboard.

## What works

| Type | Here |
| --- | --- |
| `UIColor` | System and fixed colors with a light and a dark value, all initializers for numbers, `UIColor { traits in }`, `UIColor(named:)`, `resolvedColor(with:)`, `getRed`, `getHue`, `getWhite`, `cgColor`, and conversions from and to `Color`. **The host draws the light value.** |
| `UIFont`, `UIFontDescriptor` | The system font by size, weight, design and text style, and `Font(uiFont)`. Any other font stops the app with a message. A name that neither iOS nor the app has gives nil. |
| `UIImage` | PNG and JPEG from `data:`, `contentsOfFile:` and the asset catalog, `size`, `scale`, `imageOrientation`, `withRenderingMode`, `Image(uiImage:)`. |
| `UIScreen.main` | 402 by 874 points at 3x, the size of Phone layout. |
| `UIDevice.current` | An iPhone with iOS 27.2. The battery is unknown. So is the orientation, until the app calls `beginGeneratingDeviceOrientationNotifications()`, which makes it portrait. `identifierForVendor` is the same in every run. |
| `UIApplication.shared` | `open`, `canOpenURL`, `isIdleTimerDisabled`, background task numbers, `openSettingsURLString`. The app is always active. |
| `UIPasteboard.general` | Text, URLs and pictures. Empty when a run starts. |
| Haptic generators | Recorded. |
| `UIEdgeInsets`, `UITraitCollection` | Values only. |

`UIApplication.shared.open` accepts web pages and the app's own settings, as a phone without other apps would. Another scheme gives `false`. Its completion handler arrives on the main queue, so [wait for it](README.md#check-a-delayed-update) with `eventually`. The app stays in front when Apple's would go to the background.

## Differences from Apple

- `UIColor(someColor)` can differ by 0.002 per channel, because the host keeps a SwiftUI `Color` in 8 bits per channel.
- `getWhite` on a color that is not gray stops the app. Apple gives a gray, but we have not recorded which.
- A `CGRect`, `CGSize` or `CGPoint` prints in the longer form of Foundation on Linux.
- `UITabBar.appearance()` and the other appearance proxies do not exist, so that code does not compile.
- `UIImage(systemName:)` never gives nil, because the host can't tell which symbols exist. Asking for its `size` stops the app.
- `jpegData(compressionQuality:)` gives a JPEG's original bytes, whatever the quality, and `pngData()` a PNG's. Converting between the two stops the app.
- `UIImage(data:)` for GIF, WebP, HEIC, BMP or TIFF stops the app.
- Notification names such as `UIApplication.didBecomeActiveNotification` exist, but the host never posts them.
- There is no `cgImage` and nothing that draws into a picture, such as `UIGraphicsImageRenderer`. That code does not compile.

The colors, font names and measurements, notification names and pasteboard results are the ones that [iOS 27.2 gave](https://github.com/tobygodat/swiftui-reference). Run `python3 tests/test_vphone_dswift_uikit.py -v` to check this page.
