"""Run an app's own UI tests against a live session: what they find, tap and type, and how they fail."""

import re
import shutil
import unittest
from pathlib import Path

import test_vphone_dswift_app_tests as unit_tests

SHOP = unit_tests.ROOT / "tests/fixtures/UITestedApp"
UI = "Tea ShopUITests"

FAILING = """import XCTest

final class FailingTests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }
    override func tearDown() { print("tore down \\(name)") }

    func testAsync() async { XCTFail("first"); XCTFail("second") }
    func testMissing() {
        let app = XCUIApplication()
        app.launch()
        app.buttons["Nowhere"].tap()
        XCTFail("second")
    }
    @MainActor func testOnMain() { XCTFail("first"); XCTFail("second") }
    func testTwoOfThem() {
        let app = XCUIApplication()
        app.launch()
        app.cells.element.tap()
    }
    func testUnsupported() { XCUIDevice.shared.press(.home) }
    func testABeforeLaunch() { XCUIApplication().buttons["Add"].tap() }
    func testZGoesOn() {
        continueAfterFailure = true
        XCTFail("first")
        XCTFail("second")
    }
}
"""


@unittest.skipUnless(shutil.which("swiftc"), "needs Swift")
class UITests(unit_tests.TestedApp):
    run_tests, replace = unit_tests.Runs.run_tests, unit_tests.Runs.replace

    def setUp(self):
        super().setUp()
        (self.root / "Tea Shop/TeaShop.swift").write_text((SHOP / "TeaShop.swift").read_text())
        (self.root / UI / "TapTests.swift").unlink()

    def write(self, name, text):
        (self.root / UI / name).write_text(text)

    def test_a_shop_passes_its_tests(self):
        self.write("ShopTests.swift", (SHOP / "ShopTests.swift").read_text())
        project = self.bundle / "project.pbxproj"
        project.write_text(project.read_text().replace("SWIFT_VERSION = 5.0", "SWIFT_VERSION = 6.0"))
        report, tests = self.run_tests("--tests", UI, status=0)
        self.assertEqual((report["passed"], report["failed"]), (8, 0))
        picture = next(test for test in report["results"] if test["test"] == "testPicture")
        kept = self.work / "results-1/swift-host" / picture["attachments"][0]["file"]
        self.assertIn("Assam", kept.read_text())
        self.assertEqual(len(picture["measurements"][0]["seconds"]), 5)
        self.assertGreater(min(picture["measurements"][0]["seconds"]), 0)

    def test_failures_stop_a_test_and_name_what_is_missing(self):
        self.write("FailingTests.swift", FAILING)
        report, _ = self.run_tests("--tests", UI, status=1)
        failed = {test["test"]: [failure["message"] for failure in test["failures"]] for test in report["results"]}
        self.assertEqual({name: len(messages) for name, messages in failed.items()},
                         {**dict.fromkeys(failed, 1), "testZGoesOn": 2})
        self.assertIn('Failed to tap "Nowhere" Button: No matches found', failed["testMissing"][0])
        self.assertIn("Multiple matching elements found", failed["testTwoOfThem"][0])
        self.assertIn("XCUIDevice.press(_:) isn't supported", failed["testUnsupported"][0])
        self.assertIn("Call launch() first", failed["testABeforeLaunch"][0])
        lines = {test["test"]: Path(test["failures"][0]["file"]).name for test in report["results"]}
        self.assertEqual(set(lines.values()), {"FailingTests.swift"})
        log = (self.work / "results-1/swift-host/app.log").read_text()
        self.assertEqual(len(re.findall("tore down", log)), 7)

    def test_a_launch_test_fails_if_the_app_does_not_start(self):
        self.write("LaunchTests.swift", "import XCTest\nfinal class LaunchTests: XCTestCase { func testLaunch() { XCUIApplication().launch() } }\n")
        self.replace("Tea Shop/TeaShop.swift", "NavigationStack {\n            List", 'let _ = { fatalError("no water") }()\n        NavigationStack {\n            List')
        report, _ = self.run_tests("--tests", UI, status=1)
        self.assertEqual(report["passed"], 0)
        self.assertIn("Failed to launch the app", report["results"][0]["failures"][0]["message"])


if __name__ == "__main__":
    unittest.main()
