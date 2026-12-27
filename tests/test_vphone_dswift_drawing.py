"""Check shapes, effects and gradients against the colors and frames SwiftUI drew on an iPhone 17 Pro with iOS 27.2.

tests/fixtures/drawing holds our own test apps from swiftui-reference 52f694c, and what they printed there: the color of
every fifth pixel of each 100 by 100 point sample.
"""

import json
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


@unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
class SwiftDrawing(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.base = Path(temp.name)
        cls.env = dict(os.environ, XDG_CACHE_HOME=str(cls.base / "cache"))

    def run_app(self, source, view, checks, error=None):
        work = Path(tempfile.mkdtemp(dir=self.base))
        (work / "Root.swift").write_text(source)
        (work / "check.json").write_text(json.dumps(checks))
        result = subprocess.run(
            [ROOT / "vphone", "swift", "Root.swift", "--view", view, "--checks", "check.json", "--output", "out"],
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

    def compare_frames(self, case):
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
                # Text widths are close, not exact.
                wide = 1.5 if "title" in node else 0.7
                for value, other, allowed in zip(node["rect"], frame, (wide, 0.7, wide, 0.7)):
                    self.assertAlmostEqual(value, other, delta=allowed, msg=f"{command} {label}: {node['rect']}, Apple {frame}")

    def test_effects_move_hide_and_scale_as_on_apple(self):
        self.compare_frames("EffectFrames")

    def test_safe_area_forms_match_apple(self):
        self.compare_frames("SafeAreaForms")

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

    def test_colors_named_by_apps_and_older_screens_keep_working(self):
        (tree,) = self.exercise("""
            VStack {
                Text("a").foregroundStyle(count == 0 ? .red : .blue)
                Text("b").foregroundStyle(.secondary)
                Text("c").foregroundStyle(Color.primary).background(.yellow, in: RoundedRectangle(cornerRadius: 4))
            }
        """, [["expect", "a"]])
        self.assertNotIn("ordered", tree[0])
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
        ):
            with self.subTest(change=change), self.assertRaises(ValueError):
                list(layout.checked([{**good, **change}]))


if __name__ == "__main__":
    unittest.main()
