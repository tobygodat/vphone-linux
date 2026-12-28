# Swift packages on the default host

An app in an `.xcodeproj` may import third-party Swift packages. The host builds them from their own source:

```sh
./vphone swift Weather.xcodeproj --checks checks.json
```

It reads Swift package references, `Package.resolved`, a `Podfile` and a `Cartfile`, and uses the version that the project records.

Without a recorded version, it chooses the newest one the project allows, as Xcode does. It takes a prerelease only if the project's rule names one. It prints the choice once and keeps it in its own cache (`~/.cache/vphone-swift-packages`), not in your project, so later runs use the same commit and need no network. To choose again, add `--update-packages`. A `Package.resolved` always comes first.

Each package is fetched once at a full commit, over https, and must have a permissive license. Reading a `Package.swift` means running it, so that needs Docker and happens without a network. The web engine uses the same [fetcher](fetch.py).

Only what the app imports is fetched and built. An app that imports no package builds as before.

| Package | What to expect |
| --- | --- |
| Alamofire | 5.4.4 and later build unchanged. An older 5.x is replaced by 5.4.4, and the run says so. 4.x is refused. Its Combine publishers are not there, because Alamofire leaves them out on Linux. |
| Kingfisher | 5.13 to 8.11, with [changes](adapted.py). It loads, caches, resizes, crops and shows PNG and JPEG pictures, and draws round corners and borders. Blur, tint and color controls print "Not real" and leave the picture as it was. Animated pictures are refused, and pictures from videos and the photo library are left out. |
| SDWebImageSwiftUI | Not the package, which is Objective-C underneath, but this host's own `WebImage` under its name: `resizable`, `renderingMode`, `placeholder`, `indicator(.activity)`, `onSuccess` and `onFailure`. A picture is requested once, then comes from a cache that starts empty at each launch. `import SDWebImage` is refused. |
| Reachability | Always reports Wi-Fi, and never a change. |
| Other packages | Built as they are. Most that use UIKit drawing, Core Image or Metal stop with the first error. |

Requests get their answers from [`--responses`](RESOURCES.md#answer-requests-from-a-file).

These stop with a message: binary packages, macros, C and Objective-C sources, and packages with resources. Apps with packages can't be packed with `--pack` yet, and plain Swift files can't name packages.
