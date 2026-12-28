"""Swift packages on the default host: which version is built, what is refused, and an app that uses one."""

import json
import os
import shutil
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

    def package(self, **files):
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
                                {"name": "Words", "type": "regular"}, {"name": "Tests", "type": "test"}]}
        plan = self.work / "plan.json"
        plan.write_text(json.dumps({"modules": ["Greetings"], "problems": {}, "notes": [], "packages": {"greetings": [str(folder), manifest]}}))
        return plan

    def run_app(self, plan, name):
        checks = self.work / "checks.json"
        checks.write_text('{"count": [["expect", "Hello 0"], ["tap", "Hello 0"], ["expect", "Hello 1"]]}')
        result = subprocess.run([ROOT / "swift-host/run", self.source, "--checks", checks, "--packages", plan, "--output", self.work / name],
                                capture_output=True, text=True, check=False)
        return json.loads(result.stdout)

    def test_an_old_alamofire_is_replaced_and_said(self):
        least, commit = thirdparty.LINUX["alamofire"]
        for given, recorded in ((wanted(remote=[remote(minimumVersion="5.0.0")]), {}), (wanted(pods=[("Alamofire", "5.1", False)]), {}),
                                (wanted(remote=[remote(minimumVersion="5.0.0")], pins={remote()["url"].lower(): "a" * 40}),
                                 {remote()["url"].lower(): "5.4.3"})):
            with self.subTest(given):
                chosen, notes = thirdparty.newer(given, recorded)
                item = chosen["remote"][0]
                self.assertEqual(chosen["pins"].get(item["url"].lower()) or item["requirement"].get("revision"), commit)
                self.assertRegex(notes[0], rf"^Alamofire {least} in place of 5\.")
        kept = wanted(remote=[remote(minimumVersion="5.9.1")], pods=[("Other", "0.1", True)])
        self.assertEqual(thirdparty.newer(kept, {}), (kept, []))
        chosen, notes = thirdparty.newer(wanted(pods=[("Alamofire", "4.9.0", True)]), {})
        self.assertEqual((chosen["pods"], chosen["remote"], notes), ([], [], []))
        self.assertIn("4.9.0 does not compile on Linux", chosen["problems"]["Alamofire"])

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

    def test_the_project_reader_accepts_packages_and_cocoapods(self):
        bundle = self.work / "Hello.xcodeproj"
        bundle.mkdir()
        seen = []
        (bundle / "project.pbxproj").write_text(PROJECT)
        sources, _ = xcode_sources.resolve(bundle, visit=lambda project, target: seen.extend(project.packages))
        self.assertEqual(sources, [self.source])
        self.assertEqual(fetch.named(self.work, seen)["remote"], [remote(kind="upToNextMajorVersion", minimumVersion="5.4.0")])
        for old, new, message in (("[CP] Check", "Check", "PBXShellScript"), ("Pods-Hello.release", "Mine", "baseConfiguration"),
                                  ("Pods_Hello.framework", "Closed.framework", "linked frameworks"),
                                  ("XCRemoteSwift", "Other", "packageReferences")):
            with self.subTest(new):
                (bundle / "project.pbxproj").write_text(PROJECT.replace(old, new))
                with self.assertRaisesRegex(ValueError, message):
                    xcode_sources.resolve(bundle)

    def test_a_package_takes_its_way_without_security(self):
        self.source.write_text("#if canImport(Security) && canImport(Combine)\nimport Security\n#endif\n")
        self.assertEqual(thirdparty.portable(self.source), "#if false && canImport(Combine)\nimport Security\n#endif\n")

    def test_what_is_not_swift_is_refused(self):
        with self.assertRaisesRegex(ValueError, "package Words is not only Swift: words.c"):
            thirdparty.Packages(self.package(**{"Sources/Words/words.c": "int n;"}))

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


if __name__ == "__main__":
    unittest.main()
