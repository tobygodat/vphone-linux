"""Exercise Xcode target membership through the Linux Swift CLI."""

import csv
import json
import os
import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
FIXTURE = ROOT / "tests/fixtures/SwiftProject"
BUNDLE = "Lap Book.xcodeproj"
METADATA = Path(BUNDLE) / "project.pbxproj"
SYNC = (FIXTURE / METADATA).read_text()
EXPLICIT = SYNC[:SYNC.index("        book =")] + """
        book = {isa = PBXGroup; path = "Lap Book"; children = (views, entry); sourceTree = "<group>"; };
        views = {isa = PBXGroup; path = Views; children = (screen, old); sourceTree = "<group>"; };
        screen = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = "Lap Count.swift"; sourceTree = "<group>"; };
        old = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = "Old Timer.swift"; sourceTree = "<group>"; };
        entry = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = LapBook.swift; sourceTree = "<group>"; };
        a = {isa = PBXBuildFile; fileRef = entry; };
        b = {isa = PBXBuildFile; fileRef = screen; };
""" + SYNC[SYNC.index("        specs ="):].replace("fileSystemSynchronizedGroups = (book,);", "").replace(
    "PBXSourcesBuildPhase; files = ()", "PBXSourcesBuildPhase; files = (b, a)"
)
TOOLCHAIN = ["--docker"] if os.getenv("VPHONE_TEST_SWIFT_DOCKER") == "1" else []


class SwiftProject(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.work = Path(tmp.name)
        self.root = shutil.copytree(FIXTURE, self.work / "local, project")
        self.cli = ROOT / "vphone"
        self.env = dict(os.environ, XDG_CACHE_HOME=str(self.work / "cache"))

    def invoke(self, *flags, status=2):
        result = subprocess.run([self.cli, "swift", BUNDLE, *flags, "--checks", "checks.json", "--json"],
                                env=self.env, cwd=self.root, capture_output=True, text=True, check=False)
        self.assertEqual(result.returncode, status, result.stdout + result.stderr)
        return json.loads(result.stdout)

    @unittest.skipUnless(TOOLCHAIN or shutil.which("swiftc"), "needs Swift or VPHONE_TEST_SWIFT_DOCKER=1")
    def test_both_shapes_in_linux_archive(self):
        archive = self.work / "runner.tar.gz"
        subprocess.run([ROOT / "tools/package-runner.sh", "--linux-only", archive], check=True)
        subprocess.run(["tar", "xf", archive], cwd=self.work, check=True)
        self.cli = self.work / "vphone"
        assets = self.root / "Lap Book/Assets.xcassets"
        assets.mkdir()
        (assets / "NotCode.swift").write_text('#error("Asset")')
        traces = []
        names = ["Lap Book/LapBook.swift", "Lap Book/Views/Lap Count.swift"]
        for text in (SYNC, EXPLICIT):
            (self.root / METADATA).write_text(text)
            summary = self.invoke(*TOOLCHAIN, status=0)
            self.assertEqual(summary["project"]["target"], "Lap Book")
            self.assertCountEqual(summary["project"]["sources"], names)
            host = Path(summary["output"])
            self.assertEqual(summary, json.loads((host.parent / "summary.json").read_bytes()))
            traces.append(json.loads((host / "0001/trace.json").read_bytes()))
            self.assertEqual((self.root / METADATA).read_text(), text)
        self.assertEqual(*traces)
        self.assertEqual(traces[0]["completed"], 3)
        (self.root / names[1]).write_text((self.root / names[1]).read_text().replace("+= 1", "+= 2"))
        failed = self.invoke(*TOOLCHAIN, status=1)["first_failure"]
        self.assertEqual(failed["failed_step"], 3)
        self.assertIn("Laps: 2", failed["error"])

    @unittest.skipUnless(TOOLCHAIN or shutil.which("swiftc"), "needs Swift or VPHONE_TEST_SWIFT_DOCKER=1")
    def test_language_mode_and_isolation_come_from_the_project(self):
        (self.root / "Lap Book/Views/Lap Count.swift").write_text("""import SwiftUI
final class Lap: ObservableObject {
    @Published private(set) var count = 0
    func finish() { count += 1 }
}
struct LapCount {
    @StateObject var lap = Lap()
}
extension LapCount: View {
    var body: some View {
        Text("Laps: \\(lap.count)")
        Button("Finish lap", action: lap.finish)
    }
}
""")
        rejects = True
        if not TOOLCHAIN:
            version = subprocess.check_output(["swiftc", "--version"], text=True)
            rejects = tuple(map(int, re.search(r"Swift version (\d+)\.(\d+)", version).groups())) >= (6, 4)
        for settings, mode, isolation, accepted in [
            ("SWIFT_VERSION = 5.0;", "5", "nonisolated", True),
            ("SWIFT_VERSION = 6.0; SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor;", "6", "MainActor", True),
            ("SWIFT_VERSION = 6.0;", "6", "nonisolated", not rejects),
            ("", "6", "nonisolated", not rejects),
        ]:
            with self.subTest(settings=settings):
                (self.root / METADATA).write_text(SYNC.replace("buildSettings = {", "buildSettings = {" + settings))
                summary = self.invoke(*TOOLCHAIN, status=0 if accepted else 2)
                self.assertEqual((summary["project"]["swift_version"], summary["project"]["default_isolation"]),
                                 (mode, isolation))
                if not accepted:
                    self.assertIn("memberwise initializer for 'LapCount' cannot be both nonisolated and main actor-isolated",
                                  summary["error"])

    def test_language_settings_follow_xcode_precedence(self):
        self.env["PATH"] = "/usr/bin:/bin"
        shared = SYNC.replace("configs = {", """
        own = {isa = XCConfigurationList; buildConfigurations = (one, two); };
        one = {isa = XCBuildConfiguration; name = Debug; buildSettings = {SWIFT_VERSION = 5.0;}; };
        two = {isa = XCBuildConfiguration; name = Release; buildSettings = {}; };
        release = {isa = XCBuildConfiguration; name = Release; buildSettings = {SWIFT_VERSION = 5.0;}; };
        configs = {""", 1).replace("(debug,)", "(debug, release)").replace(
            "buildConfigurationList = configs;\n            dependencies", "buildConfigurationList = own;\n            dependencies"
        ).replace("buildSettings = {PRODUCT_NAME", "buildSettings = {SWIFT_VERSION = 6.0; PRODUCT_NAME")
        self.assertIn("own;", shared)
        (self.root / METADATA).write_text(shared)
        project = json.loads(subprocess.check_output(
            ["python3", "-c", "import json, sys; from pathlib import Path; from xcode_sources import resolve; "
             "print(json.dumps(resolve(Path(sys.argv[1]))[1]))", self.root / BUNDLE], cwd=ROOT / "tools", text=True))
        self.assertEqual(project["swift_version"], "5")
        for settings, diagnostic in [
            ("SWIFT_VERSION = 7.0;", "unsupported SWIFT_VERSION: 7.0"),
            ('SWIFT_VERSION = "$(MODE)";', "unsupported SWIFT_VERSION"),
            ('"SWIFT_VERSION[sdk=iphoneos*]" = 5.0;', "SWIFT_VERSION[sdk"),
            ("SWIFT_DEFAULT_ACTOR_ISOLATION = Database;", "SWIFT_DEFAULT_ACTOR_ISOLATION: Database"),
        ]:
            (self.root / METADATA).write_text(SYNC.replace("buildSettings = {", "buildSettings = {" + settings))
            self.assertIn(diagnostic, self.invoke()["error"])
        (self.root / METADATA).write_text(shared.replace("name = Release; buildSettings = {SWIFT_VERSION = 5.0;}",
                                                         "name = Release; buildSettings = {SWIFT_VERSION = 6.0;}"))
        self.assertIn("disagree on SWIFT_VERSION", self.invoke()["error"])

    def test_docker_receives_only_the_selected_app_files(self):
        docker = self.work / "docker"
        docker.write_text('#!/usr/bin/env python3\nimport json, sys\nprint(json.dumps({"args": sys.argv}))\nsys.exit(2)\n')
        docker.chmod(0o700)
        self.env["PATH"] = f"{self.work}:{self.env['PATH']}"
        for text in (SYNC, EXPLICIT):
            (self.root / METADATA).write_text(text)
            for flags in ([], ["--pack", "worker.tar.xz"]):
                result = self.invoke("--docker", *flags)
                args = result["args"]
                mounts = [next(csv.reader([a])) for a in args if a.startswith("type=bind,")]
                inputs = [m[1] for m in mounts if m[1].startswith(f"src={self.root}/") and "readonly" in m]
                names = ["Lap Book/LapBook.swift", "Lap Book/Views/Lap Count.swift"]
                self.assertCountEqual(inputs, [f"src={self.root / name}" for name in [*names, "checks.json"]])
                self.assertCountEqual(result["project"]["sources"], names)
                self.assertEqual("--portable" in args, bool(flags))

    @unittest.skipUnless(shutil.which("swiftc"), "exploration needs Swift on PATH")
    def test_record_project_and_reject_stale_membership(self):
        record = self.root / "recorded.json"
        command = [self.cli, "swift", "explore", BUNDLE, "--record", record]
        steps = [["tap", "Finish lap"], ["expect", "Laps: 1"]]
        result = subprocess.run(command, cwd=self.root, env=self.env, capture_output=True, text=True,
                                input="".join(json.dumps(step) + "\n" for step in steps), timeout=90)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(json.loads(record.read_bytes()), {"Recording": steps})
        record.replace(self.root / "checks.json")
        self.assertTrue(self.invoke(status=0)["ok"])
        for name in ("Lap Book/Views/New.swift", METADATA):
            with subprocess.Popen(command, cwd=self.root, env=self.env, text=True,
                                  stdin=subprocess.PIPE, stdout=subprocess.PIPE) as session:
                self.assertIn("Finish lap", session.stdout.readline())
                (self.root / name).touch()
                output, _ = session.communicate('["expect","Laps: 0"]\n', timeout=10)
                self.assertEqual(session.returncode, 2, output)
                self.assertIn("Stale", json.loads(output)["error"])
                self.assertFalse(record.exists())

    def test_invalid_membership_never_runs(self):
        for source, old, new, diagnostic in [
            (SYNC, "app /*", "app = {}; app /*", "duplicate"),
            (SYNC, "rootObject = project;", "rootObject = missing;", "missing"),
            (SYNC, '"Views/Old Timer.swift"', '"Views/Missing.swift"', "exception"),
            (SYNC, "path = Tests", 'path = "Lap Book/Tests"', "overlap"),
            (SYNC, "exceptions = (skip,);", "explicitFolders = (Views);", "explicitFolders"),
            (SYNC, "PBXSourcesBuildPhase;", "PBXSourcesBuildPhase; buildActionMask = 0;", "buildActionMask"),
            (SYNC, "dependencies = ();", "dependencies = (dependency);", "dependencies"),
            (SYNC, "buildRules = ();", "packageProductDependencies = (lib);", "packageProductDependencies"),
            (SYNC, "PBXFrameworksBuildPhase; files = ()", "PBXFrameworksBuildPhase; files = (lib)", "framework"),
            (SYNC, "PRODUCT_NAME", '"EXCLUDED_SOURCE_FILE_NAMES[sdk=iphoneos*]"', "EXCLUDED"),
            (SYNC, "name = Debug;", "baseConfigurationReference = cfg;", "baseConfiguration"),
            (SYNC, 'path = "Lap Book"', 'path = "../escape"', "path"),
            (SYNC, 'path = "Lap Book"', 'path = "/tmp"', "path"),
            (EXPLICIT, "files = (b, a)", "files = (b, a, b)", "duplicate"),
            (EXPLICIT, "path = Views", 'path = "$(SRCROOT)"', "path"),
            (EXPLICIT, "path = LapBook.swift", 'path = "../../Other.swift"', "path"),
            (EXPLICIT, "fileRef = entry", "fileRef = absent", "absent"),
            (EXPLICIT, "children = (views, entry)", "children = (views, entry, screen)", "parent"),
            (EXPLICIT, "sourcecode.swift", "sourcecode.c.objc", "Swift"),
            (EXPLICIT, "files = (b, a)", "files = ()", "no Swift"),
        ]:
            with self.subTest(change=new):
                self.assertIn(old, source)
                (self.root / METADATA).write_text(source.replace(old, new))
                self.assertIn(diagnostic.lower(), self.invoke()["error"].lower())
        self.assertFalse((self.root / "runs").exists())
        self.assertFalse((self.root / "ran").exists())

    def read(self, text, target=None):
        """What the reader chooses from this project, without a build."""
        (self.root / METADATA).write_text(text)
        result = subprocess.run(
            ["python3", "-c", "import json, sys; from pathlib import Path; from xcode_sources import resolve; "
             "print(json.dumps(resolve(Path(sys.argv[1]), target=json.loads(sys.argv[2]))[1]))",
             self.root / BUNDLE, json.dumps(target)], cwd=ROOT / "tools", capture_output=True, text=True, check=False)
        return json.loads(result.stdout) if result.returncode == 0 else result.stderr.splitlines()[-1]

    def beside(self, kind, settings="", name="Other", waits=""):
        """The project with one more target."""
        return SYNC.replace("targets = (tests, app,)", "targets = (other, tests, app,)").replace(
            "dependencies = ();", f"dependencies = ({waits});", 1).replace("        configs = {", f"""
        waits = {{isa = PBXTargetDependency; target = other; }};
        other = {{isa = PBXNativeTarget; name = "{name}"; productType = "com.apple.product-type.{kind}"; buildConfigurationList = others; }};
        others = {{isa = XCConfigurationList; buildConfigurations = (another,); }};
        another = {{isa = XCBuildConfiguration; name = Debug; buildSettings = {{{settings}}}; }};
        configs = {{""", 1)

    def test_the_iphone_app_is_chosen_among_targets(self):
        self.assertNotIn("left_out", self.read(SYNC))
        for kind, settings in (("app-extension", ""), ("application.watchapp2", ""), ("framework", ""), ("application", "SDKROOT = macosx;"),
                               ("application", "SDKROOT = watchos;"),
                               ("application", 'SDKROOT = xros; SUPPORTED_PLATFORMS = "xros xrsimulator";')):
            for waits in ("", "waits,"):
                with self.subTest(kind=kind, settings=settings, waits=waits):
                    project = self.read(self.beside(kind, settings, waits=waits))
                    self.assertEqual((project["target"], project["left_out"]), ("Lap Book", ["target Other"]))
        both = self.beside("application", 'SDKROOT = auto; SUPPORTED_PLATFORMS = "iphoneos iphonesimulator macosx";')
        self.assertEqual(self.read(both)["target"], "Lap Book")  # It has the project's name.
        both = both.replace('name = "Lap Book"', "name = Laps")
        self.assertIn("found 2. Choose one with --target: 'Laps', 'Other'", self.read(both))
        self.assertEqual(self.read(both, "Laps")["left_out"], ["target Other"])
        self.assertIn("one app target named 'Shop', found 0", self.read(both, "Shop"))
        # A target without settings of its own names no system.
        bare = SYNC.replace("bundle.unit-test", "application").replace('name = "Lap Book"', "name = Laps")
        self.assertIn("found 2. Choose one with --target: 'Laps', 'Tests'", self.read(bare))
        self.assertIn("no Swift sources in app target: ", self.read(EXPLICIT.replace("path = LapBook.swift", "path = Gone.swift").replace(
            'path = "Lap Count.swift"', "path = Away.swift")))

    @unittest.skipUnless(shutil.which("swiftc"), "needs Swift")
    def test_the_projects_own_frameworks_are_built(self):
        """Storage has the model, whose classes have names that the app uses for its own types. It needs Rules, which the app never imports."""
        files = {
            "Lap Book/LapBook.swift": """import Storage
import SwiftUI
struct Lap { let name: String }
@main struct LapBook: App {
    @State private var laps: [Lap] = []
    var body: some Scene {
        WindowGroup {
            Text("Laps: \\(laps.map(\\.name).joined(separator: " "))")
            Button("Finish lap") { laps = try! Store.shared.finish().map { Lap(name: $0.name) } }
        }
    }
}
""",
            "Lap Book/Views/Lap Count.swift": "import Foundation\n",
            "Storage/Store.swift": """import CoreData
import Rules
@objc(SPTLap) public class Lap: NSManagedObject { @NSManaged public var name: String }
public final class Store {
    public static let shared = Store()
    let container: NSPersistentContainer
    init() {
        let model = NSManagedObjectModel(contentsOf: Bundle(for: Store.self).url(forResource: "Book", withExtension: "momd")!)!
        container = NSPersistentContainer(name: "Book", managedObjectModel: model)
        container.loadPersistentStores { _, _ in }
    }
    public func finish() throws -> [Lap] {
        let laps = NSFetchRequest<Lap>(entityName: "Lap")
        laps.sortDescriptors = [NSSortDescriptor(keyPath: \\Lap.name, ascending: true)]
        let before = try container.viewContext.count(for: laps)
        let lap = Lap(context: container.viewContext)
        lap.name = title(before)
        try container.viewContext.save()
        return try container.viewContext.fetch(laps)
    }
}
""",
            "Storage/Book.xcdatamodeld/Book.xcdatamodel/contents": """<?xml version="1.0"?><model><entity name="Lap" representedClassName=".Lap">
<attribute name="name" attributeType="String"/></entity></model>""",
            "Rules/Rules.swift": 'public func title(_ n: Int) -> String { "No\\(n)" }\n',
        }
        for name, text in files.items():
            (self.root / name).parent.mkdir(parents=True, exist_ok=True)
            (self.root / name).write_text(text)
        (self.root / "checks.json").write_text(json.dumps({"laps": [["tap", "Finish lap"], ["tap", "Finish lap"], ["expect", "Laps: No0 No1"]]}))
        (self.root / METADATA).write_text(SYNC.replace("targets = (tests, app,)", "targets = (tests, app, storage, rules,)").replace(
            "dependencies = ();", "dependencies = (waits,);", 1).replace("children = (book, specs)", "children = (book, specs, store, rule)").replace(
            "        configs = {", """        waits = {isa = PBXTargetDependency; target = storage; };
        waitsToo = {isa = PBXTargetDependency; target = rules; };
        store = {isa = PBXFileSystemSynchronizedRootGroup; path = Storage; sourceTree = "<group>"; };
        rule = {isa = PBXFileSystemSynchronizedRootGroup; path = Rules; sourceTree = "<group>"; };
        storage = {isa = PBXNativeTarget; name = Storage; productType = "com.apple.product-type.framework"; fileSystemSynchronizedGroups = (store,);
                   buildConfigurationList = five; dependencies = (waitsToo,); buildRules = (); buildPhases = (sources, resources); };
        rules = {isa = PBXNativeTarget; name = Rules; productType = "com.apple.product-type.framework"; fileSystemSynchronizedGroups = (rule,);
                 buildConfigurationList = five; dependencies = (); buildRules = (); buildPhases = (sources, resources); };
        five = {isa = XCConfigurationList; buildConfigurations = (old,); };
        old = {isa = XCBuildConfiguration; name = Debug; buildSettings = {SWIFT_VERSION = 5.0; }; };
        configs = {""", 1))
        project = self.invoke(status=0)["project"]
        self.assertEqual((project["frameworks"], project.get("left_out")), (["Rules", "Storage"], None))

    @unittest.skipUnless(shutil.which("swiftc"), "needs Swift")
    def test_an_app_starts_in_main_swift_and_names_its_own_module(self):
        (self.root / "Lap Book/LapBook.swift").write_text("""import SwiftUI
import UIKit
class Delegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        window = UIWindow(frame: UIScreen.main.bounds)
        window?.rootViewController = UIHostingController(rootView: Laps())
        window?.makeKeyAndVisible()
        return true
    }
}
struct Laps: View {
    @State private var count = 0
    var body: some View {
        Text("Laps: \\(Count(n: count).text)")
        Button("Finish lap") { count += 1 }
    }
}
""")
        (self.root / "Lap Book/Views/Lap Count.swift").write_text(
            'struct Count { let n: Int }\nextension Lap_Book.Count { var text: String { "No\\(n)" } }\n')
        (self.root / "Lap Book/main.swift").write_text("""import UIKit
let isTesting = NSClassFromString("XCTestCase") != nil
let name = isTesting ? "Tests" : NSStringFromClass(Delegate.self)
_ = UIApplicationMain(CommandLine.argc, CommandLine.unsafeArgv, nil, name)
""")
        (self.root / "checks.json").write_text(json.dumps({"laps": [["expect", "Laps: No0"], ["tap", "Finish lap"], ["expect", "Laps: No1"]]}))
        for version in ("5.0", "6.0"):
            with self.subTest(version=version):
                (self.root / METADATA).write_text(SYNC.replace("buildSettings = {", f"buildSettings = {{SWIFT_VERSION = {version};"))
                self.invoke(status=0)

    def test_what_is_left_out_is_named(self):
        def linking(path, tree):
            return SYNC.replace("PBXFrameworksBuildPhase; files = ()", "PBXFrameworksBuildPhase; files = (lib)").replace(
                "        configs = {", f"""        lib = {{isa = PBXBuildFile; fileRef = binary; }};
        binary = {{isa = PBXFileReference; path = "{path}"; sourceTree = "{tree}"; }};
        configs = {{""", 1)

        def phase(text):
            return SYNC.replace("resources = {isa = PBXResourcesBuildPhase;", f"resources = {{{text}")

        def setting(text):
            return SYNC.replace("buildSettings = {", "buildSettings = {" + text)

        for text, *left_out in (
            (linking("System/Library/Frameworks/HealthKit.framework", "SDKROOT"),),
            (linking("Carthage/Build/Closed.xcframework", "<group>"), "linked Closed.xcframework"),
            (phase("isa = PBXCopyFilesBuildPhase; name = Embed; dstSubfolderSpec = 13;"), "copy phase Embed"),
            (phase('isa = PBXShellScriptBuildPhase; name = Lint; shellScript = "touch ran\\n";'), "script Lint"),
            (phase('isa = PBXShellScriptBuildPhase; shellScript = "touch ran\\n";'), "script without a name"),
            (setting('OTHER_LDFLAGS = "";'),),
            (setting('OTHER_LDFLAGS = ("$(inherited)", "-lc++");'), "setting OTHER_LDFLAGS = -lc++"),
            (setting('"SWIFT_OBJC_BRIDGING_HEADER[arch=*]" = bridge.h;'), "setting SWIFT_OBJC_BRIDGING_HEADER[arch=*] = bridge.h"),
            (setting('SWIFT_ACTIVE_COMPILATION_CONDITIONS = "DEBUG $(inherited)";'),),
            (setting('SWIFT_ACTIVE_COMPILATION_CONDITIONS = "DEBUG PAID";'), "setting SWIFT_ACTIVE_COMPILATION_CONDITIONS = PAID"),
            (setting("SWIFT_VERSION = 5.9;"), "SWIFT_VERSION 5.9, for language mode 5"),
            (SYNC.replace("name = Debug;", "name = Debug; baseConfigurationReference = keys;").replace(
                "        configs = {", '        keys = {isa = PBXFileReference; path = Keys.xcconfig; sourceTree = "<group>"; };\n        configs = {', 1),
             "settings in Keys.xcconfig"),
            (EXPLICIT.replace("files = (b, a)", "files = (b, a, none)").replace("        configs = {", "        none = {isa = PBXBuildFile; };\n        configs = {", 1),
             "a source without a file"),
            (EXPLICIT.replace("files = (b, a)", "files = (b, a, c)").replace("        configs = {", """        c = {isa = PBXBuildFile; fileRef = metal; };
        metal = {isa = PBXFileReference; lastKnownFileType = sourcecode.metal; path = Waves.metal; sourceTree = "<group>"; };
        configs = {""", 1), "Waves.metal: not Swift"),
        ):
            with self.subTest(left_out=left_out):
                project = self.read(text)
                self.assertIsInstance(project, dict, project)
                self.assertEqual(project.get("left_out", []), left_out)
                self.assertCountEqual(project["sources"], ["Lap Book/LapBook.swift", "Lap Book/Views/Lap Count.swift"])
        self.assertFalse((self.root / "ran").exists())

    def test_which_files_belong_to_the_app(self):
        entry, screen, old = "Lap Book/LapBook.swift", "Lap Book/Views/Lap Count.swift", "Lap Book/Views/Old Timer.swift"
        for text, sources, *left_out in (
            (EXPLICIT.replace("fileRef = screen;", "fileRef = screen; platformFilter = ios;"), [entry, screen]),
            (EXPLICIT.replace("fileRef = screen;", "fileRef = screen; platformFilters = (macos, );"), [entry], "Lap Count.swift: for macos"),
            (EXPLICIT.replace('path = "Lap Count.swift"', "path = Gone.swift"), [entry], "Lap Book/Views/Gone.swift: missing file"),
            (EXPLICIT.replace('path = LapBook.swift; sourceTree = "<group>"', 'path = "Lap Book/LapBook.swift"; sourceTree = SOURCE_ROOT'), [entry, screen]),
            # An exception of another target only adds the file to that one.
            (SYNC.replace("target = app;", "target = tests;", 1), [entry, screen, old]),
            (SYNC.replace("(book,)", "(book, more,)").replace("children = (book, specs)", "children = (book, specs, more)").replace(
                "        specs = {", """        more = {isa = PBXFileSystemSynchronizedRootGroup; path = More; sourceTree = "<group>"; };
        specs = {""", 1), [entry, screen, "More/Extra.swift"], "Note.m: not Swift"),
            (SYNC.replace("specs = {isa = PBXFileSystemSynchronizedRootGroup; path = Tests;",
                          """lent = {isa = PBXFileSystemSynchronizedBuildFileExceptionSet; membershipExceptions = (Shared.swift, ); target = app; };
        specs = {isa = PBXFileSystemSynchronizedRootGroup; path = Tests; exceptions = (lent, );"""), [entry, screen, "Tests/Shared.swift"]),
        ):
            for name in ("More/Extra.swift", "More/Note.m", "More/App.icon/icon.json", "Tests/Shared.swift"):
                (self.root / name).parent.mkdir(parents=True, exist_ok=True)
                (self.root / name).touch()
            with self.subTest(sources=sources, left_out=left_out):
                project = self.read(text)
                self.assertIsInstance(project, dict, project)
                self.assertCountEqual(project["sources"], sources)
                self.assertEqual(project.get("left_out", []), left_out)

    def test_names_in_other_case_are_found_as_on_a_mac(self):
        entry, screen = "Lap Book/LapBook.swift", "Lap Book/Views/Lap Count.swift"
        twin = self.root / "Lap Book/views/Lap Count.swift"
        try:
            twin.parent.mkdir()
        except FileExistsError:
            self.skipTest("this disk ignores case")
        self.assertCountEqual(self.read(EXPLICIT)["sources"], [entry, screen])
        (self.root / screen).rename(twin)
        self.assertCountEqual(self.read(EXPLICIT)["sources"], [entry, "Lap Book/views/Lap Count.swift"])
        self.assertCountEqual(self.read(EXPLICIT.replace("path = LapBook.swift", "path = lapbook.swift"))["sources"],
                              [entry, "Lap Book/views/Lap Count.swift"])
        twin.rename(self.work / "outside.swift")
        twin.symlink_to(self.work / "outside.swift")
        self.assertIn("symlink", self.read(EXPLICIT))

    @unittest.skipUnless(TOOLCHAIN or shutil.which("swiftc"), "needs Swift or VPHONE_TEST_SWIFT_DOCKER=1")
    def test_a_path_may_go_up_inside_the_project(self):
        self.assertIn("path = LapBook.swift", EXPLICIT)
        (self.root / METADATA).write_text(EXPLICIT.replace("path = LapBook.swift", 'path = "Views/../LapBook.swift"'))
        self.assertIn("Lap Book/LapBook.swift", self.invoke(status=0)["project"]["sources"])

    def test_unsupported_inputs(self):
        for more in ([BUNDLE], ["Another.swift"], ["--view", "LapCount"]):
            self.assertIn("one .xcodeproj", self.invoke(*more)["error"])
        for name in ("Package.swift", "Extra.swift\n.swift"):
            path = self.root / "Lap Book" / name
            path.touch()
            self.assertFalse(self.invoke()["ok"])
            path.unlink()
        for malformed in (SYNC[:-3], SYNC + "/*", SYNC.replace("tests, app", "tests app")):
            (self.root / METADATA).write_text(malformed)
            self.assertIn("project.pbxproj", self.invoke()["error"])
        self.assertFalse((self.root / "runs").exists())

    def test_symlinks_and_duplicate_sources(self):
        for name in ["Lap Book/LapBook.swift", "Lap Book/Views", "Lap Book", str(METADATA), BUNDLE]:
            with self.subTest(name=name):
                item = self.root / name
                item.rename(self.work / "outside")
                item.symlink_to(self.work / "outside")
                self.assertIn("symlink", self.invoke()["error"])
                item.unlink()
                (self.work / "outside").rename(item)
        folder = self.root / "Lap Book"
        alias = folder / "Alias.swift"
        alias.hardlink_to(folder / "LapBook.swift")
        self.assertIn("duplicate", self.invoke()["error"])
        alias.unlink()
        (folder / "Views/LapBook.swift").touch()
        self.assertIn("duplicate", self.invoke()["error"])
        self.assertFalse((self.root / "runs").exists())
