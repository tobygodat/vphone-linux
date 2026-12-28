"""Check stacks of layers, frames, aspect ratios, shapes and backgrounds against frames recorded on Apple's iOS.

tests/fixtures/layout holds each app and the frame SwiftUI gave every labeled view on an iPhone 17 Pro with iOS 27.2.
"""

import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
import xml.etree.ElementTree as ET
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
CASES = ROOT / "tests/fixtures/layout"
with patch.object(sys, "path", [str(ROOT / "swift-host"), *sys.path]):
    import layout
    from render import leaves, render

class Recorder(layout.Canvas):
    def start(self):
        super().start()
        self.boxes = []

    def note(self, node, box):
        self.boxes.append((node.get("label", node.get("identifier", node.get("title"))), box))

    def fill(self, node, env, box):
        self.note(node, box)
        super().fill(node, env, box)

    def symbol(self, node, env, box):
        self.note(node, box)
        super().symbol(node, env, box)

    def label(self, view, lines, box):
        self.note(view.node, box)
        super().label(view, lines, box)


def placed(tree):
    made = []
    with patch.object(layout, "Canvas", lambda *given: made.append(Recorder(*given)) or made[-1]):
        layout.draw(tree, phone=True)
    return made[-1].boxes


@unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
class SwiftLayout(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.base = Path(temp.name)
        cls.env = dict(os.environ, XDG_CACHE_HOME=str(cls.base / "cache"))

    def run_app(self, source, view, steps, error=None):
        work = Path(tempfile.mkdtemp(dir=self.base))
        (work / "Root.swift").write_text(source)
        (work / "check.json").write_text(json.dumps({"check": steps}))
        result = subprocess.run(
            [ROOT / "vphone", "swift", "Root.swift", "--view", view, "--checks", "check.json", "--output", "out"],
            cwd=work, env=self.env, capture_output=True, text=True, timeout=120,
        )
        self.assertEqual(result.returncode, int(error is not None), result.stdout + result.stderr)
        host = work / "out/swift-host"
        if error:
            self.assertIn(error, json.loads((host / "report.json").read_text())["results"][0]["error"])
        self.work = work
        return [frame["tree"] for frame in json.loads((host / "0001/trace.json").read_text())["frames"]]

    def exercise(self, body, steps, error=None):
        source = "import SwiftUI\nstruct Root: View {\n@State private var count = 0\nvar body: some View {\n" + body + "\n} }"
        return self.run_app(source, "Root", steps, error)

    def compare(self, case, rough=0.7, steps=()):
        source = (CASES / f"{case}.swift").read_text()
        recorded = json.loads((CASES / "apple.json").read_text())[case]
        text = next(label for label, _ in recorded if f'Text("{label}")' in source)
        tree = self.run_app(source, case, [["expect", text], *steps])[0]
        list(layout.checked(tree))
        ours = placed(tree)
        for label, apple in recorded:
            near = [box for name, box in ours if name == label]
            self.assertTrue(near, label)
            box = min(near, key=lambda box: sum(abs(a - b) for a, b in zip(box, apple)))
            # Text widths are close, and also move centered text and size what is behind a text.
            wide = 1.5 if f'Text("{label}")' in source else rough
            for value, other, allowed in zip(box, apple, (wide, 0.7, wide, 0.7)):
                self.assertAlmostEqual(value, other, delta=allowed, msg=f"{label}: {box} on Apple {apple}")

    def test_frame_alignment_and_limits_match_apple(self):
        self.compare("FrameAlignment")
        self.compare("FrameFill")

    def test_aspect_ratios_match_apple(self):
        self.compare("AspectRatios")

    def test_layers_match_apple(self):
        self.compare("ZStackLayout")

    def test_backgrounds_match_apple(self):
        self.compare("BackgroundLayers", rough=1)

    def test_scroll_views_match_apple(self):
        self.compare("ScrollLayout", rough=1)

    def test_views_appear_in_apples_order(self):
        """The order is Apple's, also when a screen is covered and comes back after its views changed."""
        printed = json.loads((CASES / "apple.json").read_text())["AppearOrder printed"]
        self.compare("AppearOrder", rough=1, steps=[command for command, _ in printed[1:]])
        lines = (self.work / "out/swift-host/0001/app.log").read_text().splitlines()
        lines = [line for line in lines if not line.startswith("body")]
        order = [line for _, group in printed for line in group]
        self.assertEqual(len(lines), len(order))
        for command, apple in printed:
            ours, lines = lines[: len(apple)], lines[len(apple) :]
            self.assertEqual(ours, apple, command)

    def test_appear_runs_once_and_may_change_the_screen(self):
        trees = self.exercise("""
            VStack {
                if count > 0 { Text("Loaded \\(count)").onAppear { count += 1 } }
                Button("More") { count += 10 }
                Text("Quiet").onAppear()
            }.onAppear { count += 1 }
        """, [["expect", "Loaded 2"], ["tap", "More"], ["expect", "Loaded 12"]])
        self.assertEqual(len(trees), 2)

    def test_screens_that_never_settle_are_refused(self):
        self.exercise("""
            VStack { Text("Stop"); ForEach([count], id: \\.self) { Text("\\($0)").onAppear { count += 1 } } }
        """, [["expect", "Stop"]], "never settles")

    def test_scroll_views_clip_and_long_screens_grow(self):
        (tree,) = self.exercise("""
            VStack {
                ScrollView(.horizontal, showsIndicators: false) { HStack { ForEach(0..<30) { Text("Tab \\($0)") } } }
                ScrollView { ForEach(0..<100) { Text("Row \\($0)") } }
            }
        """, [["expect", "Row 99"], ["expect", "Tab 29"]])
        svg = ET.fromstring(render(tree, phone=True))
        self.assertGreater(float(svg.get("height")), 2300)
        rows = {"".join(t.itertext()): float(t[0].get("y")) for t in svg.findall(".//{*}text")}
        self.assertLess(rows["Row 99"], float(svg.get("height")))
        self.assertEqual(len(svg.findall(".//{*}clipPath")), 2)

    def test_a_view_as_tall_as_the_screen_hangs_out_of_the_safe_area(self):
        """The numbers are those of Apple's ScreenSized recording."""
        for ignores, y in ((".ignoresSafeArea()", 0), ("", 14)):
            with self.subTest(ignores):
                frames = self.exercise("""
                    ZStack {
                        Rectangle().fill(.blue).frame(width: 402, height: 874)IGNORES
                            .accessibilityElement().accessibilityLabel("back")
                        Text("Hi")
                    }
                """.replace("IGNORES", ignores), [["expect", "Hi"]])
                tree = frames[0]
                found = {item.get("label") or item.get("title"): item["rect"] for item in layout.positions(tree)}
                self.assertEqual(found["back"], [0, y, 402, 874])
                self.assertAlmostEqual(found["Hi"][1], 440.83, delta=0.5)
                self.assertIn('viewBox="0 0 402 874"', render(tree, phone=True))

    def test_layers_and_backgrounds_draw_from_the_back_and_their_controls_work(self):
        trees = self.exercise("""
            ZStack(alignment: .bottomTrailing) {
                Color.yellow.ignoresSafeArea()
                VStack {
                    Text("Behind \\(count)").background { Button("Under") { count += 10 } }
                    Text("Card").padding().background(RoundedRectangle(cornerRadius: 12).fill(.mint)).padding(4)
                        .background(.red).cornerRadius(6)
                }
                Button("Add") { count += 1 }.padding().background(Circle().fill(.blue))
                Circle().strokeBorder(.green, lineWidth: 3).frame(width: 40, height: 60)
            }
        """, [["tap", "Add"], ["expect", "Behind 1"], ["tap", "Under"], ["expect", "Behind 11"]])
        self.assertEqual([node["title"] for node, _ in leaves(trees[-1])], ["Under", "Behind 11", "Card", "Add"])
        for phone, colors in ((True, ["#ffcc00", "#ff383c", "#00c8b3", "#0088ff"]), (False, None)):
            svg = ET.fromstring(render(trees[-1], phone=phone))
            texts = ["".join(text.itertext()) for text in svg.findall(".//{*}text")]
            self.assertEqual(texts, ["Under", "Behind 11", "Card", "Add"])
            self.assertEqual(len(svg.findall(".//{*}g[@data-hit]")), 2)
            if colors:
                fills = [r.get("fill") for r in svg.findall(".//{*}rect") if r.get("fill") in colors]
                self.assertEqual(fills, colors)
                back = next(r for r in svg.findall(".//{*}rect") if r.get("fill") == colors[0])
                self.assertEqual([back.get(k) for k in ("x", "y", "width", "height")], ["0", "0", "402", "874"])
                ring = next(r for r in svg.findall(".//{*}rect") if r.get("stroke") == "#34c759")
                self.assertEqual([ring.get(k) for k in ("width", "height", "stroke-width")], ["37", "37", "3"])

    def test_styles_behind_or_over_a_screen_fill_its_safe_area(self):
        fade = "LinearGradient(colors: [.red, .blue], startPoint: .top, endPoint: .bottom)"
        full, inside = ("0", "874"), ("62", "778")
        forms = [(f"({fade})", full), ("(.thickMaterial)", full), (f"({fade}, ignoresSafeAreaEdges: .top)", ("0", "840")),
                 (f"({fade}, ignoresSafeAreaEdges: [])", inside), ("(Color.red, ignoresSafeAreaEdges: [])", inside),
                 (f" {{ {fade} }}", inside), (f"({fade}, in: Rectangle())", inside)]
        forms = [(way + form, place) for way in (".background", ".overlay") for form, place in forms]
        pages = "".join(f"case {index}: screen{form}\n" for index, (form, _) in enumerate(forms))
        trees = self.run_app(f"""import SwiftUI
            struct Root: View {{
                @State private var page = 0
                private var screen: some View {{ Button("Next") {{ page += 1 }}.frame(maxWidth: .infinity, maxHeight: .infinity) }}
                var body: some View {{ switch page {{ {pages}default: screen }} }}
            }}""", "Root", [["expect", "Next"], *[["tap", "Next"]] * len(forms)])
        for (form, place), tree in zip(forms, trees):
            with self.subTest(form):
                back = [r for r in ET.fromstring(render(tree, phone=True)).findall(".//{*}rect") if r.get("width") == "402"][-1]
                self.assertEqual((back.get("y"), back.get("height")), place)
                # As recorded in StyleEdges, the gradient has the same colors at the same places whether or not it goes on outside.
                for shade in ET.fromstring(render(tree, phone=True)).findall(".//{*}linearGradient"):
                    self.assertEqual((shade.get("y1"), shade.get("y2")), ("62", "840"))

    def test_padding_keeps_its_place_among_backgrounds(self):
        (tree,) = self.exercise("""
            VStack(spacing: 0) {
                Color.blue.frame(width: 10, height: 10).padding(5).background(Color.red)
                Color.green.frame(width: 10, height: 10).background(Color.red).padding(5)
                Text("end")
            }
        """, [["expect", "end"]])
        svg = ET.fromstring(render(tree, phone=True))
        red = [r.get("width") for r in svg.findall(".//{*}rect") if r.get("fill") == "#ff383c"]
        self.assertEqual(red, ["20", "10"])

    def test_resizable_symbol_needs_no_frame(self):
        (tree,) = self.exercise("""
            VStack { Image(systemName: "star").resizable().scaledToFit().frame(maxWidth: 60); Text("end") }
        """, [["expect", "end"]])
        ((name, box), _) = placed(tree)
        self.assertEqual((name, round(box.w)), ("star", 60))

    def test_a_resizable_image_is_an_image(self):
        """Apps store it, return it as `Image` and change it further, with the same places as in one chain."""
        (tree,) = self.run_app("""import SwiftUI
            struct Picture {
                let name: String
                @MainActor var image: Image { Image(systemName: name).resizable() }
            }
            struct Root: View {
                let stored: Image = Image(systemName: "star").resizable()
                var body: some View {
                    VStack {
                        stored.frame(width: 60, height: 30)
                        Picture(name: "bolt").image.resizable().scaledToFit().frame(width: 50)
                        Picture(name: "moon").image.interpolation(.high).antialiased(true).renderingMode(.template).padding(5).frame(width: 40, height: 40)
                        Text("end")
                    }
                }
            }
        """, "Root", [["expect", "end"]])
        boxes = dict(placed(tree))
        self.assertEqual((boxes["star"].w, boxes["star"].h, boxes["bolt"].w, boxes["moon"].w, boxes["moon"].h), (60, 30, 50, 30, 30))

    def test_rows_start_at_the_top_of_a_fixed_height_list(self):
        (tree,) = self.exercise("""
            VStack(spacing: 0) {
                Color.gray.frame(height: 10).accessibilityIdentifier("above")
                List { ForEach(1..<3) { Text("Row \\($0)") } }.frame(height: 300)
                Color.gray.frame(height: 10).accessibilityIdentifier("below")
            }
        """, [["expect", "Row 2"]])
        boxes = dict(placed(tree))
        top = boxes["above"].y + 10
        # Apple draws an inset grouped list's rows 52 points tall, from 35 points below its top.
        self.assertEqual(boxes["below"].y - top, 300)
        for index, name in enumerate(("Row 1", "Row 2")):
            middle = boxes[name].y + boxes[name].h / 2
            self.assertAlmostEqual(middle - top, 35 + 52 * index + 26, delta=0.5)
        svg = ET.fromstring(render(tree))
        ys = {"".join(t.itertext()): float(t[0].get("y")) for t in svg.findall(".//{*}text")}
        self.assertAlmostEqual(ys["Row 2"] - ys["Row 1"], 52, delta=0.5)

    def test_default_gaps_and_navigation_bars_match_apple(self):
        """Positions from an iPhone 17 Pro: the bar takes 106 points with a large title and none without one."""
        body = """
            NavigationStack {
                VStack {
                    Button("Top") {}
                    HStack { Text("a"); Text("b") }
                    ZStack { Text("back"); Text("front") }
                    Color.gray.frame(width: 60, height: 60).accessibilityIdentifier("box")
                    Text("end").frame(maxWidth: .infinity)
                }%s
            }
        """
        for title, middle in (("", 451), ('.navigationTitle("Home")', 504)):
            (tree,) = self.exercise(body % title, [["expect", "end"]])
            boxes = dict(placed(tree))
            top, end = boxes["Top"], boxes["end"]
            self.assertAlmostEqual((top.y + end.y + end.h) / 2, middle, delta=0.7)
            gaps = [boxes["a"].y - top.y, boxes["back"].y - boxes["a"].y]
            self.assertEqual([round(gap, 1) for gap in gaps], [22.3, 22.3])
            self.assertAlmostEqual(boxes["box"].y - boxes["back"].y - boxes["back"].h, 10.64, places=2)
            self.assertAlmostEqual(end.y - boxes["box"].y - 60, 6.43, places=2)

    def test_default_gaps_follow_the_edges_of_views(self):
        """The gaps below a text, above a text, below a box and above a box, from the case EdgeSpacing on an iPhone 17 Pro with iOS 27.2.
        A button with a symbol and a title has those of a label in SymbolStacks."""
        box = "Rectangle().frame(width: 30, height: 30)"
        cases = (
            ('Text("Word").padding()', 10.64, 6.43, 8, 8),
            ('Text("Word").padding(.horizontal)', 2, 2, 6.43, 10.64),
            ('Text("Word").padding(.bottom)', 2, 6.43, 6.43, 8),
            ('VStack { Text("Word"); Button("Word") {} }.padding()', 10.64, 6.43, 8, 8),
            ('VStack { Text("Word"); BOX }', 2, 6.43, 6.43, 8),
            ('VStack { BOX; Text("Word") }', 10.64, 2, 8, 10.64),
            ('HStack { Text("Word"); BOX }', 10.64, 6.43, 6.43, 10.64),
            ('HStack { Text("Word"); Image(systemName: "star") }', 2, 2, 6.43, 10.64),
            ('HStack { Image(systemName: "star"); BOX }', 10.64, 6.43, 2, 3),
            ('ZStack { Text("Word"); BOX }', 10.64, 6.43, 6.43, 10.64),
            ('Text("Word").frame(height: 40)', 10.64, 6.43, 8, 8),
            ('Text("Word").frame(width: 80)', 2, 2, 6.43, 10.64),
            ('Button("Word") {}.buttonStyle(.bordered)', 10.64, 6.43, 8, 8),
            ('Button("Word", systemImage: "star") {}', 2, 2, 6.43, 10.64),
            ('VStack { Text("Word"); Spacer(minLength: 0) }', 2, 0, 6.43, 0),
        )
        stacks = [f'VStack {{ Text("Word"); {view}; Text("Word"); }}\nVStack {{ {box}; {view}; {box} }}'.replace("BOX", box) for view, *_ in cases]
        (tree,) = self.exercise("VStack { " + "\n".join(f"Group {{ {stack} }}" for stack in stacks[:7]) + "\nGroup { "
                                + "\n".join(f"Group {{ {stack} }}" for stack in stacks[7:]) + ' }\nText("end") }', [["expect", "end"]])
        nodes = tree[0]["children"]
        for index, (view, *gaps) in enumerate(cases):
            with self.subTest(view):
                ours = [gap for node in nodes[2 * index:2 * index + 2] for gap in layout.Builder(layout.Canvas(True)).view(node, {}).gaps]
                self.assertEqual([round(gap, 2) for gap in ours], gaps)

    def test_the_font_decides_the_default_gaps(self):
        """The gaps below body text, above a box and below a box, from the case StyleGaps on an iPhone 17 Pro with iOS 27.2. The views are
        measured once by the app itself and once for the drawing."""
        word = 'Text("Word").font(%s)'
        cases = (
            (word % ".largeTitle", 0.67, 20.95, 12.53), (word % ".title", 0.67, 17.35, 10.42), (word % ".title2", 2, 13.42, 7.97),
            (word % ".title3", 1.33, 12.44, 7.49), (word % ".headline", 2, 10.64, 6.43), (word % ".callout", 2, 9.82, 5.86),
            (word % ".subheadline", 2.33, 9.33, 5.62), (word % ".footnote", 2.67, 8.02, 4.80), (word % ".caption", 2, 7.53, 4.56),
            (word % ".caption2", 0, 6.71, 3.99), (word % ".system(size: 17)", 0, 10.64, 6.43), (word % ".system(size: 60)", 0, 36.66, 21.81),
            ('Button("Word") {}.font(.largeTitle)', 0.67, 20.95, 12.53), ('HStack { Text("Word"); Text("Word").font(.title) }', 0.67, 17.35, 10.42),
        )
        box = "Rectangle().frame(width: 20, height: 8)"
        stacks = [f'VStack {{ Text("Word"); {view} }}\nVStack {{ {view}; {box} }}\nVStack {{ {box}; {view} }}' for view, *_ in cases]
        asks = [f'Gap(name: "{3 * index + place}") {{ {above}; {below}; VStack {{ {above}; {below} }} }}' for index, (view, *_) in enumerate(cases)
                for place, (above, below) in enumerate((('Text("Word")', view), (view, box), (box, view)))]
        rows = lambda lines: "\n".join("Group { " + "\n".join(lines[at:at + 7]) + " }" for at in range(0, len(lines), 7))
        (tree,) = self.exercise('VStack { Text("end")\n' + rows([f"Group {{ {stack} }}" for stack in stacks]) + " }", [["expect", "end"]])
        nodes = tree[0]["children"][1:]
        self.assertEqual(len(nodes), 3 * len(cases))
        for index, (view, *gaps) in enumerate(cases):
            with self.subTest(view):
                ours = [gap for node in nodes[3 * index:3 * index + 3] for gap in layout.Builder(layout.Canvas(True)).view(node, {}).gaps]
                self.assertEqual([round(gap, 2) for gap in ours], gaps)
        self.run_app("""import SwiftUI
struct Gap: Layout {
    let name: String
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let high = subviews.map { $0.sizeThatFits(.unspecified).height }
        print("gap", name, ((high[2] - high[0] - high[1]) * 100).rounded() / 100)
        return CGSize(width: 4, height: 4)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {}
}
struct Root: View { var body: some View { VStack(spacing: 0) { Text("end")
""" + rows(asks) + "\n} } }", "Root", [["expect", "end"]])
        found = dict(line.split()[1:] for line in (self.work / "out/swift-host/0001/app.log").read_text().splitlines() if line.startswith("gap"))
        self.assertEqual([float(found[str(index)]) for index in range(3 * len(cases))], [gap for _, *gaps in cases for gap in gaps])

    def test_disappear_runs_once_and_may_change_the_screen(self):
        tree = self.exercise("""
            VStack {
                Button("Next") { count += 1 }
                if count % 2 == 0 { Text("even").onDisappear { count += 10 }.onDisappear(perform: nil) }
                Text("count \\(count)")
            }
            """, [["expect", "count 0"], ["tap", "Next"], ["expect", "count 11"], ["tap", "Next"], ["expect", "count 12"],
                  ["tap", "Next"], ["expect", "count 23"]])[-1]
        self.assertEqual([node["title"] for node, _ in leaves(tree)], ["Next", "count 23"])
        self.exercise("""
            VStack { if count % 2 == 0 { Text("even").onDisappear { count += 1 } } else { Text("odd").onDisappear { count += 1 } }
                     Button("Flip") { count += 1 } }
            """, [["expect", "even"], ["tap", "Flip"]], error="never settles")

    def test_layout_priority_shares_space_in_order(self):
        tree = self.exercise("""
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    Color.red.frame(minWidth: 50).accessibilityLabel("last")
                    Color.blue.frame(maxWidth: 60).layoutPriority(2).accessibilityLabel("first")
                    Color.green.layoutPriority(1).accessibilityLabel("second")
                }.frame(width: 200, height: 20)
                HStack(spacing: 0) {
                    Spacer()
                    Color.red.frame(width: 30).layoutPriority(-5).accessibilityLabel("over a spacer")
                }.frame(width: 200, height: 20)
                Text("end")
            }
            """, [["expect", "end"]])[0]
        list(layout.checked(tree))
        self.assertEqual({item["label"]: item["rect"][2] for item in layout.positions(tree) if "label" in item},
                         {"last": 50, "first": 60, "second": 90, "over a spacer": 30})
        self.exercise('Color.red.layoutPriority(.infinity)', [["expect", "x"]], error="Use a layout priority")

    def test_views_that_grow_fill_a_column_without_a_width(self):
        """ScrollCards on iOS 27.2: a strip with a spacer gets as wide as the long name below it, and the picture is centered above the name."""
        tree = self.exercise("""
            VStack {
                ScrollView(.horizontal) { HStack(spacing: 0) { card("A"); card("B") } }
                ScrollView(.horizontal) { LazyHStack(spacing: 0) { card("D"); card("E") } }
                card("F").fixedSize()
                strip("G").fixedSize()
            } }
            func strip(_ name: String) -> some View { HStack { Text("\\(name) 4"); Spacer(); Text("\\(name) 30 min") } }
            func card(_ name: String) -> some View {
                VStack(alignment: .leading) {
                    ZStack(alignment: .bottom) {
                        Color.blue.frame(width: 155, height: 100).accessibilityElement().accessibilityLabel("\\(name) picture")
                        strip(name)
                    }
                    Text("\\(name) has a name that is much longer than its picture").font(.caption)
                }
                .padding(.leading, 15)
            """, [["expect", "G 4"]])[0]
        boxes = {item.get("label") or item["title"]: item["rect"] for item in layout.positions(tree)}
        for name in "ABDEF":
            left, _, wide, _ = boxes[f"{name} has a name that is much longer than its picture"]
            picture, first, last = (boxes[f"{name} {part}"] for part in ("picture", "4", "30 min"))
            self.assertAlmostEqual(wide, 276, delta=2)
            self.assertAlmostEqual(first[0], left, delta=0.4)
            self.assertAlmostEqual(last[0] + last[2], left + wide, delta=0.4)
            self.assertAlmostEqual(picture[0] + 77.5, left + wide / 2, delta=0.4)
        self.assertAlmostEqual(boxes["G 30 min"][0] - boxes["G 4"][0] - boxes["G 4"][2], 8, delta=0.4)

    def test_views_that_grow_are_as_tall_as_a_row_without_a_height(self):
        """The frames of RowFills on iOS 27.2."""
        tree = self.exercise("""
            VStack(spacing: 20) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack { bar("A bar").frame(width: 4); words("A") }
                        HStack { words("B"); VStack { Text("B short") }.frame(maxHeight: .infinity).background(bar("B behind")) }
                        HStack(alignment: .top) { bar("C bar").frame(width: 4); words("C"); bar("C wide") }
                    }
                }.frame(height: 240)
                ScrollView { LazyVStack(alignment: .leading, spacing: 10) { HStack { bar("D bar").frame(width: 4); words("D") } } }.frame(height: 80)
                HStack { bar("E bar").frame(width: 4); words("E") }.fixedSize()
                HStack { bar("F bar").frame(width: 4); words("F") }.fixedSize(horizontal: false, vertical: true)
                VStack { words("G"); bar("G line").frame(height: 4) }.fixedSize()
            } }
            func bar(_ name: String) -> some View { Color.blue.accessibilityElement().accessibilityLabel(name) }
            func words(_ name: String) -> some View {
                Text("\\(name) one\\n\\(name) two\\n\\(name) three")
            """, [["expect", "B short"]])[0]
        boxes = {item.get("label") or item["title"]: item["rect"] for item in layout.positions(tree)}
        for name, apple in {"A bar": (0, 147.33, 4, 64.33), "B behind": (63, 221.67, 55, 64.33), "B short": (63, 243.67, 55, 20.33),
                            "C bar": (0, 296, 4, 64.33), "C wide": (76, 296, 326, 64.33), "D bar": (0, 407.33, 4, 64.33),
                            "E bar": (168, 507.33, 4, 64.33), "F bar": (168.33, 591.67, 4, 64.33), "G line": (173, 750.67, 56.33, 4)}.items():
            for value, other in zip(boxes[name], apple):
                self.assertAlmostEqual(value, other, delta=1, msg=f"{name}: {boxes[name]} on Apple {apple}")

    def test_layers_do_not_take_the_color_of_the_view_they_are_on(self):
        tree = self.exercise("""
            VStack {
                Color.yellow.frame(height: 20).overlay { part("on a color") }
                Rectangle().fill(.yellow).frame(height: 20).overlay { part("on a shape") }
                Text("Red words").foregroundStyle(.red).background { part("behind a text") }
                Text("Words").overlay { part("styled later") }.foregroundStyle(.red)
                Text("Words").overlay { part("faint later") }.foregroundStyle(.secondary)
                Text("Words").background { part("colored later") }.foregroundColor(.red)
                HStack { Color.yellow.overlay { part("in a red row") } }.foregroundStyle(.red)
                Color.yellow.border(.quaternary, width: 4).frame(height: 20)
            } }
            func part(_ name: String) -> some View {
                Rectangle().frame(width: 9, height: 9).accessibilityElement().accessibilityLabel(name)
            """, [["expect", "on a color"]])[0]
        list(layout.checked(tree))
        seen = {}
        with patch.object(layout.Canvas, "fill", lambda draw, node, env, box: seen.setdefault(node.get("label", node.get("innerLine")), env)):
            layout.draw(tree, phone=True)
        looks = {name: env.get("paint") or env.get("foreground", "primary") for name, env in seen.items()}
        self.assertEqual(looks, {
            "on a color": "primary", "on a shape": "primary", "behind a text": "primary", "styled later": "red", "colored later": "red",
            "in a red row": "red", "faint later": {"kind": "level", "level": 2}, 4: {"kind": "level", "level": 4}, None: "yellow"})

    def test_labels_name_controls_and_shapes(self):
        tree = self.exercise("""
            HStack {
                Button { count += 1 } label: { Image(systemName: "plus") }.accessibilityLabel("Add one")
                Button { count += 10 } label: { Image(systemName: "plus.square").accessibilityLabel(Text("Add ten")) }
                Color.red.frame(width: 20, height: 10).accessibilityElement().accessibilityLabel("Total \\(count)")
                Text("plain").accessibilityElement(children: .combine).disabled(true)
            }
            """, [["tap", "Add one"], ["tap", "Add ten"], ["expect", "Total 11"], ["absent", "Total 0"], ["tap", "plus"],
                  ["expect", "Total 12"], ["expect", "plain"]])[-1]
        list(layout.checked(tree))
        self.assertEqual([(item["kind"], item.get("label"), item.get("title"), item["disabled"]) for item in layout.positions(tree)], [
            ("button", "Add one", "plus", False), ("button", "Add ten", "plus.square", False), ("fill", "Total 12", None, False),
            ("text", None, "plain", True)])
        self.exercise('Color.red.accessibilityLabel("Dot")', [["expect", "Spot"]], error='visible: ["Dot"]')
        tree = self.exercise('VStack { Text("7").accessibilityLabel("Seven left"); Text("end") }', [["expect", "7"], ["expect", "Seven left"]])[0]
        self.assertEqual(tree[0]["children"][0]["label"], "Seven left")

    def test_every_screen_has_positions(self):
        (tree,) = self.exercise("""
            ZStack {
                Color.indigo
                VStack { Text("One").frame(width: 90, height: 40); Text("Two").padding().background(.red) }
            }
        """, [["expect", "Two"]])
        self.assertEqual((tree[0]["kind"], tree[0]["ordered"]), ("layers", True))
        self.assertEqual([item["title"] for item in layout.positions(tree) if "title" in item], ["One", "Two"])
        (tree,) = self.exercise('Text("One")', [["expect", "One"]])
        self.assertEqual(len(layout.positions(tree)), 1)

    def test_the_back_button_has_apples_size_and_shows_a_mark(self):
        tree = [{"kind": "column", "ordered": True, "navigationBar": "large", "children": [
            {"kind": "row", "children": [{"kind": "button", "title": "Back"}, {"kind": "text", "title": "Screen 1"}, {"kind": "spacer"}]},
            {"kind": "text", "title": "Detail"}]}]
        self.assertEqual({item["title"]: item["rect"] for item in layout.positions(tree)}["Back"], [16, 62, 44, 44])
        back = ET.fromstring(render(tree, phone=True)).find(".//{*}g[@data-hit]")
        self.assertIsNotNone(back.find("{*}path"))
        self.assertEqual((back.find("{*}text").text, back.find("{*}text").get("fill")), ("Back", "none"))

    def test_replay_draws_ordered_screens_and_refuses_unsafe_ones(self):
        (tree,) = self.exercise("ZStack { Color.red; Text(\"A\"); Text(\"B\") }", [["expect", "B"]])
        host = self.work / "out/swift-host"
        page = subprocess.run([ROOT / "swift-host/replay", host], capture_output=True, text=True)
        self.assertEqual(page.returncode, 0, page.stderr)
        self.assertNotIn("Incomplete trace", (host / "replay.html").read_text())
        text = {"kind": "text", "title": "A"}
        for bad in (
            {**text, "foreground": '"><script>'}, {**text, "fontSize": 1e9}, {**text, "steps": [["padding", 1]]},
            {**text, "steps": [["fill", "mauve", 0, 0]]}, {**text, "steps": [["behind", ["center", "center"], [{"kind": "x"}]]]},
            {**text, "extra": 1}, {"kind": "layers"}, {"kind": "text"}, {**text, "children": []},
            {"kind": "layers", "children": [{**text, "font": "x"}]},
        ):
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                list(layout.checked([bad]))

    def test_refuses_impossible_sizes(self):
        for view, error in (
            ('Text("Stop").frame(minWidth: 50, maxWidth: 20)', "minimum <= ideal <= maximum"),
            ('Text("Stop").aspectRatio(0, contentMode: .fit)', "aspect ratio"),
        ):
            with self.subTest(view=view):
                self.exercise(view, [["expect", "Stop"]], error)


if __name__ == "__main__":
    unittest.main()
