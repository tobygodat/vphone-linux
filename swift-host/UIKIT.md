# UIKit in SwiftUI apps

Many SwiftUI apps use a few pieces of UIKit: a system color, a picture from bytes, the screen size, the pasteboard, a haptic. `import UIKit` works on the default host for these. As on Apple, `import SwiftUI` alone is enough too, and UIKit brings Foundation and `CGColor` with it.

**This is not UIKit's view system.** An app can [start from an app delegate](#start-from-an-app-delegate) and put a `UIHostingController` in its window. The host draws nothing that UIKit's own views would draw, and there is no `UIViewRepresentable`, so code that uses it does not compile here.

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

`did` passes if it happened since the last `tap`, `enter`, `swipe` or `move`. Closing a sheet with `["tap", "vphone.dismiss"]` counts as a tap. `report.json` lists everything under `effects`, with its step.

| Step | Recorded by |
| --- | --- |
| `["did", "open", URL]` | `UIApplication.shared.open` |
| `["did", "copy", text]` | Setting `UIPasteboard.general.string`, `.url`, `.strings` or `.urls`. A picture is `image`. |
| `["did", "haptic", kind]` | `impact light`, `medium`, `heavy`, `soft` or `rigid`, `notification success`, `warning` or `error`, `selection`. SwiftUI's `.sensoryFeedback` records the same words. |

`--engine web` does not have this step. The [Arm guest experiment](../experiments/arm-restore/README.md) does not build UIKit at all.

**Some calls are accepted and ignored.** The command prints them as `Ignored:` and the report lists them under `ignored`. Today these are the keyboard notifications, because the host shows no keyboard.

## What works

| Type | Here |
| --- | --- |
| `UIColor` | System and fixed colors with a light and a dark value, all initializers for numbers, `UIColor { traits in }`, `UIColor(named:)`, `resolvedColor(with:)`, `getRed`, `getHue`, `getWhite`, `cgColor`, `#colorLiteral`, and conversions from and to `Color`. They follow [dark mode](README.md#dark-mode). |
| `UIFont`, `UIFontDescriptor` | The system font by size, weight, design and text style, and `Font(uiFont)`. Any other font stops the app with a message. A name that neither iOS nor the app has gives nil. |
| `UIImage` | PNG and JPEG from `data:`, `contentsOfFile:` and the asset catalog, `size`, `scale`, `imageOrientation`, `withRenderingMode`, `Image(uiImage:)` and `#imageLiteral`, which stops the app if the picture is missing. |
| `UIScreen.main` | 402 by 874 points at 3x, the size of Phone layout. |
| `UIDevice.current` | An iPhone with iOS 27.2. The battery is unknown. So is the orientation, until the app calls `beginGeneratingDeviceOrientationNotifications()`, which makes it portrait. `identifierForVendor` is the same in every run. |
| `UIApplication.shared` | `open`, `canOpenURL`, `isIdleTimerDisabled`, background task numbers, `openSettingsURLString`. The app is always active. |
| `UIPasteboard.general` | Text, URLs and pictures. Empty when a run starts. |
| Haptic generators | Recorded. |
| `UIEdgeInsets`, `UITraitCollection` | Values only. |

`UIApplication.shared.open` accepts web pages and the app's own settings, as a phone without other apps would. Another scheme gives `false`. Its completion handler arrives on the main queue, so [wait for it](README.md#check-a-delayed-update) with `eventually`. The app stays in front when Apple's would go to the background.

## Start from an app delegate

Older SwiftUI apps have a class with `@UIApplicationMain` or `@main` and often a `SceneDelegate`. Give the command their files or their Xcode project as usual. The delegates run in the order that iOS 27.2 gave:

1. The app delegate's `init`, `willFinishLaunching` and `didFinishLaunching`.
2. `configurationForConnecting`, then the scene delegate's `init`, `willConnectTo` and `sceneWillEnterForeground`.
3. The first screen, with its `onAppear`.
4. `sceneDidBecomeActive`, then the notifications such as `UIApplication.didBecomeActiveNotification`. Without a scene delegate, `applicationDidBecomeActive` runs instead.

The host shows the root of the key window, which must be a `UIHostingController`. Another view controller, a window that is never made visible, or a storyboard stops the app with a message. The scene delegate is the class in the configuration, else the one in Info.plist, else the class named `SceneDelegate`.

In an app with `@UIApplicationDelegateAdaptor`, `UIApplication.shared.delegate` is SwiftUI's own object and not the app's, as on Apple. Read the property instead.

`sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)` and `endEditing(true)` on a window take the focus from the text field. They return `false` if none had it.

**The compiler reads a changed copy of some files.** Swift on Linux has no Objective-C runtime, so `@UIApplicationMain` becomes `@main`, `@objc` is left out and `#selector(UIResponder.resignFirstResponder)` becomes a name. Your files stay as they are, and errors name their lines. Any other `#selector` does not compile.

- The app stays in front, so `applicationDidEnterBackground` and the like never run.
- A view with `@State` that is made outside a body works before the first screen only. Later, for example when a tap sets a new `rootViewController`, it stops the app with a message.
- `present` and `dismiss` on a view controller stop the app with a message. So does `presentedViewController` while SwiftUI shows a sheet or dialog.
- `tintColor` and `backgroundColor` on a window or controller are accepted and listed as ignored.

## Differences from Apple

- `UIColor(someColor)` can differ by 0.002 per channel, because the host keeps a SwiftUI `Color` in 8 bits per channel.
- `getWhite` on a color that is not gray stops the app. Apple gives a gray, but we have not recorded which.
- A `CGRect`, `CGSize` or `CGPoint` prints in the longer form of Foundation on Linux.
- `UITabBar.appearance()` and the other appearance proxies do not exist, so that code does not compile.
- `UIImage(systemName:)` never gives nil, because the host can't tell which symbols exist. Asking for its `size` stops the app.
- `jpegData(compressionQuality:)` gives a JPEG's original bytes, whatever the quality, and `pngData()` a PNG's. Converting between the two stops the app.
- `UIImage(data:)` for GIF, WebP, HEIC, BMP or TIFF stops the app.
- In a SwiftUI app without a delegate, the host never posts notifications such as `UIApplication.didBecomeActiveNotification`.
- There is no `cgImage` and nothing that draws into a picture, such as `UIGraphicsImageRenderer`. That code does not compile.

The colors, font names and measurements, notification names and pasteboard results are the ones that [iOS 27.2 gave](https://github.com/tobygodat/swiftui-reference). Run `python3 tests/test_vphone_dswift_uikit.py -v` and `python3 tests/test_vphone_dswift_uikit_start.py -v` to check this page.
