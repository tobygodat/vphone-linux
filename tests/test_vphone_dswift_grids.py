"""`Grid`, `ViewThatFits` and layouts of the app's own. The places come from recordings of Apple's simulator: GridCells and those in
`fixtures/layouts`."""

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

VALUES = """import SwiftUI
struct Rank: LayoutValueKey { static let defaultValue: String? = nil }
struct Ranked: Layout {
    struct Cache { var order: [Int] }
    var gap: CGFloat?
    static var layoutProperties: LayoutProperties {
        var properties = LayoutProperties()
        properties.stackOrientation = .horizontal
        return properties
    }
    func makeCache(subviews: Subviews) -> Cache {
        let order = subviews.indices.sorted { subviews[$0].priority > subviews[$1].priority }
        print("order " + order.map { subviews[$0][Rank.self] ?? "none" }.joined(separator: ", "))
        return Cache(order: order)
    }
    func gaps(_ subviews: Subviews, _ cache: Cache) -> [CGFloat] {
        zip(cache.order, cache.order.dropFirst()).map { gap ?? subviews[$0].spacing.distance(to: subviews[$1].spacing, along: .horizontal) }
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let sizes = subviews.map { $0.dimensions(in: .unspecified) }
        return CGSize(width: sizes.map(\\.width).reduce(0, +) + gaps(subviews, cache).reduce(0, +), height: sizes.map(\\.height).max() ?? 0)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        var x = bounds.minX
        let guides = subviews[0].dimensions(in: .unspecified)
        print("guides", guides[VerticalAlignment.center], guides[HorizontalAlignment.trailing], guides[VerticalAlignment.firstTextBaseline] < 20)
        for (index, gap) in zip(cache.order, gaps(subviews, cache) + [0]) {
            subviews[index].place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading, proposal: .unspecified)
            x += subviews[index].sizeThatFits(.unspecified).width + gap
        }
    }
}
struct Root: View {
    @State private var gap: CGFloat?
    var body: some View {
        VStack {
            Button("Wider") { gap = 30 }
            Ranked(gap: gap) {
                Text("a").frame(width: 40, height: 20, alignment: .leading).layoutValue(key: Rank.self, value: "a").padding(0)
                Text("b").frame(width: 40, height: 20, alignment: .leading).layoutPriority(1).layoutValue(key: Rank.self, value: "b")
            }
        }
    }
}
"""

WORDS = ["one", "two", "three", "four", "five", "six"]
FLOW = """import SwiftUI
struct Root: View {
    @State private var count = 5
    private let words = WORDS
    var body: some View {
        VStack {
            Button("More") { count += 1 }
            tags(room: 200)
        }
    }
    private func tags(room: CGFloat) -> some View {
        var x = CGFloat.zero, y = CGFloat.zero
        let shown = Array(words.prefix(count))
        return ZStack(alignment: .topLeading) {
            ForEach(shown, id: \\.self) { word in
                Text(word).frame(width: 90, height: 30, alignment: .leading)
                    .alignmentGuide(.leading) { size in
                        if abs(x - size.width) > room { (x, y) = (0, y - size.height) }
                        let place = x
                        x = word == shown.last ? 0 : x - size.width
                        return place
                    }
                    .alignmentGuide(.top) { _ in
                        let place = y
                        if word == shown.last { y = 0 }
                        return place
                    }
            }
        }
    }
}
""".replace("WORDS", json.dumps(WORDS))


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
        self.compare(PAGES, trees, told)

    def compare(self, pages, trees, told):
        for page, tree in zip(pages, trees[-len(pages):], strict=True):
            drawn = {item.get("label") or item["title"]: item["rect"] for item in layout.positions(tree)}
            self.assertEqual(set(drawn), set(page))
            for name, frame in page.items():
                with self.subTest(name):
                    for ours in (drawn[name], told.get(name, frame)):
                        for a, b in zip(ours, frame):
                            self.assertAlmostEqual(a, b, delta=1)

    def recorded(self, name, steps):
        folder = ROOT / "tests/fixtures/layouts"
        pages = json.loads((folder / "places.json").read_text())[name]
        trees, log = self.run_app((folder / f"{name}.swift").read_text(), name, steps)
        self.compare(pages, trees, {})
        return log

    def test_layouts_of_the_app_are_where_apple_puts_them(self):
        log = self.recorded("LayoutForms", [["expect", "Next"], ["tap", "Next"], ["tap", "Next"]])
        for offer in ("in HStack offered inf x 50.0", "fixed offered nil x nil", "fixed across offered nil x 30.0",
                      "ratio offered 100.0 x 50.0", "padded offered 80.0 x 40.0", "ideal offered 70.0 x 20.0", "scrolled offered 402.0 x nil",
                      "scrolled across offered nil x 60.0", "in Grid offered 152.0 x 40.0"):
            self.assertIn(offer, log)

    def test_cells_over_several_columns_and_without_a_size(self):
        # The pages before it repeat names, and hold grids of the lazy kind.
        self.recorded("GridFrames", [["expect", "Next"], *[["tap", "Next"]] * 4])

    def test_views_meet_at_guides_and_corners(self):
        self.recorded("GuideFrames", [["expect", "Next"], ["tap", "Next"]])
        # Its first two pages repeat the IDs of a grid's rows, which is another matter.
        self.recorded("AlignCorners", [["expect", "Next"], *[["tap", "Next"]] * 3])

    def test_guides_that_count_their_views(self):
        """The flow layout of apps from before `Layout`: each closure moves on from the view before it."""
        trees, _ = self.run_app(FLOW, "Root", [["expect", "one"], ["tap", "More"], ["expect", "six"]])
        for tree, count in zip(trees[-2:], (5, 6)):
            places = {item["title"]: item["rect"] for item in layout.positions(tree)}
            first = places["one"]
            for index, name in enumerate(WORDS[:count]):
                self.assertAlmostEqual(places[name][0] - first[0], index % 2 * 90, delta=0.5, msg=name)
                self.assertAlmostEqual(places[name][1] - first[1], index // 2 * 30, delta=0.5, msg=name)

    def test_views_keep_their_state_when_the_layout_changes(self):
        log = self.recorded("LayoutSwaps", [["expect", "Turn"], ["tap", "one 0"], ["tap", "Turn"], ["tap", "Turn"]])
        self.assertEqual([line for line in log if "appears" in line or "goes" in line], ["three appears", "two appears", "one appears"])

    def test_values_spacing_and_an_own_cache(self):
        trees, log = self.run_app(VALUES, "Root", [["tap", "Wider"], ["expect", "b"]])
        drawn = [{item.get("title"): item["rect"][0] for item in layout.positions(tree)} for tree in trees[-2:]]
        for places, gap in zip(drawn, (8, 30)):
            self.assertAlmostEqual(places["a"] - places["b"], 40 + gap, delta=0.1)
        self.assertIn("guides 10.0 40.0 true", log)
        self.assertIn("order b, a", log)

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
