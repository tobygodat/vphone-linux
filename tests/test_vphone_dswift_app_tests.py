"""Run an app's own unit tests in the started app: XCTest and Swift Testing, with their failures, skips, crashes and hangs."""

import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
FIXTURE = ROOT / "tests/fixtures/TestedApp"
sys.path[:0] = [str(ROOT / "tools"), str(ROOT / "swift-host")]

from app_tests import find, on_main  # noqa: E402
from xcode_sources import Project, parse, resolve  # noqa: E402

CART = "Tea_ShopTests.CartTests"


class TestedApp(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.work = Path(tmp.name)
        self.root = shutil.copytree(FIXTURE, self.work / "shop")
        self.bundle = self.root / "Tea Shop.xcodeproj"


class Targets(TestedApp):
    def project(self):
        text = (self.bundle / "project.pbxproj").read_text()
        return Project(self.root, parse(text), lambda path: None)

    def test_unit_tests_and_ui_tests_run(self):
        self.assertEqual(self.project().test_targets("app"), [("units", False), ("screens", True)])
        self.assertEqual(self.project().test_targets("app", ["Tea ShopUITests"]), [("screens", True)])
        with self.assertRaisesRegex(ValueError, "no test target named 'Other'. The project has: 'Tea ShopTests', 'Tea ShopUITests'"):
            self.project().test_targets("app", ["Other"])

    def test_tests_of_another_app_are_left_out(self):
        project = self.project()
        project.objects["other"] = dict(project.objects["app"], name="Other")
        project.objects["dependency"]["target"] = "other"
        with self.assertRaisesRegex(ValueError, "no test target for this app"):
            project.test_targets("app")

    def test_conditions_come_from_the_debug_build(self):
        self.assertEqual(self.project().conditions(self.project().obj("app")), ["DEBUG"])

    def test_module_names(self):
        name = Project.module
        self.assertEqual(name({"PRODUCT_NAME": "$(TARGET_NAME)", "TARGET_NAME": "fetch-ios app"}), "fetch_ios_app")
        self.assertEqual(name({"PRODUCT_NAME": "2048", "TARGET_NAME": "x"}), "_2048")
        self.assertEqual(name({"PRODUCT_NAME": "Shop iOS", "PRODUCT_MODULE_NAME": "Shop"}), "Shop")
        self.assertEqual(name({"PRODUCT_NAME": "$(TARGET_NAME:c99extidentifier)", "TARGET_NAME": "Tea Shop"}), "Tea_Shop")

    def test_the_app_is_built_as_before(self):
        paths, project = resolve(self.bundle)
        self.assertEqual([path.name for path in paths], ["TeaShop.swift"])
        self.assertNotIn("Tea ShopTests", str(project))


@unittest.skipUnless(shutil.which("swiftc"), "needs Swift")
class Runs(TestedApp):
    def run_tests(self, *flags, status):
        self.runs = getattr(self, "runs", 0) + 1
        output = self.work / f"results-{self.runs}"
        env = dict(os.environ, XDG_CACHE_HOME=os.getenv("XDG_CACHE_HOME") or str(self.work / "cache"))
        result = subprocess.run([ROOT / "vphone", "swift", "test", self.root, "--output", output, *flags],
                                cwd=self.work, env=env, capture_output=True, text=True, check=False)
        self.assertEqual(result.returncode, status, result.stdout + result.stderr)
        self.printed = result.stdout
        report = json.loads((output / "swift-host/report.json").read_text())
        return report, {test["id"].partition("/Menu")[0]: test for test in report["results"]}

    def replace(self, name, old, new):
        path = self.root / name
        text = path.read_text()
        self.assertEqual(text.count(old), 1, old)
        path.write_text(text.replace(old, new))

    def test_xctest_and_swift_testing_pass_in_the_app(self):
        report, tests = self.run_tests(status=0)
        self.assertEqual((report["passed"], report["failed"], report["skipped"]), (16, 0, 2))
        self.assertEqual([name for name in tests if name.startswith(CART)], sorted(
            f"{CART}/{name}" for name in ("testAdd", "testAppIsRunning", "testFetch", "testFixture", "testIsDebugBuild",
                                          "testNoticeComesAfterAPause", "testPrices", "testSkipped", "testStartsEmpty", "testWaitsWithoutALimit")))
        skipped = tests[f"{CART}/testSkipped"]
        self.assertEqual((skipped["status"], skipped["reason"]), ("skipped", "needs a kettle"))
        line = (self.root / "Tea ShopTests/CartTests.swift").read_text().splitlines().index("    func testAdd() {") + 1
        self.assertIn(f"PASS CartTests/testAdd (Tea ShopTests/CartTests.swift:{line})", self.printed)
        self.assertIn("SKIP CartTests/testSkipped", self.printed)
        self.assertIn("PASS TapTests/testAdd (Tea ShopUITests/TapTests.swift:4)", self.printed)

    def test_only_what_changed_is_compiled_again(self):
        wrapper, log = self.work / "bin/swiftc", self.work / "calls"
        wrapper.parent.mkdir()
        wrapper.write_text(f'#!/bin/bash\nprintf "%s\\n" "$*" >> "{log}"\nexec "{shutil.which("swiftc")}" "$@"\n')
        wrapper.chmod(0o755)
        environment = {"PATH": f"{wrapper.parent}:{os.environ['PATH']}", "XDG_CACHE_HOME": str(self.work / "cache")}
        parts = {"Tea_ShopTests", "Tea_ShopUITests", "XCUIAutomation", "VPhoneTestRunner"}

        def compiled(status):
            log.write_text("")
            _, tests = self.run_tests(status=status)
            made = {re.search(r"-module-name (\S+)", line)[1] for line in log.read_text().splitlines() if "-emit-module" in line or "VPhoneTestRunner" in line}
            return made & parts, tests[f"{CART}/testAdd"]["status"]

        with patch.dict(os.environ, environment):
            self.assertEqual(compiled(0), (parts, "passed"))
            self.replace("Tea ShopTests/CartTests.swift", "        cart.add()\n        XCTAssertEqual(cart.cups, 1)", "        cart.add()\n        XCTAssertEqual(cart.cups, 3)")
            self.assertEqual(compiled(1), ({"Tea_ShopTests", "VPhoneTestRunner"}, "failed"))
            self.replace("Tea Shop/TeaShop.swift", "cups += 1", "cups += 3")
            self.assertEqual(compiled(1), (set(), "passed"))
            self.replace("Tea Shop/TeaShop.swift", "    func add() {", "    func empty() { cups = 0 }\n    func add() {")
            self.assertEqual(compiled(1), ({"Tea_ShopTests", "Tea_ShopUITests", "VPhoneTestRunner"}, "passed"))

    def test_a_view_edits_a_model_of_another_file(self):
        # The compiler looks into the model for its kind before it gets to the view.
        for name, text in {
            "AKind": "extension Tea.Kind: @retroactive CustomStringConvertible { public var description: String { rawValue } }",
            "ATeaView": 'struct TeaView: View { @Bindable var tea: Tea; var body: some View { TextField("Name", text: $tea.name) } }',
            "Tea": '@Model final class Tea { enum Kind: String, Codable { case black }; var name = ""; var kind: Kind?; init(name: String) { self.name = name } }',
        }.items():
            (self.root / f"Tea Shop/{name}.swift").write_text(f"import SwiftData\nimport SwiftUI\n\n{text}\n")
        report, _ = self.run_tests("--tests", "Tea ShopTests", status=0)
        self.assertEqual(report["failed"], 0)

    def test_failures_name_their_line_and_change_the_exit_code(self):
        self.replace("Tea Shop/TeaShop.swift", "cups += 1", "cups += 2")
        self.replace("Tea ShopTests/CartTests.swift", "testWaitsWithoutALimit() async {", "testWaitsWithoutALimit() async throws {\n        throw CancellationError()")
        report, tests = self.run_tests(status=1)
        failure = tests[f"{CART}/testAdd"]["failures"][0]
        self.assertIn('XCTAssertEqual failed: ("2") is not equal to ("1")', failure["message"])
        line = (self.root / "Tea ShopTests/CartTests.swift").read_text().splitlines().index("        XCTAssertEqual(cart.cups, 1)") + 1
        self.assertEqual((Path(failure["file"]).name, failure["line"]), ("CartTests.swift", line))
        self.assertIn(f"Tea ShopTests/CartTests.swift:{line}: ", self.printed)
        thrown = tests[f"{CART}/testWaitsWithoutALimit"]["failures"][0]
        self.assertEqual((thrown["file"], thrown["line"]), (tests[f"{CART}/testWaitsWithoutALimit"]["file"], tests[f"{CART}/testWaitsWithoutALimit"]["line"]))
        counts = next(test for test in report["results"] if test["test"] == "cartCounts()")
        self.assertEqual(counts["status"], "failed")
        self.assertEqual(Path(counts["failures"][0]["file"]).name, "MenuTests.swift")

    def test_a_target_that_does_not_compile_leaves_the_others_to_run(self):
        project = "Tea Shop.xcodeproj/project.pbxproj"
        text = (self.root / project).read_text()
        units = text[text.index("        units = {"):text.index("        screens = {")]
        self.replace(project, units, units + units.replace("units =", "late =").replace("Tea ShopTests", "Late").replace("(specs)", "(extra)"))
        self.replace(project, "(app, units, screens)", "(app, units, late, screens)")
        self.replace(project, "        taps = {", '        extra = {isa = PBXFileSystemSynchronizedRootGroup; path = Late; sourceTree = "<group>"; };\n        taps = {')
        self.replace(project, "(shop, specs, taps)", "(shop, specs, extra, taps)")
        (self.root / "Late").mkdir()
        (self.root / "Late/LateTests.swift").write_text("import XCTest\nclass LateTests: XCTestCase { func testLate() { missing() } }\n")
        report, tests = self.run_tests(status=1)
        self.assertEqual((report["ok"], report["passed"], report["failed"], report["skipped"]), (False, 16, 0, 2))
        self.assertEqual([target["target"] for target in report["not_compiled"]], ["Late"])
        self.assertIn("LateTests.swift:2", report["not_compiled"][0]["error"])
        self.assertIn("FAIL test target 'Late' does not compile", self.printed)
        only = subprocess.run([ROOT / "vphone", "swift", "test", self.root, "--tests", "Late", "--output", self.work / "late"],
                              cwd=self.work, env=dict(os.environ, XDG_CACHE_HOME=os.getenv("XDG_CACHE_HOME") or str(self.work / "cache")),
                              capture_output=True, text=True, check=False)
        self.assertEqual(only.returncode, 2, only.stdout + only.stderr)
        self.assertIn("test target 'Late' does not compile", only.stderr)

    def test_a_crash_and_a_hang_fail_only_their_own_tests(self):
        self.replace("Tea ShopTests/CartTests.swift", "        cart.add()\n        XCTAssertEqual(cart.cups, 1)",
                     '        fatalError("spilled")')
        self.replace("Tea ShopTests/CartTests.swift", "XCTAssertTrue(Menu.isDebug)", "while true { usleep(1000) }")
        self.replace("Tea ShopTests/MenuTests.swift", 'price > 0', 'price > (tea == "Sencha" ? [Int]()[price] : 0)')
        report, tests = self.run_tests("--timeout", "4", status=1)
        failed = {name: test["failures"][0]["message"] for name, test in tests.items() if test["status"] == "failed"}
        self.assertEqual(len(failed), 3, failed)
        self.assertRegex(failed[f"{CART}/testAdd"], r"The app crashed \(SIG\w+\): .*spilled")
        self.assertEqual(failed[f"{CART}/testIsDebugBuild"], "No progress for 4 s")
        self.assertTrue(any("price" in name for name in failed))
        self.assertEqual((report["passed"], report["skipped"]), (13, 2))

    def test_no_test_passes_if_the_app_does_not_start(self):
        self.replace("Tea Shop/TeaShop.swift", "cart.opened = true", 'fatalError("no water")')
        report, _ = self.run_tests(status=1)
        self.assertEqual(report["passed"], 0)
        self.assertIn("The app did not start: The app crashed", report["problem"])
        self.assertIn("no water", report["problem"])


class Finding(unittest.TestCase):
    def test_main_actor_classes_set_up_on_the_main_actor(self):
        wrapped = "{ MainActor.assumeIsolated { () -> Void in x = 1 } }"
        for given, wanted in (
            ("@MainActor final class T: C { override func setUp() { x = 1 } }", f"@MainActor final class T: C {{ override func setUp() {wrapped} }}"),
            ("class T: C { override func setUp() { x = 1 } }", None),
            ("class T: C { @MainActor override func setUp() { x = 1 } }", f"class T: C {{            override func setUp() {wrapped} }}"),
            ("@MainActor class T: C { nonisolated override func setUp() { x = 1 } }", None),
            ("@MainActor class T: C { override func setUp() async throws { x = 1 } }", None),
            ("@MainActor class T: C { func a() { b { } }\n override func tearDownWithError() throws { if x { y() }\n } }",
             "@MainActor class T: C { func a() { b { } }\n override func tearDownWithError() throws { try MainActor.assumeIsolated { () throws -> Void in if x { y() }\n } } }"),
            ("@MainActor class A {}\nclass T: C { override func setUp() { x = 1 } }", None),
            ('@MainActor class T: C { let a = "{"; override func setUp() { x = 1 } }', f'@MainActor class T: C {{ let a = "{{"; override func setUp() {wrapped} }}'),
        ):
            self.assertEqual(on_main(given), wanted or given)
        self.assertIn("assumeIsolated", on_main("class T: C { override func setUp() { x = 1 } }", True))

    def test_classes_from_elsewhere_are_not_guessed(self):
        def symbol(identifier, *path, kind="swift.class"):
            return {"identifier": {"precise": identifier}, "pathComponents": path, "kind": {"identifier": kind},
                    "declarationFragments": [{"spelling": f"func {path[-1]}"}], "functionSignature": {"returns": [{"spelling": "()"}]},
                    "location": {"uri": "file:///A.swift", "position": {"line": 1}}}

        graph = {"symbols": [symbol("a", "A"), symbol("b", "B"), symbol("t", "A", "testX()", kind="swift.method"), symbol("u", "B", "testY()", kind="swift.method")],
                 "relationships": [{"kind": "inheritsFrom", "source": "a", "target": "s:6XCTest0A4CaseC"},
                                   {"kind": "inheritsFrom", "source": "b", "target": "s:5Other4CaseC"}]}
        self.assertEqual([test["id"] for test in find(graph, "M")], ["M.A/testX"])


if __name__ == "__main__":
    unittest.main()
