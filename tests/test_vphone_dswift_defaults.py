"""Check that UserDefaults takes and gives values as key-value coding does on an iPhone."""

import json
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
APP = """import SwiftUI
struct Root: View {
    @State private var shown = "empty"
    private let store = UserDefaults.standard
    private func show() {
        let numbers = (store.value(forKey: "numbers") as? [Int])?.reduce(0, +)
        shown = "\\(store.value(forKey: "name") as? String ?? "none") \\(numbers ?? -1) \\(store.integer(forKey: "count"))"
    }
    var body: some View {
        VStack {
            Text(shown)
            Button("Save") {
                store.setValue("Ada", forKey: "name")
                store.setValue([1, 2, 3], forKey: "numbers")
                store.setValue(7, forKey: "count")
                show()
            }
            Button("Forget") { store.setValue(nil, forKey: "name"); show() }
        }
    }
}
"""


@unittest.skipUnless(shutil.which("swiftc") and sys.platform == "linux", "Swift on Linux")
class Defaults(unittest.TestCase):
    def test_values_by_key(self):
        steps = [["tap", "Save"], ["expect", "Ada 6 7"], ["tap", "Forget"], ["expect", "none 6 7"]]
        with tempfile.TemporaryDirectory() as temp:
            temp = Path(temp)
            (temp / "Root.swift").write_text(APP)
            (temp / "checks.json").write_text(json.dumps({"defaults": steps}))
            result = subprocess.run([ROOT / "vphone", "swift", temp / "Root.swift", "--view", "Root", "--checks", temp / "checks.json",
                                     "--output", temp / "out"], capture_output=True, text=True, timeout=900)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)


if __name__ == "__main__":
    unittest.main()
