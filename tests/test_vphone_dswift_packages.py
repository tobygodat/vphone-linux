"""Swift packages on the default host: which version is built, what is refused, and an app that uses one."""

import contextlib
import io
import json
import os
import shutil
import socket
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(ROOT / "swift-host"), str(ROOT / "tools")]
import fetch  # noqa: E402
import thirdparty  # noqa: E402
import vphone_swift  # noqa: E402
import xcode_sources  # noqa: E402

APP = """import SwiftUI
import Greetings

@main struct Hello: App {
    @State private var count = 0
    var body: some Scene {
        WindowGroup {
            Button(Greeting(count: count).text) { count += 1 }
        }
    }
}
"""
PROJECT = """{ objects = {
  project = { isa = PBXProject; mainGroup = main; targets = (app); buildConfigurationList = configs; packageReferences = (af); };
  af = { isa = XCRemoteSwiftPackageReference; repositoryURL = "https://github.com/Alamofire/Alamofire.git"; requirement = { kind = upToNextMajorVersion; minimumVersion = 5.4.0; }; };
  main = { isa = PBXGroup; children = (entry, pods); sourceTree = "<group>"; };
  pods = { isa = PBXFileReference; path = "Pods-Hello.release.xcconfig"; sourceTree = "<group>"; };
  entry = { isa = PBXFileReference; path = Hello.swift; lastKnownFileType = sourcecode.swift; sourceTree = "<group>"; };
  b = { isa = PBXBuildFile; fileRef = entry; };
  framework = { isa = PBXFileReference; path = Pods_Hello.framework; sourceTree = BUILT_PRODUCTS_DIR; };
  linked = { isa = PBXBuildFile; fileRef = framework; };
  product = { isa = XCSwiftPackageProductDependency; package = af; productName = Alamofire; };
  linkedproduct = { isa = PBXBuildFile; productRef = product; };
  app = { isa = PBXNativeTarget; name = Hello; productType = "com.apple.product-type.application"; buildConfigurationList = configs;
          buildPhases = (check, sources, frameworks); packageProductDependencies = (product); };
  check = { isa = PBXShellScriptBuildPhase; name = "[CP] Check Pods Manifest.lock"; shellScript = "exit 1"; };
  sources = { isa = PBXSourcesBuildPhase; files = (b); };
  frameworks = { isa = PBXFrameworksBuildPhase; files = (linked, linkedproduct); };
  configs = { isa = XCConfigurationList; buildConfigurations = (release); };
  release = { isa = XCBuildConfiguration; name = Release; baseConfigurationReference = pods; buildSettings = { SWIFT_VERSION = 5.0; }; };
}; rootObject = project; }
"""


def wanted(**given):
    return {"remote": [], "local": [], "pods": [], "pins": {}, "problems": {}, **given}


def remote(**requirement):
    return {"url": "https://github.com/Alamofire/Alamofire", "requirement": requirement}


class PackageTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.work = Path(tmp.name)
        self.source = self.work / "Hello.swift"
        self.source.write_text(APP)

    def package(self, resources=(), **files):
        """A plan for a package with two targets, as prepare() would leave it."""
        folder = self.work / "greetings"
        for name, text in {"Sources/Greetings/One/Text.swift": "import Words\npublic struct Greeting {\n    let count: Int\n"
                           "    public init(count: Int) { self.count = count }\n    public var text: String { word(count) }\n}\n",
                           "Sources/Greetings/Two/Text.swift": "func unused() {}\n",
                           "Sources/Words/Words.swift": '#if SWIFT_PACKAGE\npublic func word(_ n: Int) -> String { "Hello \\(n)" }\n#endif\n',
                           **files}.items():
            (folder / name).parent.mkdir(parents=True, exist_ok=True)
            (folder / name).write_text(text)
        manifest = {"name": "greetings", "toolsVersion": {"_version": "5.5.0"}, "dependencies": [],
                    "products": [{"name": "Greetings", "targets": ["Greetings"]}],
                    "targets": [{"name": "Greetings", "type": "regular", "dependencies": [{"byName": ["Words", None]}]},
                                {"name": "Words", "type": "regular", "resources": list(resources)}, {"name": "Tests", "type": "test"}]}
        plan = self.work / "plan.json"
        plan.write_text(json.dumps({"modules": ["Greetings"], "problems": {}, "notes": [], "packages": {"greetings": [str(folder), manifest]}}))
        return plan

    def run_app(self, plan, name, *options, steps=(["expect", "Hello 0"], ["tap", "Hello 0"], ["expect", "Hello 1"])):
        checks = self.work / "checks.json"
        checks.write_text(json.dumps({"count": steps}))
        result = subprocess.run([ROOT / "swift-host/run", self.source, "--checks", checks, "--packages", plan, *options, "--output", self.work / name],
                                capture_output=True, text=True, check=False)
        return json.loads(result.stdout)

    def test_an_old_alamofire_is_replaced_and_said(self):
        least, commit = thirdparty.LINUX["alamofire"]
        for given, recorded in ((wanted(remote=[remote(kind="upToNextMinorVersion", minimumVersion="5.0.0")]), {}),
                                (wanted(pods=[("Alamofire", "5.1", "5.2")]), {}),
                                (wanted(remote=[remote(minimumVersion="5.0.0")], pins={remote()["url"].lower(): "a" * 40}),
                                 {remote()["url"].lower(): "5.4.3"})):
            with self.subTest(given):
                chosen, notes = thirdparty.newer(given, recorded)
                item = chosen["remote"][0]
                self.assertEqual(chosen["pins"].get(item["url"].lower()) or item["requirement"].get("revision"), commit)
                self.assertRegex(notes[0], rf"^Alamofire {least} in place of 5\.")
        kept = wanted(remote=[remote(minimumVersion="5.0.0")], pods=[("Other", "0.1", "0.1"), ("Alamofire", "5.1", "6")])
        self.assertEqual(thirdparty.newer(kept, {}), (kept, []))
        chosen, notes = thirdparty.newer(wanted(pods=[("Alamofire", "4.9.0", "4.9.0")]), {})
        self.assertEqual((chosen["pods"], chosen["remote"], notes), ([], [], []))
        self.assertIn("4.9.0 does not compile on Linux", chosen["problems"]["Alamofire"])

    def test_the_newest_allowed_version_is_chosen_once(self):
        tags = {f"refs/tags/{tag}": f"{number:040x}" for number, tag in enumerate(
            ["1.9.0", "v1.10.0", "1.11.0-beta.2", "1.11.0-beta.10", "2.0.0", "2.1.0", "nightly"], 1)}
        listing = mock.Mock(returncode=0, stdout="".join(f"{commit}\t{ref}\n" for ref, commit in {**tags, "refs/heads/main": "f" * 40}.items()))
        url, major = "https://example.com/Kit", {"kind": "upToNextMajorVersion", "minimumVersion": "1.2.0"}

        def choose(requirement, record=None):
            commit = fetch.revision(url, requirement, record)
            return next((ref.removeprefix("refs/tags/") for ref, known in tags.items() if known == commit), commit)

        with mock.patch.object(fetch, "git", return_value=listing) as git:
            for requirement, expected in (
                (major, "v1.10.0"), ({"kind": "upToNextMinorVersion", "minimumVersion": "1.9.0"}, "1.9.0"),
                ({"kind": "upToNextMajorVersion", "minimumVersion": "1.11.0-beta.1"}, "1.11.0-beta.10"),
                ({"kind": "versionRange", "minimumVersion": "1.0.0", "maximumVersion": "2.1.0"}, "2.0.0"),
                (fetch.between("1.0"), "2.1.0"), ({"range": [{"lowerBound": "1.0.0", "upperBound": "2.0.0"}]}, "v1.10.0"),
                ({"kind": "exactVersion", "version": "1.10.0"}, "v1.10.0"), ({"exact": ["2.0.0"]}, "2.0.0"),
                ({"kind": "branch", "branch": "main"}, "f" * 40), ({"kind": "upToNextMajorVersion", "minimumVersion": "3.0.0"}, None),
            ):
                with self.subTest(requirement):
                    self.assertEqual(choose(requirement), expected)
            cache, said = self.work / "cache", io.StringIO()
            with contextlib.redirect_stderr(said):
                choose(major, fetch.Record(cache, "/apps/one"))
                choose({"kind": "exactVersion", "version": "2.0.0"}, fetch.Record(cache, "/apps/two"))
            self.assertRegex(said.getvalue(), r"\APackage: Kit 1\.10\.0 is the newest from 1\.2\.0 up to 2, 0{12}\. Later runs keep it\..*\n\Z")
            tags["refs/tags/1.12.0"] = "e" * 40
            listing.stdout += f"{'e' * 40}\trefs/tags/1.12.0\n"
            git.reset_mock()
            with contextlib.redirect_stderr(io.StringIO()):
                self.assertEqual(choose(major, fetch.Record(cache, "/apps/one")), "v1.10.0")
                git.assert_not_called()
                self.assertEqual(choose(major, fetch.Record(cache, "/apps/three")), "1.12.0")
                fetch.Record(cache, "/apps/one").forget()
                self.assertEqual(choose(major, fetch.Record(cache, "/apps/one")), "1.12.0")

    def test_local_packages_are_where_the_project_says(self):
        """Some stand beside the project's folder or in Vendor, where the search for a Package.swift doesn't look, and name others by their path."""
        needs = {"Kit": ["Vendor/Runtime", "Missing"], "Vendor/Runtime": ["Kit"], "App/Vendor/Clock": [], "App/Own": []}
        for name in needs:
            (self.work / name).mkdir(parents=True)
            (self.work / name / "Package.swift").write_text(f"// {name}")

        def manifest(folder, saved, container):
            name = str(folder.relative_to(self.work))
            return {"name": name, "dependencies": [{"fileSystem": [{"identity": other.lower(), "path": os.path.normpath(os.path.join(
                "/tmp/package", os.path.relpath(other, name)))}]} for other in needs[name]]}

        found = fetch.named(self.work / "App", [{"relativePath": "../Kit"}, {"relativePath": "Vendor/Clock"}, {"relativePath": "Own"}, {"relativePath": "../Gone"}])
        with mock.patch.object(fetch, "manifest", manifest):
            packages, problems = fetch.resolve(found, self.work / "cache", None)
        self.assertEqual({str(folder.relative_to(self.work)) for folder, _ in packages.values()}, set(needs))
        self.assertEqual(problems, {})

    def test_an_app_without_packages_fetches_nothing(self):
        (self.work / "Podfile").write_text("pod 'Alamofire', '~> 5.1'\n")
        self.source.write_text("import SwiftUI\nimport MapKit\n")
        with mock.patch.object(thirdparty, "resolve", side_effect=AssertionError("fetched")):
            self.assertIsNone(thirdparty.prepare(self.work, [], [self.source], self.work, None))

    def test_a_package_that_cannot_be_used_says_why(self):
        self.source.write_text("import Alamofire\n")
        (self.work / "Podfile").write_text("pod 'Alamofire', '4.9.0'\n")
        with self.assertRaisesRegex(ValueError, "package Alamofire 4.9.0 does not compile on Linux"):
            thirdparty.prepare(self.work, [], [self.source], self.work / "cache", None)

    def test_a_license_in_the_readme_counts_only_in_full(self):
        grant = "Permission is hereby granted, free of\ncharge, to any person"
        for files, good in (({"LICENSE": grant}, True), ({"README.md": f"# Kit\n{grant}"}, True), ({"README.md": "MIT, Apache License"}, False),
                            ({"README.md": grant, "LICENSE": "All rights reserved"}, False), ({}, False)):
            with self.subTest(files), tempfile.TemporaryDirectory() as tmp:
                for name, text in files.items():
                    Path(tmp, name).write_text(text)
                with contextlib.nullcontext() if good else self.assertRaisesRegex(fetch.Unusable, "no permissive license"):
                    fetch.check_license(Path(tmp))

    def test_the_project_reader_accepts_packages_and_cocoapods(self):
        bundle = self.work / "Hello.xcodeproj"
        bundle.mkdir()
        seen = []
        (bundle / "project.pbxproj").write_text(PROJECT)
        sources, project = xcode_sources.resolve(bundle, visit=lambda project, target: seen.extend(project.packages))
        self.assertEqual(sources, [self.source])
        self.assertEqual(fetch.named(self.work, seen)["remote"], [remote(kind="upToNextMajorVersion", minimumVersion="5.4.0")])
        self.assertNotIn("left_out", project)
        for old, new, left_out in (("[CP] Check", "Check", "script Check Pods Manifest.lock"), ("Pods-Hello.release", "Mine", "settings in Mine.xcconfig"),
                                   ("Pods_Hello.framework", "Closed.framework", "linked Closed.framework")):
            with self.subTest(new):
                (bundle / "project.pbxproj").write_text(PROJECT.replace(old, new))
                self.assertEqual(xcode_sources.resolve(bundle)[1]["left_out"], [left_out])
        (bundle / "project.pbxproj").write_text(PROJECT.replace("XCRemoteSwift", "Other"))
        with self.assertRaisesRegex(ValueError, "packageReferences"):
            xcode_sources.resolve(bundle)

    @unittest.skipUnless(shutil.which("swiftc"), "needs Swift")
    def test_a_package_gets_what_only_it_asks_for(self):
        """The app itself uses neither Combine nor SystemConfiguration."""
        plan = self.package(**{"Sources/Words/Delegate.swift": """import Darwin.C
import Foundation
let half = cos(Float.pi / 3)
final class URLSessionDelegate: NSObject {}
extension URLSessionDelegate: Foundation.URLSessionDelegate {}
""", "Sources/Words/Locks.swift": """#if canImport(Darwin)
import Darwin
typealias FastLock = os_unfair_lock_t
extension UnsafeMutablePointer where Pointee == os_unfair_lock_s {
    init() {
        self = .allocate(capacity: 1)
        initialize(to: os_unfair_lock())
    }
    func isFree() -> Bool {
        guard os_unfair_lock_trylock(self) else { return false }
        defer { os_unfair_lock_unlock(self) }
        return !os_unfair_lock_trylock(self)
    }
}
#endif
""", "Sources/Words/Words.swift": """import Combine
import SwiftUI
import SystemConfiguration

final class Counter: ObservableObject {
    let changes = PassthroughSubject<Int, Never>()
    @objc func send(_ n: Int) { changes.send(n) }
}
final class Lock {
    var attributes = pthread_mutexattr_t()
    init() {
        pthread_mutexattr_init(&attributes)
        pthread_mutexattr_settype(&attributes, PTHREAD_MUTEX_RECURSIVE)
    }
}
struct Pair<Content: View>: View {
    let spacing: CGFloat?
    let content: Content
    var body: some View { VStack(spacing: spacing) { HStack(spacing: spacing) { content; Spacer(minLength: spacing) } } }
}
func isOnline() -> Bool {
    var address = sockaddr()
    address.sa_len = UInt8(MemoryLayout<sockaddr>.size)
    address.sa_family = sa_family_t(AF_INET)
    guard let target = SCNetworkReachabilityCreateWithAddress(nil, &address) else { return false }
    var context = SCNetworkReachabilityContext(version: 0, info: nil, retain: nil, release: nil, copyDescription: { (_: UnsafeRawPointer) -> Unmanaged<CFString> in
        let name = "words"
        return Unmanaged.passRetained(name as CFString)
    })
    let callback: SCNetworkReachabilityCallBack = { _, _, info in _ = info }
    guard SCNetworkReachabilitySetCallback(target, callback, &context) else { return false }
    var flags = SCNetworkReachabilityFlags()
    return SCNetworkReachabilityGetFlags(target, &flags) && flags.contains(.reachable) && !flags.contains(.isWWAN) && !flags.contains(.connectionAutomatic)
}
public func word(_ n: Int) -> String {
    let counter = Counter()
    var last = -1
    let watch = counter.changes.sink { last = $0 }
    counter.send(n)
    watch.cancel()
    _ = (Lock(), Pair(spacing: nil, content: EmptyView()), URLSessionDelegate())
    let text = NSMutableString()
    text.append("Hello \\(last)")
    guard FastLock().isFree() else { return "locked" }
    return isOnline() ? text as String : "offline"
}
"""})
        built = self.run_app(plan, "asked")
        self.assertTrue(built["ok"], built)

    @unittest.skipUnless(shutil.which("swiftc"), "needs Swift")
    def test_a_package_keeps_to_its_own_side_and_names(self):
        """swift-system, swift-numerics, Yams and swift-log need this. Greetings asks for the `Logger` of iOS, and Words has its own."""
        plan = self.package(**{"Sources/Greetings/Two/Text.swift": """import Foundation
import os
let log = Logger(subsystem: "greetings", category: "text")
final class Cache {
    let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
    init() { source.setEventHandler { [weak self] in _ = self }; source.resume() }
    deinit { source.cancel() }
}
""", "Sources/Logs/Logs.swift": "public struct Logger { public init() {}; public func say(_ n: Int) -> String { \"Hello \\(n)\" } }\n",
                               "Sources/Names/Names.swift": "#if os(iOS)\npublic func half(_ x: Double) -> Double { apple_half(x) }\n#else\npublic func half(_ x: Double) -> Double { x / 2 }\n#endif\n",
                               "Sources/Shims/shims.c": "#include \"Shims.h\"\n",
                               "Sources/Shims/include/Shims.h": "#if __APPLE__\nstatic inline double apple_half(double x) { return x / 2; }\n#endif\n",
                               "Sources/Words/Words.swift": """import Logs
import Names
#if ON_DARWIN
import Darwin.Mach
#elseif os(Linux)
import Glibc
#endif
public func word(_ n: Int) -> String { Logger().say(Int(half(Double(n * 2)))) }
"""})
        data = json.loads(plan.read_text())
        targets = data["packages"]["greetings"][1]["targets"]
        targets[1]["dependencies"] = [{"byName": ["Logs", None]}, {"byName": ["Names", None]}]
        targets[1]["settings"] = [{"tool": "swift", "kind": {"define": {"_0": "ON_DARWIN"}}, "condition": {"platformNames": ["macos", "ios"]}}]
        targets += [{"name": "Logs", "type": "regular"}, {"name": "Shims", "type": "regular"},
                    {"name": "Names", "type": "regular", "dependencies": [{"byName": ["Shims", None]}]}]
        plan.write_text(json.dumps(data))
        built = self.run_app(plan, "sides")
        self.assertTrue(built["ok"], built)

    @unittest.skipUnless(shutil.which("swiftc"), "needs Swift")
    def test_a_package_names_what_the_host_has_under_another_name(self):
        """NetworkImage, CustomDump, SwiftyJSON and url-image do this. Lottie is a binary target here, so its names are the host's."""
        plan = self.package(**{"Sources/Words/Words.swift": """import ImageIO
import Lottie
import StoreKit
import SwiftUI
import UIKit

struct Choice<Content: View>: View {
    let content: (Bool) -> Content
    init<A: View, B: View>(@ViewBuilder first: @escaping () -> A, @ViewBuilder second: @escaping () -> B)
        where Content == _ConditionalContent<_ConditionalContent<A, B>, B> {
        content = Self.choose { if $0 { first() } else { second() } }
    }
    static func choose(@ViewBuilder _ content: @escaping (Bool) -> Content) -> (Bool) -> Content { content }
    var body: some View { content(true) }
}
func < (lhs: NSNumber, rhs: NSNumber) -> Bool { lhs.compare(rhs) == .orderedAscending }
func name(_ state: SKPaymentTransactionState, _ unit: SKProduct.PeriodUnit) -> String {
    switch state {
    case .purchasing, .purchased, .failed, .restored, .deferred: "\\(state.rawValue) \\(unit.rawValue)"
    @unknown default: "new"
    }
}
let load: (URL) async throws -> (Data, URLResponse) = URLSession.shared.data(from:)
enum Loaded: Equatable { case image(Image, CGSize), none }
@MainActor func tied() -> String {
    let (parent, child) = (UIView(), UIView())
    parent.addSubview(child)
    let edge = NSLayoutConstraint(item: child, attribute: .leading, relatedBy: .equal, toItem: parent.safeAreaLayoutGuide, attribute: .leading, multiplier: 1, constant: 4)
    let size = NSLayoutConstraint(item: child, attribute: .width, relatedBy: .equal, toItem: nil, attribute: .notAnAttribute, multiplier: 1, constant: 40)
    NSLayoutConstraint.activate([edge, size])
    return "\\(edge.firstItem === child) \\(edge.secondItem === parent) \\(edge.secondAttribute == .leading) \\(size.secondItem == nil) \\(child.constraints.count)"
}
@MainActor func play(_ view: LottieAnimationView) {
    view.play(fromProgress: 0, toProgress: 1, loopMode: .loop) { _ in }
}
public func word(_ n: Int) -> String {
    let source = CGImageSourceCreateIncremental(nil)
    CGImageSourceUpdateData(source, Data([1, 2]), true)
    guard NSNumber(value: 1) < NSNumber(value: 2), !(NSNumber(value: 2) < NSNumber(value: 1)), name(.deferred, .year) == "4 3",
          CGImageSourceGetStatus(source) == .statusUnknownType,
          Loaded.image(Image(systemName: "star"), .zero) == .image(Image(systemName: "star"), .zero), Image(systemName: "star") != Image(systemName: "sun.max"),
          MainActor.assumeIsolated({ tied() }) == "true true true true 2" else { return "wrong" }
    return "Hello \\(n)"
}
"""})
        data = json.loads(plan.read_text())
        targets = data["packages"]["greetings"][1]["targets"]
        targets[1]["dependencies"] = [{"byName": ["Lottie", None]}]
        targets.append({"name": "Lottie", "type": "binary"})
        plan.write_text(json.dumps(data))
        built = self.run_app(plan, "names")
        self.assertTrue(built["ok"], built)

    @unittest.skipUnless(shutil.which("swiftc"), "needs Swift")
    def test_a_package_names_what_only_other_devices_show(self):
        """SwiftUINavigation, MarkdownUI and a tooltip do this. Kingfisher takes Security and ImageIO together."""
        plan = self.package(**{"Sources/Words/Words.swift": """import ImageIO
import Security
import SwiftUI
import UIKit

public protocol Bindable {
    associatedtype Value
    @MainActor var wrappedValue: Value { get nonmutating set }
}
extension AccessibilityFocusState: Bindable {}
extension AccessibilityFocusState.Binding: Bindable {}
extension FocusedBinding: Bindable {}
extension Button where Label == Text {
    init(loud title: String, action: @escaping () -> Void) { self.init(action: action) { Text(title.uppercased()) } }
}
struct Shown: View {
    @AccessibilityFocusState private var isRead: Bool
    @AccessibilityFocusState private var line: Int?
    let font: Font?, gap: CGFloat?
    var body: some View {
        VStack {
            Text([Text("a").accessibilityHeading(.h1), Text("b").accessibilityTextContentType(.narrative).accessibilityLabel("B").speechSpellsOutCharacters()].count.description)
                .fontWidth(.condensed).font(font).padding(.top, gap).accessibilityFocused($isRead)
            Button(loud: "read") { (isRead, line) = (true, 2) }.accessibilityFocused($line, equals: 2)
            Rectangle().compositingGroup().luminanceToAlpha()
        }.font(Font.body.smallCaps().width(.expanded))
    }
}
final class Saver {
    struct Full: Error {}
    var saved = 0
    func save() throws { saved += 1; throw Full() }
    @MainActor @objc func keep(_ sender: UIButton) throws -> Int { saved += 10; throw Full() }
}
@MainActor func saves() -> Int {
    let saver = Saver(), button = UIButton()
    button.addTarget(saver, action: #selector(Saver.save), for: .touchUpInside)
    button.addTarget(saver, action: #selector(Saver.keep(_:)), for: .touchUpInside)
    button.sendActions(for: .touchUpInside)
    return saver.saved
}
public func word(_ n: Int) -> String {
    let item = [kSecClass: kSecClassGenericPassword, kSecAttrAccount: "me", kSecValueData: Data([7])] as [String: Any]
    var found: CFTypeRef?
    let options: CFDictionary = [kCGImageSourceShouldCache: false]
    if n == 0, SecItemAdd(item as CFDictionary, nil) != errSecSuccess { return "not added" }
    guard SecItemCopyMatching([kSecClass: kSecClassGenericPassword, kSecReturnData: true] as CFDictionary, &found) == errSecSuccess,
          found as? Data == Data([7]) else { return "not found" }
    guard CGImageSourceCreateWithData(Data(), options) != nil else { return "no source" }
    let around = CGRectUnion(CGRect(x: 0, y: 0, width: 1, height: 1), CGRect(x: 2, y: 3, width: 1, height: 1))
    guard around == CGRect(x: 0, y: 0, width: 3, height: 4) else { return "\\(around)" }
    let (saved, picture) = MainActor.assumeIsolated { (saves(), UIImage(named: "none", in: nil, with: nil)) }
    guard saved == 11, picture == nil else { return "saved \\(saved)" }
    guard EdgeInsets(.init(top: 1, leading: 2, bottom: 3, trailing: 4)) == EdgeInsets(top: 1, leading: 2, bottom: 3, trailing: 4) else { return "insets" }
    return "Hello \\(n)"
}
"""})
        built = self.run_app(plan, "others")
        self.assertTrue(built["ok"], built)

    @unittest.skipUnless(shutil.which("swiftc"), "needs Swift")
    def test_a_swift_6_package_with_other_annotations(self):
        """IssueReporting prints to `stderr`, AppAboutView uses `Material.regular` and Toast has a `CGAffineTransform` without SwiftUI."""
        plan = self.package(**{"Sources/Words/Warn.swift": """@preconcurrency import Foundation
import UIKit
func warn(_ message: String) { fputs("\\(message)\\n", stderr) }
let turned: CGAffineTransform = .identity.scaledBy(x: 2, y: 2)
""", "Sources/Words/Words.swift": """import SwiftUI
let glass: Material = .regular
public func word(_ n: Int) -> String {
    warn("said \\(n)")
    return "Hello \\(n)".firstMatch(of: /Hello \\d/) != nil && turned.a == 2 ? "Hello \\(n)" : "wrong"
}
"""})
        data = json.loads(plan.read_text())
        data["packages"]["greetings"][1]["toolsVersion"] = {"_version": "6.0.0"}
        plan.write_text(json.dumps(data))
        built = self.run_app(plan, "six")
        self.assertTrue(built["ok"], built)

    @unittest.skipUnless(shutil.which("swiftc"), "needs Swift")
    def test_a_request_view_keeps_its_content_and_placeholder_apart(self):
        """The package Request asks for a TupleView of the two."""
        plan = self.package(**{"Sources/Words/RequestView.swift": """import SwiftUI
public struct RequestView<Content, Placeholder> : View where Content: View, Placeholder: View {
    private let content: (Data?) -> TupleView<(Content, Placeholder)>
    @State private var data: Data? = nil
    public init(@ViewBuilder content: @escaping (Data?) -> TupleView<(Content, Placeholder)>) { self.content = content }
    public var body: some View {
        VStack {
            if data == nil { AnyView(content(nil).value.1) } else { AnyView(content(data).value.0) }
            Button("Load") { data = Data([7]) }
        }
    }
}
""", "Sources/Words/Words.swift": "import Foundation\n", "Sources/Greetings/One/Text.swift": "@_exported import Words\n"})
        data = json.loads(plan.read_text())
        data["packages"]["greetings"][1]["name"] = "Request"
        plan.write_text(json.dumps(data))
        self.source.write_text("""import SwiftUI
import Greetings
@main struct Hello: App {
    var body: some Scene {
        WindowGroup {
            RequestView { data in
                if let data { Text("Got \\(data[0])") }
                Text("Loading")
            }
        }
    }
}
""")
        built = self.run_app(plan, "request", steps=[["expect", "Loading"], ["absent", "Got 7"], ["tap", "Load"], ["expect", "Got 7"], ["absent", "Loading"]])
        self.assertTrue(built["ok"], built)

    def test_a_package_takes_its_way_without_security(self):
        self.source.write_text("#if canImport(Security) && canImport(Combine)\nimport Security\n#endif\n")
        self.assertEqual(thirdparty.portable(self.source), "#if false && canImport(Combine)\nimport Security\n#endif\n")

    def test_what_is_not_swift_is_refused(self):
        with self.assertRaisesRegex(ValueError, "package Words is not only Swift: words.c"):
            thirdparty.Packages(self.package(**{"Sources/Words/words.c": "int n;"}))

    def test_a_link_in_a_package_becomes_what_it_names(self):
        origin, cache = self.work / "origin", self.work / "cache"
        (origin / "Sources/Shared/Deep").mkdir(parents=True)
        (origin / "Sources/Words").mkdir()
        (origin / "Sources/Shared/Deep/One.swift").write_text("let one = 1\n")
        (self.work / "private.txt").write_text("not the package's")
        for name, target in {"Sources/Words/Shared": "../Shared", "Sources/Words/One.swift": "../Shared/Deep/One.swift", "Sources/Words/Whole": "../..",
                             "Sources/Words/Outside.txt": "../../../private.txt", "Sources/Words/Lost": "../Nothing"}.items():
            (origin / name).symlink_to(target)

        def git(*arguments):
            return subprocess.run(["git", "-c", "user.name=a", "-c", "user.email=a@example.com", *arguments], cwd=origin, check=True,
                                  capture_output=True, text=True).stdout.strip()

        git("init", "-q")
        git("add", ".")
        git("commit", "-qm", "Links")
        commit = git("rev-parse", "HEAD")

        def from_folder(*arguments, cwd):
            """fetch.git reads from https addresses only."""
            return subprocess.run(["git", *(str(origin) if part.startswith("https:") else part for part in arguments)], cwd=cwd,
                                  capture_output=True, text=True, check=False)

        with mock.patch.object(fetch, "git", from_folder):
            words = fetch.checkout(cache, "https://example.com/words", commit) / "Sources/Words"
        self.assertEqual((words / "Shared/Deep/One.swift").read_text(), "let one = 1\n")
        self.assertEqual((words / "One.swift").read_text(), "let one = 1\n")
        self.assertEqual({name: (words / name).read_text() for name in ("Whole", "Outside.txt", "Lost")},
                         {"Whole": "../..", "Outside.txt": "../../../private.txt", "Lost": "../Nothing"})
        self.assertFalse(any(path.is_symlink() for path in cache.rglob("*")))

    def test_a_product_comes_from_the_package_that_the_manifest_names(self):
        """swift-issue-reporting and the package it replaced both have an IssueReporting."""
        plan = self.package()
        data = json.loads(plan.read_text())
        folder, manifest = data["packages"].pop("greetings")
        manifest["targets"][0]["dependencies"] = [{"product": ["Words", "new-words", None, None]}]
        words = manifest["targets"].pop(1)
        for package in ("old-words", "new-words"):
            data["packages"][package] = [folder, dict(manifest, name=package, products=[{"name": "Words", "targets": ["Words"]}], targets=[words])]
        data["packages"]["greetings"] = [folder, manifest]
        plan.write_text(json.dumps(data))
        self.assertEqual(thirdparty.Packages(plan).order, [("new-words", "Words"), ("greetings", "Greetings")])

    def test_a_package_is_built_with_the_traits_that_others_ask_for(self):
        """As in swift-navigation, whose code and dependencies depend on them."""
        def asks(name, *traits):
            return {"sourceControl": [{"identity": name, **({"traits": list(traits)} if traits else {})}]}

        words = {"name": "Words", "toolsVersion": {"_version": "6.1.0"}, "dependencies": [asks("letters")], "products": [],
                 "traits": [{"name": "default", "enabledTraits": ["Loud"]}, {"name": "Loud", "enabledTraits": ["Bold"]},
                            {"name": "Bold", "enabledTraits": []}, {"name": "Quiet", "enabledTraits": []}],
                 "targets": [{"name": "Words", "type": "regular", "dependencies": [
                     {"product": ["Letters", "letters", None, {"platformNames": [], "traits": [name]}]} for name in ("Bold", "Quiet")]}]}
        letters = {"name": "letters", "toolsVersion": {"_version": "5.9.0"}, "dependencies": [], "targets": [{"name": "Letters", "type": "regular"}],
                   "products": [{"name": "Letters", "targets": ["Letters"]}]}
        for name, asked, traits in (("alone", None, ["Bold", "Loud"]), ("default", asks("words"), ["Bold", "Loud"]),
                                    ("named", asks("words", {"name": "Quiet"}), ["Quiet"]),
                                    ("off", asks("words", {"name": "Bold"}, {"name": "Quiet", "condition": {"traits": ["Unset"]}}), ["Bold"])):
            with self.subTest(name):
                packages = {"words": (self.work, words), "letters": (self.work, letters)}
                if asked:
                    packages["app"] = (self.work, {"name": "app", "dependencies": [asked], "products": [], "targets": []})
                builder = thirdparty.Builder(packages, {}, None, [], [])
                options = builder.options(words["targets"][0], words)
                self.assertEqual([option for option in options if option in ("default", "Loud", "Bold", "Quiet")], traits)
                self.assertEqual(list(builder.dependencies(("words", "Words"))), [("letters", "Letters")])

    @unittest.skipUnless(shutil.which("swiftc"), "needs Swift")
    def test_a_package_reports_problems_as_on_ios(self):
        """As IssueReporting does: to the error output under Swift 6, with the library of SwiftUI if one is loaded. The number brings in Foundation."""
        plan = self.package(**{"Sources/Words/Words.swift": """@preconcurrency import Foundation
import os
func warn(_ text: String) { fputs("\\(text)\\n", stderr) }
func hasSwiftUI() -> Bool {
    (0 ..< _dyld_image_count()).contains { _dyld_get_image_name($0).map { String(cString: $0) }?.hasSuffix("/SwiftUI") == true && _dyld_get_image_header($0) != nil }
}
public func word(_ n: Int) -> String {
    warn("said")
    return hasSwiftUI() ? "found" : "Hello \\(n)"
}
"""})
        data = json.loads(plan.read_text())
        data["packages"]["greetings"][1].update(toolsVersion={"_version": "6.0.0"})
        plan.write_text(json.dumps(data))
        built = self.run_app(plan, "reports")
        self.assertTrue(built["ok"], built)

    def in_swift_6(self, plan, *settings):
        data = json.loads(plan.read_text())
        manifest = data["packages"]["greetings"][1]
        manifest["toolsVersion"] = {"_version": "6.0.0"}
        manifest["targets"][1]["settings"] = [{"tool": "swift", "kind": {"enableUpcomingFeature": {"_0": name}}} for name in settings]
        plan.write_text(json.dumps(data))
        return plan

    @unittest.skipUnless(shutil.which("swiftc"), "needs Swift")
    def test_a_package_adds_to_what_apps_seldom_name(self):
        """PerceptionCore, Dependencies, Sharing and SwiftNavigation do this."""
        plan = self.in_swift_6(self.package(**{"Sources/Words/Words.swift": """import SwiftUI
import UIKit
@freestanding(declaration) public macro Check(_: () -> Void) = #externalMacro(module: "None", type: "One")
@freestanding(declaration) public macro Check(_: @MainActor () -> Void) = #externalMacro(module: "None", type: "Two")

struct Perceiving<Content> { let content: Content }
extension Perceiving: AccessibilityRotorContent where Content: AccessibilityRotorContent {
    init(@AccessibilityRotorContentBuilder content: () -> Content) { self.content = content() }
    var body: some AccessibilityRotorContent { content }
}
extension Perceiving: CustomizableToolbarContent, ToolbarContent where Content: CustomizableToolbarContent {
    var body: some ToolbarContent { content }
}
extension Perceiving: Scene where Content: Scene { var body: some Scene { content } }
extension Perceiving: TableRowContent where Content: TableRowContent {
    typealias TableRowValue = Content.TableRowValue
    init<Value>(@TableRowBuilder<Value> content: () -> Content) where Value == Content.TableRowValue { self.content = content() }
    var tableRowBody: some TableRowContent<Content.TableRowValue> { content }
}
struct Prepared: PreviewModifier { func body(content: Content, context: Void) -> some View { content } }
extension PreviewTrait where T == Preview.ViewTraits { static var prepared: Self { .modifier(Prepared()) } }
extension ObservedObject.Wrapper { func holds(_ type: ObjectType.Type) -> Bool { true } }
extension Environment {
    init(mine path: KeyPath<EnvironmentValues, Value>) { self.init(path) }
}
@MainActor func closes(_ controller: UISplitViewController) -> Bool { controller.view == nil }

@MainActor func sets() -> String {
    var heard = ""
    let binding = Binding(get: { heard }, set: { value, transaction in heard = value + (transaction.disablesAnimations ? "!" : "") })
    binding.wrappedValue = "set"
    var resource = LocalizedStringResource("title")
    resource.locale = .current
    return heard
}
public func word(_ n: Int) -> String {
    let set = MainActor.assumeIsolated { sets() }
    return set == "set" && NSEC_PER_SEC == 1_000 * NSEC_PER_MSEC ? "Hello \\(n)" : set
}
"""}))
        built = self.run_app(plan, "seldom")
        self.assertTrue(built["ok"], built)

    @unittest.skipUnless(shutil.which("swiftc"), "needs Swift")
    def test_a_package_hears_of_changes_to_settings_and_files(self):
        """As Sharing does, which imports what it uses only for itself."""
        plan = self.in_swift_6(self.package(**{"Sources/Words/Words.swift": """import Combine
import Dispatch
public import Foundation

final class Heard: @unchecked Sendable {
    private let lock = NSLock(), any = DispatchSemaphore(value: 0)
    private var all: [String] = []
    func add(_ text: String) { lock.withLock { all.append(text) }; any.signal() }
    func waited() -> Bool { any.wait(timeout: .now() + 5) == .success }
    var text: String { lock.withLock { all.joined(separator: ",") } }
}
final class Observer: NSObject {
    let heard: Heard
    init(_ heard: Heard) { self.heard = heard }
    override func observeValue(forKeyPath path: String?, of object: Any?, change: [NSKeyValueChangeKey: Any]?, context: UnsafeMutableRawPointer?) {
        heard.add(path ?? "none")
    }
}
extension UserDefaults { @objc dynamic var level: Int { integer(forKey: "level") } }
extension DispatchQueue { public static var words: some Scheduler { main } }

nonisolated(unsafe) private let store = UserDefaults(suiteName: "words")!
nonisolated(unsafe) private var watch: NSKeyValueObservation?
private let changes = Heard(), observer = Observer(changes)
func settings(_ n: Int) {
    if n == 0 {
        store.removeObject(forKey: "level")
        store.addObserver(observer, forKeyPath: "level", options: .new, context: nil)
        watch = store.observe(\\.level, options: [.old, .new]) { _, change in changes.add("\\(change.oldValue ?? -1)-\\(change.newValue ?? -1)") }
        store.set(1, forKey: "other")
        store.set(2, forKey: "level")
    } else {
        store.removeObserver(observer, forKeyPath: "level")
        watch?.invalidate()
        store.set(3, forKey: "level")
    }
}
func files() -> String {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), heard = Heard()
    try! Data("a".utf8).write(to: file)
    let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: open(file.path, O_EVTONLY), eventMask: [.write, .delete], queue: DispatchQueue(label: "files"))
    source.setEventHandler { heard.add(source.data.contains(.delete) ? "deleted" : "written") }
    source.setCancelHandler { close(source.handle); heard.add("closed") }
    source.resume()
    let handle = try! FileHandle(forWritingTo: file)
    handle.write(Data("b".utf8))
    guard heard.waited() else { return "nothing" }
    try! FileManager.default.removeItem(at: file)
    guard heard.waited() else { return heard.text }
    source.cancel()
    return heard.waited() ? heard.text : "open"
}
private let heard = files()
public func word(_ n: Int) -> String {
    let told = changes.text
    settings(n)
    return "Hello \\(n) \\(told) \\(heard)"
}
"""}), "InternalImportsByDefault")
        texts = [f"Hello {n} {told} written,deleted,closed" for n, told in enumerate(("", "level,0-2", "level,0-2"))]
        built = self.run_app(plan, "hears", steps=(["expect", texts[0]], ["tap", texts[0]], ["expect", texts[1]], ["tap", texts[1]], ["expect", texts[2]]))
        self.assertTrue(built["ok"], built)

    @unittest.skipUnless(shutil.which("swiftc"), "needs Swift")
    def test_a_package_names_what_a_list_or_link_is_made_of(self):
        """As ComposableArchitecture does. The app calls what the package added, and has the host's own types for the rest."""
        plan = self.package(**{"Sources/Words/Rows.swift": """import SwiftUI

public struct Held<Value, Content: View>: View {
    let value: Value
    let content: (Value) -> Content
    init(_ value: Value, @ViewBuilder content: @escaping (Value) -> Content) { (self.value, self.content) = (value, content) }
    public var body: Content { content(value) }
}
extension Held: DynamicViewContent where Value: Collection, Content: DynamicViewContent { public var data: Value { value } }

public struct Rows<Data: RandomAccessCollection, ID: Hashable, Content: View>: DynamicViewContent {
    public let data: Data
    let content: Content
    public init<Row>(_ data: Data, id: KeyPath<Data.Element, ID>, @ViewBuilder row: @escaping (Data.Element) -> Row)
    where Content == Held<Data, ForEach<Data, ID, Row>> {
        self.data = data
        content = Held(data) { held in
            ForEach(held, id: id) { element in
                let copy = element
                row(copy)
            }
        }
    }
    public var body: some View { content }
}

public struct Page: Hashable { public let name: String; public init(name: String) { self.name = name } }
public struct Pages: ViewModifier {
    public func body(content: Content) -> some View { content.navigationDestination(for: Page.self) { Text("Page \\($0.name)") } }
}
extension NavigationStack {
    public init<R: View>(path: Binding<[Page]>, @ViewBuilder pages root: () -> R) where Data == [Page], Root == ModifiedContent<R, Pages> {
        self.init(path: path) { root().modifier(Pages()) }
    }
}
extension NavigationLink where Destination == Never {
    public init(state name: String, @ViewBuilder label: () -> Label) { self.init(value: Page(name: name), label: label) }
}
"""})
        self.source.write_text("""import SwiftUI
import Words

@main struct Hello: App {
    @State private var path: [Page] = []
    var body: some Scene {
        WindowGroup {
            NavigationStack(path: $path, pages: {
                VStack {
                    Rows(["a", "b"], id: \\.self) { name in NavigationLink(state: name) { Text("Open \\(name)") } }
                    ForEach(0 ..< 1) { Text("Row \\($0)") }
                }
            })
        }
    }
}
""")
        built = self.run_app(plan, "generic", steps=(["expect", "Open a"], ["expect", "Row 0"], ["tap", "Open b"], ["expect", "Page b"]))
        self.assertTrue(built["ok"], built)

    @unittest.skipUnless(shutil.which("swiftc"), "needs Swift")
    def test_uikit_navigation_is_built_empty_and_said(self):
        plan = self.package(**{"Sources/UIKitNavigation/Stack.swift": """#if canImport(UIKit) && !os(watchOS)
import UIKit
open class NavigationStackController: UINavigationController { let missing: UIPresentationControllerOfNoHost }
#endif
""", "Sources/Words/Stack.swift": """#if canImport(UIKit)
import UIKitNavigation
extension NavigationStackController {}
#endif
"""})
        data = json.loads(plan.read_text())
        targets = data["packages"]["greetings"][1]["targets"]
        targets[1]["dependencies"] = [{"byName": ["UIKitNavigation", None]}]
        targets.append({"name": "UIKitNavigation", "type": "regular"})
        plan.write_text(json.dumps(data))
        built = self.run_app(plan, "empty")
        self.assertTrue(built["ok"], built)
        packages = {name: (Path(folder), manifest) for name, (folder, manifest) in data["packages"].items()}
        self.assertEqual(thirdparty.remarks(thirdparty.Builder(packages, {}, None, [], []), ["Greetings"]),
                         ["UIKitNavigation is built empty, so an app that uses its types, such as NavigationStackController, does not compile"])

    @unittest.skipUnless(shutil.which("swiftc"), "needs Swift")
    def test_a_package_may_have_objective_c_that_is_only_for_apple(self):
        shim = "#if __has_include(<UIKit/UIKit.h>)\n@import UIKit;\n@implementation Shim\n@end\n#endif\n"
        for name, more, error in (("empty", "", None), ("code", "int n;\n", "package Shim is Objective-C: shim.m"),
                                  ("apple", "#import <UIKit/UIKit.h>\n", "package Shim is Objective-C: shim.m")):
            with self.subTest(name):
                plan = self.package(**{"Sources/Shim/shim.m": shim + more, "Sources/Shim/include/shim.h": "// Nothing\n",
                                       "Sources/Greetings/Two/Text.swift": "import Shim\n"})
                data = json.loads(plan.read_text())
                targets = data["packages"]["greetings"][1]["targets"]
                targets[0]["dependencies"].append({"byName": ["Shim", None]})
                targets.append({"name": "Shim", "type": "regular"})
                plan.write_text(json.dumps(data))
                built = self.run_app(plan, name)
                self.assertEqual((built["ok"], built.get("error")), (not error, error), built)

    @unittest.skipUnless(shutil.which("swiftc"), "needs Swift")
    def test_a_package_has_targets_in_c(self):
        """One without a module map, whose header needs that of the other."""
        plan = self.package(**{"Sources/Greetings/One/Text.swift": """import Words
import Counting
public struct Greeting {
    let count: Int
    public init(count: Int) { self.count = count }
    public var text: String { String(cString: word()) + " \\(twice(Int32(count)) / 2)" }
}
""", "Sources/Words/src/words.c": '#include "words.h"\n#include "private.h"\nconst char *word(void) { return HELLO; }\n',
                               "Sources/Words/src/private.h": '#define HELLO "Hello"\n', "Sources/Words/include/words.h": "const char *word(void);\n",
                               "Sources/Words/include/module.modulemap": 'module Words { header "words.h" export * }\n',
                               "Sources/Counting/counting.c": '#include "counting.h"\nint twice(int n) { return word()[0] == \'H\' ? FACTOR * n : 0; }\n',
                               "Sources/Counting/include/counting.h": "#include <words.h>\nint twice(int n);\n"})
        (self.work / "greetings/Sources/Words/Words.swift").unlink()
        data = json.loads(plan.read_text())
        targets = data["packages"]["greetings"][1]["targets"]
        targets[0]["dependencies"].append({"byName": ["Counting", None]})
        targets.append({"name": "Counting", "type": "regular", "dependencies": [{"byName": ["Words", None]}],
                        "settings": [{"tool": "c", "kind": {"define": {"_0": "FACTOR=2"}}}]})
        plan.write_text(json.dumps(data))
        built = self.run_app(plan, "c")
        self.assertTrue(built["ok"], built)

    def macros(self, word="Hello", **files):
        """The package with a macro for both the package and the app, and one that nothing needs."""
        plan = self.package(**{
            "Sources/Plugin/Plugin.swift": """import SwiftCompilerPlugin
import SwiftSyntax
import SwiftSyntaxMacros
import Wording
@main struct Plugin: CompilerPlugin { let providingMacros: [any Macro.Type] = [WordMacro.self] }
struct WordMacro: ExpressionMacro {
    static func expansion(of node: some FreestandingMacroExpansionSyntax, in context: some MacroExpansionContext) -> ExprSyntax {
        "\\(literal: wording) + \\" \\" + String(\\(node.arguments.first!.expression))"
    }
}
""", "Sources/Wording/Wording.swift": f'public let wording = "{word}"\n',
            "Sources/Unused/Unused.swift": "this is not Swift\n",
            "Sources/Words/Words.swift": """@freestanding(expression) public macro word(_ n: Int) -> String = #externalMacro(module: "Plugin", type: "WordMacro")
public func word(_ n: Int) -> String { #word(n) }
""", **files})
        data = json.loads(plan.read_text())
        folder, manifest = data["packages"]["greetings"]
        syntax = ["SwiftSyntax", "SwiftSyntaxMacros", "SwiftCompilerPlugin"]
        manifest["targets"][1]["dependencies"] = [{"byName": ["Plugin", None]}]
        manifest["targets"] += [
            {"name": "Plugin", "type": "macro", "dependencies": [{"byName": ["Wording", None]}, *({"product": [name, "swift-syntax", None, None]} for name in syntax)]},
            {"name": "Wording", "type": "regular"}, {"name": "Unused", "type": "macro"}]
        data["packages"]["swift-syntax"] = [str(self.work / "none"), {
            "name": "swift-syntax", "toolsVersion": {"_version": "5.9.0"}, "products": [{"name": name, "targets": [name]} for name in syntax],
            "targets": [{"name": name, "type": "regular"} for name in syntax]}]
        plan.write_text(json.dumps(data))
        return plan

    @unittest.skipUnless(shutil.which("swiftc"), "needs Swift")
    def test_a_package_brings_macros(self):
        self.source.write_text(APP.replace("Greeting(count: count).text", '#word(count) + Greeting(count: count).text.dropFirst(6)').replace(
            "import Greetings", "import Greetings\nimport Words"))
        steps = (["expect", "Hello 00"], ["tap", "Hello 00"], ["expect", "Hello 11"])
        cache = self.work / "cache"
        with mock.patch.dict(os.environ, {"XDG_CACHE_HOME": str(cache)}):
            os.environ.pop("VPHONE_HOST_STORE", None)
            built = self.run_app(self.macros(), "one", steps=steps)
            self.assertTrue(built["ok"], built)
            built = self.run_app(self.macros(**{"Sources/Greetings/Two/Text.swift": "func other() {}\n"}), "two", steps=steps)
            self.assertEqual((built["ok"], built["build"]), (True, "built"))
            self.assertEqual(len(list(cache.glob("vphone-swift-host/macro-*/libPlugin.so"))), 1)
            changed = self.run_app(self.macros(word="Bye"), "three", steps=steps)
            self.assertIn("Hello 00", changed["first_failure"]["error"])
            broken = self.run_app(self.macros(**{"Sources/Wording/Wording.swift": "public let wording: Strin = 1\n"}), "four", steps=steps)
            self.assertEqual(broken["error"], "macro Wording does not compile: 1 errors, first Wording.swift:1: cannot find type 'Strin' in scope")

    def place_of_macros(self, start=()):
        """Where a macro ran and where its app did, as each saw it: machine, user and group, capabilities, network devices, and a file of ours."""
        secret = self.work / "ours.txt"
        secret.write_text("Not given to the build")
        look = f"""import Foundation
func place() -> String {{
    let status = (try? String(contentsOfFile: "/proc/self/status", encoding: .utf8)) ?? ""
    let rights = status.split(separator: "\\n").filter {{ $0.hasPrefix("Cap") || $0.hasPrefix("NoNewPrivs") }}.map {{ $0.split(separator: "\\t").last ?? "" }}
    let network = (try? FileManager.default.contentsOfDirectory(atPath: "/sys/class/net").sorted()) ?? []
    let machine = (try? String(contentsOfFile: "/proc/sys/kernel/hostname", encoding: .utf8)) ?? ""
    return [machine.trimmingCharacters(in: .whitespacesAndNewlines), "\\(getuid()):\\(getgid())", rights.joined(separator: ","), network.joined(separator: ","),
            FileManager.default.fileExists(atPath: "{secret}") ? "sees" : "blind"].joined(separator: " ")
}}
"""
        plan = self.macros(**{"Sources/Plugin/Place.swift": look, "Sources/Greetings/Two/Text.swift": look + "public func appPlace() -> String { place() }\n"})
        plugin = self.work / "greetings/Sources/Plugin/Plugin.swift"
        plugin.write_text(plugin.read_text().replace("literal: wording", "literal: place()"))
        self.source.write_text("""import Foundation
import Greetings
import SwiftUI
import Words

@main struct Hello: App {
    init() { print("PLACES", #word(0) + "|" + appPlace()) }
    var body: some Scene { WindowGroup { Text("Hello") } }
}
""")
        checks, output = self.work / "checks.json", self.work / "places"
        checks.write_text('{"start": [["expect", "Hello"]]}')
        output.mkdir()
        command = [*(start and start([self.source, checks, plan, self.work / "greetings"], output)),
                   ROOT / "swift-host/run", self.source, "--checks", checks, "--packages", plan, "--output", output / "host"]
        result = subprocess.run(command, capture_output=True, text=True, check=False)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        line, = (line for log in output.rglob("app.log") for line in log.read_text().splitlines() if line.startswith("PLACES "))
        macro, app = line.removeprefix("PLACES ").split("|")
        return macro.removesuffix(" 0").split(" "), app.split(" ")

    @unittest.skipUnless(shutil.which("swiftc"), "needs Swift")
    def test_a_macro_runs_with_the_rights_of_the_app(self):
        with mock.patch.dict(os.environ, {"XDG_CACHE_HOME": str(self.work / "cache")}):
            macro, app = self.place_of_macros()
        self.assertEqual(macro, app)
        self.assertEqual((macro[0], macro[1], macro[4]), (socket.gethostname(), f"{os.getuid()}:{os.getgid()}", "sees"))

    @unittest.skipUnless(os.getenv("VPHONE_TEST_SWIFT_DOCKER") == "1", "needs VPHONE_TEST_SWIFT_DOCKER=1")
    def test_a_macro_of_a_build_in_a_container_runs_in_it(self):
        with mock.patch.dict(os.environ, {"XDG_CACHE_HOME": str(self.work / "cache")}):
            macro, app = self.place_of_macros(vphone_swift.docker)
        self.assertEqual(macro, app)
        self.assertNotEqual(macro[0], socket.gethostname())
        self.assertEqual(macro[1:], [f"{os.getuid()}:{os.getgid()}", ",".join(["0000000000000000"] * 5 + ["1"]), "lo", "blind"])

    def test_the_output_names_the_macros_that_run(self):
        data = json.loads(self.macros().read_text())
        packages = {name: (Path(folder), manifest) for name, (folder, manifest) in data["packages"].items()}
        builder = thirdparty.Builder(packages, {}, None, [], [])
        self.assertEqual(thirdparty.remarks(builder, ["Greetings"]), ["Code of packages that runs during the build: Plugin (greetings)"])
        self.assertEqual(thirdparty.remarks(builder, ["Wording"]), [])

    @unittest.skipUnless(shutil.which("swiftc"), "needs Swift")
    def test_the_c_libraries_of_the_system(self):
        """ZIPFoundation and GRDB have a module map of their own for each, Gzip a target in C. The app imports Apple's modules."""
        plan = self.package(**{"Sources/Words/Words.swift": """import CSmall
import CSQL
import CZlib
import Foundation
public func word(_ n: Int) -> String {
    let given = Array("Hello \\(n)".utf8)
    var (packed, size) = ([UInt8](repeating: 0, count: 99), uLong(99))
    guard CZlib.compress(&packed, &size, given, uLong(given.count)) == Z_OK, crc32(0, given, 5) == small_sum() else { return "not packed" }
    var (text, length) = ([UInt8](repeating: 0, count: 99), uLong(99))
    guard uncompress(&text, &length, packed, size) == Z_OK else { return "not read" }
    var base: OpaquePointer?
    guard sqlite3_open(":memory:", &base) == SQLITE_OK, limit() == 7 else { return "not opened" }
    defer { sqlite3_close(base) }
    return String(decoding: text.prefix(Int(length)), as: UTF8.self)
}
""", "Sources/CSQL/module.modulemap": 'module CSQL [system] {\n    header "shim.h"\n    link "sqlite3"\n    export *\n}\n',
                               "Sources/CSQL/shim.h": "#include <sqlite3.h>\nstatic inline int limit(void) { return SQLITE_FULL - 6; }\n",
                               "Sources/CZLib/module.modulemap": 'module CZlib { header "shim.h" link "z" export * }\n',
                               "Sources/CZLib/shim.h": "#import <zlib.h>\n",
                               "Sources/CSmall/small.c": '#include "small.h"\n#include <zlib.h>\n'
                                                         'unsigned long small_sum(void) { return crc32(0, (const unsigned char *)"Hello", 5); }\n',
                               "Sources/CSmall/include/small.h": "unsigned long small_sum(void);\n",
                               "Sources/CSmall/include/module.modulemap": 'module CSmall {\n    header "small.h"\n    link "z"\n}\n'})
        data = json.loads(plan.read_text())
        targets = data["packages"]["greetings"][1]["targets"]
        targets[1]["dependencies"] = [{"byName": [name, None]} for name in ("CSQL", "CZLib", "CSmall")]
        targets += [{"name": "CSQL", "type": "system"}, {"name": "CZLib", "type": "system"}, {"name": "CSmall", "type": "regular"}]
        plan.write_text(json.dumps(data))
        self.source.write_text("""import Greetings
import SQLite3
import SwiftUI
import zlib

@main struct Hello: App {
    @State private var count = 0
    var saved: Int32 {
        var (base, query): (OpaquePointer?, OpaquePointer?)
        sqlite3_open_v2(":memory:", &base, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil)
        sqlite3_exec(base, "create table t (n integer); insert into t values (20), (22)", nil, nil, nil)
        sqlite3_prepare_v2(base, "select sum(n) from t", -1, &query, nil)
        defer { sqlite3_finalize(query); sqlite3_close(base) }
        return sqlite3_step(query) == SQLITE_ROW ? sqlite3_column_int(query, 0) : -1
    }
    var body: some Scene {
        WindowGroup {
            Button(Greeting(count: count).text) { count += 1 }
            Text("sum \\(saved)")
            Text("check \\(adler32(1, Array("Wikipedia".utf8), 9))")
        }
    }
}
""")
        built = self.run_app(plan, "system", steps=[["expect", "Hello 0"], ["tap", "Hello 0"], ["expect", "Hello 1"], ["expect", "sum 42"], ["expect", "check 300,286,872"]])
        self.assertTrue(built["ok"], built)
        (self.work / "greetings/Sources/CSQL/module.modulemap").write_text('module CSQL { header "shim.h" link "ssh2" export * }\n')
        with self.assertRaisesRegex(ValueError, "package CSQL needs the system library ssh2"):
            thirdparty.Packages(plan)

    def test_a_library_that_a_package_takes_only_on_linux(self):
        """ZIPFoundation 0.9.21 names zlib so, and its module map doesn't link it."""
        plan = self.package(**{"Sources/CZLib/module.modulemap": 'module CZlib { header "shim.h" export * }\n', "Sources/CZLib/shim.h": "#include <zlib.h>\n"})
        data = json.loads(plan.read_text())
        targets = data["packages"]["greetings"][1]["targets"]
        linux = {"platformNames": ["linux", "android"]}
        targets[1]["dependencies"] = [{"target": ["CZLib", linux]}, {"product": ["Crypto", "swift-crypto", None, linux]}]
        targets[1]["settings"] = [{"tool": "linker", "kind": {"linkedLibrary": {"_0": "z"}}, "condition": linux},
                                  {"tool": "linker", "kind": {"linkedLibrary": {"_0": "zlib"}}, "condition": {"platformNames": ["windows"]}}]
        targets.append({"name": "CZLib", "type": "system"})
        plan.write_text(json.dumps(data))
        packages = thirdparty.Packages(plan)
        self.assertEqual([name for _, name in packages.order], ["CZLib", "Words", "Greetings"])
        self.assertEqual(packages.linked(("greetings", "Words")), ["z"])

    def test_what_foundation_offers_on_ios(self):
        for given, wanted in (("import Foundation\n@Observable class A {}\n", "import Foundation; import Observation\n@Observable class A {}\n"),
                              ("import Foundation\nimport SwiftUI\n@Observable class A {}\n", None), ("import Foundation\nclass A {}\n", None),
                              ("public import Foundation\nclass A: ObservableObject {}\n",
                               "public import Foundation; public import protocol Combine.ObservableObject; public import struct Combine.Published\nclass A: ObservableObject {}\n"),
                              ("import Foundation\nimport protocol Combine.ObservableObject\nclass A: ObservableObject {}\n", None)):
            self.source.write_text(given)
            self.assertEqual(thirdparty.portable(self.source), wanted or given)

    def test_a_file_that_may_be_nil(self):
        self.source.write_text("if append {\n    fseeko(result, 0, SEEK_END)\n}\n")
        self.assertEqual(thirdparty.portable(self.source), "if append, let result {\n    fseeko(result, 0, SEEK_END)\n}\n")

    @unittest.skipUnless(shutil.which("swiftc"), "needs Swift")
    def test_an_app_uses_a_package(self):
        with mock.patch.dict(os.environ, {"XDG_CACHE_HOME": str(self.work / "cache")}):
            built = self.run_app(self.package(), "one")
            self.assertTrue(built["ok"], built)
            self.assertEqual(self.run_app(self.package(), "two")["build"], "hit")
            changed = self.package(**{"Sources/Words/Words.swift": 'public func word(_ n: Int) -> String { "Bye \\(n)" }\n'})
            self.assertIn("Hello 0", self.run_app(changed, "three")["first_failure"]["error"])
            broken = self.package(**{"Sources/Words/Words.swift": "public func word(_ n: Int) -> Strin { }\n"})
            self.assertRegex(self.run_app(broken, "four")["error"], r"package Words does not compile: 1 errors, first Words\.swift:1: cannot find type 'Strin'")

    @unittest.skipUnless(shutil.which("swiftc"), "needs Swift")
    def test_an_app_and_its_package_share_their_titles(self):
        """One of them only puts numbers in texts, the other has keys to translate. Both ask for titles."""
        app = APP.replace("Button(", 'NavigationView { Button(').replace("{ count += 1 }", '{ count += 1 }.navigationBarTitle("Greetings") }')
        key = 'let key: LocalizedStringKey = "Count"\n'
        for name, mine, theirs in (("app", key, ""), ("package", "", f"import SwiftUI\n{key}")):
            with self.subTest(name):
                self.source.write_text(app.replace("@main", 'func label(_ n: Int) -> String { "No. \\(n)" }\n' + mine + "@main"))
                built = self.run_app(self.package(**{"Sources/Greetings/Two/Text.swift": theirs or "func unused() {}\n"}), name)
                self.assertTrue(built["ok"], built)

    @unittest.skipUnless(shutil.which("swiftc"), "needs Swift")
    def test_a_package_gets_icu_if_it_may_ask_it(self):
        """The app's own files name nothing that needs ICU, and the linker doesn't see that a URL does."""
        plan = self.package(**{"Sources/Words/Words.swift": """import Foundation
public func word(_ n: Int) -> String {
    let address = URL(string: "https://b\u00fccher.example")?.absoluteString
    return address == "https://xn--bcher-kva.example" ? "Hello \\(n)" : address ?? "no address"
}
"""})
        built = self.run_app(plan, "names")
        self.assertTrue(built["ok"], built)

    @unittest.skipUnless(shutil.which("swiftc"), "needs Swift")
    def test_an_app_and_its_package_have_swift_data_models(self):
        """The app and the package each have a model. The app keeps both, in a normal build and while --hot patches it."""
        notes = """import Foundation
import SwiftData
@Model public final class Note {
    @Attribute(.unique) public var text: String
    public var stars = 0
    public init(_ text: String) { self.text = text }
}
public func starred(_ context: ModelContext) throws -> [Note] {
    try context.fetch(FetchDescriptor<Note>(predicate: #Predicate { $0.stars > 0 }, sortBy: [SortDescriptor(\\Note.text)]))
}
"""
        app = """import Greetings
import SwiftData
import SwiftUI
@Model final class Plant {
    var name: String
    init(_ name: String) { self.name = name }
}
@main struct Hello: App {
    var body: some Scene { WindowGroup { Root() }.modelContainer(for: [Plant.self, Note.self], inMemory: true) }
}
struct Root: View {
    @Query private var plants: [Plant]
    @Query(sort: \\Note.text) private var notes: [Note]
    @Environment(\\.modelContext) private var context
    private var summary: String { "\\(plants.count) plants, \\(notes.map(\\.text)), \\(try! starred(context).count) starred" }
    var body: some View {
        VStack {
            Text(summary)
            Button("Add") { context.insert(Plant("Fern")); context.insert(Note("water it")); try! context.save() }
            Button("Star") { notes[0].stars += 1 }
        }
    }
}
"""
        only = "import Greetings\nimport SwiftUI\n@main struct Hello: App { var body: some Scene { WindowGroup { Text(Note(\"kept\").text) } } }\n"
        plan = self.package(**{"Sources/Greetings/One/Text.swift": notes, "Sources/Words/Words.swift": "public let word = 1\n"})
        checks = self.work / "checks.json"

        def run(steps, name):
            checks.write_text(json.dumps({"check": steps}))
            result = subprocess.run([ROOT / "swift-host/run", self.source, "--checks", checks, "--packages", plan, "--output", self.work / name],
                                    capture_output=True, text=True, check=False)
            built = json.loads(result.stdout)
            self.assertTrue(built["ok"], built)

        with mock.patch.dict(os.environ, {"XDG_CACHE_HOME": str(self.work / "cache")}):
            self.source.write_text(only)
            run([["expect", "kept"]], "package only")
            self.source.write_text(app)
            run([["expect", "0 plants, [], 0 starred"], ["tap", "Add"], ["expect", '1 plants, ["water it"], 0 starred'],
                 ["tap", "Star"], ["expect", '1 plants, ["water it"], 1 starred']], "both")
            start = ("import sys; from pathlib import Path; sys.path[:0] = sys.argv[1:3]; import vphone_swift; plan = Path(sys.argv[3]); "
                     "vphone_swift.package_plan = lambda args: (plan, [plan]); sys.argv[1:] = ['explore', '--live', '--hot', sys.argv[4]]; "
                     "sys.exit(vphone_swift.main())")
            process = subprocess.Popen([sys.executable, "-c", start, ROOT / "tools", ROOT / "swift-host", plan, self.source],
                                       text=True, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)

            def stop():
                # Killed, it would leave behind the compiler it keeps ready, which then still writes into the test's folder.
                try:
                    process.communicate(timeout=60)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.communicate()

            self.addCleanup(stop)

            def send(*step):
                process.stdin.write(json.dumps(step) + "\n")
                process.stdin.flush()
                return json.loads(process.stdout.readline() or json.dumps({"ended": process.stderr.read()}))

            self.assertTrue(json.loads(process.stdout.readline() or json.dumps({"ok": process.stderr.read()}))["ok"] is True)
            self.assertTrue(send("tap", "Add")["ok"])
            self.source.write_text(app.replace(" plants, ", " in pots, "))
            self.assertEqual(send("reload").get("reload"), "patched")
            self.assertTrue(send("expect", '1 in pots, ["water it"], 0 starred')["ok"])
            self.source.write_text(app.replace("var name: String\n", "var name: String\n    var age = 0\n"))
            self.assertEqual(send("reload").get("reload"), "restarted")
            self.assertTrue(send("expect", "0 plants, [], 0 starred")["ok"])

    @unittest.skipUnless(shutil.which("swiftc"), "needs Swift")
    def test_a_lock_taken_twice_stops_the_app(self):
        self.source.write_text("""import os
import SwiftUI
@main struct Locks: App {
    let lock = os_unfair_lock_t.allocate(capacity: 1)
    init() { lock.initialize(to: os_unfair_lock()) }
    var body: some Scene {
        WindowGroup {
            Button("Once") { os_unfair_lock_lock(lock); os_unfair_lock_unlock(lock) }
            Button("Twice") { os_unfair_lock_lock(lock); os_unfair_lock_lock(lock) }
            Button("Never") { os_unfair_lock_unlock(lock) }
        }
    }
}
""")
        checks = self.work / "checks.json"
        for name, message in (("Once", None), ("Twice", "already held by this thread"), ("Never", "not held by this thread")):
            with self.subTest(name):
                checks.write_text(json.dumps({"lock": [["tap", name], ["tap", name], ["expect", "Once"]]}))
                result = subprocess.run([ROOT / "swift-host/run", self.source, "--checks", checks, "--output", self.work / name],
                                        capture_output=True, text=True, check=False)
                self.assertEqual(json.loads(result.stdout)["ok"], message is None, result.stdout)
                if message:
                    self.assertNotIn("Timed out", result.stdout)
                    self.assertIn(message, next((self.work / name).rglob("app.log")).read_text())

    def test_a_package_without_a_side_for_linux_is_built_for_a_phone(self):
        check = "#if os(iOS) || os(macOS)\nlet phone = true\n#elseif targetEnvironment(simulator)\n#endif\n"
        for more, expected in (("", check.replace("os(iOS)", "os(Linux)").replace("targetEnvironment(simulator)", "os(Linux)")),
                               ("#if os(Linux)\n#endif\n", check + "#if os(Linux)\n#endif\n")):
            with self.subTest(more):
                packages = thirdparty.Packages(self.package(**{"Sources/Words/Words.swift": check + more}))
                self.assertEqual([text for _, text in packages.changed(("greetings", "Words"))], [expected])

    @unittest.skipUnless(shutil.which("swiftc") and os.getenv("VPHONE_TEST_PACKAGES") == "1", "needs Swift and VPHONE_TEST_PACKAGES=1")
    def test_a_project_whose_package_has_resources(self):
        """The web engine's example, whose package reads its prices from a file."""
        example, checks = ROOT / "tests/fixtures/web", self.work / "checks.json"
        checks.write_text(json.dumps({"order": json.loads((example / "orders.json").read_text())["order"],
                                      "about": [["tap", "About"], ["expect", "3 teas cost 7.5"]]}))
        result = subprocess.run([ROOT / "vphone", "swift", example / "Orders.xcodeproj", "--checks", checks, "--output", self.work / "orders"],
                                capture_output=True, text=True, check=False)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    @unittest.skipUnless(shutil.which("swiftc"), "needs Swift")
    def test_a_package_finds_its_own_resources(self):
        """Its bundle has a color and strings that the app lacks, and the files are where its Package.swift puts them."""
        contents = '{"info": {"author": "xcode", "version": 1}'
        plan = self.package([{"path": "Data", "rule": {"process": {}}}, {"path": "Rules", "rule": {"copy": {}}}], **{
            "Sources/Words/Data/deep/word.txt": "Hello",
            "Sources/Words/Rules/deep/end.txt": "!",
            "Sources/Words/en.lproj/Localizable.strings": '"greeting" = "Hello";\n',
            "Sources/Words/fr.lproj/Localizable.strings": '"greeting" = "Bonjour";\n',
            "Sources/Words/Looks.xcassets/Contents.json": contents + "}",
            "Sources/Words/Looks.xcassets/Kit/Contents.json": contents + ', "properties": {"provides-namespace": true}}',
            "Sources/Words/Looks.xcassets/Kit/ink.colorset/Contents.json": contents + ', "colors": [{"idiom": "universal", "color": '
                '{"color-space": "srgb", "components": {"red": "0x12", "green": "0x34", "blue": "0x56", "alpha": "1.000"}}}]}',
            "Sources/Words/Looks.xcassets/mark.imageset/Contents.json": contents + ', "images": [{"idiom": "universal", "filename": "mark.svg"}]}',
            "Sources/Words/Looks.xcassets/mark.imageset/mark.svg":
                '<svg xmlns="http://www.w3.org/2000/svg" width="12" height="8"><rect width="12" height="8"/></svg>',
            "Sources/Words/Words.swift": """import SwiftUI
public func word(_ n: Int) -> String {
    let bundle = Bundle.module
    let file = bundle.url(forResource: "word", withExtension: "txt")!
    let end = bundle.url(forResource: "end", withExtension: "txt", subdirectory: "Rules/deep")!
    return "\\(try! String(contentsOf: file, encoding: .utf8)) \\(n)\\(try! String(contentsOf: end, encoding: .utf8))"
}
public struct Mark: View {
    public init() {}
    public var body: some View {
        Text("greeting", bundle: .module).foregroundColor(Color("Kit/ink", bundle: .module))
        Text(String(localized: "greeting", bundle: .module) + "?")
        Text(String(localized: "missing", bundle: .module))
        Image("mark", bundle: .module)
    }
}
"""})
        self.source.write_text(APP.replace("import Greetings", "import Greetings\nimport Words").replace("            Button", "            Mark()\n            Button"))
        data = json.loads(plan.read_text())
        data["modules"].append("Words")
        plan.write_text(json.dumps(data))
        for name, options, word in (("plain", (), "Hello"), ("french", ("--package-language", "fr"), "Bonjour")):
            with self.subTest(name):
                result = self.run_app(plan, name, *options, steps=[["expect", text] for text in ("Hello 0!", "missing", word, f"{word}?")])
                self.assertTrue(result["ok"], result)
                trace = json.loads(next((self.work / name).rglob("trace.json")).read_text())
                shown = json.dumps(trace["frames"][-1]["tree"])
                self.assertIn("#123456", shown)
                self.assertRegex(shown, r'"file": "[0-9a-f]{24}\.svg"')
                self.assertEqual(len(list((self.work / name / "assets").glob("*.svg"))), 1)
        data["packages"]["greetings"][1]["targets"][1]["resources"].append({"path": "Gone", "rule": {"process": {}}})
        plan.write_text(json.dumps(data))
        with self.assertRaisesRegex(ValueError, "package Words has no Gone"):
            thirdparty.Packages(plan)


if __name__ == "__main__":
    unittest.main()
