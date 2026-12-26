"""Check the Swift runner's JSON object boundaries and ordered batch reports."""

import json
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

HOST = Path(__file__).resolve().parents[1] / "swift-host"


class SwiftSuites(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.checks = Path(tmp.name) / "checks.json"
        self.output = Path(tmp.name) / "results"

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
