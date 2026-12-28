# Apps that import other Apple frameworks

Some frameworks only do their work on a phone. The default host has small stand-ins for them, so that an app that imports one compiles and runs. An app that imports none builds as before.

A check that reaches one prints `Not real:` with the call and what the app got instead, and the report lists it under `reached`.

| Framework | What the app gets |
| --- | --- |
| `CoreLocation` | **Location is refused**, as if the person tapped Don't Allow. The status goes from not determined to denied when the app asks, and requests fail with `CLError.denied`. Coordinates, distances and regions are real. `CLGeocoder` fails with `CLError.network`. |
| `CoreLocationUI` | `LocationButton` with its title. A tap runs the action. |
| `MapKit` | A placeholder with the place in the middle and the app's markers and annotations in a column. You can read and tap them. They are not where the map would show them, and lines, areas and controls are not drawn. `["did", "maps", name]` checks `MKMapItem.openInMaps`. |
| `os`, `OSLog` | Messages and signposts go nowhere. iOS doesn't show them to the app either, so there is no `Not real:` line. |
| `WebKit` | `WKWebView` is a placeholder that names the page. A page on the network fails with `URLError.notConnectedToInternet`, after the app's navigation delegate has allowed it. HTML that the app gives it finishes loading but is not drawn. No JavaScript runs. |
| `AVFoundation` | **There is no sound, camera or microphone.** `AVAudioPlayer` and `AVSpeechSynthesizer` end a moment after they start and tell their delegate. `AVPlayer` never becomes ready and its time stands still. Permission for the camera and microphone is refused. Recording, capture sessions, audio engines and layers are missing. |
| `AudioToolbox` | System sounds and vibration do nothing. |
| `UserNotifications` | **Permission is refused.** Scheduled requests are kept, so that the app can list and remove them, and never shown. The delegate is never called. |
| `SafariServices` | A placeholder that names the page. See [UIKit in SwiftUI apps](UIKIT.md). |

**Answers from these frameworks come a moment later**, as on iOS. A plain check step doesn't wait for them, so read them with `eventually`:

```json
[["tap", "Find me"], ["eventually", "Location is off", "2000"]]
```

`CLLocation.distance(from:)` measures along a sphere. The result can differ from Apple's by up to about half a percent.
