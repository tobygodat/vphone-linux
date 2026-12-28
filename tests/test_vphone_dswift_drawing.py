"""Check shapes, effects and gradients against the colors and frames SwiftUI drew on an iPhone 17 Pro with iOS 27.2.

tests/fixtures/drawing holds our own test apps from swiftui-reference 52f694c, and what they printed there: the color of
every fifth pixel of each 100 by 100 point sample.
"""

import json
import math
import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
import xml.etree.ElementTree as ET
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
CASES = ROOT / "tests/fixtures/drawing"
APPLE = json.loads((CASES / "apple.json").read_text())
CHROMIUM = shutil.which("chromium")
with patch.object(sys, "path", [str(ROOT / "swift-host"), *sys.path]):
    import layout
    import paint
    from render import leaves, render

SHOW = """
struct Root: View {
    @State private var name = ""
    var body: some View {
        ZStack(alignment: .topLeading) {
            Color(red: 1, green: 1, blue: 1).ignoresSafeArea()
            Sample(name: name).frame(width: 100, height: 100).ignoresSafeArea()
            TextField("sample", text: $name).offset(y: 300)
        }
    }
}
"""
READ = """<body><script>
const images = %s;
Promise.all(images.map(source => new Promise((done, failed) => {
    const image = new Image();
    image.onload = () => {
        const canvas = document.createElement("canvas");
        [canvas.width, canvas.height] = [100, 100];
        const context = canvas.getContext("2d");
        context.drawImage(image, 0, 0);
        done(Array.from(context.getImageData(0, 0, 100, 100).data).map(v => v.toString(16).padStart(2, "0")).join(""));
    };
    image.onerror = failed;
    image.src = URL.createObjectURL(new Blob([source], {type: "image/svg+xml"}));
}))).then(all => document.body.innerHTML = "<pre>" + all.join(" ") + "</pre>");
</script>"""


def grid(lines):
    """name -> 20 rows of 20 colors, from lines such as `circle 3-4: ffffff*8 ff0000*4 ffffff*8`."""
    result = {}
    for line in lines:
        name, first, last, colors = re.fullmatch(r"(.*) (\d+)-(\d+): (.*)", line).groups()
        row = []
        for part in colors.split():
            color, _, count = part.partition("*")
            row += [bytes.fromhex(color)] * int(count or 1)
        result.setdefault(name, []).extend([row] * (int(last) - int(first) + 1))
    return result


def walk(nodes):
    for node in nodes:
        yield node
        yield from walk(node.get("children", ()))


@unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
class SwiftDrawing(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.base = Path(temp.name)
        cls.env = dict(os.environ, XDG_CACHE_HOME=str(cls.base / "cache"))

    def run_app(self, source, view, checks, error=None, resources=None):
        work = Path(tempfile.mkdtemp(dir=self.base))
        (work / "Root.swift").write_text(source)
        (work / "check.json").write_text(json.dumps(checks))
        result = subprocess.run(
            [ROOT / "vphone", "swift", "Root.swift", "--view", view, "--checks", "check.json", "--output", "out",
             *(["--resources", resources] if resources else [])],
            cwd=work, env=self.env, capture_output=True, text=True, timeout=180,
        )
        self.assertEqual(result.returncode, int(error is not None), result.stdout + result.stderr)
        results = json.loads((work / "out/swift-host/report.json").read_text())["results"]
        if error:
            self.assertIn(error, results[0]["error"])
        return {item["name"]: [frame["tree"] for frame in json.loads(
            (work / "out/swift-host" / item["directory"] / "trace.json").read_text())["frames"]] for item in results}

    def exercise(self, body, steps, error=None):
        source = "import SwiftUI\nstruct Root: View {\n@State private var count = 0\nvar body: some View {\n" + body + "\n} }"
        return self.run_app(source, "Root", {"check": steps}, error)["check"]

    def compare_pixels(self, case, allowed=8):
        """An edge may fall anywhere within one pixel of Apple's."""
        apple = grid(APPLE[case])
        screens = self.run_app((CASES / f"{case}.swift").read_text() + SHOW, "Root",
                               {name: [["enter", "sample", name], ["expect", name]] for name in apple})
        for trees in screens.values():
            list(layout.checked(trees[-1]))
        page = self.base / f"{case}.html"
        images = [render(screens[name][-1], phone=True) for name in apple]
        page.write_text(READ % json.dumps(images).replace("</", "<\\/"))
        dom = subprocess.run([CHROMIUM, "--headless", "--no-sandbox", "--force-color-profile=srgb", "--virtual-time-budget=20000",
                              "--dump-dom", page.as_uri()], capture_output=True, text=True, timeout=120).stdout
        pixels = re.search(r"<pre>([0-9a-f ]+)</pre>", dom)
        self.assertTrue(pixels, dom[-500:])
        for (name, rows), text in zip(apple.items(), pixels[1].split(), strict=True):
            data = bytes.fromhex(text)
            wrong = []
            for y, row in enumerate(rows):
                for x, color in enumerate(row):
                    near = [data[(j * 100 + i) * 4:][:3] for j in range(5 * y + 1, 5 * y + 4) for i in range(5 * x + 1, 5 * x + 4)]
                    if any(value < min(c) - allowed or value > max(c) + allowed for value, c in zip(color, zip(*near))):
                        wrong.append((5 * x + 2, 5 * y + 2, color.hex(), near[4].hex()))
            with self.subTest(sample=name):
                self.assertFalse(wrong, f"{len(wrong)} of 400 pixels differ, as (x, y, Apple, here)")

    @unittest.skipUnless(CHROMIUM, "needs chromium")
    def test_shapes_have_apples_pixels(self):
        self.compare_pixels("ShapePixels")

    @unittest.skipUnless(CHROMIUM, "needs chromium")
    def test_effects_have_apples_pixels(self):
        self.compare_pixels("EffectPixels")

    @unittest.skipUnless(CHROMIUM, "needs chromium")
    def test_gradients_have_apples_pixels(self):
        self.compare_pixels("GradientPixels")

    @unittest.skipUnless(CHROMIUM, "needs chromium")
    def test_paths_match_apple(self):
        self.compare_pixels("PathPixels")

    def test_an_own_shape_follows_its_values_and_its_size(self):
        work = Path(tempfile.mkdtemp(dir=self.base))
        (work / "App.swift").write_text("""import SwiftUI
struct Bar: Shape {
    var share: Double
    func path(in rect: CGRect) -> Path { Path(CGRect(x: 0, y: 0, width: rect.width * share, height: rect.height)) }
}
struct Demo: View {
    @State private var count = 1
    var body: some View {
        VStack {
            Button("More") { count += 1 }
            Bar(share: Double(count) / 4).fill(.red).frame(width: 200, height: 20)
            Bar(share: 1).scale(0.5, anchor: .topLeading).trim(from: 0, to: 1).fill(.blue).frame(width: Double(count) * 40, height: 20)
        }
    }
}
""")
        (work / "check.json").write_text(json.dumps({"check": [["tap", "More"], ["tap", "More"], ["expect", "More"]]}))
        result = subprocess.run([ROOT / "vphone", "swift", "App.swift", "--view", "Demo", "--checks", "check.json", "--output", "out"],
                                cwd=work, env=self.env, capture_output=True, text=True, timeout=180)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        frames = json.loads(next((work / "out/swift-host").glob("*/trace.json")).read_text())["frames"]
        for count, tree in ((1, frames[0]["tree"]), (3, frames[-1]["tree"])):
            fills = [node["path"] for node in walk(tree) if node.get("shape") == "path"]
            self.assertEqual([max(part[1] for part in fill if len(part) > 1) for fill in fills], [50 * count, 20 * count])

    def test_a_stroke_is_a_shape(self):
        work = Path(tempfile.mkdtemp(dir=self.base))
        (work / "App.swift").write_text("""import SwiftUI
struct Bolt: Shape {
    func path(in rect: CGRect) -> Path { Path { $0.move(to: .zero); $0.addLine(to: CGPoint(x: rect.width, y: rect.height)) } }
}
struct Demo: View {
    @State private var turn = Angle.degrees(10)
    var body: some View {
        VStack {
            Circle().stroke(style: StrokeStyle(lineWidth: 20)).fill(.red).frame(width: 60, height: 60)
            Bolt().stroke(style: StrokeStyle(lineWidth: 4, lineCap: .round)).scale(2).offset(y: 5).fill(.blue).frame(width: 60, height: 60)
            Rectangle().stroke(lineWidth: 3).foregroundStyle(.green).frame(width: 60, height: 60)
            Button("Turn \\(Int(turn.degrees))") { turn += .degrees(5); turn *= 2 }
        }
    }
}
""")
        (work / "check.json").write_text(json.dumps({"check": [["expect", "Turn 10"], ["tap", "Turn 10"], ["expect", "Turn 30"]]}))
        result = subprocess.run([ROOT / "vphone", "swift", "App.swift", "--view", "Demo", "--checks", "check.json", "--output", "out"],
                                cwd=work, env=self.env, capture_output=True, text=True, timeout=180)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        tree = json.loads(next((work / "out/swift-host").glob("*/trace.json")).read_text())["frames"][0]["tree"]
        shapes = [node for node in walk(tree) if node["kind"] == "fill"]
        self.assertEqual([(node["shape"], node.get("line") or node["outer"][0]) for node in shapes], [("circle", 20), ("path", 8), ("rectangle", 3)])
        self.assertEqual([part[1:] for part in shapes[1]["path"]], [[-30, -25], [90, 95]])
        drawn = render(tree, phone=True)
        for color, width in (("#ff383c", 20), ("#0088ff", 8), ("#34c759", 3)):
            self.assertRegex(drawn, f'fill="none"[^>]* stroke="{color}"[^>]* stroke-width="{width}"')

    def test_a_background_style_colors_the_backgrounds_inside(self):
        work = Path(tempfile.mkdtemp(dir=self.base))
        (work / "App.swift").write_text("""import SwiftUI
struct Demo: View {
    var body: some View {
        VStack {
            Text("Plain").frame(width: 200, height: 20).background()
            VStack {
                Text("Red").frame(width: 201, height: 20).background(.background)
                Text("Blue").frame(width: 202, height: 20).background(in: Rectangle()).backgroundStyle(.blue)
                Rectangle().fill(.background.opacity(0.5)).frame(width: 203, height: 20)
                Text("White").frame(width: 204, height: 20).background(.white)
            }
            .backgroundStyle(.red)
            Text("Outside").frame(width: 205, height: 20).backgroundStyle(.red).background()
            GroupBox { Color.clear }.backgroundStyle(.green).frame(width: 199, height: 20)
            Text("Fade").frame(width: 206, height: 20).background().backgroundStyle(LinearGradient(colors: [.red, .blue], startPoint: .leading, endPoint: .trailing))
        }
    }
}
""")
        (work / "check.json").write_text(json.dumps({"check": [["expect", "Plain"]]}))
        result = subprocess.run([ROOT / "vphone", "swift", "App.swift", "--view", "Demo", "--checks", "check.json", "--output", "out"],
                                cwd=work, env=self.env, capture_output=True, text=True, timeout=180)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        tree = json.loads(next((work / "out/swift-host").glob("*/trace.json")).read_text())["frames"][0]["tree"]
        def fills(tree):
            return {int(width): color for width, color in re.findall(r'<rect [^>]*?width="(199|20[0-6])"[^>]*? fill="([^"]*)"', render(tree, phone=True))}
        light = fills(tree)
        self.assertRegex(light.pop(206), r"^url\(#")
        self.assertEqual(light, {199: "#34c759", 200: "#ffffff", 201: "#ff383c", 202: "#0088ff", 203: "#ff383c80", 204: "#fff", 205: "#ffffff"})

    @unittest.skipUnless(CHROMIUM, "needs chromium")
    def test_canvases_match_apple(self):
        self.compare_pixels("CanvasPixels")

    def test_a_canvas_follows_state_and_hides_its_texts_from_checks(self):
        work = Path(tempfile.mkdtemp(dir=self.base))
        (work / "App.swift").write_text("""import SwiftUI
struct Demo: View {
    @State private var count = 1
    var body: some View {
        VStack {
            Button("More") { count += 1 }
            Canvas { context, size in
                for index in 0..<count { context.fill(Path(CGRect(x: index * 10, y: 0, width: 5, height: 5)), with: .color(.blue)) }
                context.drawLayer { $0.draw(Text("drawn"), at: .zero, anchor: .topLeading) }
            }
            .frame(height: 40)
        }
    }
}
""")
        (work / "check.json").write_text(json.dumps({"check": [["tap", "More"], ["tap", "More"], ["expect", "More"]]}))
        result = subprocess.run([ROOT / "vphone", "swift", "App.swift", "--view", "Demo", "--checks", "check.json", "--output", "out"],
                                cwd=work, env=self.env, capture_output=True, text=True, timeout=180)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        frames = json.loads(next((work / "out/swift-host").glob("*/trace.json")).read_text())["frames"]
        for count, tree in ((1, frames[0]["tree"]), (3, frames[-1]["tree"])):
            self.assertEqual(len([node for node in walk(tree) if node.get("shape") == "path"]), count)
            self.assertEqual([leaf["title"] for leaf, _ in leaves(tree)], ["More"])
            shown = [t for t in ET.fromstring(render(tree, phone=True)).findall(".//{*}text") if "data-aside" not in t.attrib]
            self.assertEqual(["".join(t.itertext()) for t in shown], ["More"])

    def test_a_stroke_is_an_area_once_it_is_changed(self):
        work = Path(tempfile.mkdtemp(dir=self.base))
        (work / "App.swift").write_text("""import SwiftUI
struct Demo: View {
    var body: some View {
        VStack(spacing: 0) {
            Text("x")
            Rectangle().stroke(lineWidth: 10).scale(1.5).fill(.red).frame(width: 40, height: 40)
            Rectangle().stroke(lineWidth: 10).scale(x: 2, y: 1).fill(.red).frame(width: 40, height: 40)
            Rectangle().stroke(lineWidth: 24).stroke(.red, lineWidth: 6).frame(width: 40, height: 40)
            Rectangle().stroke(lineWidth: 10).trim(from: 0, to: 0.5).fill(.red).frame(width: 40, height: 40)
            Color.red.frame(width: 40, height: 40).clipShape(Rectangle().stroke(lineWidth: 10))
            Path(CGRect(x: 0, y: 0, width: 40, height: 40)).strokedPath(StrokeStyle(lineWidth: 10)).stroke(.red, lineWidth: 2)
        }
    }
}
""")
        (work / "check.json").write_text(json.dumps({"check": [["expect", "x"]]}))
        result = subprocess.run([ROOT / "vphone", "swift", "App.swift", "--view", "Demo", "--checks", "check.json", "--output", "out"],
                                cwd=work, env=self.env, capture_output=True, text=True, timeout=180)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        tree = json.loads(next((work / "out/swift-host").glob("*/trace.json")).read_text())["frames"][-1]["tree"]
        even, wide, again, half, path = [node for node in walk(tree) if node.get("shape") == "path"]
        clip = next(step for node in walk(tree) for step in node.get("steps", ()) if step[0] == "mask")[2][0]
        self.assertEqual(even["outer"], [15.0])
        for node in (wide, again, half, path):
            self.assertNotIn("outer", node)
        xs, ys = zip(*(part[1:] for part in wide["path"] if len(part) == 3))
        self.assertEqual((min(xs), max(xs), min(ys), max(ys)), (-30, 70, -5, 45))
        self.assertEqual((again["line"], sum(part[0] == "Z" for part in again["path"])), (6, 2))
        self.assertEqual(half["path"][-1], ["L", -5, half["path"][-1][2]])
        self.assertEqual(path["line"], 2)
        self.assertEqual(clip["line"], 10)

    def test_what_a_path_says_about_itself_matches_apple(self):
        work = Path(tempfile.mkdtemp(dir=self.base))
        shutil.copy(CASES / "PathValues.swift", work)
        (work / "check.json").write_text(json.dumps({"check": [["tap", "Print"], ["expect", "Print"]]}))
        result = subprocess.run([ROOT / "vphone", "swift", "PathValues.swift", "--view", "PathValues", "--checks", "check.json", "--output", "out"],
                                cwd=work, env=self.env, capture_output=True, text=True, timeout=180)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        log = next((work / "out/swift-host").glob("*/app.log")).read_text().splitlines()
        self.assertEqual(log, APPLE["PathValues"])

    def compare_frames(self, case, near=1):
        steps = APPLE[case]
        source = (CASES / f"{case}.swift").read_text()
        first = steps[0][1][-1][0]
        checks = [["expect", first], *(command for command, _ in steps[1:])]
        trees = self.run_app(source, case, {"check": checks})["check"]
        for (command, nodes), tree in zip(steps, trees, strict=True):
            if "ordered" not in tree[0]:
                continue  # The older drawing: a plain color behind one view.
            list(layout.checked(tree))
            ours = layout.positions(tree)
            self.assertEqual(sorted(node.get("label", node.get("title")) for node in ours), sorted(label for label, _ in nodes))
            for label, frame in nodes:
                node = next(n for n in ours if n.get("label", n.get("title")) == label)
                ours.remove(node)
                # Text widths are close, not exact.
                wide = 1.5 if "title" in node else near
                for value, other, allowed in zip(node["rect"], frame, (wide, 1, wide, 1)):
                    self.assertAlmostEqual(value, other, delta=allowed, msg=f"{command} {label}: {node['rect']}, Apple {frame}")

    def test_effects_move_hide_and_scale_as_on_apple(self):
        self.compare_frames("EffectFrames")

    def test_safe_area_forms_match_apple(self):
        self.compare_frames("SafeAreaForms")

    def test_text_limits_spacing_and_baselines_match_apple(self):
        # The width of the text that shrinks is our estimate, also for the box behind it.
        self.compare_frames("TextLimits", near=1.5)

    def test_progress_views_match_apple(self):
        self.compare_frames("ProgressFrames")

    def test_lines_sit_on_the_sides_apple_puts_them(self):
        apple = dict(line.split(": ") for line in APPLE["TextSides"])
        show = SHOW.replace("frame(width: 100, height: 100)", "font(.system(size: 14)).frame(width: 200, height: 100)")
        screens = self.run_app((CASES / "TextSides.swift").read_text() + show, "Root",
                               {name: [["enter", "sample", name], ["expect", name]] for name in apple})
        for name, sides in apple.items():
            svg = ET.fromstring(render(screens[name][-1], phone=True))
            lines = [(float(t.get("x")), float(t.get("x")) + float(t.get("textLength", 12)))
                     for t in svg.findall(".//{*}tspan") if set(t.text) <= set("M ")]
            left, right = min(x for x, _ in lines), max(x for _, x in lines)
            found = []
            for first, last in lines:
                before, after = first - left, right - last
                found.append("full" if before <= 2 and after <= 2 else "leading" if before <= 2 else "trailing" if after <= 2
                             else "center" if abs(before - after) <= 3 else "between")
            with self.subTest(sample=name):
                self.assertEqual(" ".join(found), sides)

    def test_joined_text_keeps_each_style_and_the_inner_choice_wins(self):
        (tree,) = self.exercise("""
            VStack {
                (Text("One ").bold().foregroundColor(.red) + Text("two ").font(.title) + Text("three").italic()).foregroundColor(.blue)
                VStack { Text("a").lineLimit(2).textCase(.lowercase); Text("Mixed Case") }.lineLimit(1).textCase(.uppercase)
            }
        """, [["expect", "One two three"], ["expect", "MIXED CASE"], ["expect", "a"]])
        joined, column = tree[0]["children"]
        self.assertEqual([run["title"] for run in joined["parts"][0]], ["One ", "two ", "three"])
        self.assertEqual(column["children"][0]["lines"], [None, 2])
        parts = ET.fromstring(render(tree, phone=True)).findall(".//{*}tspan")[:3]
        self.assertEqual([part.get("fill") for part in parts], ["#ff383c", "#0088ff", "#0088ff"])
        self.assertEqual([(part.get("font-size"), part.get("font-weight"), part.get("font-style")) for part in parts],
                         [("17", "700", None), ("28", "400", None), ("17", "400", "italic")])
        self.assertEqual(len({part.get("y") for part in parts}), 1)

    def test_long_text_is_cut_where_the_app_asks(self):
        words = "Alpha beta gamma delta epsilon zeta eta theta iota kappa lambda omega"
        modes = "".join(f'Text("{words}").lineLimit(1).truncationMode(.{mode})\n' for mode in ("head", "middle", "tail"))
        trees = self.exercise(f"VStack {{ {modes} }}", [["expect", words]])
        drawn = [t.text for t in ET.fromstring(render(trees[0], phone=True)).findall(".//{*}tspan")]
        self.assertRegex(drawn[0], "^….*omega$")
        self.assertRegex(drawn[1], "^Alpha.+….+omega$")
        self.assertRegex(drawn[2], "^Alpha.*…$")

    def test_progress_is_one_value_for_checks(self):
        body = """
            VStack {
                ProgressView(value: Double(count), total: 4) { Text("Files") } currentValueLabel: { Text("\\(count) of 4") }
                Button("Next") { count += 1 }
            }
        """
        self.exercise(body, [["value", "Files, 0 of 4", "0%"], ["tap", "Next"], ["value", "Files, 1 of 4", "25%"], ["expect", "1 of 4"]])
        self.exercise(body, [["tap", "Files, 0 of 4"], ["expect", "0 of 4"]], error="found 0")

    def test_the_preview_page_finds_one_text_for_each_element(self):
        """The page stops when the picture and the list of elements differ in length."""
        parts = """
            ProgressView(value: 0.5) { Text("Files") } currentValueLabel: { Text("2 of 4") }
            ProgressView()
            ProgressView("Loading")
            Text("One ").bold() + Text("two").underline()
        """
        for box in ("VStack", "List"):
            with self.subTest(box=box):
                tree = self.exercise(f"{box} {{ {parts} }}", [["value", "Files, 2 of 4", "50%"], ["expect", "One two"]])[0]
                shown = [t for t in ET.fromstring(render(tree, phone=True)).findall(".//{*}text") if "data-aside" not in t.attrib]
                self.assertEqual(["".join(t.itertext()) for t in shown], ["Files", "Loading", "One two"])
                self.assertEqual(len(shown), len(list(leaves(tree))))

    def draw_with_assets(self, view):
        """One view in an app with a color named Brand and a 30 by 20 image named Dot."""
        catalog = self.base / "Assets.xcassets"
        for folder, contents in {
            "Brand.colorset": {"colors": [{"idiom": "universal", "color": {
                "color-space": "srgb", "components": {"red": "0.2", "green": "0.4", "blue": "0.6", "alpha": "1"}}}]},
            "Dot.imageset": {"images": [{"idiom": "universal", "filename": "dot.svg"}]},
        }.items():
            (catalog / folder).mkdir(parents=True, exist_ok=True)
            (catalog / folder / "Contents.json").write_text(json.dumps({**contents, "info": {"author": "xcode", "version": 1}}))
        (catalog / "Dot.imageset/dot.svg").write_text('<svg xmlns="http://www.w3.org/2000/svg" width="30" height="20"><rect width="30" height="20"/></svg>')
        source = f"""
            import SwiftUI
            struct Root: View {{
                let angle = 30.0
                var body: some View {{ VStack {{ Text("a"); {view} }} }}
            }}
        """
        tree = self.run_app(source, "Root", {"check": [["expect", "a"]]}, resources=catalog)["check"][0]
        return tree[0]["children"][1], render(tree, phone=True)

    # The coverage probes pass these four a string or a value that stops the app. Apps pass what is here.
    def test_color_from_the_asset_catalog(self):
        self.assertIn('fill="#336699"', self.draw_with_assets('Color("Brand").frame(width: 20, height: 20)')[1])

    def test_color_opacity(self):
        self.assertIn('fill="#33669980"', self.draw_with_assets('Color("Brand").opacity(0.5).frame(width: 20, height: 20)')[1])

    def test_image_from_the_asset_catalog(self):
        symbol = self.draw_with_assets('Image("Dot")')[0]["symbol"]
        self.assertEqual((symbol["width"], symbol["height"]), (30, 20))

    def test_rotation_by_a_value(self):
        self.assertIn("matrix(0.866", self.draw_with_assets('Text("b").rotationEffect(.degrees(angle))')[1])

    def test_controls_in_overlays_work_and_hidden_ones_do_not(self):
        trees = self.exercise("""
            VStack {
                Text("Under \\(count)").background { Button("Behind") { count += 100 } }
                    .overlay(alignment: .topTrailing) { Button("Badge") { count += 1 } }
                Button("Turned") { count += 10 }.frame(width: 40, height: 20).rotationEffect(.degrees(90))
                VStack { Text("Quiet"); Button("Off") { count += 1000 } }.opacity(0)
            }
        """, [["tap", "Badge"], ["tap", "Turned"], ["tap", "Behind"], ["expect", "Under 111"], ["absent", "Quiet"]])
        self.assertEqual([node["title"] for node, _ in leaves(trees[-1])], ["Behind", "Under 111", "Badge", "Turned"])
        svg = ET.fromstring(render(trees[-1], phone=True))
        hits = [list(map(float, g.get("data-hit").split())) for g in svg.findall(".//{*}g[@data-hit]")]
        self.assertGreater(hits[2][3], hits[2][2])
        self.exercise('VStack { Text("a"); Button("Off") {}.hidden() }', [["tap", "Off"], ["expect", "a"]], error="found 0")

    def test_colors_named_by_apps(self):
        (tree,) = self.exercise("""
            VStack {
                Text("a").foregroundStyle(count == 0 ? .red : .blue)
                Text("b").foregroundStyle(.secondary)
                Text("c").foregroundStyle(Color.primary).background(.yellow, in: RoundedRectangle(cornerRadius: 4))
            }
        """, [["expect", "a"]])
        self.assertEqual([node["foreground"] for node in tree[0]["children"]], ["red", "secondary", "primary"])

    def test_secondary_follows_the_color_around_it(self):
        (tree,) = self.exercise("""
            VStack {
                VStack { Text("a").foregroundStyle(.secondary); Text("b").foregroundColor(.secondary) }.foregroundStyle(.green)
                Button { } label: { Text("c").foregroundStyle(.secondary) }.tint(.red)
                Circle().fill(.tint.opacity(0.5)).tint(.red)
            }
        """, [["expect", "a"]])
        svg = ET.fromstring(render(tree, phone=True))
        self.assertEqual([text.get("fill") for text in svg.findall(".//{*}text")], ["#34c75980", "#3c3c4399", "#ff383c80"])
        self.assertIn("#ff383c80", [r.get("fill") for r in svg.findall(".//{*}rect")])

    def test_color_effects_change_every_color_in_the_view(self):
        def shown(color, kind, *values):
            matrix = [float(v) for v in re.search('values="([^"]*)"', paint.recolor(kind, values))[1].split()]
            rows = [matrix[i:i + 5] for i in range(0, 20, 5)]
            return [round(min(1, max(0, sum(a * b for a, b in zip(row, [*color, 1, 1])))), 3) for row in rows]

        orange = 0.8, 0.4, 0.2
        self.assertEqual(shown(orange, "multiply", 127.5, 255, 0, 255), [0.4, 0.4, 0, 1])
        self.assertEqual(shown(orange, "brightness", 0.3), [1, 0.7, 0.5, 1])
        self.assertEqual(shown(orange, "contrast", 0.5), [0.65, 0.45, 0.35, 1])
        self.assertEqual(shown(orange, "contrast", -1), [0.2, 0.6, 0.8, 1])
        self.assertEqual(shown(orange, "saturation", 0), [0.471, 0.471, 0.471, 1])
        self.assertEqual(shown(orange, "hue", 360), [0.8, 0.4, 0.2, 1])
        trees = self.exercise("""
            VStack {
                Button("Press \\(count)") { count += 1 }.colorMultiply(.green).saturation(count == 0 ? 0 : 1)
                Text("a").brightness(0.1).contrast(2).grayscale(1).hueRotation(.degrees(90)).colorInvert()
            }
        """, [["tap", "Press 0"], ["expect", "Press 1"]])
        button, text = trees[-1][0]["children"]
        self.assertEqual([step[0] for step in button["steps"]], ["multiply", "saturation"])
        self.assertEqual([step[0] for step in text["steps"]], ["brightness", "contrast", "saturation", "hue", "contrast"])
        list(layout.checked(trees[-1]))
        self.assertEqual(len(ET.fromstring(render(trees[-1], phone=True)).findall(".//{*}feColorMatrix")), 7)
        for wrong in (["multiply"], ["multiply", "no color"], ["saturation"], ["turn", 1]):
            self.assertFalse(layout.valid_step(wrong), wrong)

    def test_blend_modes_mix_with_what_is_behind(self):
        (tree,) = self.exercise("""
            ZStack {
                Color.red.frame(width: 60, height: 60)
                Color.blue.frame(width: 40, height: 40).blendMode(.screen)
                VStack { Text("a"); Text("b") }.blendMode(.colorDodge).compositingGroup().opacity(0.5)
                Text("c").blendMode(.normal)
            }
        """, [["expect", "a"]])
        list(layout.checked(tree))
        svg = render(tree, phone=True)
        self.assertEqual(re.findall("mix-blend-mode:([a-z-]+)", svg), ["screen", "color-dodge", "color-dodge"])
        # The two texts blend inside of one faded picture.
        self.assertRegex(svg, r'(?s)<g opacity="0.5">\s*<g style="isolation:isolate">(\s*<g style="mix-blend-mode:color-dodge">.*?</g>){2}\s*</g>')
        # Fading, clipping and shadows outside apply first, and the result blends, as recorded in BlendPixels.
        steps = [["blend", "multiply"], ["opacity", 0.5], ["shadow", 0, 5, 5, "blue"], ["group"], ["opacity", 0.2]]
        self.assertEqual(layout.blended(steps), [steps[1], steps[2], steps[0], *steps[3:]])
        self.assertFalse(layout.valid_step(["blend", "none"]))
        self.assertFalse(layout.valid_step(["blend"]))

    def test_the_chosen_tab_does_not_cover_the_names_beside_it(self):
        tabs = [{"kind": "button", "title": f"Long name {n}", "value": "star", "selected": n == 5} for n in range(1, 6)]
        svg = render([{"kind": "column", "ordered": True, "tabs": True, "children": [
            {"kind": "text", "title": "Page"}, {"kind": "row", "children": tabs}]}], phone=True)
        self.assertLess(svg.index('rx="27"'), svg.index("Long name 1"))

    def test_bordered_buttons_take_a_shape(self):
        (tree,) = self.exercise("""
            VStack {
                Button("Wide title") { }
                Button("Wide title") { }.buttonBorderShape(.roundedRectangle(radius: 5))
                Button("Go") { }.buttonBorderShape(.circle)
            }.buttonStyle(.bordered)
        """, [["expect", "Go"]])
        list(layout.checked(tree))
        svg = ET.fromstring(render(tree, phone=True))
        rects = [[float(r.get(k)) for k in ("width", "height", "rx")] for r in svg.findall(".//{*}g[@data-hit]/{*}rect")]
        (plain, rounded, circle) = rects
        self.assertAlmostEqual(plain[2], plain[1] / 2, 3)
        self.assertEqual((rounded[:2], rounded[2]), (plain[:2], 5))
        self.assertEqual(circle[0], circle[1])

    def test_control_sizes_change_buttons_and_spinners(self):
        """Sizes of a text button, a symbol button, a round button's own place and a spinner, from Apple's recording ControlSizes."""
        sizes = {"mini": ((39.67, 28), (39.33, 28.33), (29.67, 28), 14), "small": ((39.67, 28), (39.33, 28.33), (29.67, 28), 14),
                 "regular": ((46, 34.33), (46, 34.67), (36, 34.33), 20), "large": ((62, 50.33), (62, 50.67), (52, 50.33), 37),
                 "extraLarge": ((62, 50.33), (62, 50.67), (52, 50.33), 37)}
        rows = "\n".join(f"""HStack {{
                Button("Go") {{ }}
                Button("Go", systemImage: "star") {{ }}.labelStyle(.iconOnly)
                Button("Go") {{ }}.buttonBorderShape(.circle)
                ProgressView()
            }}.controlSize(.{size})""" for size in sizes)
        (tree,) = self.exercise(f"VStack {{ {rows} }}.buttonStyle(.borderedProminent)", [["expect", "Go"]])
        for row, (size, (text, symbol, circle, spinner)) in zip(tree[0]["children"], sizes.items(), strict=True):
            with self.subTest(size):
                views = [layout.Builder(layout.Canvas(True)).view(node, {}).size(None, None) for node in
                         ({**child, **{key: row[key] for key in ("controlSize", "style") if key in row}, "style": "bordered"} for child in row["children"])]
                for ours, apple in zip(views, (text, symbol, circle, (spinner, spinner)), strict=True):
                    self.assertEqual([round(value, 2) for value in ours], list(apple))
        svg = ET.fromstring(render(tree, phone=True))
        rects = [[float(r.get(k)) for k in ("width", "height")] for r in svg.findall(".//{*}g[@data-hit]/{*}rect")]
        self.assertEqual([round(side, 2) for side in rects[2]], [28, 28])

    def test_wrapped_lines_in_a_plain_button_start_at_the_left(self):
        """Apple's recording ButtonLines: the default style centers them, and the plain style leaves them where they are."""
        title = {"kind": "text", "title": "A wrapped title long enough for three lines of this label"}
        for style, extra, centered in (({}, {}, True), ({"style": "plain"}, {}, False), ({"style": "plain"}, {"textAlignment": "center"}, True)):
            with self.subTest(style=style, extra=extra):
                button = {"kind": "button", "title": "x", "content": [{**title, **extra}], "steps": [["frame", 220, None, ["center", "center"]]], **style}
                drawing = render([{"kind": "column", "ordered": True, "children": [button]}], phone=True)
                starts = {float(x) for x in re.findall(r'<tspan x="([\d.]+)"', drawing)}
                self.assertEqual(len(starts) > 1, centered, starts)

    def test_a_turn_in_space_follows_its_perspective(self):
        box = layout.Rect(100, 200, 120, 80)
        for values in ([50, 0, 1, 0, 0.5, 0.5, 0, 1], [60, 1, 0, 0, 0.5, 1, 0, 1], [40, 1, 1, 0, 0, 0, 10, 0.5]):
            rows = paint.turn(values, box)
            strips = paint.strips(rows, box)
            direction = [part / math.hypot(*rows[2][:2]) for part in rows[2][:2]]
            for x, y in ((x, y) for x in range(100, 221, 7) for y in range(200, 281, 8)):
                left, top, far = (a * x + b * y + c for a, b, c in rows)
                at = x * direction[0] + y * direction[1]
                # Strips overlap a little, and the last one is on top.
                *_, (_, (a, b, c, d, e, f)) = (strip for strip in strips if at >= min(
                    float(px) * direction[0] + float(py) * direction[1] for px, py in re.findall(r"([-\d.e+]+) ([-\d.e+]+)", strip[0])))
                self.assertAlmostEqual(a * x + c * y + e, left / far, delta=0.5)
                self.assertAlmostEqual(b * x + d * y + f, top / far, delta=0.5)
        # The far side is on the right for a turn about the y axis, and at the top for one about the x axis.
        self.assertGreater(paint.turn([50, 0, 1, 0, 0.5, 0.5, 0, 1], box)[2][0], 0)
        self.assertLess(paint.turn([50, 1, 0, 0, 0.5, 0.5, 0, 1], box)[2][1], 0)
        # Apple's TurnPixels recording, "anchor z near": between which sampled pixels the corners lie.
        rows = paint.turn([60, 0, 1, 0, 0.5, 0.5, 20, 1], layout.Rect(20, 20, 60, 60))
        for x, y, across, down in ((20, 20, (2.5, 7.5), (7.5, 12.5)), (80, 20, (47.5, 52.5), (27.5, 32.5))):
            left, top, far = (a * x + b * y + c for a, b, c in rows)
            self.assertTrue(across[0] < left / far < across[1], left / far)
            self.assertTrue(down[0] < top / far < down[1], top / far)

    def test_a_projection_counts_from_the_views_corner(self):
        box = layout.Rect(100, 200, 120, 80)
        rows = paint.mapped([2, 0, 5, 0, 3, 6, 0, 0, 1], box)
        self.assertEqual(paint.strips(rows, box), [])
        a, b, c, d, e, f = paint.flat(rows, 160, 240)
        self.assertEqual((a * 100 + c * 200 + e, b * 100 + d * 200 + f), (105, 206))
        self.assertEqual((a * 220 + c * 280 + e, b * 220 + d * 280 + f), (345, 446))
        # The far side of the box shows at half the size, so its width ends at 60.
        rows = paint.mapped([1, 0, 0, 0, 1, 0, 1 / 120, 0, 1], box)
        left, top, far = (a * 220 + b * 280 + c for a, b, c in rows)
        self.assertAlmostEqual(left / far, 160)
        self.assertAlmostEqual(top / far, 240)

    def test_a_card_that_is_turned_over_is_mirrored_and_works(self):
        trees = self.exercise("""
            VStack {
                Button("Press \\(count)") { count += 1 }.rotation3DEffect(.degrees(Double(count) * 180), axis: (x: 0, y: 1, z: 0))
                Text("tilted").rotation3DEffect(.degrees(45), axis: (x: 0, y: 1, z: 0), anchor: .leading, perspective: 0.5)
            }
        """, [["tap", "Press 0"], ["expect", "Press 1"]])
        list(layout.checked(trees[-1]))
        svg = render(trees[-1], phone=True)
        self.assertIn('transform="matrix(-1 0 0 1 402 0)"', svg)
        self.assertEqual(len(ET.fromstring(svg).findall(".//{*}text")), 2)
        self.assertGreater(svg.count("<use "), 8)

    def test_an_angular_gradient_covers_a_stroke_outside_the_frame(self):
        (tree,) = self.exercise("""
            VStack {
                Text("a")
                Circle().stroke(AngularGradient(colors: [.pink, .indigo], center: .center), lineWidth: 30).frame(width: 100, height: 100)
            }
        """, [["expect", "a"]])
        svg = ET.fromstring(render(tree, phone=True))
        pattern = svg.find(".//{*}pattern")
        self.assertGreaterEqual(float(pattern.get("width")), 130)
        self.assertGreaterEqual(float(pattern.get("height")), 130)
        self.assertLessEqual(float(pattern.get("x")), 201 - 65)

    def test_a_clip_rounder_than_the_view_is_a_pill(self):
        frame = ["frame", 48, 34, ["center", "center"]]

        def drawn(step):
            chip = {"kind": "text", "ordered": True, "title": "All", "steps": [frame, step]}
            return ET.fromstring(render([chip], phone=True)).find(".//{*}clipPath/*").attrib

        self.assertEqual(drawn(["clip", {"shape": "rounded", "radius": 32}]), drawn(["clip", {"shape": "rounded", "radius": 17}]))
        self.assertEqual(drawn(["corners", 32]), drawn(["corners", 17]))

    def test_an_infinite_corner_radius_makes_a_pill(self):
        (tree,) = self.exercise("""
            VStack {
                Text("a").frame(width: 48, height: 34).background(.red).cornerRadius(.infinity)
                Text("b").frame(width: 48, height: 34).clipShape(RoundedRectangle(cornerRadius: .infinity))
                Text("c").frame(width: 48, height: 34).background(Color.red.cornerRadius(.infinity))
            }
        """, [["expect", "a"]])
        svg = ET.fromstring(render(tree, phone=True))
        corners, shape = svg.findall(".//{*}clipPath/*")
        self.assertEqual(corners.get("rx"), "17")
        self.assertNotIn("10000", ET.tostring(shape, encoding="unicode"))
        self.assertIn("17", [rect.get("rx") for rect in svg.findall(".//{*}rect")])

    def test_gradients_mix_on_python_3_10(self):
        with patch.object(paint.math, "cbrt", create=True, side_effect=AttributeError):
            self.assertEqual(paint.mix("#ff0000", "#ff0000", 0.5)[:7], "#ff0000")

    def test_unsafe_saved_drawings_are_refused(self):
        good = {"kind": "fill", "ordered": True, "shape": "circle", "trim": [0, 0.5], "line": 2,
                "stroke": ["round", "miter", 10, [4, 2], 0], "steps": [["shadow", 4, 0, 2, "red"], ["clip", {"shape": "capsule"}]],
                "paint": {"kind": "linear", "stops": [[0, "red"], [1, "#00ff00"]], "from": [0, 0], "to": [1, 1]}}
        list(layout.checked([good]))
        render([good], phone=True)
        for change in (
            {"trim": [0, 2]}, {"stroke": ["round", "miter", 10, ["4"], 0]}, {"stroke": ['"/>', "miter", 10, [], 0]},
            {"steps": [["shadow", 4, 0, 2, "<script>"]]}, {"steps": [["opacity", 2]]}, {"steps": [["opacity", True]]},
            {"steps": [["clip", {"shape": "star"}]]}, {"steps": [["mask", ["center", "center"], [{"kind": "script"}]]]},
            {"paint": {"kind": "linear", "stops": [[0, "url(x)"]], "from": [0, 0], "to": [1, 1]}},
            {"paint": {"kind": "radial", "stops": [[0, "red"]], "center": [0, 0]}}, {"paint": {"kind": []}},
            {"lines": [0, 2]}, {"underline": ["wave", None]}, {"underline": ["solid", "url(x)"]}, {"kerning": "1"}, {"weight": 450},
            {"textAlignment": []}, {"parts": [[], []]}, {"fraction": 2},
            {"shape": "path"}, {"shape": "path", "path": [["L", 1, 1]]}, {"shape": "path", "path": [["M", 1, "1"]]},
            {"shape": "path", "path": [["M", 1, 1], ["A", 1, 1]]}, {"even": 1}, {"outer": [-1]}, {"outer": [1, "round"]},
            {"steps": [["clip", {"shape": "path"}]]},
        ):
            with self.subTest(change=change), self.assertRaises(ValueError):
                list(layout.checked([{**good, **change}]))


if __name__ == "__main__":
    unittest.main()
