"""Run with Linux Swift 6 on PATH."""

import json
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

CLI = Path(__file__).resolve().parents[1] / "vphone"
SOURCE = """import SwiftUI

@main struct OutboxApp: App {
    var body: some Scene { WindowGroup { Outbox() } }
}

struct Detail: View {
    @State var text = "Child"
    var body: some View {
        Text(text)
        Button("Edit") { Task { text = "Updated" } }
    }
}

struct Mirrored: View, CustomReflectable {
    @State var text = "Child"
    nonisolated var customMirror: Mirror { Mirror(reflecting: "mirrored") }
    var body: some View { Text(text) }
}

struct Outbox: View {
    @State private var status = "Draft"
    @State private var pending: Task<Void, Never>?

    var body: some View {
        Text(status)
        Button("Send") {
            status = "Queued"
            pending = Task {
                do {
                    try await Task.sleep(for: .milliseconds(120))
                    status = "Sent"
                } catch {
                    status = "Cancelled"
                }
            }
        }
        Button("Cancel") { pending?.cancel() }
        Button("Reveal") { Task { status = "Expanded" } }
        if status == "Expanded" { Detail() }
        Button("Share") { Task { status = "Shared" } }
        if status == "Shared" { Mirrored() }
        if status == "Sent" {
            Button("Clear") { status = "Draft" }
        }
    }
}
"""


@unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
class EventualTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(cls.temp.cleanup)
        cls.root = Path(cls.temp.name)
        (cls.root / "Outbox.swift").write_text(SOURCE)

    def invoke(self, suite, *args, status=0):
        (self.root / "checks.json").write_text(json.dumps(suite))
        result = subprocess.run(
            [CLI, "swift", "Outbox.swift", "--checks", "checks.json", "--json", *args],
            cwd=self.root, env=dict(os.environ, XDG_CACHE_HOME=str(self.root / "cache")),
            capture_output=True, text=True, timeout=60, check=False,
        )
        self.assertEqual(result.returncode, status, result.stderr + result.stdout)
        summary = json.loads(result.stdout)
        self.assertEqual(summary["ok"], status == 0)
        if status == 2:
            return summary["error"]
        self.output = Path(summary["output"])
        return json.loads((self.output / "report.json").read_text())["results"]

    def frames(self, result):
        path = self.output / result["directory"] / "trace.json"
        return json.loads(path.read_text())["frames"]

    def test_delayed_change_and_new_control(self):
        steps = [
            ["expect", "Draft"], ["tap", "Send"], ["expect", "Queued"],
            ["eventually", "Sent", "2000"], ["absent", "Queued"],
            ["tap", "Clear"], ["expect", "Draft"], ["absent", "Sent"],
        ]
        results = self.invoke({"send": steps}, "--repeat", "4")
        self.assertEqual(len({r["pid"] for r in results}), 4)
        for result in results:
            self.assertEqual(result["completed"], len(steps))
            frames = self.frames(result)
            self.assertEqual([f["step"] for f in frames], [0, 2, 4, 6])
            self.assertGreaterEqual(frames[2]["waited_ms"], 120)
            self.assertIn("Sent", (self.output / result["directory"] / "004.svg").read_text())

    def test_cancellation_and_immediate_match(self):
        results = self.invoke({
            "cancel": [["tap", "Send"], ["tap", "Cancel"], ["eventually", "Cancelled", "2000"]] * 3,
            "ready": [["eventually", "Draft", "1"]],
        })
        self.assertEqual([r["completed"] for r in results], [9, 1])

    def test_change_checks_without_editing_source(self):
        self.invoke({"now": [["expect", "Draft"]]})
        self.invoke({"later": [["tap", "Send"], ["eventually", "Sent", "2000"]]})
        immediate, = self.invoke({"now": [["tap", "Send"], ["expect", "Sent"]]}, status=1)
        self.assertIn("Queued", immediate["error"])

    def test_delayed_child_state(self):
        steps = [
            ["tap", "Reveal"], ["eventually", "Child", "2000"], ["tap", "Edit"],
            ["expect", "Child"], ["eventually", "Updated", "2000"], ["absent", "Child"],
        ]
        child, = self.invoke({"delayed child": steps})
        self.assertEqual(child["completed"], len(steps))

    def test_immediate_failure_and_eventual_timeout(self):
        immediate, expired, unsupported = self.invoke({
            "immediate": [["tap", "Send"], ["expect", "Sent"]],
            "expired": [["tap", "Send"], ["tap", "Cancel"], ["eventually", "Missing", "350"]],
            "unsupported": [["tap", "Share"], ["eventually", "Child", "2000"]],
        }, status=1)
        self.assertEqual(immediate["failed_step"], 2)
        self.assertIn('expect "Sent"', immediate["error"])
        self.assertIn("Queued", immediate["error"])
        self.assertEqual(immediate["frames"], ["000.svg", "001.svg"])
        self.assertEqual(expired["failed_step"], 3)
        for text in ("Missing", "350 ms", "Cancelled"):
            self.assertIn(text, expired["error"])
        self.assertGreaterEqual(self.frames(expired)[-1]["waited_ms"], 350)
        evidence = self.output / expired["directory"] / expired["frames"][-1]
        self.assertIn("Cancelled", evidence.read_text())
        self.assertEqual(unsupported["failed_step"], 2)
        self.assertIn("@State", unsupported["error"])

    def test_scenario_limit_still_applies(self):
        expired, fresh = self.invoke({
            "expired": [["eventually", "Missing", "5000"]],
            "fresh": [["expect", "Draft"]],
        }, "--timeout", "1", "--parallel", "1", status=1)
        self.assertIn("Timed out", expired["error"])
        self.assertTrue(fresh["ok"])

    def test_invalid_checks(self):
        for args in ([], ["0"], ["-1"], ["1.2"], [" 1"], ["60001"], [100], ["1", "extra"]):
            with self.subTest(args=args):
                self.assertIn("step 1", self.invoke({"bad": [["eventually", "Sent", *args]]}, status=2))
        self.assertIn("assertion", self.invoke({"bad": [["tap", "Send"], ["absent", "Draft"]]}, status=2))


if __name__ == "__main__":
    unittest.main()
