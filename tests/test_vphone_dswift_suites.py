"""Check the Swift runner's JSON object boundaries and ordered batch reports."""

import json
import platform
import runpy
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

HOST = Path(__file__).resolve().parents[1] / "swift-host"
SHOP = """import Foundation
import SwiftUI

enum Catalog {
    static let started = DispatchSemaphore(value: 0)
    static let name: String = {
        started.signal()
        Thread.sleep(forTimeInterval: 0.05)
        return "Pears"
    }()
}

@main struct Shop: App { var body: some Scene { WindowGroup { Shelf() } } }

struct Shelf: View {
    @State private var name = "Empty"
    var body: some View {
        Text(name)
        Button("Open") {
            Thread.detachNewThread { Catalog.started.wait(); _ = Catalog.name }
            let found = Catalog.name
            DispatchQueue.main.async { name = found }
        }
    }
}
"""


class SwiftSuites(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.checks = Path(tmp.name) / "checks.json"
        self.output = Path(tmp.name) / "results"
        self.source = Path(tmp.name) / "Shop.swift"

    def invoke(self, text, status):
        self.checks.write_text(text)
        process = subprocess.run(
            [
                HOST / "run",
                HOST / "examples/Market.swift",
                "--checks",
                self.checks,
                "--jobs",
                "3",
                "--repeat",
                "2",
                "--output",
                self.output,
            ],
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(process.returncode, status, process.stdout + process.stderr)
        return json.loads(process.stdout)

    def test_malformed_tail_never_starts_a_partial_suite(self):
        first = '{"a": [["expect", "$24"]]'
        for tail in [
            "",
            ",}",
            "} {}",
            "}x",
            ' "b": []}',
            ', "b" [["expect", "$24"]]}',
            ', "b": [["expect", "$24"]',
            r', "\u0061": [["expect", "$24"]]}',
        ]:
            with self.subTest(tail=tail):
                self.assertIn("error", self.invoke(first + tail, 2))
                self.assertFalse(self.output.exists())

    def write_shop(self):
        self.source.write_text(SHOP)
        steps = [["tap", "Open"], ["eventually", "Pears", "2000"]]
        self.checks.write_text(json.dumps({"open": steps, "again": steps}))

    def check_shared_value(self, *command, folder):
        """A forked app must be able to wait for Swift's locks and to use the main queue."""
        process = subprocess.run(
            [*command, "--repeat", "20", "--jobs", "4", "--timeout", "5", "--output", self.output],
            capture_output=True, text=True, check=False, cwd=folder,
        )
        self.assertEqual(process.returncode, 0, process.stdout + process.stderr)
        self.assertEqual(json.loads(process.stdout)["scenarios"], 40)

    def test_threads_that_wait_for_one_static_value(self):
        self.write_shop()
        self.check_shared_value(HOST / "run", self.source, "--checks", self.checks, folder=self.source.parent)

    @unittest.skipUnless(platform.machine() in ("x86_64", "aarch64"), "packing needs 64-bit Linux")
    def test_threads_that_wait_for_one_static_value_in_a_packed_app(self):
        self.write_shop()
        folder = self.source.parent
        subprocess.run([HOST.parent / "vphone", "swift", self.source, "--checks", self.checks, "--pack", folder / "shop.tar.xz"],
                       check=True, capture_output=True)
        subprocess.run(["tar", "xf", "shop.tar.xz"], cwd=folder, check=True)
        self.check_shared_value(folder / "vphone-check/run", "--json", folder=folder)

    @patch.object(sys, "path", [str(HOST), *sys.path])
    def test_reuse_only_identical_screens_in_a_batch(self):
        runner = runpy.run_path(str(HOST / "run"))
        drawings = runner["Drawings"]()

        def screen(color):
            return [{"ordered": True, "kind": "column", "alignment": ["center", "center"], "children": [
                {"kind": "text", "title": "Tea", "foreground": color},
            ]}]

        red = drawings.draw(screen("red"))
        blue = drawings.draw(screen("blue"))
        self.assertEqual(red, runner["render"](screen("red")).encode())
        self.assertEqual(blue, runner["render"](screen("blue")).encode())
        self.assertNotEqual(red, blue)
        self.assertIs(drawings.draw(screen("red")), red)
        self.assertIsNot(runner["Drawings"]().draw(screen("red")), red)
        drawings.limit = drawings.size
        drawings.draw(screen("green"))
        self.assertIsNot(drawings.draw(screen("red")), red)
        self.assertLessEqual(drawings.size, drawings.limit)

    @unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
    def test_multiline_unicode_and_escaped_delimiters(self):
        customer = 'Ari,\n"{}": 🛒'
        cases = {
            'pickup: \\ "': [["enter", "First name", customer], ["value", "First name", customer]],
            "bad, }": [["expect", "$25"]],
            "delivery": [["tap", "delivery"], ["expect", "$30"]],
        }
        summary = self.invoke("\r\n " + json.dumps(cases, indent=2, ensure_ascii=False) + " \t\n", 1)
        results = json.loads((self.output / "report.json").read_bytes())["results"]
        self.assertEqual([(r["name"], r["steps"]) for r in results], list(cases.items()) * 2)
        self.assertEqual([r["ok"] for r in results], [True, False, True] * 2)
        self.assertEqual(summary["first_failure"], results[1])
        self.assertEqual(summary["failed"], 2)


if __name__ == "__main__":
    unittest.main()
