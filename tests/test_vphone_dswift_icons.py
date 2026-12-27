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
        for name in ("applelogo", "no.such.symbol", "", ".fill", "OK", "<b>&"):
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

    def test_variant_and_scale(self):
        self.assertEqual(icons.varied("star", "circle.fill"), "star.circle.fill")
        self.assertEqual(icons.varied("star.fill", "circle"), "star.circle.fill")
        self.assertEqual(icons.varied("star.fill", "fill"), "star.fill")
        self.assertEqual(layout.joined("fill", "circle"), "circle.fill")
        self.assertEqual(layout.joined("none", "circle"), "none")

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
            self.assertEqual(report["symbols_without_icon"], ["no.such.symbol"])
            tree = json.dumps(json.loads((work / "out/swift-host/0001/trace.json").read_text())["frames"][0]["tree"])
            self.assertEqual(set(re.findall(r'"symbolVariant": "([^"]*)"', tree)), {"circle", "none", "fill"})
            self.assertIn('"symbolScale": "large"', tree)
            self.assertIn('"symbolScale": "small"', tree)
            self.assertIn('"symbolMode": "hierarchical"', tree)


if __name__ == "__main__":
    unittest.main()
