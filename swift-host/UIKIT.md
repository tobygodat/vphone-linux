# UIKit in SwiftUI apps

Many SwiftUI apps use a few pieces of UIKit: a system color, a picture from bytes, the screen size, the pasteboard, a haptic. `import UIKit` works on the default host for these. As on Apple, `import SwiftUI` alone is enough too, and UIKit brings Foundation and `CGColor` with it.

**This is not UIKit's view system.** SwiftUI views can [show common UIKit views](#show-uikit-views-in-swiftui), which the host turns into its own SwiftUI views. An app can also [start from an app delegate](#start-from-an-app-delegate) and put a `UIHostingController` in its window. There are no table or collection views and no `draw(_:)` of your own, so code that uses them does not compile here. [Gesture recognizers](#gesture-recognizers) hear only taps and long presses.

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
| `["did", "share", items]` | Showing a `UIActivityViewController`. Items are joined with a comma, and a picture is `image`. |
| `["did", "haptic", kind]` | `impact light`, `medium`, `heavy`, `soft` or `rigid`, `notification success`, `warning` or `error`, `selection`. SwiftUI's `.sensoryFeedback` records the same words. |

`--engine web` does not have this step. The [Arm guest experiment](../experiments/arm-restore/README.md) does not build UIKit at all.

**Some calls are accepted and ignored.** The command prints them as `Ignored:` and the report lists them under `ignored`. Today these are the keyboard notifications: the host makes room for a [keyboard](README.md#the-keyboard) but doesn't announce it.

**Other calls reach something that is not there**, such as the camera. The command prints them as `Not real:` with what the app got instead, and the report lists them under `reached`.

## Show UIKit views in SwiftUI

`UIViewRepresentable` and `UIViewControllerRepresentable` work, with coordinators, `dismantle` and the environment. Their calls run in the order that iOS 27.2 gave: make, update, then `viewWillAppear` and `viewDidAppear`. A view that goes away gets one more update before it is dismantled.

| View | Here |
| --- | --- |
| `UIView` | Background, alpha, corners, border, shadow, clipping, `CAGradientLayer`, sublayers and subviews |
| `UILabel`, `UIImageView`, `UIActivityIndicatorView`, `UIProgressView` | Drawn like SwiftUI's own. Attributed text keeps only its characters. |
| `UITextField`, `UITextView`, `UISearchBar` | Type with `["enter", placeholder, text]`, or the accessibility label or the current text of a text view. This calls the delegate and replaces the whole text. No step presses Return or Search. |
| `UIButton`, `UIStackView` | Titles, images, `UIAction` and `addTarget`. |
| `UISlider` | SwiftUI's slider |
| `UIVisualEffectView` | The flat translucent color of the nearest SwiftUI material |
| `UIHostingController` | Its SwiftUI view, with its own state |
| `UINavigationController` | Its top screen, without a bar |
| `UIPageViewController` | One page at a time. `["swipe", "Welcome", "left"]` asks the data source for the next page and calls the delegate. Each page keeps its state. The dots show if the data source counts the pages. Pages are never curled, and `spineLocation` and `interPageSpacing` change nothing. |
| `UIActivityViewController`, `UIImagePickerController`, `SFSafariViewController` | A placeholder that names it, with a button that closes it |
| `PhotosPicker` and `photosPicker`, with `import PhotosUI` | The same placeholder. There are no photos, so the selection never changes. |
| `LottieAnimationView` and `AnimationView`, with `import Lottie` | An empty view with the size of the animation file. It draws nothing. An animation that ends calls `completion` at once. |

**SwiftUI decides the size, as on Apple.** A view takes the size it is offered, but not less than its own. `setContentHuggingPriority` above 250 stops it from growing, and `setContentCompressionResistancePriority` of 250 or less lets it shrink.

- Constraints work if they fix a size or tie a view to the same edge of its superview, its safe area or its margins. `layoutMargins` must be set before the constraints. Others are listed under `Not real:`.
- `layoutSubviews` hears the size of the screen, because the host knows a view's own size only when it draws. A subview or sublayer that gets the view's `bounds` still fills it. Any other frame set there is listed under `Not real:`. The same goes for `sizeThatFits`.
- A label inside `.disabled(true)` reads as disabled. Apple's does not.
- The search bar's height and corners are not checked against a recording.

## What works

| Type | Here |
| --- | --- |
| `UIColor` | System and fixed colors with a light and a dark value, all initializers for numbers, `UIColor { traits in }`, `UIColor(named:)`, `resolvedColor(with:)`, `getRed`, `getHue`, `getWhite`, `cgColor`, `#colorLiteral`, and conversions from and to `Color`. They follow [dark mode](README.md#dark-mode). |
| `UIFont`, `UIFontDescriptor` | The system font by size, weight, design and text style, and `Font(uiFont)`. Any other font stops the app with a message. A name that neither iOS nor the app has gives nil. |
| `UIImage` | PNG and JPEG from `data:`, `contentsOfFile:` and the asset catalog, `size`, `scale`, `imageOrientation`, `withRenderingMode`, `cgImage`, `Image(uiImage:)` and `#imageLiteral`, which stops the app if the picture is missing. |
| `UIBezierPath`, `CGPath` | Lines, curves, arcs, rounded corners and `contains`. `Path(path.cgPath)` works in a shape. |
| `UIGraphicsImageRenderer`, `UIGraphicsBeginImageContextWithOptions`, `CGContext`, `ImageRenderer` | [Drawings](#draw-a-picture) that views can show. |
| `UIScreen.main` | 402 by 874 points at 3x, the size of Phone layout. |
| `UIDevice.current` | An iPhone with iOS 27.2. The battery is unknown. So is the orientation, until the app calls `beginGeneratingDeviceOrientationNotifications()`, which makes it portrait. `identifierForVendor` is the same in every run. |
| `UIApplication.shared` | `open`, `canOpenURL`, `isIdleTimerDisabled`, background task numbers, `openSettingsURLString`. The app is always active. |
| `UIPasteboard.general` | Text, URLs and pictures. Empty when a run starts. |
| Haptic generators | Recorded. |
| `SecItemAdd`, `SecItemCopyMatching`, `SecItemUpdate`, `SecItemDelete` | Generic and internet passwords, kept in memory. The keychain is empty when a run starts, and keys and certificates return `errSecUnimplemented`. |
| `CALayer`, `CAGradientLayer`, `CAShapeLayer` | Colors, corners, borders, shadows, masks, paths, a `CGImage` as `contents`, and the part of `transform` that stays in the plane of the screen. Gradients run along a line. `draw(in:)`, `layoutSublayers()` and delegates are never called. |
| `CABasicAnimation`, `CAKeyframeAnimation` and the others | They take their time and tell their delegate, but the layer shows its own values at once and doesn't move. |
| `CATransaction` | Its completion block runs when the animations added in it are over. |
| `CADisplayLink` | A timer calls it up to 60 times a second. [Checks](README.md#check-a-delayed-update) of such an app keep real time. |
| `UIView.transform`, `transform3D` | Scale, rotation and offset, also in `UIView.animate`. |
| `UIView.draw(_:)`, `hitTest`, `traitCollectionDidChange` | An app can override them, but the host never calls them, so a view that draws itself stays empty. |
| `UIEdgeInsets`, `UITraitCollection`, `UIBackgroundFetchResult` | Values only. |
| `UIView.animate`, `UIView.transition` | They run the changes in `withAnimation`. The completion comes after the duration. A constraint changed before the call jumps. |
| `UIInterfaceOrientationMask`, `requestGeometryUpdate` | The phone stays upright. Asking for another way calls the error handler. |
| `UIAlertController`, `UIAlertAction` | An app can make them, but `present` stops the app with a message. |
| `modalPresentationStyle`, `modalTransitionStyle`, `isModalInPresentation`, `popoverPresentationController`, `sheetPresentationController`, `presentationController` | A controller keeps them, but `present` stops the app with a message. |
| `size(withAttributes:)`, `draw(at:withAttributes:)`, `boundingRect(with:)` on `String`, `NSString` and `NSAttributedString` | Fonts, colors, kerning, lines through or under the text, alignment and line spacing. The widths are those the host measures for its own texts. The drawing uses a font of the computer, stretched to that width. Other paragraph settings do nothing. |
| `CAEmitterLayer`, `CAEmitterCell` | They keep what an app puts in, but no particles are shown. `import QuartzCore` gives the layers and `CACurrentMediaTime()`. |
| `additionalSafeAreaInsets` | A controller keeps them, but they move nothing. |
| `preferredStatusBarStyle`, `prefersStatusBarHidden` | An app can override them. The host draws no status bar. |
| `NSDataAsset` | Never found, because the host doesn't pack data sets. |

`UIApplication.shared.open` accepts web pages and the app's own settings, as a phone without other apps would. Another scheme gives `false`. Its completion handler arrives on the main queue, so [wait for it](README.md#check-a-delayed-update) with `eventually`. The app stays in front when Apple's would go to the background.

## Gesture recognizers

`UITapGestureRecognizer` and `UILongPressGestureRecognizer` with one finger work on a view like SwiftUI's own gestures. `location(in:)` gives the middle of the view, because the host doesn't know where the finger is.

Pans, pinches, rotations, swipes, hovering, gestures with more fingers, and an app's own recognizer compile, but no gesture reaches them. The command says so under `Not real:`. `touchesBegan`, `pressesBegan` and the like are never called, on views and controllers either. A recognizer added to a window hears nothing either.

## Draw a picture

`UIGraphicsImageRenderer`, `UIGraphicsBeginImageContextWithOptions` and `CGContext` keep what an app draws as an SVG picture. `Image(uiImage:)` and other drawings can show it. Paths, colors, line styles, clipping, masks, gradients, shadows, pictures, layers and blend modes work, including `sourceIn` for a tint. The screen's scale is 3.

**There are no pixels.** The command says so under `Not real:` when an app needs them:

- `pngData()` and `jpegData()` give the bytes of the SVG. `UIImage(data:)` reads them again, but no other program sees a PNG or JPEG in them.
- `CGContext.data` is nil, and a buffer given to `CGContext(data:)` stays as it was.
- `preparingThumbnail(of:)` gives an SVG too. As on iOS, the picture keeps its proportions, and its longer side becomes as long as the longer side asked for.
- `CALayer.render(in:)` and `drawHierarchy` leave the picture without the view, because the host draws views after the app has run.
- A symbol is left out. The blend modes `sourceOut`, `destinationAtop`, `xor` and `plusDarker` draw as `normal`.

`ImageRenderer` makes a picture of a SwiftUI view. It needs no `import UIKit`, and has `cgImage`, `uiImage`, `render`, `scale`, `proposedSize` and `isOpaque`. The picture holds the view's layout, which the host draws where the picture shows, so it looks like the same view on the screen. As with drawings, nothing can read its pixels. The view in it has state of its own. It is light even in a dark app, unless it sets its own `colorScheme`. Its `onAppear` and `task` run once, after the action that made the picture. All this is as recorded on iOS, and so are most sizes. A color above a text is 37 points high here and 39 there. The web engine can't draw these pictures yet.

There is no drawing of text into a picture, no `CGLayer`, no PDF and no pattern colors. The pixels are not compared with a recording from iOS.

## Start from an app delegate

Older SwiftUI apps have a class with `@UIApplicationMain` or `@main` and often a `SceneDelegate`. Give the command their files or their Xcode project as usual. The delegates run in the order that iOS 27.2 gave:

1. The app delegate's `init`, `willFinishLaunching` and `didFinishLaunching`.
2. `configurationForConnecting`, then the scene delegate's `init`, `willConnectTo` and `sceneWillEnterForeground`.
3. The first screen, with its `onAppear`.
4. `sceneDidBecomeActive`, then the notifications such as `UIApplication.didBecomeActiveNotification`. Without a scene delegate, `applicationDidBecomeActive` runs instead.

The host shows the root of the key window, which must be a `UIHostingController`. Another view controller, a window that is never made visible, or a storyboard stops the app with a message. The scene delegate is the class in the configuration, else the one in Info.plist, else the class named `SceneDelegate`.

In an app with `@UIApplicationDelegateAdaptor`, `UIApplication.shared.delegate` is SwiftUI's own object and not the app's, as on Apple. Read the property instead.

`sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)` and `endEditing(true)` on a window take the focus from the text field. They return `false` if none had it.

**The compiler reads a changed copy of some files.** Swift on Linux has no Objective-C runtime, so `@UIApplicationMain` becomes `@main`, `@objc` is left out and `#selector` becomes a reference to the method. Your files stay as they are, and errors name their lines.

`#selector(save)`, `#selector(self.save)` and `#selector(Model.save(_:))` work in `NotificationCenter.addObserver`, `Timer`, `addTarget` and `sendAction` with a target. An observer that is gone hears nothing more. These differ from Apple:

- `Selector("save")` and `NSSelectorFromString` know no method. Using one stops the app with a message.
- Two `#selector` of the same method aren't equal. `removeTarget` needs the one that was added, or `nil`.
- `#selector(getter: name)` does not compile, nor does `#selector` in the initial value of a property that isn't `lazy`.

`UIKeyCommand`, `UICommand`, `UIMenu` and `buildMenu(with:)` compile but do nothing: the host has no hardware keyboard and no menu bar, so it never calls `buildMenu`, reads `keyCommands` or shows a `UIMenu`.

- The app stays in front, so `applicationDidEnterBackground` and the like never run.
- A view with `@State` that is made outside a body works before the first screen only. Later, for example when a tap sets a new `rootViewController`, it stops the app with a message.
- `present` and `dismiss` on a view controller stop the app with a message. So does `presentedViewController` while SwiftUI shows a sheet or dialog.
- An app that starts through SwiftUI has one window, which is in `UIApplication.shared.windows` and its scene's `windows` and is the `keyWindow`. Setting its `overrideUserInterfaceStyle` switches the screen to light or dark. Its `rootViewController` is `nil`, where Apple has a hosting controller.
- `tintColor` and `backgroundColor` on a window or controller are accepted and listed as ignored.

## Appearance settings

`appearance()` works on `UINavigationBar`, `UITabBar`, `UITableView`, `UITableViewCell`, `UISwitch` and `UITextField`. As recorded on iOS 27.2, these settings change SwiftUI's bars:

| Setting | What it changes |
| --- | --- |
| `UINavigationBar` `scrollEdgeAppearance`: its `backgroundColor`, or white after `configureWithOpaqueBackground()` | The bar, the room of a large title and the area above it. The large title itself is hidden behind it. |
| `UINavigationBar` `backgroundColor` | The same |
| `UINavigationBar` `isTranslucent = false` | A white bar, with the large title on it |
| `UINavigationBar` title attributes, its own and those of an appearance object | Color and system font of small and large titles |
| `UITabBar` `backgroundColor` | A strip behind the tab bar |
| `UITabBar` `stackedLayoutAppearance.selected.iconColor` | The chosen tab |

Everything else is accepted and printed as `Ignored:`, with a note where iOS ignores it in SwiftUI too, such as `tintColor` and every setting of `UITableView`. That a color hides the large title is [how iOS has worked since version 26](https://dev.classmethod.jp/en/articles/ios26-navigationstack-large-title-hidden-bug/), and a check prints it. Small titles stay visible.

Differences from Apple:

- The background of `standardAppearance` alone shows on an iPhone once content is scrolled under the bar. The host never shows it.
- `barTintColor` shows on an iPhone once content is scrolled under a bar with `isTranslucent = false`. The host never shows it.
- A setting changes the bars from their next build on. On an iPhone it reaches only bars made later.
- `UICollectionView.appearance()` does not exist.

## Differences from Apple

- `UIColor(someColor)` can differ by 0.002 per channel, because the host keeps a SwiftUI `Color` in 8 bits per channel.
- `getWhite` on a color that is not gray stops the app. Apple gives a gray, but we have not recorded which.
- A `CGRect`, `CGSize` or `CGPoint` prints in the longer form of Foundation on Linux.
- `UIImage(systemName:)` never gives nil, because the host can't tell which symbols exist. Asking for its `size` stops the app.
- `jpegData(compressionQuality:)` gives a JPEG's original bytes, whatever the quality, and `pngData()` a PNG's. Converting between the two stops the app.
- `UIImage(data:)` for GIF, WebP, HEIC, BMP or TIFF stops the app.
- In a SwiftUI app without a delegate, the host never posts notifications such as `UIApplication.didBecomeActiveNotification`.
- A picture that the app draws [has no pixels](#draw-a-picture).

The colors, font names and measurements, notification names and pasteboard results are the ones that [iOS 27.2 gave](https://github.com/tobygodat/swiftui-reference). Run `python3 tests/test_vphone_dswift_uikit.py -v`, `python3 tests/test_vphone_dswift_uikit_views.py -v`, `python3 tests/test_vphone_dswift_uikit_appearance.py -v` and `python3 tests/test_vphone_dswift_uikit_start.py -v` to check this page.
