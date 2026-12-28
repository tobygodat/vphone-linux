"""`Grid` and `ViewThatFits`. The places come from the recording GridCells of Apple's simulator."""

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

import layout

CELLS = r"""import SwiftUI

struct Box: View {
    let name: String
    init(_ name: String) { self.name = name }
    var body: some View { Color.gray.accessibilityElement().accessibilityLabel(name)
        .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { print("\(name)|\($0.minX)|\($0.minY)|\($0.width)|\($0.height)") } }
}

struct GridCells: View {
    @State private var page = 0
    var body: some View {
        VStack(spacing: 20) {
            Button("Next") { page += 1 }
            switch page {
            case 0:
                Grid {
                    GridRow { Box("a 1").frame(width: 40, height: 20); Box("a 2").frame(width: 20, height: 30) }
                    GridRow { Box("a 3").frame(width: 20, height: 20); Box("a 4").frame(width: 60, height: 20) }
                }
                Grid(alignment: .topLeading, horizontalSpacing: 4, verticalSpacing: 6) {
                    GridRow { Box("b 1").frame(width: 40, height: 20); Box("b 2").frame(width: 20, height: 30); Box("b 3").frame(width: 10, height: 10) }
                    Box("b wide").frame(height: 10)
                    GridRow { Box("b 4").frame(width: 60, height: 20) }
                    GridRow(alignment: .bottom) { Box("b 5").frame(width: 20, height: 20); Box("b 6").frame(width: 20, height: 40) }
                }
                Grid(horizontalSpacing: 0, verticalSpacing: 0) {
                    GridRow { Box("c 1").frame(height: 20); Box("c 2").frame(width: 50, height: 20) }
                    GridRow { Box("c 3").frame(width: 30, height: 20); Box("c 4").frame(height: 20) }
                }.frame(width: 200)
            case 1:
                Grid(horizontalSpacing: 0, verticalSpacing: 0) {
                    GridRow { Box("d wide").frame(height: 20).gridCellColumns(2); Box("d 3").frame(width: 30, height: 20) }
                    GridRow { Box("d 4").frame(width: 30, height: 20); Box("d 5").frame(width: 60, height: 20); Box("d 6").frame(width: 10, height: 20) }
                }
                Grid {
                    GridRow { Text("Name"); Text("A longer value") }
                    Divider()
                    GridRow { Text("Longer name").gridColumnAlignment(.trailing); Text("Value") }
                }
                Grid(horizontalSpacing: 0, verticalSpacing: 0) {
                    GridRow { Box("e 1").frame(width: 60, height: 60); Box("e 2").frame(width: 20, height: 20).gridCellAnchor(.bottomTrailing) }
                    GridRow { Color.clear.gridCellUnsizedAxes([.horizontal, .vertical]); Box("e 4").frame(width: 70, height: 20) }
                }
            default:
                ViewThatFits { Box("f wide").frame(width: 500, height: 20); Box("f narrow").frame(width: 100, height: 20) }
                ViewThatFits(in: .horizontal) { Box("g tall").frame(width: 80, height: 90); Box("g unused").frame(width: 50, height: 20) }.frame(height: 40)
                ViewThatFits { Box("h wide").frame(width: 500, height: 20); Box("h last").frame(width: 450, height: 20) }
                ViewThatFits { Text("A long sentence that needs much more room than the frame has"); Text("Short") }.frame(width: 100)
            }
        }
    }
}
"""

# Every page of the case, with the x, y, width and height of its elements.
PAGES = [
    {
        "Next": [183.33, 303, 35.67, 20.33],
        "a 1": [147, 348.33, 40, 20],
        "a 2": [215, 343.33, 20, 30],
        "a 3": [157, 381.33, 20, 20],
        "a 4": [195, 381.33, 60, 20],
        "b 3": [290.67, 421.33, 10, 10],
        "b 1": [0, 421.33, 40, 20],
        "b 2": [165.33, 421.33, 20, 30],
        "b wide": [0, 457.33, 402, 10],
        "b 4": [0, 473.33, 60, 20],
        "b 6": [165.33, 499.33, 20, 40],
        "b 5": [0, 519.33, 20, 20],
        "c 1": [101, 559.33, 100, 20],
        "c 2": [226, 559.33, 50, 20],
        "c 3": [136, 579.33, 30, 20],
        "c 4": [201, 579.33, 100, 20],
    },
    {
        "Next": [183.33, 321.67, 35.67, 20.33],
        "d wide": [0, 362, 372, 20],
        "d 3": [372, 362, 30, 20],
        "d 4": [70.67, 382, 30, 20],
        "d 5": [241.67, 382, 60, 20],
        "d 6": [382, 382, 10, 20],
        "Name": [147.83, 422.13, 45, 20.33],
        "A longer value": [247.42, 422.13, 108, 20.33],
        "Longer name": [93.17, 459.87, 99.67, 20.33],
        "Value": [280.42, 459.87, 42, 20.33],
        "e 1": [136, 500.33, 60, 60],
        "e 2": [246, 540.33, 20, 20],
        "e 4": [196, 560.33, 70, 20],
    },
    {
        "Next": [183.33, 350.67, 35.67, 20.33],
        "f narrow": [151, 391, 100, 20],
        "g tall": [161, 406, 80, 90],
        "h last": [-24, 491, 450, 20],
        "Short": [180.17, 531, 41.67, 20.33],
    },
]

FITS = """import SwiftUI
struct Counter: View {
    let name: String
    @State private var count = 0
    var body: some View {
        Button("\\(name) \\(count)") { count += 1 }
            .onAppear { print("in \\(name)") }.onDisappear { print("out \\(name)") }
    }
}
struct Root: View {
    @State private var width = 300.0
    var body: some View {
        VStack {
            ViewThatFits(in: .horizontal) {
                Counter(name: "Wide").frame(width: 250)
                if width > 0 { Counter(name: "Narrow").frame(width: 80) }
            }.frame(width: width)
            Button("Less") { width = 100 }
            Button("More") { width = 300 }
        }
    }
}
"""


@unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
class Grids(unittest.TestCase):
    def run_app(self, source, view, checks):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        work = Path(temp.name)
        (work / "App.swift").write_text(source)
        (work / "checks.json").write_text(json.dumps({"all": checks}))
        result = subprocess.run(
            [ROOT / "vphone", "swift", "App.swift", "--view", view, "--checks", "checks.json", "--output", "out"],
            cwd=work, env=dict(os.environ, XDG_CACHE_HOME=str(work / "cache")), capture_output=True, text=True, timeout=120,
        )
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        host = work / "out/swift-host"
        folder = host / json.loads((host / "report.json").read_text())["results"][0]["directory"]
        return [frame["tree"] for frame in json.loads((folder / "trace.json").read_text())["frames"]], (folder / "app.log").read_text().splitlines()

    def test_places_are_those_recorded(self):
        trees, log = self.run_app(CELLS, "GridCells", [["expect", "Next"], *[["tap", "Next"]] * (len(PAGES) - 1)])
        told = {name: [float(value) for value in values] for name, *values in (line.split("|") for line in log if "|" in line)}
        for page, tree in zip(PAGES, trees[-len(PAGES):], strict=True):
            drawn = {item.get("label") or item["title"]: item["rect"] for item in layout.positions(tree)}
            self.assertEqual(set(drawn), set(page))
            for name, frame in page.items():
                with self.subTest(name):
                    for ours in (drawn[name], told.get(name, frame)):
                        for a, b in zip(ours, frame):
                            self.assertAlmostEqual(a, b, delta=1)

    def test_only_the_view_that_fits_is_there(self):
        trees, log = self.run_app(FITS, "Root", [
            ["tap", "Wide 0"], ["expect", "Wide 1"], ["tap", "Less"], ["tap", "Narrow 0"], ["expect", "Narrow 1"],
            ["tap", "More"], ["expect", "Wide 1"], ["tap", "Less"], ["expect", "Narrow 1"],
        ])
        self.assertEqual([line for line in log if line[:3] in ("in ", "out")], [
            "in Wide", "in Narrow", "out Wide", "in Wide", "out Narrow", "in Narrow", "out Wide"])
        self.assertFalse(any(item.get("title", "").startswith("Wide") for item in layout.positions(trees[-1])))


if __name__ == "__main__":
    unittest.main()
