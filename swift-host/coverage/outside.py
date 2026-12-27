"""What the sampled apps need besides SwiftUI, and which additions let the most apps through."""

import json
from collections import Counter
from pathlib import Path

HERE = Path(__file__).resolve().parent
PACKAGES = json.loads((HERE / "packages.json").read_text())
# Build inputs an app can't work without. Missing strings fall back to their keys, so they are counted but don't block.
BLOCKING = {
    "asset catalog with images or colors", "Core Data model", "bundled data files", "bundled fonts", "bundled media",
    "Metal shaders", "Core ML model", "storyboard or xib", "intent definition", "Objective-C or C sources",
}


def modules_of_packages(project):
    """Imports that come from packages, pods or the app's own modules rather than from Apple."""
    return {name for name in project["outside"].get("import", []) if name not in APPLE}


def needs(project):
    """Everything outside SwiftUI that has to exist on Linux for this app, as names to rank."""
    found = {name for name in project["outside"].get("import", []) if name in APPLE}
    if project["outside"].get("uikit"):
        found.add("UIKit")
    found |= set(project["bridges"])
    if project["outside"].get("network"):
        found.add("FoundationNetworking import")
    for name in [*project.get("packages", []), *(PODS.get(pod, f"pod:{pod}") for pod in project.get("pods", []))]:
        found.add("package " + ALIASES.get(name, name))
    if project.get("local packages") or modules_of_packages(project) and not project.get("packages") and not project.get("pods"):
        found.add("the app's own modules")
    found |= {f"build: {name}" for name in project.get("build", []) if name in BLOCKING}
    if "assets" in project["outside"] and "Bundle.main" in project["outside"]["assets"]:
        found.add("Bundle.main lookups")
    return found


def order(waiting, limit=50):
    """Greedy: each round adds the need whose apps have the least left to do, summing 1 / remaining needs per app."""
    chosen = []
    while len(chosen) < limit:
        weight, spread = Counter(), Counter()
        for units in waiting:
            left = units.difference(chosen)
            for unit in left:
                weight[unit] += 1 / len(left)
                spread[unit] += 1
        if not weight:
            break
        chosen.append(max(weight, key=lambda unit: (round(weight[unit], 9), spread[unit], unit)))
    return chosen


def done(waiting, added):
    added = set(added)
    return sum(units <= added for units in waiting)


def report(groups, blockers):
    """groups: name -> projects. blockers: project -> missing SwiftUI APIs."""
    result = {"groups": {}, "frameworks": {}, "packages": [], "build": {}}
    everyone = groups["all"]
    for name, projects in groups.items():
        sides = Counter()
        for project in projects:
            gaps, other = bool(blockers(project)), bool(needs(project))
            sides["both" if gaps and other else "only SwiftUI" if gaps else "only outside SwiftUI" if other else "neither"] += 1
        result["groups"][name] = dict(sides)
    apple = Counter(need for p in everyone for need in needs(p) if need in APPLE)
    held = Counter(need for p in groups["held out"] for need in needs(p) if need in APPLE)
    for name, count in sorted(apple.items(), key=lambda item: (-item[1], item[0])):
        uses, spread = Counter(), Counter()
        for project in everyone:
            for api, times in {**project["frameworks"].get(name.lower(), {}), **project["bridges"].get(name, {})}.items():
                uses[api] += times
                spread[api] += 1
        result["frameworks"][name] = {"apps": count, "held out": held[name],
                                      "top": [[api, n, uses[api]] for api, n in spread.most_common(12)]}
    linked = Counter(n.removeprefix("package ") for p in everyone for n in needs(p) if n.startswith("package "))
    linked_held = Counter(n.removeprefix("package ") for p in groups["held out"] for n in needs(p) if n.startswith("package "))
    for name, count in sorted(linked.items(), key=lambda item: (-item[1], item[0])):
        facts = PACKAGES.get(name.lower(), {})
        result["packages"].append({"package": name, "apps": count, "held out": linked_held[name],
                                   "license": facts.get("license", "?"), "kind": facts.get("kind", "?")})
    build = Counter(item for p in everyone for item in p.get("build", []))
    build_held = Counter(item for p in groups["held out"] for item in p.get("build", []))
    bundled = {"package " + name for name, facts in PACKAGES.items() if facts.get("resources")}
    build["package resources"] = sum(bool(bundled & needs(p)) for p in everyone)
    build_held["package resources"] = sum(bool(bundled & needs(p)) for p in groups["held out"])
    result["build"] = {name: [count, build_held[name]] for name, count in build.most_common()}
    ranking, others = [needs(p) for p in groups["ranking"]], [needs(p) for p in groups["held out"]]
    result["order"] = [
        {"add": unit, "apps": sum(unit in needs for needs in ranking), "ranking free of these": done(ranking, chosen),
         "held out free of these": done(others, chosen)}
        for chosen, unit in ((picks[: i + 1], unit) for picks in [order(ranking)] for i, unit in enumerate(picks))
    ]
    whole = [needs(p) | {f"SwiftUI {api}" for api in blockers(p)} for p in groups["ranking"]]
    whole_held = [needs(p) | {f"SwiftUI {api}" for api in blockers(p)} for p in groups["held out"]]
    picks = order(whole, 100)
    result["together"] = [
        {"add": unit, "ranking complete": done(whole, picks[: i + 1]), "held out complete": done(whole_held, picks[: i + 1])}
        for i, unit in enumerate(picks)
    ]
    return result


def show(result):
    print("\nWhat blocks each app:")
    for name, sides in result["groups"].items():
        print(f"  {name:10}" + ", ".join(f"{count} {side}" for side, count in sorted(sides.items(), key=lambda i: -i[1])))
    total = sum(result["groups"]["all"].values())
    print("\nApple frameworks (apps, held out):")
    for name, facts in list(result["frameworks"].items())[:25]:
        top = ", ".join(api for api, *_ in facts["top"][:6])
        print(f"  {name:26}{facts['apps']:>4} {100 * facts['apps'] / total:>3.0f}%{facts['held out']:>4}   {top}")
    print("\nPackages in more than one app:")
    for row in result["packages"]:
        if row["apps"] > 1:
            print(f"  {row['package']:36}{row['apps']:>4}{row['held out']:>4}   {row['license']}, {row['kind']}")
    print("\nBuild inputs (apps, held out):")
    for name, (count, held) in result["build"].items():
        print(f"  {name:36}{count:>4}{held:>4}")
    print("\nAdd next outside SwiftUI (apps needing it; apps with nothing left outside SwiftUI: ranking, held out):")
    for place, row in enumerate(result["order"][:25], 1):
        print(f"{place:>3}. {row['add']:42}{row['apps']:>4}{row['ranking free of these']:>5}{row['held out free of these']:>4}")


PODS = {
    "lottie-ios": "airbnb/lottie-ios", "Charts": "chartsorg/charts", "Alamofire": "alamofire/alamofire",
    "Kingfisher": "onevcat/kingfisher", "SDWebImageSwiftUI": "sdwebimage/sdwebimageswiftui",
    "SwiftyBeaver": "swiftybeaver/swiftybeaver", "Mocker": "wetransfer/mocker",
    **dict.fromkeys(("Firebase", "FirebaseAuth", "FirebaseFirestore", "FirebaseFirestoreSwift", "FirebaseStorage"),
                    "firebase/firebase-ios-sdk"),
}
ALIASES = {"realm/realm-cocoa": "realm/realm-swift"}
APPLE = set("""
ARKit AVFAudio AVFoundation AVKit Accelerate AccessorySetupKit ActivityKit AppIntents AudioToolbox AuthenticationServices
BackgroundTasks CFNetwork CallKit Charts CloudKit Combine CommonCrypto Compression Contacts CoreAudio CoreBluetooth CoreData 
CoreGraphics CoreHaptics CoreImage CoreLocation CoreLocationUI CoreML CoreMedia CoreMotion CoreSpotlight
CoreTelephony CoreText CoreTransferable CoreVideo CryptoKit Darwin DeviceCheck EventKit EventKitUI ExternalAccessory FoundationModels
GameController GameKit HealthKit ImageIO Intents IntentsUI JavaScriptCore LinkPresentation LocalAuthentication MachO MapKit
MediaPlayer MessageUI Metal MetalKit MetricKit MobileCoreServices MultipeerConnectivity NaturalLanguage Network NetworkExtension
ObjectiveC OSLog PDFKit PassKit PencilKit Photos PhotosUI PushKit QuartzCore QuickLook RealityKit SafariServices SceneKit
ScreenCaptureKit Security Social Speech SpriteKit StoreKit SwiftData SystemConfiguration TipKit Translation UIKit
UniformTypeIdentifiers UserNotifications VideoToolbox Vision VisionKit WatchConnectivity WeatherKit WebKit WidgetKit os simd
""".split())
