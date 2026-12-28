"""Check `vphone swift --engine web`. Set VPHONE_TEST_WEB_ENGINE=1 to build and run the real engine in Docker."""

import json
import os
import plistlib
import re
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[1]
EXAMPLES = ROOT / "swift-host/examples"
FIXTURE = ROOT / "tests/fixtures/web"
sys.path[:0] = [str(ROOT / "swift-host/web"), str(ROOT / "swift-host"), str(ROOT / "tests")]
import build  # noqa: E402
import engine  # noqa: E402
import fetch  # noqa: E402
import packages  # noqa: E402
import patches  # noqa: E402
import project  # noqa: E402
import reports  # noqa: E402
import source  # noqa: E402
import symbols  # noqa: E402
import text  # noqa: E402


class WebEngine(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.work = Path(tmp.name)

    def swift(self, *arguments, status=0, env=None):
        output = self.work / f"out-{len(list(self.work.iterdir()))}"
        result = subprocess.run([sys.executable, ROOT / "tools/vphone_swift.py", "--engine", "web", "--json",
                                 "--output", output, *map(str, arguments)],
                                capture_output=True, text=True, env=env, check=False)
        self.assertEqual(result.returncode, status, result.stdout + result.stderr)
        return result, output / "swift-host"

    def test_web_location_requires_valid_coordinates(self):
        with mock.patch.dict(os.environ):
            for invalid in ["", "-90", "nan,1", "0,inf", "-91,1", "0,180.1", "1,2,3"]:
                os.environ["VPHONE_WEB_LOCATION"] = invalid
                with self.assertRaisesRegex(ValueError, "VPHONE_WEB_LOCATION"):
                    engine.container()

    def test_first_build_limits_swift_jobs_by_memory_and_available_cpus(self):
        pages = {"SC_PAGE_SIZE": 4096, "SC_PHYS_PAGES": 1 << 24}
        with mock.patch.object(os, "sched_getaffinity", return_value=set(range(8)), create=True), \
                mock.patch.object(os, "sysconf", side_effect=pages.get):
            limit = self.work / "memory.max"
            for memory, jobs in [(2, 1), (4, 1), (8, 2), (64, 8)]:
                limit.write_text(str(memory << 30))
                self.assertEqual(build.engine_jobs(self.work), jobs)
            limit.write_text("max")
            self.assertEqual(build.engine_jobs(self.work), 8)
            limit.unlink()
            self.assertEqual(build.engine_jobs(self.work), 8)
            (self.work / "memory").mkdir()
            (self.work / "memory/memory.limit_in_bytes").write_text(str(4 << 30))
            self.assertEqual(build.engine_jobs(self.work), 1)
            pages["SC_PHYS_PAGES"] = 1 << 20
            (self.work / "memory/memory.limit_in_bytes").unlink()
            self.assertEqual(build.engine_jobs(self.work), 1)

    def test_first_build_explains_an_oom_without_hiding_other_compiler_errors(self):
        events = self.work / "memory.events"
        with mock.patch.object(build, "CGROUP", self.work), mock.patch.object(build.subprocess, "run") as run:
            run.return_value = subprocess.CompletedProcess([], 1, "bad source line")
            events.write_text("oom 0\noom_kill 0\n")
            with self.assertRaisesRegex(ValueError, "bad source line"):
                build.execute(["swift", "build"], "Engine build")
            events.write_text("oom 1\noom_kill 1\n")
            with self.assertRaisesRegex(ValueError, "out of memory.*Docker"):
                build.execute(["swift", "build"], "Engine build")
            with self.assertRaisesRegex(ValueError, "bad source line"):
                build.execute(["swiftc"], "App build")
            run.return_value = subprocess.CompletedProcess([], 137, "")
            with self.assertRaisesRegex(ValueError, "137.*memory"):
                engine.step("Engine build", ["docker", "run"])

    def test_needs_its_own_container(self):
        result = subprocess.run([sys.executable, ROOT / "tools/vphone_swift.py", "--demo", "--engine", "web", "--docker"],
                                capture_output=True, text=True, check=False)
        self.assertEqual(result.returncode, 2)
        self.assertIn("own Docker image", result.stderr)
        failure, output = self.swift("--demo", status=2, env=dict(os.environ, PATH=str(self.work)))
        self.assertIn("Docker", json.loads(failure.stdout)["error"])
        self.assertFalse(output.exists())

    def test_linux_archive_includes_the_web_build_inputs(self):
        archive = self.work / "runner.tar.gz"
        subprocess.run([ROOT / "tools/package-runner.sh", "--linux-only", archive], check=True)
        subprocess.run(["tar", "xf", archive], cwd=self.work, check=True)
        subprocess.run([sys.executable, "-c", "import engine, symbols; engine.digest(*engine.patches.inputs())"],
                       cwd=self.work / "swift-host/web", check=True)

    def test_linux_archive_includes_the_open_font_substitutes_and_licenses(self):
        archive = self.work / "runner.tar.gz"
        subprocess.run([ROOT / "tools/package-runner.sh", "--linux-only", archive], check=True)
        subprocess.run(["tar", "xf", archive], cwd=self.work, check=True)
        folder = Path("swift-host/web/additions/fonts")
        for name in ("Jost.ttf", "BarlowCondensed-ExtraBold.ttf", "OFL-jost.txt", "OFL-barlowcondensed.txt"):
            self.assertEqual((self.work / folder / name).read_bytes(), (ROOT / folder / name).read_bytes())

    def test_open_icons_supplement_the_engines_own_table(self):
        names = symbols.names("star|star|0\nstar.fill|star|1\n")
        self.assertNotIn("star", names)
        self.assertNotIn("star.fill", names)
        self.assertIn("cloud.sun.fill", names)
        self.assertIn("applelogo", names)
        self.assertEqual(symbols.drawing("sparkles.slash", None), "")
        part = symbols.icons.Part([], [], scale=0.5, x=10, y=-5)
        self.assertEqual(symbols.placed(part, [("M", 0, 8), ("L", 256, 10), ("Z",)], "x"), "138 -1 m 10 0 l h")

    def test_rejects_an_engine_the_edits_do_not_fit(self):
        for name, old, _ in patches.EDITS:
            path = self.work / name.replace("@", patches.UIKIT, 1)
            path.parent.mkdir(parents=True, exist_ok=True)
            with path.open("a") as file:
                file.write(old + "\n")
        changed = self.work / patches.EDITS[-1][0].replace("@", patches.UIKIT, 1)
        changed.write_text("import SwiftUI\n")
        first = self.work / patches.EDITS[0][0]
        before = first.read_text()
        with mock.patch.object(engine, "step"), \
                mock.patch.object(engine.subprocess, "check_output", return_value=engine.COMMIT + "\n"), \
                self.assertRaisesRegex(ValueError, f"{changed.name} needs exactly one"):
            engine.fetch(self.work)
        self.assertEqual(first.read_text(), before)

    def test_reads_a_project_the_default_host_refuses(self):
        bundle = FIXTURE / "Orders.xcodeproj"
        reader, info, described = project.read(bundle)
        self.assertEqual(described, {"target": "Orders", "sources": ["Orders/OrdersApp.swift"], "swift_version": "5",
                                     "default_isolation": "nonisolated"})
        self.assertEqual(info["CFBundleIdentifier"], "com.example.orders")
        self.assertEqual(sorted(name for _, name in reader.resources()),
                         ["Assets.xcassets", "en.lproj/Localizable.strings", "es.lproj/Localizable.strings"])
        self.assertIn("Orders/Shop.xcdatamodeld", reader.members)
        packages = reader.packages()
        self.assertEqual((packages["remote"], [path.name for path in packages["local"]]), ([], ["Prices"]))
        with self.assertRaisesRegex(ValueError, "Widget"):
            project.read(bundle, "Widget")
        refused = subprocess.run([sys.executable, ROOT / "tools/vphone_swift.py", bundle, "--checks", FIXTURE / "orders.json"],
                                 capture_output=True, text=True, check=False)
        self.assertEqual(refused.returncode, 2)
        self.assertIn("package Prices has resources", refused.stderr)

    def test_prepares_sources_for_linux(self):
        text = """import UIKit
#if os(iOS) && !os(Linux)
@UIApplicationMain
#endif
class Delegate: UIResponder, UIApplicationDelegate {
    @objc private func add(_ note: Notification, by count: Int) {} // #selector(never)
    @objc func add(then done: @escaping () -> Void) {}
    func start() { center.addObserver(self, selector: #selector(Delegate.add(_:by:)), name: nil, object: nil) }
}
"""
        copy = source.transform(text)
        self.assertEqual(len(copy.splitlines()), len(text.splitlines()))
        self.assertIn("#if os(Linux) && !os(iOS)\n@main", copy)
        self.assertNotIn("@objc", copy)
        self.assertIn('selector: _vphoneSelector("add", _vphoneModuleMethods)', copy)
        code, calls = source.methods(copy, source.selectors([text]), 0)
        self.assertEqual(calls, ["_vphoneMethod_0_0()"])
        self.assertIn("target.add(_vphoneArgument(arguments, 0, (Notification).self), by: _vphoneArgument(arguments, 1, (Int).self))", code)
        self.assertIn("_vphoneDelegates[ObjectIdentifier(Delegate.self)] = { Delegate() }", source.launch([text]))
        self.assertIn('var price: Decimal { get { _genValue("price")! } set { _genSetValue(newValue, "price") } }',
                      source.transform("@NSManaged public var price: Decimal\n"))

    def test_stand_ins_keep_what_they_return(self):
        text = """func a(_ done: @escaping (Bool) -> Void) { done(false) }
func b(_ done: (Bool) -> Void) -> (any P)? { nil }
var c: Bool {
    let x = 1
}
func d() {}
func e() -> [Int] {
    []
}
"""
        self.assertTrue(reports.insert(text, [(r"(?:func|var) [a-e][^{]*", "Call", "note")], "file").startswith(
            """func a(_ done: @escaping (Bool) -> Void) { _vphoneReport("Call", "note"); done(false) }
func b(_ done: (Bool) -> Void) -> (any P)? { _vphoneReport("Call", "note"); return nil }
var c: Bool {
_vphoneReport("Call", "note")
    let x = 1
}
func d() { _vphoneReport("Call", "note") }
func e() -> [Int] {
_vphoneReport("Call", "note")
    return []
}
"""))
        with self.assertRaisesRegex(ValueError, "no longer has"):
            reports.insert(text, [("func gone", "Call", "note")], "file")

    def test_reads_only_the_projects_own_font_list(self):
        bundle = self.work / "Orders.xcodeproj"
        bundle.mkdir()
        source = (FIXTURE / bundle.name / "project.pbxproj").read_text()
        (bundle / "project.pbxproj").write_text(source.replace("PRODUCT_BUNDLE_IDENTIFIER", "INFOPLIST_FILE = Info.plist; PRODUCT_BUNDLE_IDENTIFIER"))
        (self.work / "Orders").mkdir()
        (self.work / "Orders/Main.swift").touch()
        plist = self.work / "Info.plist"
        plist.write_bytes(plistlib.dumps({"UIAppFonts": ["Boxes-Regular.ttf"]}))
        self.assertEqual(project.read(bundle)[1].get("UIAppFonts"), ["Boxes-Regular.ttf"])
        moved = plist.rename(plist.with_name("Other.plist"))
        plist.symlink_to(moved)
        self.assertNotIn("UIAppFonts", project.read(bundle)[1])

    def test_leaves_out_what_only_xcode_or_the_type_checker_needs(self):
        text = '''let a = 1
@available(iOS 17.0, *)
#Preview("A }", traits: .sizeThatFitsLayout) {
    Missing { "}" } // }
}
let b = 2
'''
        self.assertEqual(source.transform(text), "let a = 1\n\n\n\n\nlet b = 2\n")
        self.assertEqual(source.transform("pthread_mutexattr_settype(&a, PTHREAD_MUTEX_RECURSIVE)\n"),
                         "pthread_mutexattr_settype(&a, Int32(PTHREAD_MUTEX_RECURSIVE))\n")
        self.assertEqual(source.transform("func <(lhs: NSNumber, rhs: NSNumber) -> Bool { true }\n"),
                         "@_disfavoredOverload func <(lhs: NSNumber, rhs: NSNumber) -> Bool { true }\n")
        self.assertEqual(source.transform("extension CGFloat { var size: CGFloat { abs(self) + x.abs(1) } }\n"),
                         "extension CGFloat { var size: CGFloat { Swift.abs(self) + x.abs(1) } }\n")

    def test_says_why_a_package_is_left_out(self):
        cache, url = self.work / "cache", "https://example.com/Odd"
        wanted = {"remote": [{"url": "https://example.com/firebase-ios-sdk", "requirement": {}}, {"url": url, "requirement": {}}],
                  "local": [], "pins": {url.lower(): "1" * 40}, "problems": {}}
        folder = self.work / "odd"
        folder.mkdir()
        with mock.patch.object(fetch, "checkout", return_value=folder):
            for license_text, reason in ((None, "no permissive license"), ("Permission is hereby granted, free\nof charge", "no Package.swift")):
                if license_text:
                    (folder / "LICENSE").write_text(license_text)
                packages, problems = fetch.resolve(wanted, cache, lambda path: self.fail("no manifest to run"))
                self.assertEqual(packages, {})
                self.assertIn("binary", problems["firebase-ios-sdk"])
                self.assertIn(reason, problems["odd"])

    def test_reads_podfiles_and_cartfiles(self):
        (self.work / "Podfile").write_text("""target 'App' do
  pod 'Lottie', '~> 3.1'
  pod "Exact/Core", '1.2.3'
  # pod 'Off', '1.0'
  pod 'Loose'
  pod 'Two', '>= 1.2', '< 3'
  pod 'Up', '<= 2.1.0'
  pod 'Patch', '~> 1.6.5'
  pod 'Major', '~> 2'
  pod 'Own', :git => 'https://example.com/Own.git', :tag => '1.0'
end
""")
        self.assertEqual(fetch.pods(self.work), ([("Lottie", "3.1", "4"), ("Exact", "1.2.3", "1.2.3"), ("Loose", "0", None),
                                                    ("Two", "1.2", "3"), ("Up", "0", "2.1.0.1"), ("Patch", "1.6.5", "1.7"), ("Major", "2", "3")],
                                                   {"Own": "comes from outside the CocoaPods list"}))
        (self.work / "Podfile.lock").write_text("""PODS:
  - Lottie (3.4.0)
  - Own (1.0)
  - "Plus+One/Core (2.0)":
    - Under (0.1)
  - Under (0.1)

DEPENDENCIES:
  - Lottie (~> 3.1)
  - Own (from `../Own`)
  - "Plus+One/Core"

COCOAPODS: 1.16.2
""")
        self.assertEqual(fetch.pods(self.work), ([("Lottie", "3.4.0", "3.4.0"), ("Plus+One", "2.0", "2.0")],
                                                   {"Own": "comes from outside the CocoaPods list"}))
        (self.work / "Cartfile").write_text("""github "One/Two" ~> 1.2 # why
github "One/Three" "main"
git "https://example.com/Four.git" == 4.0
binary "https://example.com/Five.json" ~> 5.0
github "One/Six"
""")
        found, problems = fetch.carthage(self.work)
        self.assertEqual(found, [{"url": "https://github.com/One/Two", "requirement": fetch.between("1.2", "2")},
                                 {"url": "https://github.com/One/Three", "requirement": {"branch": "main"}},
                                 {"url": "https://example.com/Four", "requirement": {"version": "4.0"}},
                                 {"url": "https://github.com/One/Six", "requirement": fetch.between("0")}])
        self.assertEqual(sorted(problems), ["five"])

    def test_pods_come_from_their_repositories(self):
        cache, folder = self.work / "cache", self.work / "small"
        (folder / "Sources/Deep").mkdir(parents=True)
        (folder / "LICENSE").write_text("Permission is hereby granted, free of charge")
        for name in ("One.swift", "Deep/Two.swift", "Notes.txt"):
            (folder / "Sources" / name).write_text("")
        spec = {"name": "Small-Kit", "version": "1.4.0", "source": {"git": "https://example.com/Small.git", "tag": "1.4.0"},
                "source_files": "Sources/**/*.{swift,h}"}
        pages = {"all_pods_versions": "Small-Kit/1.2.0/1.3.1/1.4.0/1.5.0-beta/1.10.0/2.0.0-beta\n", "Small-Kit/1.4.0/Small-Kit.podspec.json": json.dumps(spec)}
        wanted = {"remote": [], "local": [], "pins": {}, "problems": {}, "pods": [("Small-Kit", "1.3", "1.5"), ("FirebaseAuth", "1.0", "1.0")]}

        def read(url):
            return next(text for part, text in pages.items() if part in url)

        def resolve(**changes):
            for item in cache.glob("pod-*"):
                item.unlink()
            pages["Small-Kit/1.4.0/Small-Kit.podspec.json"] = json.dumps(spec | changes)
            return fetch.resolve(wanted, cache, lambda path: self.fail("no manifest to run"))

        with mock.patch.object(fetch, "read", read), mock.patch.object(fetch, "checkout", return_value=folder), \
                mock.patch.object(fetch, "revision", return_value="1" * 40) as revision:
            found, problems = resolve()
            self.assertEqual(revision.call_args.args[1], {"version": "1.4.0"})
            target = found["small"][1]["targets"][0]
            self.assertEqual((target["name"], target["sources"]), ("Small_Kit", ["Sources/Deep/Two.swift", "Sources/One.swift"]))
            self.assertIn("binary", problems["FirebaseAuth"])
            for change, name, reason in ((({"vendored_frameworks": "A.xcframework"}), "small", "is a binary"),
                                         ({"dependencies": {"Other": []}}, "small", "needs other pods: Other"),
                                         ({"source": {"http": "https://example.com/a.zip"}}, "Small-Kit", "no source repository")):
                found, problems = resolve(**change)
                self.assertEqual(found, {})
                self.assertIn(reason, problems[name])

    def test_implicit_resources_follow_target_exclusions_and_invalidate_bundle_code(self):
        target = {"name": "Prices", "type": "regular", "exclude": ["Preview.xcassets"]}
        manifest = {"name": "Shop", "products": [], "targets": [target]}
        folder = self.work / "Shop"
        root = folder / "Sources/Prices"
        root.mkdir(parents=True)
        (root / "Plan.swift").write_text("import Foundation\n")
        made = []
        for name in ("Preview.xcassets", "Pictures.xcassets"):
            (root / name).mkdir()
            (root / name / "Contents.json").write_text("{}")
            builder = packages.Builder({"shop": (folder, manifest)}, {}, self.work, [], [])
            with mock.patch.object(builder, "swift", lambda out, *rest: made.append(out)):
                result = builder.build(("shop", "Prices"))
            path = f"{name}/Contents.json"
            self.assertEqual(result.bundles, [] if name == "Preview.xcassets" else [(root, [(path, path)], "Shop_Prices.bundle")])
        self.assertNotEqual(*made)

    def test_packages_are_built_again_for_other_modules(self):
        folder, made = self.work / "Small", []
        (folder / "Sources/Small").mkdir(parents=True)
        (folder / "Sources/Small/One.swift").write_text("import CoreData\n")
        manifest = {"name": "Small", "products": [], "targets": [{"name": "Small", "type": "regular"}]}
        for library in (["old"], ["old"], ["new"]):
            builder = packages.Builder({"small": (folder, manifest)}, {}, self.work, [], library)
            with mock.patch.object(builder, "swift", lambda out, *rest: made.append(out)):
                builder.build(("small", "Small"))
        self.assertEqual((made[0] == made[1], made[1] == made[2]), (True, False))
        copies = builder.copy(self.work / "copy", folder, [folder / "Sources/Small/One.swift"], ["import CoreData\n"], "Small", True)
        self.assertIn("typealias NSPredicate = WebCoreData.NSPredicate", Path(copies[-1]).read_text())

    def test_explicit_or_multiple_subscription_imports_remain_ambiguous(self):
        error = """App.swift:1:5: error: 'Subscription' is ambiguous for type lookup in this context
/cache/one/src/Plan.swift:8:4: note: found this candidate
WebCombine.Subscription:1:17: note: found this candidate
"""
        objects = ["/cache/one/Prices.o", "/cache/two/Plans.o"]
        self.assertEqual(build.package_aliases(error, objects, {"Prices", "Combine"}), "")
        self.assertEqual(build.package_aliases(error, objects, {"Plans"}), "")
        third = "/cache/two/src/Subscription.swift:3:8: note: found this candidate\n"
        self.assertEqual(build.package_aliases(error + third, objects, {"Prices", "Plans"}), "")

    def test_only_https_repositories_and_full_commits_are_fetched(self):
        repository, marker = self.work / "Local", self.work / "ran"
        subprocess.run(["git", "init", "-q", repository], check=True)
        commit, good = "1" * 40, "https://example.com/Kit"
        bad = [f"ext::sh -c touch% {marker}", f"file://{repository}", str(repository), "../Local", f"--upload-pack=touch {marker}",
               "https://-oProxyCommand=x/y", "ssh://example.com/Kit", "git://example.com/Kit", "https://example.com/Kit --upload-pack=x"]
        with mock.patch.object(fetch, "git", side_effect=AssertionError("git ran")):
            for url in bad:
                for action in (lambda: fetch.revision(url, {"version": "1.0"}), lambda: fetch.checkout(self.work, url, commit)):
                    with self.subTest(url), self.assertRaisesRegex(fetch.Unusable, "isn't https"):
                        action()
            for wrong in ("--upload-pack=x", "../../Local", "main", commit + "\n", "1" * 12):
                with self.subTest(wrong), self.assertRaisesRegex(fetch.Unusable, "full commit"):
                    fetch.checkout(self.work, good, wrong)
            for name, version in (("Kit", "../../1"), ("-Kit", "1.0"), ("../Kit", "1.0")):
                with self.subTest(name), self.assertRaisesRegex(fetch.Unusable, "name or version"):
                    fetch.pod(name, version, version, self.work)
        for url in bad[:3]:  # Git itself refuses too, as it must after a redirect.
            self.assertIn("not allowed", fetch.git("ls-remote", "--", url).stderr)
        self.assertFalse(marker.exists())
        (self.work / "Cartfile").write_text(f'git "file://{repository}" "main"\ngit "{repository}" "main"\ngit "http://example.com/Old" == 1.0\n')
        found, _ = fetch.carthage(self.work)
        self.assertEqual(found[-1]["url"], "https://example.com/Old")
        packages, problems = fetch.resolve({"remote": found[:2], "local": [], "pins": {}, "problems": {}}, self.work / "cache", None)
        self.assertEqual((packages, set(problems.values())), ({}, {"has an address that isn't https"}))

    def test_reports_drawn_frames_and_lenient_steps(self):
        app, checks = self.work / "app", self.work / "checks.json"
        checks.write_text(json.dumps({"a": [["expect", "x"]]}))
        trace = {"completed": 1, "drawn": True, "frames": [{"step": 0, "tree": []}],
                 "lenient": [{"step": 1, "reason": "drawn only"}]}
        for draw, status in ((True, 0), (False, 1)):
            app.write_text(f"#!{sys.executable}\nfrom pathlib import Path\n"
                           f"Path('trace.json').write_text({json.dumps(trace)!r})\n"
                           + ("Path('000.svg').write_text('<svg>engine</svg>')\n" if draw else ""))
            app.chmod(0o700)
            output = self.work / f"direct-{draw}"
            result = subprocess.run([sys.executable, ROOT / "swift-host/run", "--binary", app, "--checks", checks,
                                     "--output", output], capture_output=True, text=True, check=False)
            self.assertEqual(result.returncode, status, result.stdout + result.stderr)
            report = json.loads((output / "report.json").read_text())
            if draw:
                self.assertEqual((output / "0001/000.svg").read_text(), "<svg>engine</svg>")
                self.assertEqual((report["lenient_steps"], report["results"][0]["lenient"]), (1, trace["lenient"]))
            else:
                self.assertIn("did not draw 000.svg", report["results"][0]["error"])


@unittest.skipUnless(os.environ.get("VPHONE_TEST_WEB_ENGINE") == "1", "set VPHONE_TEST_WEB_ENGINE=1 (needs Docker)")
class RealEngine(WebEngine):
    def report(self, *arguments, status=0):
        _, output = self.swift(*arguments, status=status)
        report = json.loads((output / "report.json").read_text())
        for result in report["results"]:
            for frame in result.get("frames", []):
                self.assertIn("<svg", (output / result["directory"] / frame).read_text()[:200])
        return report

    def test_controls_locale_and_tasks(self):
        report = self.report(FIXTURE / "Controls.swift", "--checks", FIXTURE / "controls.json")
        self.assertEqual(report["engine"], engine.NAME)
        self.assertNotIn("lenient_steps", report)

    def test_navigation_search_drawer_stays_above_the_results(self):
        with mock.patch.dict(os.environ, {"VPHONE_WINDOW": "402x874,62,34"}):
            report = self.report(FIXTURE / "SearchDrawer.swift", "--checks", FIXTURE / "search-drawer.json")
        self.assertNotIn("lenient_steps", report)
        for result in report["results"]:
            trace = Path(report["output"], result["directory"], "trace.json")
            for frame in json.loads(trace.read_text())["frames"][-3:]:
                with self.subTest(name=result["name"], step=frame["step"]):
                    items = frame["tree"]
                    field, = [item["rect"] for item in items if item["kind"] == "field"]
                    row = next(item["rect"] for item in items if item["title"] in ("All books", "Matches"))
                    if result["name"] == "drawer":
                        self.assertLess(field[1] + field[3], row[1])
                        self.assertGreaterEqual(field[1], 62)
                    else:
                        self.assertGreater(field[1], 600)

    def test_bar_colors_follow_appearance_unless_the_active_tab_overrides_it(self):
        report = self.report(FIXTURE / "BarColors.swift", "--checks", FIXTURE / "bar-colors.json")
        folder = Path(report["output"], "0001")
        first, detail, archive = [path.read_text() for path in sorted(folder.glob("*.svg"))]
        for colors in first, detail:
            self.assertRegex(colors, r'fill="rgb\(0%, 20%, 40%\)"[^>]*d="M 0 0 L ')
            self.assertIn("rgb(40%, 0%, 20%)", colors)
            self.assertIn("rgb(80%, 60%, 100%)", colors)
            self.assertIn("rgb(60%, 80%, 100%)", colors)
            self.assertIn("rgb(60%, 100%, 80%)", colors)
            self.assertNotIn("rgb(40%, 20%, 0%)", colors)
        self.assertIn("rgb(80%, 100%, 60%)", first)
        self.assertIn("rgb(100%, 80%, 60%)", detail)
        self.assertIn("rgb(40%, 20%, 0%)", archive)
        self.assertNotIn("rgb(0%, 20%, 40%)", archive)
        self.assertNotIn("rgb(40%, 0%, 20%)", archive)

    def test_transparent_tabs_drop_the_glass_but_keep_the_controls(self):
        checks = self.work / "tabs.json"
        for name, steps in (("TransparentTabs", [["expect", "Archive"]]),
                            ("LabeledTabs", [["tap", "Files"], ["expect", "All files"]])):
            with self.subTest(name):
                checks.write_text(json.dumps({"tabs": steps}))
                report = self.report(FIXTURE / "TransparentTabs.swift", "--view", name, "--checks", checks)
                self.assertNotIn("lenient_steps", report)
                svg = Path(report["output"], "0001/000.svg").read_text()
                self.assertNotIn('fill-opacity="0.035"', svg)
                self.assertNotIn('fill-opacity="0.6"', svg)
                self.assertNotIn('fill-opacity="0.0862745"', svg)

    def test_stacked_tab_colors_follow_the_selected_tab(self):
        checks = self.work / "tabs.json"
        checks.write_text(json.dumps({"tabs": [["tap", "Files"], ["expect", "All files"]]}))
        report = self.report(FIXTURE / "StackedTabs.swift", "--checks", checks)
        for step in (0, 1):
            svg = Path(report["output"], f"0001/{step:03}.svg").read_text()
            for selected, normal in (("80%, 20%, 40%", "20%, 40%, 60%"), ("40%, 20%, 80%", "60%, 40%, 20%")):
                self.assertEqual(svg.index(f"rgb({selected})") < svg.index(f"rgb({normal})"), step == 0)

    def test_alert_appearance_and_default_action(self):
        report = self.report(FIXTURE / "AlertPanel.swift", "--checks", FIXTURE / "alert-panel.json")
        self.assertNotIn("lenient_steps", report)
        for result in report["results"]:
            dark = result["name"] == "dark"
            svg = Path(report["output"], result["directory"], "002.svg" if dark else "001.svg").read_text()
            panel = "10.980392%, 10.980392%, 11.764706%" if dark else "92.941176%, 92.941176%, 92.941176%"
            message = "92.156863%, 92.156863%, 96.078431%" if dark else "23.529412%, 23.529412%, 26.27451%"
            self.assertIn(f'fill="rgb({panel})"', svg)
            self.assertIn(f'fill="rgb({message})"', svg)

    def test_symbols_use_open_icons_and_report_missing_names(self):
        report = self.report(FIXTURE / "Symbols.swift", "--checks", FIXTURE / "symbols.json")
        self.assertEqual(report["symbols_without_icon"], ["applelogo"])
        self.assertEqual(report["symbols_missing_on_ios"], ["no.such.symbol"])
        folder = Path(report["output"], "0001")
        tree = json.loads((folder / "trace.json").read_text())["frames"][0]["tree"]
        sizes = [(item["title"], item["rect"][2:]) for item in tree if item.get("role") == "image"]
        self.assertIn(("cloud.sun.fill", [49.33, 41.33]), sizes)
        self.assertIn(("car.2.fill", [30.67, 20.33]), sizes)
        self.assertIn(("no.such.symbol", [0, 0]), sizes)
        moons = [width for name, (width, _) in sizes if name == "cloud.moon.fill"]
        self.assertEqual(moons, [51.67, 53.33, 57])
        svg = (folder / "000.svg").read_text()
        self.assertIn('rgb(100%, 80%, 0%)', svg)
        self.assertIn('rgb(20.392157%, 78.039216%, 34.901961%)', svg)
        self.assertIn("<linearGradient", svg)
        self.assertEqual(svg.count('fill="rgb(92.941176%, 94.509804%, 93.72549%)"'), 2)

    def test_open_symbol_lines_and_marks_inside_filled_circles(self):
        checks = self.work / "symbols.json"
        checks.write_text(json.dumps({"symbols": [["expect", "Symbols"]]}))
        report = self.report(FIXTURE / "SymbolMarks.swift", "--checks", checks)
        svg = Path(report["output"], "0001/000.svg").read_text()
        red = "100%, 21.960784%, 23.529412%"
        green = "20.392157%, 78.039216%, 34.901961%"
        self.assertEqual(svg.count(f'fill="rgb({red})"'), 1)
        self.assertEqual(svg.count(f'stroke="rgb({red})"'), 4)
        self.assertEqual(svg.count(f'fill="rgb({green})"'), 2)
        self.assertEqual(svg.count('stroke="rgb(100%, 100%, 100%)"'), 5)
        self.assertGreaterEqual(svg.count('clip-rule="evenodd"'), 4)
        self.assertNotIn('<feComposite in="source" in2="destination" operator="out"', svg)

    def test_swiftdata_restores_constant_attributes_in_a_new_context(self):
        checks = self.work / "constants.json"
        checks.write_text(json.dumps({"read": [["tap", "Save"], ["expect", "Café: 3 copies"]]}))
        report = self.report(FIXTURE / "ConstantModel.swift", "--checks", checks)
        self.assertNotIn("lenient_steps", report)

    def test_screens_of_several_views_and_tasks(self):
        report = self.report(FIXTURE / "Screens.swift", "--checks", FIXTURE / "screens.json")
        self.assertNotIn("lenient_steps", report)
        trace = json.loads(next(self.work.rglob("trace.json")).read_text())
        for frame, names in zip(trace["frames"], (["First one", "First two"], ["Sheet one", "Sheet two", "Close"], [], ["Second one", "Second two"])):
            tops = [next(item["rect"][1] for item in frame["tree"] if item["title"] == name) for name in names]
            self.assertEqual(tops, sorted(set(tops)), names)

    def test_nested_stack_keeps_enclosing_toolbar_with_the_inner_title(self):
        checks = self.work / "nested.json"
        checks.write_text(json.dumps({"open": [["expect", "Archive"], ["tap", "Info"], ["expect", "Details"]]}))
        report = self.report(FIXTURE / "NestedToolbar.swift", "--view", "NestedToolbar", "--checks", checks)
        self.assertNotIn("lenient_steps", report)
        frames = json.loads(Path(report["output"], "0001/trace.json").read_text())["frames"]
        for frame in frames:
            titles = [i["title"] for i in frame["tree"]]
            self.assertEqual(titles.count("Filters"), 1)
            self.assertEqual(titles.count("Info"), 1)

    def test_compact_navigation_view_starts_in_the_first_column(self):
        with mock.patch.dict(os.environ, {"VPHONE_WINDOW": "402x874,62,34"}):
            report = self.report(FIXTURE / "Columns.swift", "--checks", FIXTURE / "columns.json")
        self.assertNotIn("lenient_steps", report)

    def test_covered_screens_disappear(self):
        report = self.report(FIXTURE / "Covered.swift", "--checks", FIXTURE / "covered.json")
        self.assertNotIn("lenient_steps", report)

    def test_rounded_borders_leave_button_tappable_and_plain_borders_square(self):
        with mock.patch.dict(os.environ, {"VPHONE_WINDOW": "402x874,62,34"}):
            report = self.report(FIXTURE / "RoundedBorder.swift", "--checks", FIXTURE / "rounded-border.json")
        self.assertNotIn("lenient_steps", report)
        picture = Path(report["output"], "0001/000.svg").read_text()
        strokes = re.findall(r'<path fill="none" stroke-width="([^"]+)"[^>]* d="([^"]+)"', picture)
        self.assertEqual([width for width, _ in strokes], ["4", "1", "4"])
        for (width, path), rounded in zip(strokes, (True, True, False)):
            self.assertEqual(" C " in path, rounded)
            xs = [float(n) for n in re.findall(r"[\d.]+", path)][::2]
            inset = float(width) / 2
            self.assertEqual((min(xs), max(xs)), (141 + inset, 261 - inset))

    def test_material_tints_the_backdrop_once_in_each_appearance(self):
        report = self.report(FIXTURE / "MaterialPanel.swift", "--checks", FIXTURE / "material-panel.json")
        self.assertNotIn("lenient_steps", report)
        light, dark = sorted(Path(report["output"], "0001").glob("*.svg"))
        for frame, tint in [(light, "100%"), (dark, "12%")]:
            with self.subTest(frame.name):
                svg = frame.read_text()
                self.assertIn('fill="rgb(0%, 20%, 40%)"', svg)
                self.assertEqual(svg.count(f'fill="rgb({tint}, {tint}, {tint})" fill-opacity="0.55"'), 1)
                self.assertNotIn('fill="rgb(100%, 100%, 100%)" fill-opacity="0.6"', svg)

    def test_swiftdata_reopens_on_disk_but_not_in_another_scenario(self):
        report = self.report(FIXTURE / "SavedStore.swift", "--checks", FIXTURE / "saved-store.json")
        self.assertNotIn("lenient_steps", report)
        for result in report["results"]:
            store, = Path(report["output"], result["directory"]).glob("*.store")
            self.assertIn("Orchards", store.read_text())

    def test_state_read_in_the_app_body(self):
        report = self.report(FIXTURE / "AppState.swift", "--checks", FIXTURE / "app-state.json")
        self.assertNotIn("lenient_steps", report)

    def test_background_state_writes_redraw_and_warn(self):
        report = self.report(FIXTURE / "BackgroundState.swift", "--checks", FIXTURE / "background-state.json")
        warning = "The app changed @State on a background thread"
        main, queue, binding = report["results"]
        self.assertNotIn("warnings", main)
        for result in (queue, binding, report):
            self.assertEqual(result["warnings"], [warning])
            self.assertNotIn("reached", result)

    def test_calls_that_outside_apps_need(self):
        report = self.report(FIXTURE / "Gaps.swift", "--checks", FIXTURE / "gaps.json")
        self.assertNotIn("lenient_steps", report)

    def test_mach_task_info_reports_unavailable_and_leaves_the_buffer_alone(self):
        checks = self.work / "taskinfo.json"
        checks.write_text(json.dumps({"check": [["expect", "Unavailable"]]}))
        report = self.report(FIXTURE / "TaskInfo.swift", "--checks", checks)
        self.assertNotIn("lenient_steps", report)
        self.assertIn("task_info: Mach task information is unavailable", report["reached"])

    def test_os_log_renders_collections_and_numbers(self):
        report = self.report(FIXTURE / "LogValues.swift", "--checks", FIXTURE / "log-values.json")
        self.assertNotIn("lenient_steps", report)

    def test_unavailable_map_keeps_its_annotations(self):
        report = self.report(FIXTURE / "OfflineMap.swift", "--checks", FIXTURE / "offline-map.json")
        self.assertNotIn("lenient_steps", report)
        frames = json.loads(Path(report["output"], "0001/trace.json").read_text())["frames"]
        labels = [[item for item in frame["tree"] if item["title"] == "Map unavailable offline"] for frame in frames]
        self.assertEqual([len(items) for items in labels], [1, 1])
        marker = next(item for item in frames[-1]["tree"] if item["title"] == "Trailhead")
        self.assertGreater(marker["rect"][1] - labels[-1][0]["rect"][1], 40)

    def test_float_vectors_use_slices_windows_and_fractional_offsets(self):
        checks = self.work / "vectors.json"
        checks.write_text(json.dumps({"check": [["expect", "Vectors match"]]}))
        report = self.report(FIXTURE / "Vectors.swift", "--checks", checks)
        self.assertNotIn("lenient_steps", report)
        self.assertIn("vDSP: local Float operations, no Accelerate runtime", report["reached"])

    def test_view_controllers_can_be_camera_delegates(self):
        report = self.report(FIXTURE / "CameraDelegate.swift", "--checks", FIXTURE / "camera-delegate.json")
        self.assertIn("AVCaptureDevice.requestAccess: there is no camera or microphone", report["reached"])
        self.assertNotIn("lenient_steps", report)

    def test_layers_draw_themselves_and_animate_their_own_properties(self):
        report = self.report(FIXTURE / "Layers.swift", "--checks", FIXTURE / "layers.json")
        self.assertNotIn("lenient_steps", report)

    def test_looping_layer_does_not_count_as_an_unfinished_request(self):
        report = self.report(FIXTURE / "Layers.swift", "--checks", FIXTURE / "layers.json",
                             "--responses", EXAMPLES / "Ferries/responses.json")
        self.assertNotIn("lenient_steps", report)
        self.assertNotIn("unanswered", report)

    def test_soft_shadows_blur_the_mask_but_leave_the_foreground_sharp(self):
        report = self.report(FIXTURE / "Shadows.swift", "--checks", FIXTURE / "shadows.json")
        svg = Path(report["output"], "0001/000.svg").read_text()
        self.assertEqual(svg.count("<mask "), 4)
        masks = re.findall(r'<image [^>]*width="(\d+)" height="(\d+)" xlink:href="data:image/png;base64,', svg)
        self.assertCountEqual(masks, [("100", "100"), ("300", "160"), ("140", "140")])
        self.assertIn('xlink:href="#glyph-', svg)

    def test_controller_discovery_returns_no_mice_or_keyboard(self):
        checks = self.work / "controllers.json"
        checks.write_text(json.dumps({"check": [["expect", "No input hardware"]]}))
        report = self.report(FIXTURE / "Controllers.swift", "--checks", checks)
        self.assertNotIn("lenient_steps", report)
        self.assertIn("GameController", report["stand_ins"])
        self.assertIn("GCMouse: no input hardware is connected", report["reached"])

    def test_nearby_advertising_finds_no_peers_and_sending_fails(self):
        report = self.report(FIXTURE / "Peers.swift", "--checks", FIXTURE / "peers.json")
        self.assertIn("MultipeerConnectivity", report["stand_ins"])
        self.assertIn("MCNearbyServiceAdvertiser: there are no nearby peers", report["reached"])
        self.assertIn("MCSession.send: there are no nearby peers", report["reached"])
        self.assertNotIn("lenient_steps", report)

    def test_silent_speech_and_link_cards(self):
        report = self.report(FIXTURE / "Speech.swift", "--checks", FIXTURE / "speech.json")
        self.assertNotIn("lenient_steps", report)
        self.assertEqual(sorted(line.split(":")[0] for line in report["reached"]), ["AVSpeechSynthesizer", "LPLinkView"])

    def test_predicate_format_arguments_and_blocks_without_core_data(self):
        report = self.report(FIXTURE / "Validation.swift", "--checks", FIXTURE / "validation.json")
        self.assertNotIn("lenient_steps", report)

    def test_fetch_requests_follow_only_their_own_results(self):
        report = self.report(FIXTURE / "Fetches.swift", "--checks", FIXTURE / "fetches.json")
        self.assertNotIn("lenient_steps", report)

    def test_fetch_requests_run_in_the_context_of_their_block(self):
        report = self.report(FIXTURE / "Running.swift", "--checks", FIXTURE / "running.json")
        self.assertNotIn("lenient_steps", report)

    def test_horizontal_grid_fits_its_buttons_in_an_unbounded_row(self):
        checks = self.work / "topics.json"
        checks.write_text(json.dumps({"tap": [["tap", "Topic 1"], ["expect", "Selected 1"]]}))
        report = self.report(FIXTURE / "GridChips.swift", "--view", "GridChips", "--checks", checks)
        self.assertNotIn("lenient_steps", report)
        trace = json.loads(Path(report["output"], "0001/trace.json").read_text())
        items = {i["title"]: i["rect"] for i in trace["frames"][0]["tree"]}
        _, top, _, height = items["Topic 1"]
        self.assertGreaterEqual(height, 17)
        self.assertLess(top + height + 8, items["Archive"][1])
        svg = Path(report["output"], "0001/000.svg").read_text()
        viewport, = re.findall(r'fill="rgb\(80%, 100%, 100%\)"[^>]* d="([^"]+)"', svg)
        ys = [float(y) for y in re.findall(r'[ML] [\d.]+ ([\d.]+)', viewport)]
        self.assertGreaterEqual(max(ys) - min(ys), height + 23)

    def test_unbounded_stack_ribbons_fill_their_tiles(self):
        with mock.patch.dict(os.environ, {"VPHONE_WINDOW": "402x874,62,34"}):
            report = self.report(FIXTURE / "Ribbon.swift", "--checks", FIXTURE / "ribbon.json")
        self.assertNotIn("lenient_steps", report)
        folder = Path(report["output"], "0001")
        picture = (folder / "000.svg").read_text()
        ribbons = re.findall(r'fill="url\(#linear-pattern-\d+\)" d="M ([\d.]+) [\d.]+ L ([\d.]+)', picture)
        self.assertEqual([float(end) - float(start) for start, end in ribbons], [160, 134])
        for frame in json.loads((folder / "trace.json").read_text())["frames"]:
            tree = frame["tree"]
            stops = [item["rect"][0] for item in tree if item["title"] == "Stop"]
            for name, left, width in zip(("East", "West"), stops, (160, 134), strict=True):
                x, _, w, _ = next(item["rect"] for item in tree if item["title"] == name)
                self.assertAlmostEqual(x + w - left, width, delta=0.1)
            self.assertAlmostEqual(stops[1] - stops[0], 172, delta=0.1)
            x, _, w, _ = next(item["rect"] for item in tree if item["title"] == "A")
            self.assertAlmostEqual(x + w / 2 - stops[1], 178, delta=0.1)

    def test_forms_space_sections_wrap_footers_and_align_fields(self):
        with mock.patch.dict(os.environ, {"VPHONE_WINDOW": "390x844,0,0"}):
            self.check_form(390)
        with mock.patch.dict(os.environ):
            os.environ.pop("VPHONE_WINDOW", None)
            self.check_form(402)

    def check_form(self, width):
        checks = self.work / "forms.json"
        checks.write_text(json.dumps({"a": [["expect", "One"]]}))
        folder = Path(self.report(FIXTURE / "Forms.swift", "--checks", checks)["output"], "0001")
        rects = {item["title"]: item["rect"] for item in json.loads((folder / "trace.json").read_text())["frames"][0]["tree"]}
        self.assertAlmostEqual(rects["Two"][1] - rects["One"][1], 91, delta=0.5)
        footer = next(rect for title, rect in rects.items() if title.startswith("This footer"))
        self.assertGreater(footer[3], 30)
        self.assertLessEqual(footer[0] + footer[2], width - 36)
        self.assertGreater(rects["Four"][1], footer[1] + footer[3] + 30)
        starts = {}
        for x, y in re.findall(r'<use xlink:href="[^"]*" x="([^"]*)" y="([^"]*)"/>', (folder / "000.svg").read_text()):
            starts.setdefault(round(float(y)), []).append(float(x))
        trailing, middle, leading = (min(starts[y]) for y in sorted(starts)[-3:])
        self.assertGreater(trailing, width - 110)
        self.assertAlmostEqual(middle, width / 2 - 17, delta=2)
        self.assertAlmostEqual(leading, 36, delta=1)

    def test_the_safe_area_reaches_delegate_apps_and_backgrounds_pass_it(self):
        with mock.patch.dict(os.environ, {"VPHONE_WINDOW": "402x874,62,34"}):
            orders = self.report(FIXTURE / "Orders.xcodeproj", "--checks", FIXTURE / "orders.json")
            edges = self.report(FIXTURE / "Edges.swift", "--checks", FIXTURE / "edges.json")
        frame = json.loads(Path(orders["output"], "0001/trace.json").read_text())["frames"][0]
        rects = {item["title"]: item["rect"] for item in frame["tree"]}
        self.assertEqual(rects["Orders, About"], [0, 62, 402, 778])
        self.assertEqual(rects["Edit"][1], 76)
        whole = '<rect x="-40.2" y="-87.4" width="482.4" height="1048.8" fill="rgb({})" fill-opacity="1"/>'
        listed, colored, kept = (Path(edges["output"], "0001", name).read_text() for name in ("000.svg", "002.svg", "004.svg"))
        self.assertIn(whole.format("94.901961%, 94.901961%, 96.862745%"), listed)
        self.assertIn(whole.format("100%, 0%, 0%"), colored)
        self.assertNotIn(whole.format("0%, 0%, 100%"), kept)
        self.assertIn('fill="rgb(0%, 0%, 100%)" fill-opacity="1" d="M 0 62 L 402 62 ', kept)

    def test_list_rows_clear_the_navigation_bar_even_when_the_stack_extends_under_it(self):
        with mock.patch.dict(os.environ, {"VPHONE_WINDOW": "402x874,62,34"}):
            report = self.report(FIXTURE / "ListInset.swift", "--checks", FIXTURE / "list-inset.json")
        self.assertNotIn("lenient_steps", report)
        frames = json.loads(Path(report["output"], "0001/trace.json").read_text())["frames"]
        rects = [{item["title"]: item["rect"] for item in frame["tree"]} for frame in frames]
        title = rects[1]["Stories"]
        self.assertGreater(rects[1]["Extended"][1], title[1] + title[3])
        self.assertEqual(rects[1]["Extended"][1], rects[0]["Regular"][1])
        self.assertLess(rects[2]["Bleed"][1], 62)

    def test_window_at_launch_and_after_layout(self):
        app = self.work / "ScreenSize.swift"
        app.write_text(r"""import SwiftUI
@main struct ScreenSize: App {
    let size = UIScreen.main.bounds.size
    var body: some Scene {
        WindowGroup {
            Text(verbatim: "\(Int(size.width))x\(Int(size.height))")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
""")
        checks = self.work / "screen.json"
        for override, size, rect in [(None, "402x874", [0, 62, 402, 778]), ("390x844,0,0", "390x844", [0, 0, 390, 844])]:
            with self.subTest(override=override), mock.patch.dict(os.environ):
                os.environ.pop("VPHONE_WINDOW", None)
                if override:
                    os.environ["VPHONE_WINDOW"] = override
                checks.write_text(json.dumps({"size": [["expect", size]]}))
                screen = self.report(app, "--checks", checks)
                width, height = size.split("x")
                self.assertIn(f'viewBox="0 0 {width} {height}"', Path(screen["output"], "0001/000.svg").read_text())
                orders = self.report(FIXTURE / "Orders.xcodeproj", "--checks", FIXTURE / "orders.json")
                tree = json.loads(Path(orders["output"], "0001/trace.json").read_text())["frames"][0]["tree"]
                self.assertEqual(next(item["rect"] for item in tree if item["title"] == "Orders, About"), rect)

    def test_background_model_updates_invalidate_the_view_and_scene_on_main(self):
        report = self.report(FIXTURE / "BackgroundModel.swift", "--checks", FIXTURE / "background-model.json")
        self.assertNotIn("warnings", report)
        self.assertNotIn("lenient_steps", report)

    def test_search_bars_and_message_fields_keep_their_size(self):
        with mock.patch.dict(os.environ, {"VPHONE_WINDOW": "402x874,62,34"}):
            report = self.report(FIXTURE / "FieldSizes.swift", "--checks", FIXTURE / "field-sizes.json")
        self.assertNotIn("lenient_steps", report)
        for result in report["results"]:
            folder = Path(report["output"], result["directory"])
            for frame in json.loads((folder / "trace.json").read_text())["frames"]:
                rects = {item["title"]: item["rect"] for item in frame["tree"]}
                svg = (folder / "{:03}.svg".format(frame["step"])).read_text()
                points = re.findall(r'<use [^>]* x="([\d.]+)" y="([\d.]+)"', svg)
                with self.subTest(name=result["name"], step=frame["step"]):
                    _, y, _, height = rects["Folders"]
                    self.assertAlmostEqual(rects["Messages"][1] - (y + height), 10, delta=1)
                with self.subTest(name=result["name"], step=frame["step"], field="message"):
                    self.assertAlmostEqual(rects[""][0], 18, delta=1)
                    self.assertGreater(rects[""][2], 300)
                    self.assertLess(rects[""][0] + rects[""][2], rects["Send"][0])
                with self.subTest(name=result["name"], step=frame["step"], field="search"):
                    prompts = [title for title in rects if title.startswith("Search messages")]
                    self.assertEqual(prompts, ["Search messages, senders, dates and attachments"])
                    x, y, width, height = rects[prompts[0]]
                    origins = [float(px) for px, py in points if y < float(py) < y + height]
                    self.assertTrue(origins)
                    self.assertLess(max(origins), x + width)
                with self.subTest(name=result["name"], step=frame["step"], field="trailing"):
                    x, y, width, height = rects["User name"]
                    origins = [float(px) for px, py in points if y < float(py) < y + height]
                    self.assertEqual(len(origins), len("User name"))
                    self.assertGreater(min(origins), x + width / 2)

    def test_buttons_take_the_font_and_color_set_on_them(self):
        checks = self.work / "buttons.json"
        checks.write_text(json.dumps({"a": [["expect", "Unset"]]}))
        folder = Path(self.report(FIXTURE / "Buttons.swift", "--checks", checks)["output"], "0001")
        tree = json.loads((folder / "trace.json").read_text())["frames"][0]["tree"]
        heights = {item["title"]: round(item["rect"][3]) for item in tree}
        self.assertEqual({name: heights[name] for name in ("Unset", "Own", "Parent", "Tint", "Inside", "Bordered", "Prominent", "Menu", "All")},
                         {"Unset": 20, "Own": 48, "Parent": 48, "Tint": 20, "Inside": 48, "Bordered": 30, "Prominent": 38, "Menu": 48, "All": 20})
        colors = re.findall(r'<g fill="rgb\(([^)]*)\)" fill-opacity="([^"]*)">', (folder / "000.svg").read_text())
        red, blue = ("100%, 21.960784%, 23.529412%", "1"), ("0%, 53.333333%, 100%", "1")
        self.assertEqual([colors.count(red), colors.count(blue)], [5, 3])

    def test_scroll_views_draw_under_the_home_indicator_and_scroll_clear(self):
        with mock.patch.dict(os.environ, {"VPHONE_WINDOW": "402x874,62,34"}):
            report = self.report(FIXTURE / "ScrollEdges.swift", "--checks", FIXTURE / "scroll-edges.json")
        self.assertNotIn("lenient_steps", report)
        folder = Path(report["output"], "0001")
        frames = {frame["step"]: frame["tree"] for frame in json.loads((folder / "trace.json").read_text())["frames"]}
        for step, last in [(0, "Row 39"), (4, "Item 39")]:
            with self.subTest(last=last):
                svg = (folder / f"{step:03}.svg").read_text()
                self.assertTrue(any(840 < float(y) < 874 for y in re.findall(r'<use [^>]* y="([\d.]+)"', svg)))
                _, top, _, height = next(item["rect"] for item in frames[step + 2] if item["title"] == last)
                self.assertGreater(top, 778)
                self.assertLessEqual(top + height, 840)

    def test_index_app_entities_keeps_typed_identifiers_in_the_local_index(self):
        checks = self.work / "indexednotes.json"
        checks.write_text(json.dumps({"check": [["eventually", "Two local notes", "1000"]]}))
        report = self.report(FIXTURE / "IndexedNotes.swift", "--checks", checks)
        self.assertNotIn("lenient_steps", report)
        self.assertIn("CSSearchableIndex.indexAppEntities: in-memory only, no system index or ranking", report["reached"])

    def test_local_reads_and_unsupported_uploads(self):
        report = self.report(FIXTURE / "LocalFiles.swift", "--checks", FIXTURE / "local-files.json")
        self.assertIn("MeasurementFormatter: units have English short names and are never converted", report["reached"])
        self.assertIn("NSFileCoordinator: local reads only, no upload archives", report["reached"])
        self.assertNotIn("lenient_steps", report)

    def test_labels_of_several_views_are_one_row(self):
        checks = self.work / "labels.json"
        checks.write_text(json.dumps({"a": [["expect", "sec"], ["expect", "1,234.5 Hz"]]}))
        report = self.report(FIXTURE / "Labels.swift", "--checks", checks)
        svg = Path(report["output"], "0001/trace.json").read_text()
        rects = {item["title"]: item["rect"] for item in json.loads(svg)["frames"][0]["tree"]}
        self.assertEqual(report["reached"], ["MeasurementFormatter: units have English short names and are never converted"])
        self.assertLess(rects["Left Right"][3], 21)
        self.assertGreater(rects["Left Right"][2], 300)
        self.assertIn("Plain left Plain right", rects)
        self.assertIn("Out left Out right", rects)
        self.assertEqual(rects["In left"][1], rects["In right"][1])

    def test_workouts_keep_their_values_but_health_queries_return_unavailable(self):
        report = self.report(FIXTURE / "HealthQueries.swift", "--checks", FIXTURE / "health-queries.json")
        self.assertIn("HealthKit", report["stand_ins"])
        for call in ("HKHealthStore.execute", "HKHealthStore.statusForAuthorizationRequest",
                     "HKHealthStore.enableBackgroundDelivery", "HKWorkoutRouteBuilder.insertRouteData",
                     "HKWorkoutRouteBuilder.finishRoute"):
            self.assertIn(f"{call}: there is no health data", report["reached"])
        self.assertNotIn("lenient_steps", report)

    def test_stand_ins_say_when_they_are_used(self):
        report = self.report(FIXTURE / "StandIns.swift", "--checks", FIXTURE / "stand-ins.json")
        self.assertEqual([len(result.get("reached", [])) for result in report["results"]], [0, 6])
        for call in ("NWPathMonitor: the network always reads as offline", "SecItem functions: keychain items are kept only until the app exits",
                     "HKHealthStore.isHealthDataAvailable: there is no health data", "LAContext.canEvaluatePolicy: it is always false",
                     "SCError: it always says that nothing failed", "CLLocationManager: there is no location"):
            self.assertIn(call, report["reached"])
        checks = self.work / "mail.json"
        checks.write_text(json.dumps({"a": [["expect", "Not asked"], ["tap", "Ask the network"], ["tap", "Write mail"]]}))
        report = self.report(FIXTURE / "StandIns.swift", "--checks", checks, status=1)
        log = Path(report["output"], "0001/app.log").read_text()
        self.assertIn("vphone: NWPathMonitor", log)
        self.assertIn("vphone: mail is not available", log)

    def test_accessory_session_reports_unavailable_without_adding_devices(self):
        checks = self.work / "accessories.json"
        checks.write_text(json.dumps({"check": [["eventually", "No accessories", "1500"]]}))
        report = self.report(FIXTURE / "Accessories.swift", "--checks", checks)
        self.assertNotIn("lenient_steps", report)
        self.assertIn("AccessorySetupKit", report["stand_ins"])
        self.assertIn("ASAccessorySession: accessory setup is unavailable", report["reached"])

    def test_bluetooth_reports_unsupported_to_a_late_delegate(self):
        report = self.report(FIXTURE / "Radio.swift", "--checks", FIXTURE / "radio.json")
        self.assertIn("CoreBluetooth", report["stand_ins"])
        self.assertIn("CBCentralManager: Bluetooth is unsupported", report["reached"])
        self.assertNotIn("lenient_steps", report)

    def test_camera_and_document_scanners_cannot_capture(self):
        checks = self.work / "scanners.json"
        checks.write_text(json.dumps({"check": [["eventually", "No scanner", "1000"]]}))
        report = self.report(FIXTURE / "Scanners.swift", "--checks", checks)
        self.assertNotIn("lenient_steps", report)
        self.assertIn("VisionKit", report["stand_ins"])
        self.assertIn("DataScannerViewController: scanning is unavailable", report["reached"])

    def test_photos_from_local_answers(self):
        from test_vphone_dswift_uikit import png

        (self.work / "portrait.png").write_bytes(png(5, 7))
        (self.work / "landscape.png").write_bytes(png(9, 4, (0, 100, 200)))
        (self.work / "broken.png").write_bytes(png(3, 3)[:36])
        answers, checks = self.work / "answers.json", self.work / "checks.json"
        answers.write_text(json.dumps({
            "GET https://gallery.example/portrait": {"file": "portrait.png"},
            "GET https://gallery.example/landscape": {"file": "landscape.png", "wait": 200},
            "GET https://gallery.example/broken": {"file": "broken.png"},
        }))
        checks.write_text(json.dumps({"photos": [
            ["expect", "Portrait"], ["expect", "Loading"], ["expect", "Damaged"], ["eventually", "Landscape", "200"],
        ]}))
        report = self.report(FIXTURE / "Photos.swift", "--checks", checks, "--responses", answers)
        folder = Path(report["output"], "0001")

        def sizes(frame):
            return re.findall(r'<image [^>]*width="(\d+)" height="(\d+)" xlink:href="data:image/png;base64,', frame.read_text())

        self.assertEqual(sizes(folder / "000.svg"), [("5", "7")])
        self.assertCountEqual(sizes(folder / "004.svg"), [("5", "7"), ("9", "4")])

    def test_reachability_requires_an_explicit_local_path_and_answers(self):
        checks, answers = self.work / "checks.json", self.work / "answers.json"
        answers.write_text(json.dumps({"GET https://feed.example/news": {"text": "Headlines"}}))
        app = FIXTURE / "LocalPath.swift"

        def check(expect, *args):
            checks.write_text(json.dumps({"feed": [["expect", expect]]}))
            return self.report(app, "--checks", checks, *args)

        with mock.patch.dict(os.environ):
            os.environ.pop("VPHONE_WEB_REACHABILITY", None)
            check("Offline", "--responses", answers)
            os.environ["VPHONE_WEB_REACHABILITY"] = "local"
            check("Offline")
            report = check("Headlines", "--responses", answers)
            for call in ("SCNetworkReachability", "NWPathMonitor"):
                self.assertIn(f"{call}: simulated path to local replies only", report["reached"])
            answers.write_text(json.dumps({"GET https://feed.example/other": {"text": "Other"}}))
            missing = check("No stories", "--responses", answers)
            self.assertEqual(missing["unanswered"], ["GET https://feed.example/news"])

    def test_url_session_uses_the_same_local_answers(self):
        folder = EXAMPLES / "Ferries"
        args = (folder / "Ferries.swift", "--responses", folder / "responses.json", "--checks")
        report = self.report(*args, folder / "checks.json")
        self.assertEqual(report["unanswered"], ["GET https://api.ferries.example/v1/sailings?day=today&harbor=west"])
        checks = self.work / "too-early.json"
        checks.write_text(json.dumps({"notice": [["tap", "Show notice"], ["expect", "Bring a coat"]]}))
        failure = self.report(*args, checks, status=1)["results"][0]
        self.assertIn("still waiting, use eventually: GET https://api.ferries.example/v1/notice (400 ms)", failure["error"])

    def test_fixed_location_requires_opt_in_and_is_reported(self):
        checks = self.work / "location.json"
        with mock.patch.dict(os.environ):
            os.environ.pop("VPHONE_WEB_LOCATION", None)
            checks.write_text(json.dumps({"location": [["tap", "Locate"], ["expect", "No location"]]}))
            offline = self.report(FIXTURE / "Location.swift", "--checks", checks)
            self.assertIn("CLLocationManager: there is no location", offline["reached"])
            os.environ["VPHONE_WEB_LOCATION"] = "48.5,-2.25"
            checks.write_text(json.dumps({"location": [["tap", "Locate"], ["eventually", "Two fixes", "1000"]]}))
            fixed = self.report(FIXTURE / "Location.swift", "--checks", checks)
            for call in ("CLLocationManager", "CLLocationManager.requestLocation", "CLLocationManager.startUpdatingLocation"):
                self.assertIn(f"{call}: one simulated test location", fixed["reached"])
            self.assertNotIn("48.5", str(fixed["reached"]))

    def test_response_deadlines_and_unfinished_loads(self):
        from test_vphone_dswift_responses import ANSWERS, SOURCE

        app = self.work / "Probe.swift"
        app.write_text(SOURCE)
        checks = self.work / "steps.json"
        checks.write_text(json.dumps({
            "on time": [["tap", "Chain"], ["eventually", "three slow answers", "900"]],
            "too early": [["tap", "Chain"], ["eventually", "three slow answers", "899"]],
            "forever": [["tap", "Forever"], ["expect", "Ready"]],
        }))
        answers = self.work / "answers.json"
        answers.write_text(json.dumps(ANSWERS))
        report = self.report(app, "--view", "Root", "--responses", answers, "--checks", checks, status=1)
        on_time, early, forever = report["results"]
        self.assertTrue(on_time["ok"])
        self.assertIn("timed out after 899 ms", early["error"])
        self.assertIn("never settles", forever["error"])

    def test_response_diagnostics_hide_credentials_but_matching_uses_the_whole_url(self):
        app = self.work / "Request.swift"
        url = "https://one.example/abcdef1234567890abcd?token=sample&day=today"
        app.write_text(f"""
import Foundation
import SwiftUI
struct Request: View {{
    @State private var text = "Waiting"
    var body: some View {{
        Text(text).task {{
            do {{
                let (data, _) = try await URLSession.shared.data(from: URL(string: "{url}")!)
                text = String(decoding: data, as: UTF8.self)
            }} catch {{ text = "Missing" }}
        }}
    }}
}}
""")
        checks = self.work / "steps.json"
        checks.write_text(json.dumps({"load": [["expect", "Matches"]]}))
        answers = self.work / "answers.json"
        args = (app, "--view", "Request", "--responses", answers, "--checks", checks)
        answers.write_text(json.dumps({"GET " + url: {"text": "Matches"}}))
        self.report(*args)
        answers.write_text(json.dumps({"GET https://one.example/other": {"text": "Other"}}))
        report = self.report(*args, status=1)
        self.assertEqual(report["unanswered"], ["GET https://one.example/REDACTED?day=today&token=REDACTED"])
        for file in Path(report["output"]).rglob("*"):
            if file.is_file() and file.suffix in (".json", ".log"):
                self.assertNotIn("sample", file.read_text())
                self.assertNotIn("abcdef1234567890abcd", file.read_text())

    def test_market_draws_every_half_point_divider(self):
        with mock.patch.dict(os.environ, {"VPHONE_WINDOW": "402x874,62,34"}):
            report = self.report(EXAMPLES / "Market.swift", "--checks", EXAMPLES / "market.json")
        for result in report["results"]:
            folder = Path(report["output"], result["directory"])
            for frame in json.loads((folder / "trace.json").read_text())["frames"]:
                svg = (folder / f"{frame['step']:03}.svg").read_text()
                lines = re.findall(r'fill-opacity="0\.290196" d="M [\d.]+ ([\d.]+) L [\d.]+ [\d.]+ L [\d.]+ ([\d.]+)', svg)
                with self.subTest(result["name"], step=frame["step"]):
                    self.assertEqual(len(lines), 3 if any(item["title"] == "Boxes" for item in frame["tree"]) else 2)
                    for top, bottom in lines:
                        self.assertEqual(float(bottom) - float(top), 0.5)

    def test_examples(self):
        cases = {
            "Market": ([EXAMPLES / "Market.swift", "--checks", EXAMPLES / "market.json"], None),
            "TrailKit": ([*sorted((EXAMPLES / "TrailKit").glob("*.swift")), "--checks", EXAMPLES / "TrailKit/checks.json"], None),
            "Rally": ([EXAMPLES / "Rally.swift", "--checks", EXAMPLES / "rally.json"], None),
            "Notebook": ([EXAMPLES / "Notebook.swift", "--view", "Notebook", "--checks", EXAMPLES / "notes.json"], None),
            "Darkroom": ([*sorted((EXAMPLES / "Darkroom").glob("*.swift")), "--checks", EXAMPLES / "Darkroom/checks.json"], 6),
        }
        for name, (arguments, lenient) in cases.items():
            with self.subTest(name):
                self.assertEqual(self.report(*arguments).get("lenient_steps"), lenient)

    def test_hidden_tab_bar_releases_its_space_and_restores_its_controls(self):
        report = self.report(FIXTURE / "HiddenTabs.swift", "--checks", FIXTURE / "hidden-tabs.json")
        self.assertNotIn("lenient_steps", report)
        frames = json.loads(Path(report["output"], "0001/trace.json").read_text())["frames"]
        positions = [item["rect"][1] for frame in frames for item in frame["tree"] if item["title"] == "Show bar"]
        self.assertGreater(positions[0], positions[1] + 50)
        self.assertEqual(positions[0], positions[-2])
        self.assertEqual(positions[1], positions[-1])

    def test_async_item_loading_returns_registered_data_and_rejects_missing_types(self):
        checks = self.work / "items.json"
        checks.write_text(json.dumps({"load": [["eventually", "Local bytes", "500"]]}))
        report = self.report(FIXTURE / "LocalItem.swift", "--checks", checks)
        self.assertNotIn("lenient_steps", report)

    def test_mixer_names_differ(self):
        report = self.report(EXAMPLES / "Mixer.swift", "--checks", EXAMPLES / "mixer.json", status=1)
        self.assertEqual(report["results"][0]["error"], 'Expected one control named "Vocals", found 0')

    def test_package_discovers_implicit_localizations_and_catalogs(self):
        project = self.work / "Orders.xcodeproj"
        project.mkdir()
        (project / "project.pbxproj").write_bytes((FIXTURE / project.name / "project.pbxproj").read_bytes())
        package = self.work / "Prices"
        folder = package / "Sources/Prices"
        (folder / "Resources/en.lproj").mkdir(parents=True)
        (folder / "Resources/en.lproj/Localizable.strings").write_text('"item" = "Local price";')
        (folder / "Resources/en.lproj/Draft.txt").write_text("Not a resource")
        (folder / "Pictures.xcassets").mkdir()
        (folder / "Pictures.xcassets/Contents.json").write_text("{}")
        (package / "Package.swift").write_text("""// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "Prices", defaultLocalization: "en", targets: [
    .target(name: "Prices", exclude: ["Resources/en.lproj/Draft.txt"])
])
""")
        (folder / "Prices.swift").write_text("""import Foundation
public func price() -> String {
    let bundle = Bundle.module
    guard bundle.url(forResource: "Pictures", withExtension: "xcassets") != nil else { return "No catalog" }
    if FileManager.default.fileExists(atPath: bundle.bundleURL.appendingPathComponent("en.lproj/Draft.txt").path) {
        return "Included draft"
    }
    return bundle.localizedString(forKey: "item", value: nil, table: nil)
}
""")
        (self.work / "Orders").mkdir()
        (self.work / "Orders/App.swift").write_text("""import SwiftUI
import Prices
@main struct Orders: App { var body: some Scene { WindowGroup { Text(price()) } } }
""")
        checks = self.work / "price.json"
        checks.write_text(json.dumps({"test": [["expect", "Local price"]]}))
        report = self.report(project, "--checks", checks)
        self.assertNotIn("lenient_steps", report)
        self.assertIn("Bundle.module: package asset catalogs are uncompiled", report["reached"])

    def test_project_with_a_package_model_and_strings(self):
        report = self.report(FIXTURE / "Orders.xcodeproj", "--checks", FIXTURE / "orders.json")
        self.assertEqual(report["stand_ins"], ["HealthKit"])
        self.assertNotIn("lenient_steps", report)
        checks = self.work / "spanish.json"
        checks.write_text(json.dumps({"a": [["expect", "Pedidos: 0"], ["tap", "About"], ["expect", "Te damos la bienvenida"]]}))
        self.report(FIXTURE / "Orders.xcodeproj", "--language", "es", "--checks", checks)

    def test_package_type_is_not_ambiguous_with_implicit_combine(self):
        project = self.work / "Orders.xcodeproj"
        project.mkdir()
        (project / "project.pbxproj").write_bytes((FIXTURE / project.name / "project.pbxproj").read_bytes())
        package = self.work / "Prices"
        folder = package / "Sources/Prices"
        folder.mkdir(parents=True)
        (package / "Package.swift").write_text("""// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "Prices", targets: [.target(name: "Prices")])
""")
        (folder / "Plan.swift").write_text("""public struct Subscription {
    public init() {}
    public let label = "Weekly"
}
""")
        (self.work / "Orders").mkdir()
        (self.work / "Orders/App.swift").write_text("""import SwiftUI
import Prices
@main struct Orders: App {
    let plan: Subscription = .init()
    var body: some Scene { WindowGroup { Text(plan.label) } }
}
""")
        checks = self.work / "plan.json"
        checks.write_text(json.dumps({"test": [["expect", "Weekly"]]}))
        report = self.report(project, "--checks", checks)
        self.assertNotIn("lenient_steps", report)

    def test_image_set_template_and_clipped_fill_beside_a_wide_caption(self):
        catalog = self.work / "Cards.xcassets"
        for name, file in (("wide", "wide.svg"), ("badge", "badge.pdf"), ("damaged", "bad.pdf")):
            folder = catalog / f"{name}.imageset"
            folder.mkdir(parents=True)
            properties = {"template-rendering-intent": "template"} if name == "badge" else {}
            (folder / "Contents.json").write_text(json.dumps({"images": [{"filename": file}], "properties": properties}))
        (catalog / "wide.imageset/wide.svg").write_text(
            '<svg xmlns="http://www.w3.org/2000/svg" width="120" height="60"><rect width="120" height="60"/></svg>')
        (catalog / "damaged.imageset/bad.pdf").write_bytes(b"%PDF-1.4\n")
        (catalog / "badge.imageset/badge.pdf").write_bytes(
            b"%PDF-1.4\n1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n"
            b"2 0 obj\n<< /Type /Pages /Count 1 /Kids [3 0 R] >>\nendobj\n"
            b"3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 24 12] /Resources << >> /Contents 4 0 R >>\nendobj\n"
            b"4 0 obj\n<< /Length 14 >>\nstream\n6 3 12 6 re f\nendstream\nendobj\n"
            b"xref\n0 5\n0000000000 65535 f\r\n0000000009 00000 n\r\n0000000058 00000 n\r\n"
            b"0000000115 00000 n\r\n0000000217 00000 n\r\ntrailer\n<< /Root 1 0 R /Size 5 >>\nstartxref\n280\n%%EOF\n")
        checks = self.work / "cards.json"
        checks.write_text(json.dumps({"cards": [["expect", "Cards"]]}))
        report = self.report(FIXTURE / "ImageCards.swift", "--view", "ImageCards", "--resources", catalog, "--checks", checks)
        folder = Path(report["output"], "0001")
        tree = json.loads((folder / "trace.json").read_text())["frames"][0]["tree"]
        rects = {item["title"]: item["rect"] for item in tree}
        with self.subTest("clipped fill"):
            self.assertEqual([item["rect"][2:] for item in tree if item["title"] == "wide"], [[90, 45], [180, 90]])
            self.assertLess(rects["R"][0] - rects["L"][0], 90)
        with self.subTest("template"):
            self.assertEqual(rects.get("badge", [])[2:], [24, 12])
            self.assertEqual(rects["damaged"][2:], [0, 0])
            svg = (folder / "000.svg").read_text()
            self.assertIn('fill="rgb(100%, 21.960784%, 23.529412%)"', svg)
            self.assertIn("<mask", svg)

    def test_local_names_do_not_hide_asset_colors_but_static_colors_do(self):
        fixture = ROOT / "tests/fixtures/ResourceApp"
        checks = self.work / "palette.json"
        checks.write_text(json.dumps({"check": [["expect", name] for name in ("Marsh", "Paper", "Reed", "Signal")]}))
        self.report(fixture / "CatalogNames.swift", "--view", "CatalogNames",
                    "--resources", fixture / "Bird Log/Assets.xcassets", "--checks", checks)

    def test_resources_of_the_default_host(self):
        folder = ROOT / "tests/fixtures/ResourceApp"
        steps = json.loads((folder / "checks.json").read_text())["log"]
        # This engine adds the picture to the button's name instead of reporting it as the value.
        steps = [["tap", "Icons/feather Add one"] if step == ["tap", "Add one"] else step for step in steps if step[0] != "value"]
        checks = self.work / "birds.json"
        checks.write_text(json.dumps({"log": steps}))
        self.report(folder / "Bird Log.xcodeproj", "--checks", checks)

    def test_literal_markdown_entities_are_not_applied_to_string_values(self):
        app = self.work / "Entities.swift"
        app.write_text(r'''
import SwiftUI

struct Entities: View {
    let value = "55&deg;"
    let name = "a*b*"
    var body: some View {
        VStack {
            Text("55&deg;")
            Text("**H:57&#176;  L:45&#xB0;**")
            Text("A &amp; B &unknown; &amp;deg;")
            Text("`code &deg;`")
            Text("escaped \\&deg;")
            Text(value)
            Text(verbatim: "55&deg;")
            Text("**\(value)** &deg;")
            Text("**\(name)** &deg;")
        }
    }
}
''')
        checks = self.work / "entities.json"
        checks.write_text(json.dumps({"labels": [["expect", "55°"]]}))
        report = self.report(app, "--view", "Entities", "--checks", checks)
        tree = json.loads(Path(report["output"], "0001/trace.json").read_text())["frames"][0]["tree"]
        self.assertEqual([item["title"] for item in tree], [
            "55°", "H:57°  L:45°", "A & B &unknown; &deg;", "code &deg;", "escaped &deg;", "55&deg;", "55&deg;",
            "55&deg; °", "a*b* °",
        ])

    def test_missing_named_fonts_report_the_face_measured_and_drawn(self):
        app = FIXTURE / "FontChoices.swift"
        checks = self.work / "faces.json"
        checks.write_text(json.dumps({"faces": [["expect", "Mountain 23"]]}))
        args = ("--view", "FontChoices", "--checks", checks)
        fallback = self.report(app, *args)
        self.assertCountEqual(fallback.get("reached", []), [
            "Font.custom: Jost in place of Futura",
            "Font.custom: Barlow Condensed ExtraBold in place of Futura-CondensedExtraBold",
            "Font.custom: Inter in place of UnavailableSans",
        ])
        direct = self.work / "Bundled.swift"
        direct.write_text(app.read_text().replace("Futura-CondensedExtraBold", "BarlowCondensed-ExtraBold")
                          .replace("Futura", "Jost-Regular"))
        faces = ROOT / "swift-host/web/additions/fonts"
        bundled = self.report(direct, *args, "--resources", faces / "Jost.ttf", "--resources", faces / "BarlowCondensed-ExtraBold.ttf")
        self.assertEqual(bundled["reached"], ["Font.custom: Inter in place of UnavailableSans"])
        first, second = (Path(report["output"], "0001") for report in (fallback, bundled))
        tree = json.loads((first / "trace.json").read_text())["frames"][0]["tree"]
        self.assertEqual(tree, json.loads((second / "trace.json").read_text())["frames"][0]["tree"])
        self.assertEqual(len({item["rect"][2] for item in tree}), 3)
        self.assertEqual((first / "000.svg").read_text(), (second / "000.svg").read_text())

    def test_app_fonts_choose_a_file_for_both_measurement_and_drawing(self):
        app = self.work / "Fonts.swift"
        app.write_text("""
import SwiftUI
struct Fonts: View {
    var body: some View {
        VStack {
            Text("ab AV").font(.custom("Boxes-Regular", size: 20))
            Text("ab AV").font(.custom("boxes", size: 20)).bold()
            Text("ab AV").font(.custom("Boxes Bold", size: 20))
            Text("ab AV").font(.custom("Missing", size: 20))
            Text("ab AV").font(.system(size: 20))
            Text("ab AV").font(.custom("Boxes-Regular", size: 20)).italic()
            Text("a一b").font(.custom("Boxes-Regular", size: 20))
            Text("一").font(.system(size: 20))
        }
    }
}
""")
        checks = self.work / "fonts.json"
        checks.write_text(json.dumps({"fonts": [["expect", "ab AV"]]}))
        fonts = ROOT / "tests/fixtures/fonts"
        report = self.report(app, "--view", "Fonts", "--resources", fonts / "Boxes-Regular.ttf",
                             "--resources", fonts / "Boxes-Bold.ttf", "--checks", checks)
        folder = Path(report["output"], "0001")
        tree = json.loads((folder / "trace.json").read_text())["frames"][0]["tree"]
        sizes = [item["rect"][2:] for item in tree]
        self.assertEqual(sizes[:3], [[50, 30], [58, 30], [58, 30]])
        self.assertEqual(sizes[3], sizes[4])
        self.assertNotEqual(sizes[0], sizes[3])
        self.assertEqual(sizes[5], sizes[0])
        self.assertAlmostEqual(sizes[6][0], 20 + sizes[7][0], delta=0.01)
        self.assertAlmostEqual(tree[1]["rect"][1] - tree[0]["rect"][1], 30, delta=0.34)
        svg = (folder / "000.svg").read_text()
        for right in (9, 11):
            self.assertIn(f"M 1 0 L 1 -10 L {right} -10 L {right} 0 Z", svg)

    def test_swiftui_scope_preserves_utf16_text_runs_and_links(self):
        checks = self.work / "text.json"
        checks.write_text(json.dumps({"read": [["expect", "🎒 Café"]]}))
        report = self.report(FIXTURE / "AttributedRuns.swift", "--view", "AttributedRuns", "--checks", checks)
        self.assertIn("AttributedString: unsupported attributes were omitted", report["reached"])
        self.assertIn("rgb(100%, 40%, 20%)", Path(report["output"], "0001/000.svg").read_text())

    def test_text_has_the_default_hosts_size(self):
        apple = json.loads((ROOT / "tests/fixtures/text.json").read_text())
        cases = [(text.Font(*font), None, string) for font, strings in apple["strings"] for string, _ in strings[:4]]
        cases += [(text.Font(size, weight, style=style), room, string) for (size, weight, style), room, string, _ in apple["paragraphs"]]
        strange = ("One two\n\nthree", "the state-of-the-art e-mail", "a—b/c?d and/or", "你好，世界。今天下午", "🎉👩\u200d👩\u200d👧🇫🇷 ❤️ 1️⃣ ☀", "e\u0301 Ελλάδα Привет",
                   "안녕하세요 שלום नमस्ते", "Donaudampfschifffahrtsgesellschaft", "x² 12:34 – 5%", "a much longer line that ends with an I")
        cases += [(text.Font(17, 400, design, italic), room, string) for string in strange for room in (None, 90, 200)
                  for design, italic in (("default", False), ("default", True), ("serif", False), ("rounded", False), ("monospaced", False))]
        rows = []
        for font, room, string in cases:
            made = f".{font.style}" if font.style else f".system(size: {font.size}, design: .{font.design})"
            weight = {100: "ultraLight", 200: "thin", 300: "light", 400: "regular", 500: "medium", 600: "semibold", 700: "bold",
                      800: "heavy", 900: "black"}[font.weight]
            slant = ".italic()" if font.italic else ""
            frame = f".fixedSize(horizontal: false, vertical: true).frame(width: {room}, alignment: .leading)" if room else ".fixedSize()"
            rows.append(f"Text(verbatim: {json.dumps(string, ensure_ascii=False)}).font({made}.weight(.{weight})){slant}{frame}")
        app = self.work / "Texts.swift"
        groups = [rows[at : at + 8] for at in range(0, len(rows), 8)]
        app.write_text("import SwiftUI\n" + "".join(
            f"struct Part{n}: View {{ var body: some View {{ VStack(alignment: .leading) {{\n" + "\n".join(group) + "\n} } }\n"
            for n, group in enumerate(groups)) + "struct Texts: View { var body: some View { ScrollView { VStack(alignment: .leading) {\n"
            + "\n".join("Group { " + "; ".join(f"Part{n}()" for n in range(at, min(at + 8, len(groups)))) + " }" for at in range(0, len(groups), 8))
            + "\n} } } }\n")
        checks = self.work / "texts.json"
        checks.write_text(json.dumps({"a": [["expect", cases[0][2]]]}))
        self.report(app, "--view", "Texts", "--checks", checks)
        tree = json.loads(next(self.work.rglob("trace.json")).read_text())["frames"][0]["tree"]
        self.assertEqual([item["title"] for item in tree], [string for _, _, string in cases])
        for item, (font, room, string) in zip(tree, cases):
            expected = text.size(text.lines(string, room or float("inf"), font), room, font)
            with self.subTest(string, font=font, room=room):
                for ours, theirs in zip(item["rect"][2:], expected):
                    self.assertAlmostEqual(ours, theirs, delta=0.02)

    def test_failed_step_and_build_error(self):
        checks = self.work / "wrong.json"
        checks.write_text((EXAMPLES / "market.json").read_text().replace('"$54"', '"$57"'))
        report = self.report(EXAMPLES / "Market.swift", "--checks", checks, status=1)
        self.assertEqual((report["failed"], report["results"][0]["failed_step"]), (1, 6))
        broken = self.work / "Broken.swift"
        broken.write_text("import SwiftUI\nstruct Broken: View { var body: some View { Txt() } }\n")
        result, _ = self.swift(broken, "--view", "Broken", "--checks", checks, status=2)
        self.assertIn("Broken.swift:2", json.loads(result.stdout)["error"])


if __name__ == "__main__":
    unittest.main()
