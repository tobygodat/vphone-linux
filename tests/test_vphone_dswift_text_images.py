import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "swift-host"))
import layout  # noqa: E402

APP = '''import SwiftUI

struct Root: View {
    @State private var taps = 0
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            (Text("Before ") + Text(Image(systemName: "star.fill")) + Text(" after")).accessibilityLabel("star")
            (Text(Image(systemName: "star.fill")) + Text(" \\(taps) taps")).foregroundStyle(.red).accessibilityLabel("taps")
            Text(Image(systemName: "star.fill")).font(.largeTitle).accessibilityLabel("alone")
            (Text("A few words before ") + Text(Image(systemName: "star.fill")) + Text(" and more words after it"))
                .frame(width: 120, alignment: .leading).accessibilityLabel("wrapped")
            GeometryReader { place in Text(verbatim: "below at \\(Int(place.frame(in: .global).minY))") }
        }
        Button("Tap") { taps += 1 }
    }
}
'''


class TextImages(unittest.TestCase):
    def test_a_symbol_stands_in_a_line(self):
        with tempfile.TemporaryDirectory() as directory:
            work = Path(directory)
            (work / "App.swift").write_text(APP)
            (work / "checks.json").write_text(json.dumps({"all": [["expect", "Before  after"], ["tap", "Tap"], ["expect", " 1 taps"]]}))
            result = subprocess.run(
                [ROOT / "vphone", "swift", "App.swift", "--view", "Root", "--checks", "checks.json", "--output", "out"],
                cwd=work, env=dict(os.environ, XDG_CACHE_HOME=str(work / "cache")), capture_output=True, text=True, timeout=300,
            )
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            host = work / "out/swift-host"
            folder = host / json.loads((host / "report.json").read_text())["results"][0]["directory"]
            tree = json.loads((folder / "trace.json").read_text())["frames"][0]["tree"]
            drawing = (folder / "000.svg").read_text()
        places = {item.get("label", item.get("title")): item["rect"] for item in layout.positions(tree)}
        # As recorded in SymbolRows of swiftui-reference.
        self.assertAlmostEqual(places["star"][2], 116.67, delta=1.01)
        self.assertAlmostEqual(places["star"][3], 21.67, delta=0.01)
        self.assertAlmostEqual(places["taps"][2], 74.33, delta=0.5)
        self.assertAlmostEqual(places["taps"][3], 21.67, delta=0.01)
        self.assertGreater(places["wrapped"][3], 60)
        # The host and the drawing measure texts by themselves, and must agree on what is below them.
        below, = (item for item in places if item and item.startswith("below at "))
        self.assertAlmostEqual(int(below.split()[-1]), places[below][1], delta=1)
        self.assertNotIn("\ufffc", drawing)


if __name__ == "__main__":
    unittest.main()
