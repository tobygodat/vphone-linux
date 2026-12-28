"""Check Swift source compatibility through the public Linux command."""

import json
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

CLI = Path(__file__).resolve().parents[1] / "vphone"


@unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
class SwiftControls(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.base = Path(temp.name)

    def check(self, source, checks, status=0):
        work = self.base / self._testMethodName
        work.mkdir()
        (work / "Screen.swift").write_text("import SwiftUI\n" + source)
        (work / "checks.json").write_text(json.dumps(checks))
        result = subprocess.run(
            [CLI, "swift", "Screen.swift", "--view", "Screen", "--checks", "checks.json", "--output", "out"],
            cwd=work, env=dict(os.environ, XDG_CACHE_HOME=str(self.base / "cache")),
            capture_output=True, text=True, check=False,
        )
        self.assertEqual(result.returncode, status, result.stdout + result.stderr)
        self.host = work / "out/swift-host"
        return json.loads((self.host / "report.json").read_text())["results"]

    def test_labels_rebuild_with_state(self):
        source = r"""
struct Screen: View {
    @State private var open = false
    @State private var tickets = 0
    var body: some View {
        VStack {
            Toggle(isOn: $open) { Text(open ? "Close" : "Open") }.accessibilityIdentifier("desk")
            Button(action: { tickets += 1 }) { Text("Issue \(tickets + 1)").bold() }.disabled(!open)
            Text("Total: \(tickets)")
        }
        .navigationBarTitle(Text("Desk \(tickets)"))
    }
}
"""
        passed, blocked, stale = self.check(source, {
            "issue": [["expect", "Total: 0"], ["absent", "Desk 0"], ["tap", "Open"], ["value", "desk", "on"],
                      ["tap", "Issue 1"], ["expect", "Issue 2"], ["expect", "Total: 1"], ["tap", "Close"],
                      ["value", "desk", "off"]],
            "closed": [["expect", "Total: 0"], ["tap", "Issue 1"]],
            "stale": [["tap", "Open"], ["tap", "Issue 1"], ["expect", "Total: 0"]],
        }, status=1)
        self.assertTrue(passed["ok"])
        self.assertIn("disabled", blocked["error"])
        self.assertEqual(stale["failed_step"], 3)
        self.assertIn("Total: 1", stale["error"])
        path = self.host / passed["directory"]
        root = json.loads((path / "trace.json").read_text())["frames"][-1]["tree"][0]
        self.assertEqual(root["navigationTitle"], "Desk 1")
        self.assertTrue(root["children"][1]["bold"])
        svg = (path / passed["frames"][-1]).read_text()
        self.assertIn("Issue 2", svg)
        self.assertNotIn("Desk 1", svg)

    def test_explicit_enabled_entry(self):
        source = """
struct Screen: View {
    @State private var draft = ""
    @State private var saved = ""
    @State private var locked = true
    var body: some View {
        VStack {
            TextField("Units", text: $draft).keyboardType(.decimalPad).padding(.top, 10)
            HStack { TextField("Units", text: $saved).accessibilityIdentifier("saved") }.disabled(locked)
            Button("Save") { saved = draft }
            Toggle("Lock", isOn: $locked)
        }
    }
}
struct Sample: PreviewProvider {
    static var previews: some View { Text("Preview only") }
}
"""
        passed, ambiguous, none, multiple, incompatible = self.check(source, {
            "save": [["value", "saved", ""], ["enterEnabled", "Units", "2.5"], ["tap", "Save"],
                     ["value", "saved", "2.5"], ["absent", "Preview only"]],
            "strict": [["expect", "Units"], ["enter", "Units", "3"]],
            "none": [["expect", "Units"], ["enterEnabled", "saved", "3"]],
            "multiple": [["expect", "Units"], ["tap", "Lock"], ["enterEnabled", "Units", "3"]],
            "wrong control": [["expect", "Units"], ["enterEnabled", "Save", "3"]],
        }, status=1)
        self.assertTrue(passed["ok"])
        self.assertIn("found 2", ambiguous["error"])
        self.assertIn("found 0", none["error"])
        self.assertIn("found 2", multiple["error"])
        self.assertIn("does not support", incompatible["error"])
        trace = json.loads((self.host / passed["directory"] / "trace.json").read_text())
        field = trace["frames"][0]["tree"][0]["children"][0]
        self.assertEqual(field["keyboardType"], "decimalPad")
        self.assertEqual(field["steps"], [["padding", 10, 0, 0, 0]])

    def test_reject_composite_label_after_action(self):
        failed, = self.check("""
struct Screen: View {
    @State private var extra = false
    var body: some View {
        Toggle(isOn: $extra) {
            Text("More")
            if extra { Button("Details") {} }
        }
    }
}
""", {"composite": [["value", "More", "off"], ["tap", "More"]]}, status=1)
        self.assertEqual(failed["failed_step"], 2)
        self.assertIn("can't hold another control", failed["error"])


if __name__ == "__main__":
    unittest.main()
