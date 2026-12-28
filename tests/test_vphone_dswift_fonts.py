"""Draw text in the font files that an app ships."""

import json
import plistlib
import re
import subprocess
import sys
import tempfile
import unittest
import xml.etree.ElementTree as ET
from pathlib import Path
from unittest.mock import patch

from test_vphone_dswift_resources import HAS_SWIFT, ROOT, Case

FONTS = ROOT / "tests/fixtures/fonts"
REGULAR, BOLD = (FONTS / f"Boxes-{style}.ttf" for style in ("Regular", "Bold"))
with patch.object(sys, "path", [str(ROOT / "swift-host"), *sys.path]):
    import appfont
    import layout
    import render
    import resources
    import text
    import typeset
BODY = """
Text("ab AV").font(.custom("Boxes-Regular", size: 20))
Text("ab AV").font(.custom("Boxes-Regular", size: 20)).bold()
Text("ab AV").font(.custom("Missing", size: 20))
"""


def compiled(work, names=None, source='Text("a").font(.custom("Boxes", size: 9))'):
    """The folder of fonts that a build makes from the two test fonts."""
    out, code = Path(tempfile.mkdtemp(dir=work)) / "out", work / "Code.swift"
    code.write_text(source)
    report = resources.compile_resources(resources.collect([REGULAR, BOLD]), out, fonts=names, sources=[code])
    return out / "bundle/vphone-assets", report


class Faces(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.work = Path(temp.name)

    def test_reads_names_widths_and_kerning(self):
        face = appfont.Face(REGULAR.read_bytes())
        self.assertEqual((face.name, face.full, face.family, face.weight, face.italic),
                         ("Boxes-Regular", "Boxes Regular", "Boxes", 400, False))
        self.assertEqual([face.advance(char) for char in "a A\u4e00"], [0.5, 0.3, 0.7, None])
        self.assertEqual([face.kern(*pair) for pair in ("AV", "VA", "bd", "db")], [-0.2, 0, -0.1, 0])

    def test_damaged_files_are_refused_or_read_safely(self):
        data = REGULAR.read_bytes()
        for damaged in (b"", b"not a font", data[:40], data[:300], b"wOF2" + data[4:]):
            with self.subTest(size=len(damaged)), self.assertRaises(ValueError):
                appfont.Face(damaged)
        for place in range(12, len(data), 7):
            try:
                face = appfont.Face(data[:place] + b"\xff\xff" + data[place + 2:])
            except ValueError:
                continue
            face.advance("a")
            face.kern("A", "V")

    def test_finds_a_font_as_ios_does(self):
        folder, _ = compiled(self.work)
        fonts = appfont.Typefaces(folder)
        for name, weight, italic, found in (
            ("Boxes-Regular", 400, False, "Regular"), ("Boxes Regular", 400, False, "Regular"), ("boxes-regular", 400, False, "Regular"),
            ("Boxes", 400, False, "Regular"), ("Boxes-Bold", 400, False, "Bold"), ("Boxes-Regular", 700, False, "Bold"),
            ("Boxes", 700, False, "Bold"), ("Boxes-Regular", 400, True, "Regular"),
        ):
            with self.subTest(name=name, weight=weight, italic=italic):
                self.assertEqual(fonts.find(name, weight, italic).name, f"Boxes-{found}")
        self.assertIsNone(fonts.find("Missing", 400, False))
        self.assertIsNone(appfont.Typefaces(self.work / "nowhere").find("Boxes", 400, False))

    def test_text_caches_keep_one_copy_of_a_fonts_bytes(self):
        first, _ = compiled(self.work)
        second, _ = compiled(self.work, ["Boxes-Bold.ttf"])
        a = render.app_fonts(first).find("Boxes", 400, False)
        self.assertIs(render.app_fonts(first).find("Boxes", 400, False), a)
        self.assertEqual(render.app_fonts(second).find("Boxes", 400, False).weight, 700)

    def test_only_listed_fonts_of_apps_that_name_one(self):
        folder, _ = compiled(self.work, ["Boxes-Bold.ttf"])
        self.assertEqual(list(json.loads((folder / appfont.LIST).read_text())), ["Boxes-Bold"])
        for names, source in (([], 'Font.custom("Boxes", size: 9)'), (None, 'Text("a")')):
            self.assertFalse(compiled(self.work, names, source)[0].exists())

    def test_a_table_cannot_extend_past_the_file(self):
        data = bytearray(REGULAR.read_bytes())
        index = data.index(b"hmtx")
        data[index + 12 : index + 16] = b"\xff" * 4
        with self.assertRaises(ValueError):
            appfont.Face(bytes(data))

    def test_a_font_without_a_line_height_is_refused_before_layout(self):
        data = REGULAR.read_bytes()
        start = appfont.Face(data).table(b"hhea") + 4
        with self.assertRaises(ValueError):
            appfont.Face(data[:start] + bytes(6) + data[start + 6:])

    def test_sizes_match_recorded_rules(self):
        """The rules that swiftui-reference recorded in CustomFonts: the font's own line height, and spacing only between lines."""
        folder, _ = compiled(self.work)
        face = appfont.Typefaces(folder).find("Boxes", 400, False)
        font = text.Font(17, face=face)
        self.assertAlmostEqual(text.width("AV", font), 1.2 * 17)
        self.assertGreater(text.width("a\u4e00", font), 0.5 * 17 + 10)
        for env, height in (({}, 76.6667), ({"lineSpacing": 6}, 88.6667)):
            size = typeset.Setting([typeset.Run("a\na\na", env, font)], env).size(None, None)
            self.assertAlmostEqual(size[1], height, 3)
        self.assertAlmostEqual(text.ascent(font), 1.1 * 17)

    def test_column_gaps_above_and_below_app_text(self):
        folder, _ = compiled(self.work)
        body = {"kind": "text", "title": "Body", "font": "body"}
        custom = {"kind": "text", "title": "ab", "font": "body", "fontSize": 24, "fontName": "Boxes"}
        tree = [{"kind": "column", "ordered": True, "children": [custom, body, custom, custom]}]
        boxes = [n["rect"] for n in layout.positions(tree, appfont.Typefaces(folder))]
        self.assertEqual([round(b[1] - a[1] - a[3]) for a, b in zip(boxes, boxes[1:])], [2, 0, 0])

    def test_font_gaps_beside_a_box(self):
        """FontGaps: column spacing beside Lato and Instrument Serif."""
        folder, _ = compiled(self.work)
        fonts = appfont.Typefaces(folder)
        face = fonts.find("Boxes", 400, False)
        canvas = layout.Canvas(True, typefaces=fonts)
        box = layout.View()
        lato, serif = (0.987, 0.213, 0.7165), (0.99, 0.31, 0.72)
        for measures, size, above, below in ((lato, 17, 5.95, 10.55), (lato, 24, 8.11, 14.60), (serif, 17, 7.60, 12.19), (serif, 24, 10.77, 17.25)):
            face.ascent, face.descent, face.cap = measures
            env = {"fontName": "Boxes", "fontSize": size}
            label = layout.Label({"kind": "text", "title": "Word"}, env, canvas)
            top, bottom = layout.Stack(1, [box, label, box], None, 0.5).gaps
            self.assertAlmostEqual(top, above, delta=0.01)
            self.assertAlmostEqual(bottom, below, delta=0.01)

    def test_gap_from_app_font_to_a_text_style_or_fixed_size(self):
        """FontGaps: the lower text sets the gap, even when the upper text uses an app font."""
        folder, _ = compiled(self.work)
        canvas = layout.Canvas(True, typefaces=appfont.Typefaces(folder))
        word = {"kind": "text", "title": "Word"}
        custom = layout.Label(word, {"fontName": "Boxes", "fontSize": 24}, canvas)
        for env, expected in (({"font": "title"}, 2 / 3), ({"font": "caption"}, 2), ({"font": "title3", "fontSize": 17}, 0)):
            label = layout.Label(word, env, canvas)
            self.assertEqual(layout.Stack(1, [custom, label, custom], None, 0.5).gaps, [expected, 0])

    def test_drawing_never_thickens_or_slants_a_file(self):
        folder, _ = compiled(self.work, ["Boxes-Regular.ttf"])
        node = {"kind": "text", "title": "ab", "ordered": True, "font": "body", "fontSize": 20, "fontWeight": 700, "italic": True,
                "fontName": "Boxes"}
        svg = layout.draw([node], phone=True, typefaces=appfont.Typefaces(folder))
        drawn = ET.fromstring(svg).find("{*}text")
        self.assertEqual((drawn.get("font-weight"), drawn.get("font-style")), ("400", None))
        self.assertIn(f'"{drawn.get("font-family").split(",")[0]}"', svg)
        self.assertEqual(ET.fromstring(layout.draw([node], phone=True)).find("{*}text").get("font-weight"), "700")


@unittest.skipUnless(HAS_SWIFT, "needs Swift on PATH")
class AppFonts(Case):
    def test_pack_uses_its_own_fonts_and_still_falls_back_without_resources(self):
        for own in (False, True):
            with self.subTest(own=own):
                work = self.work / str(own)
                work.mkdir()
                (work / "Root.swift").write_text("import SwiftUI\nstruct Root: View {var body: some View {VStack {\n" + BODY + "\n}}}")
                (work / "check.json").write_text('{"draw": [["expect", "ab AV"]]}')
                args = ["--resources", REGULAR] if own else []
                self.swift("Root.swift", "--view", "Root", *args, "--pack", "app.tar.xz", checks="check.json", cwd=work)
                subprocess.run(["tar", "xf", "app.tar.xz"], cwd=work, check=True)
                pack = work / "vphone-check"
                self.assertEqual((pack / "swift-host/appfont.py").exists(), own)
                subprocess.run([pack / "run", "--repeat", "3", "--output", "out"], cwd=work, check=True, capture_output=True)
                run = work / "out/swift-host"
                for i in range(1, 4):
                    svg = (run / f"{i:04}/000.svg").read_text()
                    self.assertEqual("@font-face" in svg, own)
                subprocess.run([pack / "replay", run.parent], cwd=work, check=True, capture_output=True)
                self.assertEqual("data:font/ttf;base64," in (work / "out/replay.html").read_text(), own)

    def test_a_run_its_drawing_and_its_replay(self):
        files = self.work / "files"
        files.mkdir()
        for path in (REGULAR, BOLD):
            (files / path.name).write_bytes(path.read_bytes())
        summary = self.view(BODY, [["expect", "ab AV"]], files="files")
        output = Path(summary["output"])
        texts = [node for node in self.nodes(self.trace(summary)["frames"][0]["tree"]) if node["kind"] == "text"]
        self.assertEqual([node["fontName"] for node in texts], ["Boxes-Regular", "Boxes-Regular", "Missing"])
        svg = (output / "0001/000.svg").read_text()
        links = re.findall(r'url\("\.\./(assets/[^"]+)"\)', svg)
        self.assertEqual({(output / link).read_bytes() for link in links}, {REGULAR.read_bytes(), BOLD.read_bytes()})
        page = self.work / "replay.html"
        subprocess.run([ROOT / "swift-host/replay", output, "--output", page], check=True, capture_output=True)
        data = json.loads(re.search(r'type="application/json"[^>]*>(.*?)</script>', page.read_text(), re.S)[1])
        self.assertEqual(set(data["assets"]), {Path(link).name for link in links})
        self.assertTrue(all(value.startswith("data:font/ttf;base64,") for value in data["assets"].values()))

    def test_a_replay_brings_the_serif_font_only_for_serif_text(self):
        for design, brought in (("serif", {"font", "serif"}), ("monospaced", {"font"})):
            with self.subTest(design):
                summary = self.view(f'Text("Menu").fontDesign(.{design})', [["expect", "Menu"]])
                page = self.work / f"{design}.html"
                subprocess.run([ROOT / "swift-host/replay", summary["output"], "--output", page], check=True, capture_output=True)
                data = json.loads(re.search(r'type="application/json"[^>]*>(.*?)</script>', page.read_text(), re.S)[1])
                self.assertEqual({"font", "serif"} & data.keys(), brought)

    def test_a_project_uses_the_fonts_its_info_plist_lists(self):
        folder = self.root / "Bird Log"
        project = self.root / "Bird Log.xcodeproj/project.pbxproj"
        for path in (REGULAR, BOLD):
            (folder / path.name).write_bytes(path.read_bytes())
        plist = self.root / "Info.plist"
        plist.write_bytes(plistlib.dumps({"UIAppFonts": [BOLD.name]}))
        project.write_text(project.read_text().replace("buildSettings = {", "buildSettings = {INFOPLIST_FILE = Info.plist; "))
        code = folder / "BirdLog.swift"
        self.assertIn(".font(.title)", code.read_text())
        code.write_text(code.read_text().replace(".font(.title)", '.font(.custom("Boxes", size: 28))'))
        summary = self.swift("Bird Log.xcodeproj")
        self.assertEqual((summary["resources"]["files"], summary["resources"]["skipped"]), (4, []))
        drawn = list((Path(summary["output"]) / "assets").glob("*.ttf"))
        self.assertEqual([path.read_bytes() for path in drawn], [BOLD.read_bytes()])

    @staticmethod
    def nodes(tree):
        for node in tree:
            yield node
            yield from AppFonts.nodes(node.get("children", ()))


if __name__ == "__main__":
    unittest.main()
