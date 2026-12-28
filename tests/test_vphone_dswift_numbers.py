"""Numbers in string literals. The forms are those of Apple's NumberText recording."""

import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "swift-host"))
from support import needed  # noqa: E402

SOURCE = """
import SwiftUI
struct Root: View {
    @State private var on = false
    @State private var note = ""
    private let slider = 0.25, date = 1_790_000_000.0, count = 1_234_567, below = -98_765
    private let maybe: Int? = 1_500
    var body: some View {
        NavigationStack {
            List {
                EXTRA
                Text("\\(slider)")
                Text("\\(date)")
                Text("\\(count) \\(below) \\(999)")
                Text("\\(slider, specifier: "%.1f") \\(count, specifier: "%05d") \\(42, specifier: "%05d") \\(count, format: .number) \\(-Double.infinity)")
                Text("\\(maybe)")
                Text(verbatim: "\\(count) \\(slider)")
                Text("\\(count) \\(slider)" as String)
                Button("button \\(count)") {}
                Toggle("toggle \\(slider)", isOn: $on)
                TextField("field \\(count)", text: $note)
                TextField("tall \\(count)", text: $note, axis: .vertical)
                SecureField("secure \\(count)", text: $note)
                Button("delete \\(count)", role: .destructive) {}
                Menu("menu \\(count)") {}
                Link("link \\(count)", destination: URL(string: "https://example.com")!)
            }
            .navigationTitle("title \\(count)")
        }
    }
}
"""
SHOWN = ["title 1,234,567", "0.250000", "1,790,000,000.000000", "1,234,567 -98,765 999", "0.2 1,234,567 00,042 1,234,567 -∞", "Optional(1500)", "1234567 0.25",
         "1234567 0.25", "button 1,234,567", "toggle 0.250000", "field 1,234,567",
         "tall 1,234,567", "secure 1,234,567", "delete 1,234,567", "menu 1,234,567", "link 1,234,567"]


def titles(nodes):
    for node in nodes:
        if "title" in node:
            yield node["title"]
        yield from titles(node.get("children", []))


@unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
class SwiftNumbers(unittest.TestCase):
    def shown(self, extra=""):
        with tempfile.TemporaryDirectory() as temp:
            work = Path(temp)
            (work / "Root.swift").write_text(SOURCE.replace("EXTRA", extra))
            (work / "check.json").write_text(json.dumps({"check": [["expect", "0.250000"]]}))
            result = subprocess.run(
                [ROOT / "vphone", "swift", "Root.swift", "--view", "Root", "--checks", "check.json", "--output", "out"],
                cwd=work, env=dict(os.environ, XDG_CACHE_HOME=str(work / "cache")), capture_output=True, text=True, timeout=180,
            )
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            trace, = (work / "out/swift-host").glob("*/trace.json")
            tree = json.loads(trace.read_text())["frames"][-1]["tree"]
            return list(titles(tree))

    def test_texts_and_titles(self):
        self.assertEqual(self.shown(), SHOWN)

    def test_the_module_for_translations_writes_the_same(self):
        self.assertEqual(self.shown('Text("**bold**")'), [SHOWN[0], "bold", *SHOWN[1:]])

    def test_only_values_in_literals_need_the_module(self):
        self.assertEqual(needed('Text("plain")'), [])
        self.assertEqual(needed('Text("\\(count)")'), ["VPhoneNumbers"])
        self.assertEqual(needed('Text("**\\(count)**")'), ["VPhoneStrings"])


if __name__ == "__main__":
    unittest.main()
