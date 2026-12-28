"""Check which font weight a text gets, against the case WeightOrder recorded on an iPhone 17 Pro with iOS 27.2."""

import json
import os
import re
import runpy
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
with patch.object(sys, "path", [str(ROOT / "swift-host"), *sys.path]):
    DRAW = runpy.run_path(str(ROOT / "swift-host/layout.py"))["draw"]

# The weight that has the recorded width: 193 is thin, 199 regular, 208.33 bold and 228.33 black.
CASES = [
    ("text.fontWeight(.thin).fontWeight(.black)", 200), ("text.fontWeight(.black).fontWeight(.thin)", 900),
    ("text.bold().fontWeight(.thin)", 700), ("text.fontWeight(.thin).bold()", 200), ("text.fontWeight(.thin).bold(false)", 200),
    ("text.fontWeight(.black).fontWeight(nil)", 900), ("text.font(.system(size: 17, weight: .black)).fontWeight(.thin)", 200),
    ("text.fontWeight(.thin).font(.system(size: 17, weight: .black))", 200), ("text.font(.system(size: 17, weight: .black)).bold()", 900),
    ("HStack { text }.fontWeight(.thin).fontWeight(.black)", 200), ("HStack { text }.fontWeight(.black).fontWeight(.thin)", 900),
    ("HStack { text }.bold().fontWeight(.thin)", 700), ("HStack { text }.fontWeight(.thin).bold()", 200),
    ("HStack { text }.bold(false).bold()", 400), ("HStack { text.fontWeight(.thin) }.fontWeight(.black)", 200),
    ("HStack { text.fontWeight(.thin) }.bold()", 200), ("HStack { text.bold() }.fontWeight(.thin)", 700),
    ("HStack { text.fontWeight(nil) }.fontWeight(.thin)", 400), ("HStack { text.font(.system(size: 17, weight: .black)) }.fontWeight(.thin)", 200),
    ("HStack { text.font(.headline) }.fontWeight(.thin)", 200),
]


@unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
class SwiftWeights(unittest.TestCase):
    def weights(self, views):
        with tempfile.TemporaryDirectory() as folder:
            work = Path(folder)
            rows = "\n".join(f"Group {{ {view} }}" for view in views)
            (work / "Root.swift").write_text(
                f'import SwiftUI\nstruct Root: View {{\nlet text = Text("Hello")\nvar body: some View {{ VStack {{\n{rows}\n}} }}\n}}\n')
            (work / "check.json").write_text(json.dumps({"check": [["expect", "Hello"]]}))
            proc = subprocess.run([ROOT / "vphone", "swift", "Root.swift", "--view", "Root", "--checks", "check.json", "--output", "out"],
                                  cwd=work, env=dict(os.environ, XDG_CACHE_HOME=str(work / "cache")), capture_output=True, text=True, timeout=120)
            self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
            tree = json.loads((work / "out/swift-host/0001/trace.json").read_text())["frames"][0]["tree"]
        return [int(weight) for weight in re.findall(r'<text [^>]*font-weight="(\d+)"', DRAW(tree, phone=True))]

    def test_the_choice_closest_to_the_text_wins(self):
        for (view, weight), found in zip(CASES, self.weights([view for view, _ in CASES]), strict=True):
            with self.subTest(view=view):
                self.assertEqual(found, weight)

    def test_a_view_takes_an_optional_font(self):
        black = ".font(.system(size: 17, weight: .black))"
        self.assertEqual(self.weights([
            "HStack { text }.font(nil)", f"HStack {{ text }}.font(nil){black}", f"HStack {{ text{black} }}.font(nil)",
            "HStack { text }.font(text.title.isEmpty ? .body : nil)", "HStack { text }.font(text.title.isEmpty ? nil : .headline)",
        ]), [400, 900, 900, 400, 600])

    def test_a_thin_text_alone_is_thin(self):
        self.assertEqual(self.weights(["text.fontWeight(.thin)"]), [200])


if __name__ == "__main__":
    unittest.main()
