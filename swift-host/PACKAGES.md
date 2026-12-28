# Swift packages on the default host

An app in an `.xcodeproj` may import third-party Swift packages. The host builds them from their own source:

```sh
./vphone swift Weather.xcodeproj --checks checks.json
```

It reads Swift package references, `Package.resolved`, a `Podfile` and a `Cartfile`, and uses the version that the project records.

Without a recorded version, it chooses the newest one the project allows, as Xcode does. It takes a prerelease only if the project's rule names one. It prints the choice once and keeps it in its own cache (`~/.cache/vphone-swift-packages`), not in your project, so later runs use the same commit and need no network. To choose again, add `--update-packages`. A `Package.resolved` always comes first.

Each package is fetched once at a full commit, over https, and must have a permissive license. Reading a `Package.swift` means running it, so that needs Docker and happens without a network. The web engine uses the same [fetcher](fetch.py).

A package in the project's own files is used from where it is, also if the project or another local package names it by a path beside its folder. Only what the app imports is fetched and built. An app that imports no package builds as before.

| Package | What to expect |
| --- | --- |
| Alamofire | 5.4.4 and later build unchanged. An older 5.x is replaced by 5.4.4, and the run says so. 4.x is refused. Its Combine publishers are not there, because Alamofire leaves them out on Linux. |
| Kingfisher | 5.13 to 8.11, with [changes](adapted.py). It loads, caches, resizes, crops and shows PNG and JPEG pictures, and draws round corners and borders. Blur, tint and color controls print "Not real" and leave the picture as it was. Animated pictures are refused, and pictures from videos and the photo library are left out. |
| Nuke, NukeUI | With [changes](adapted.py). The Core Image filters are left out, so an app that calls them doesn't compile. A blur prints "Not real" and leaves the picture as it was. The disk cache keeps its data uncompressed. |
| SDWebImageSwiftUI | Not the package, which is Objective-C underneath, but [this host's own `WebImage`](RESOURCES.md#answer-requests-from-a-file) under its name. `import SDWebImage` is refused. |
| Lottie | Not the package, but some of its names, also for a package that needs it, such as LottieUI. An animation keeps its room and draws nothing. |
| FancyScrollView, Request, SnapKit | With [changes](adapted.py), because the host has no `TupleView`, no `UINavigationController` behind a stack and no Objective-C runtime. The host follows only constraints for fixed sizes and to the same edge of the superview. |
| Reachability | Always reports Wi-Fi, and never a change. |
| ZIPFoundation, Gzip, GRDB | zlib and SQLite are the real libraries of the computer. |
| Other packages | Built as they are, with their C targets and resources. `#if os(iOS)` is true in a target that never mentions Linux, and false in one that does. The same goes for settings that a `Package.swift` gives for iOS or Linux only. C code always takes its side for Linux. C++ and Objective-C are refused, except Objective-C files that have nothing in them without Apple's headers. A package written for Swift 6 that fails is compiled once more as Swift 5, because the host lacks some of the annotations that Swift 6 checks. Most that use UIKit drawing, Core Image or Metal stop with the first error. |

A package finds its own files, strings, colors and pictures in `Bundle.module`. Its fonts don't show, Xcode's generated names for its assets don't compile, and a Core Data model in a package is refused.

An app project's own frameworks are built the same way, with their resources and Core Data models. Classes that Xcode would generate from such a model are not made for the framework.

Requests get their answers from [`--responses`](RESOURCES.md#answer-requests-from-a-file).

A package's macros are compiled once and then run inside the compiler, with the rights of the build, which are those the app runs with too. Only macros that the app's packages need are built, and the output names them. They use the SwiftSyntax of the toolchain, whatever version the package asks for, so a macro may stop with an error if it needs a much older or newer one.

A package that watches a key of `UserDefaults` hears of a change when the action that made it has ended, not at once, and `UserDefaults.didChangeNotification` is never sent.

A package that names what a `ForEach`, `NavigationLink` or `NavigationStack` is made of, as ComposableArchitecture does, gets generic forms of them. UIKitNavigation is built empty, and the output says so.

A target that stands for a C library of the system works for zlib and SQLite only.

These stop with a message: binary packages, other system libraries, and C++ and Objective-C sources. Apps with packages can't be packed with `--pack` yet, and plain Swift files can't name packages.
