"""Check the icons that stand in for system symbols: their names, parts, frames, and what a pack takes along."""

import importlib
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
with patch.object(sys, "path", [str(ROOT / "swift-host"), *sys.path]):
    icons = importlib.import_module("icons")
    text = importlib.import_module("text")
    layout = importlib.import_module("layout")


def screen(name, **env):
    return ET.fromstring(layout.draw([{"kind": "text", "title": name, "isSymbol": True, "ordered": True, **env}]))


def drawn(svg):
    return svg.find("{*}g[@stroke-linecap]")


def looks(svg):
    return [(g.get("fill"), g.get("opacity")) for g in drawn(svg).iter() if g.get("fill", "").startswith("#")
            and g.get("stroke") == g.get("fill") and g.get("fill") != "#000"]


class Icons(unittest.TestCase):
    def test_every_name_has_its_icon(self):
        for name in icons.data()["names"]:
            for form in (name, f"{name}.fill"):
                with self.subTest(name=form):
                    self.assertTrue(icons.build(form))

    def test_forms_of_a_name(self):
        for name in ("star.circle", "star.circle.fill", "star.slash", "bell.badge", "person.badge.plus", "7.circle.fill", "12.square"):
            with self.subTest(name=name):
                self.assertTrue(icons.has(name))
        self.assertNotEqual(icons.build("star"), icons.build("star.fill"))

    def test_a_name_without_an_icon_keeps_its_box(self):
        for name in ("applelogo", "nothing.like.it", "", ".fill", "OK", "<b>&"):
            with self.subTest(name=name):
                svg = screen(name)
                self.assertIsNone(drawn(svg))
                self.assertIsNotNone(svg.find(".//{*}rect[@data-symbol]"))

    def test_the_name_stays_in_the_drawing(self):
        svg = screen("star.fill")
        self.assertIsNone(svg.find(".//{*}rect[@data-symbol]"))
        self.assertEqual([(t.text, t.get("fill")) for t in svg.findall(".//{*}text")], [("star.fill", "none")])

    def test_modes(self):
        self.assertEqual(len(set(looks(screen("cloud.sun", foreground="red")))), 1)
        self.assertEqual(len(set(looks(screen("cloud.sun", symbolMode="hierarchical")))), 2)
        self.assertEqual(len({fill for fill, _ in looks(screen("cloud.sun.fill", symbolMode="multicolor"))}), 2)

    def test_the_sun_and_the_moon_are_right_of_the_cloud(self):
        for name in ("cloud.sun", "cloud.sun.fill", "cloud.sun.rain", "cloud.moon", "cloud.moon.fill"):
            with self.subTest(name=name):
                self.assertEqual({mark for part in icons.build(name) for _, _, *marks in part.shapes for mark in marks or [None]}, {"x"})

    def test_arrow_shapes_are_wide_arrows(self):
        for way in ("backward", "forward", "left", "right", "up", "down", "turn.up.backward", "turn.up.forward", "turn.up.left", "turn.up.right"):
            with self.subTest(way=way):
                outline = [path for part in icons.build(f"arrowshape.{way}") for _, path, *_ in part.shapes]
                self.assertTrue(outline)
                self.assertTrue(all(path.upper().endswith("Z") for path in outline), outline)
        for back, on in (("backward", "forward"), ("left", "right")):
            for end in ("", ".fill"):
                with self.subTest(back=back, end=end):
                    marks = [{mark for part in icons.build(f"arrowshape.turn.up.{way}{end}") for _, _, *marks in part.shapes for mark in marks}
                             for way in (back, on)]
                    self.assertEqual(marks, [{"x"}, set()])

    def test_variant_and_scale(self):
        # Recorded in SymbolScales: a variant counts only if there is a symbol with that name.
        for name, variant, result in (
            ("plus", "circle.fill", "plus.circle.fill"), ("plus", "fill", "plus"), ("plus", "slash", "plus"),
            ("star", "fill.circle", "star.circle.fill"), ("star.fill", "circle", "star.fill"), ("star.fill", "slash", "star.fill"),
            ("heart", "slash", "heart.slash"), ("list.bullet", "circle", "list.bullet.circle"), ("star", "none", "star"),
        ):
            with self.subTest(name=name, variant=variant):
                self.assertEqual(icons.varied(name, variant), result)
        self.assertEqual(layout.joined("fill", "circle"), "circle.fill")
        self.assertEqual(layout.joined("none", "circle"), "none")

    def test_frames_are_those_of_ios(self):
        # From SymbolSizes and SymbolScales, on an iPhone 17 Pro with iOS 27.2.
        for name, size, weight, env, resizable, wide, high in (
            ("star.fill", 17, 400, {}, False, 22, 20.67), ("ellipsis", 17, 400, {}, False, 18.33, 6), ("chevron.right", 12, 400, {}, False, 9, 12.33),
            ("star.fill", 28, 400, {}, False, 36.33, 34), ("star.fill", 17, 700, {}, False, 23, 21.33), ("heart", 17, 300, {}, False, 20.33, 17.67),
            ("plus", 17, 400, {"symbolScale": "small"}, False, 14.33, 13), ("circle", 17, 400, {"symbolScale": "large"}, False, 25.67, 25.67),
            ("plus", 17, 400, {"symbolVariant": "circle"}, False, 19.67, 19.67), ("star.fill", 17, 400, {}, True, 18.67, 18),
            ("xmark.bubble", 17, 400, {}, False, 0, 0),
        ):
            with self.subTest(name=name, size=size, weight=weight, env=env):
                width, height = icons.size({"title": name}, env, text.Font(size, weight), resizable)
                self.assertAlmostEqual(width, wide, delta=0.7)
                self.assertAlmostEqual(height, high, delta=0.7)

    def test_baselines_are_those_of_ios(self):
        # The top of each image below that of the title, from SymbolRows.
        symbols = [("star.fill", 10.72), ("circle", 12.05), ("chevron.down", 16.72), ("ellipsis", 19.05)]
        row = {"kind": "row", "ordered": True, "alignment": ["center", "firstTextBaseline"], "children": [
            *({"kind": "text", "title": name, "isSymbol": True} for name, _ in symbols), {"kind": "text", "title": "Baseline", "font": "title"}]}
        places = {node["title"]: node["rect"] for node in layout.positions([row])}
        for name, below in symbols:
            with self.subTest(name=name):
                self.assertAlmostEqual(places[name][1] - places["Baseline"][1], below, delta=1)

    def test_a_name_that_ios_lacks_draws_nothing(self):
        svg = screen("xmark.bubble")
        self.assertIsNone(drawn(svg))
        self.assertIsNone(svg.find(".//{*}rect[@data-symbol]"))
        self.assertEqual(svg.find(".//{*}text[@data-missing]").text, "xmark.bubble")

    def test_weight_changes_the_line(self):
        def line(weight):
            svg = screen("plus", fontSize=20, fontWeight=weight)
            return float(drawn(svg).find(".//{*}g[@stroke-width]").get("stroke-width"))

        self.assertLess(line(100), line(400))
        self.assertLess(line(400), line(900))

    def test_a_pack_takes_only_the_icons_it_can_need(self):
        source = 'Image(systemName: on ? "star.fill" : "bell") ; Label("Trash", systemImage: "trash").symbolVariant(.slash)'
        few = json.loads(icons.subset([source]))
        self.assertTrue({"star", "bell", "trash"} <= set(few["names"]))
        self.assertLess(len(few["icons"]), 10)
        self.assertIsNone(icons.subset(['Text("Hello, world")']))
        wanted = {name: icons.build(name) for name in ("star.fill", "star.circle.fill", "bell", "bell.slash", "trash")}
        with patch.object(icons, "data", lambda: few):
            icons.build.cache_clear()
            self.assertEqual({name: icons.build(name) for name in wanted}, wanted)
        icons.build.cache_clear()

    def test_a_name_put_together_when_the_app_runs(self):
        few = json.loads(icons.subset([r'Image(systemName: "\(index + 1).circle.fill")']))
        with patch.object(icons, "data", lambda: few):
            icons.build.cache_clear()
            self.assertTrue(all(icons.has(f"{n}.circle.fill") for n in range(10)))
        icons.build.cache_clear()


@unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
class SwiftIcons(unittest.TestCase):
    def test_modifiers_and_the_report(self):
        with tempfile.TemporaryDirectory() as folder:
            work = Path(folder)
            (work / "Root.swift").write_text("""import SwiftUI
struct Root: View {
    @State private var on = false
    var body: some View {
        VStack {
            HStack {
                Image(systemName: "star").symbolVariant(.none)
                Image(systemName: "heart").symbolVariant(.fill)
            }.symbolVariant(.circle).imageScale(.large)
            Image(systemName: "cloud.sun").symbolRenderingMode(.hierarchical).imageScale(.small)
            Image(systemName: "applelogo")
            Image(systemName: "no.such.symbol")
            Button { on.toggle() } label: { Image(systemName: on ? "bell.fill" : "bell") }
        }
    }
}
""")
            steps = [["expect", "star"], ["expect", "cloud.sun"], ["tap", "bell"], ["expect", "bell.fill"], ["absent", "bell"]]
            (work / "check.json").write_text(json.dumps({"check": steps}))
            proc = subprocess.run([ROOT / "vphone", "swift", "Root.swift", "--view", "Root", "--checks", "check.json", "--output", "out"],
                                  cwd=work, env=dict(os.environ, XDG_CACHE_HOME=str(work / "cache")), capture_output=True, text=True, timeout=120)
            self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
            report = json.loads((work / "out/swift-host/report.json").read_text())
            self.assertEqual(report["symbols_without_icon"], ["applelogo"])
            self.assertEqual(report["symbols_missing_on_ios"], ["no.such.symbol"])
            tree = json.dumps(json.loads((work / "out/swift-host/0001/trace.json").read_text())["frames"][0]["tree"])
            self.assertEqual(set(re.findall(r'"symbolVariant": "([^"]*)"', tree)), {"circle", "none", "fill"})
            self.assertIn('"symbolScale": "large"', tree)
            self.assertIn('"symbolScale": "small"', tree)
            self.assertIn('"symbolMode": "hierarchical"', tree)

    def trees(self, source, steps):
        with tempfile.TemporaryDirectory() as folder:
            work = Path(folder)
            (work / "Root.swift").write_text("import SwiftUI\n" + source)
            (work / "check.json").write_text(json.dumps({"check": steps}))
            proc = subprocess.run([ROOT / "vphone", "swift", "Root.swift", "--view", "Root", "--checks", "check.json", "--output", "out"],
                                  cwd=work, env=dict(os.environ, XDG_CACHE_HOME=str(work / "cache")), capture_output=True, text=True, timeout=120)
            self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
            return [frame["tree"] for frame in json.loads((work / "out/swift-host/0001/trace.json").read_text())["frames"]]

    def test_effects_leave_a_symbol_at_rest(self):
        plain, moving = (self.trees(f"""
struct Root: View {{
    @State private var count = 0
    var body: some View {{
        VStack {{
            Image(systemName: "bell"){'.symbolEffect(.bounce.up.byLayer, options: .repeating.speed(0.5), value: count)' if effects else ''}
            Image(systemName: count > 0 ? "pause" : "play"){'.contentTransition(.symbolEffect(.replace.downUp))' if effects else ''}
            Image(systemName: "wifi"){'.symbolEffect(.variableColor.iterative, isActive: count > 0)' if effects else ''}
            Image(systemName: "sun.max"){'.symbolEffect(.breathe).symbolEffectsRemoved().transition(.symbolEffect(.appear))' if effects else ''}
            Button("Next") {{ count += 1 }}
        }}
    }}
}}
""", [["expect", "play"], ["tap", "Next"], ["expect", "pause"]]) for effects in (False, True))
        self.assertEqual(moving, plain)

    def test_a_symbol_that_an_effect_hides_keeps_its_place(self):
        trees = self.trees("""
struct Root: View {
    @State private var gone = false
    var body: some View {
        VStack { Image(systemName: "bell").symbolEffect(.disappear, isActive: gone); Button("Hide") { gone = true } }
    }
}
""", [["expect", "bell"], ["tap", "Hide"], ["absent", "bell"], ["expect", "Hide"]])
        before, after = ([item["rect"] for item in layout.positions(tree)] for tree in (trees[0], trees[-1]))
        self.assertEqual(len(before), 2)
        self.assertEqual(before[-1:], after)


if __name__ == "__main__":
    unittest.main()
