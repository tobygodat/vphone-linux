"""Check apps that ask for their widgets to be reloaded, on Linux."""

import json
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
with patch.object(sys, "path", [str(ROOT / "swift-host"), *sys.path]):
    from support import Support


class Choice(unittest.TestCase):
    def test_only_apps_that_import_it_get_it(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "App.swift"
            for line, needed in (("// WidgetKit", False), ("import WidgetKit", True)):
                path.write_text(f"import SwiftUI\n{line}\n")
                self.assertEqual("WidgetKit" in Support([path]).modules, needed, line)


@unittest.skipUnless(shutil.which("swiftc") and sys.platform == "linux", "Swift on Linux")
class Apps(unittest.TestCase):
    def test_a_reload_is_recorded_from_any_thread(self):
        app = """import SwiftUI
import WidgetKit
struct Root: View {
    @State private var count = "unknown"
    var body: some View {
        VStack {
            Button("All") { WidgetCenter.shared.reloadAllTimelines() }
            Button("One") { Task.detached { WidgetCenter.shared.reloadTimelines(ofKind: "steps"); await MainActor.run { count = "asked" } } }
            Button("Count") { WidgetCenter.shared.getCurrentConfigurations { if case .success(let all) = $0 { count = "\\(all.count)" } } }
            Text(count)
        }
    }
}
"""
        checks = {"widgets": [["tap", "All"], ["did", "widgets", "all"], ["tap", "One"], ["eventually", "asked", "5000"], ["did", "widgets", "steps"],
                              ["tap", "Count"], ["eventually", "0", "5000"]]}
        with tempfile.TemporaryDirectory() as temp:
            temp = Path(temp)
            (temp / "Root.swift").write_text(app)
            (temp / "checks.json").write_text(json.dumps(checks))
            result = subprocess.run([ROOT / "vphone", "swift", temp / "Root.swift", "--view", "Root", "--checks", temp / "checks.json",
                                     "--output", temp / "out"], capture_output=True, text=True, timeout=900)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("WidgetCenter: the home screen has no widgets to reload", result.stdout + result.stderr)


if __name__ == "__main__":
    unittest.main()
