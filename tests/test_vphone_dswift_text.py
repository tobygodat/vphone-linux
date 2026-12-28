"""Check measured text against sizes recorded on Apple's iOS, and the drawing against the measurements.

tests/fixtures/text.json has whole strings and paragraphs that were not used to fit the correction in swift-host/font/fitted.json.
"""

import json
import re
import subprocess
import sys
import unittest
import xml.etree.ElementTree as ET
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
HOST = ROOT / "swift-host"
APPLE = json.loads((ROOT / "tests/fixtures/text.json").read_text())
with patch.object(sys, "path", [str(HOST), *sys.path]):
    import layout
    import text
    from render import render

BODY = text.Font(17, style="body")


def near(ours, apple):
    return abs(ours - apple) <= 1 + 1e-9


class SwiftText(unittest.TestCase):
    def share(self, chosen):
        found = [near(text.up(text.width(string, text.Font(*font))), wide)
                 for font, strings in APPLE["strings"] if chosen(text.Font(*font)) for string, wide in strings]
        return sum(found) / len(found)

    def test_most_widths_are_within_a_point_of_apples(self):
        self.assertGreater(self.share(lambda font: font.design == "default" and font.size <= 22), 0.89)
        self.assertGreater(self.share(lambda font: font.design == "default" and font.size > 22), 0.69)
        self.assertGreater(self.share(lambda font: font.design == "rounded"), 0.7)
        self.assertGreater(self.share(lambda font: font.design == "serif"), 0.5)
        self.assertEqual(self.share(lambda font: font.design == "monospaced"), 1)

    def test_paragraphs_break_like_apples(self):
        widths = heights = 0
        for (size, weight, style), room, string, (wide, high) in APPLE["paragraphs"]:
            font = text.Font(size, weight, style=style)
            ours = text.size(text.lines(string, room, font), room, font)
            widths += near(ours[0], wide)
            heights += abs(ours[1] - high) < 0.02
        self.assertGreaterEqual(heights, 79, f"of {len(APPLE['paragraphs'])}")
        self.assertGreaterEqual(widths, 65)

    def test_windows_line_endings_draw_as_plain_ones(self):
        for steps in ({}, {"ordered": True, "textAlignment": "trailing"}):
            with self.subTest(steps=steps):
                drawn = [render([{"kind": "text", "title": f"Boil the water{end}{end}Add the rice{end}Stir", **steps}], phone=True)
                         for end in ("\r\n", "\n")]
                self.assertEqual(*drawn)

    def test_every_line_ending_starts_a_line(self):
        """The heights of the LineEndings recording."""
        for ending in ("\n", "\r", "\r\n", "\u2028", "\u2029"):
            for text, height in ((f"one{ending}two", 42.33), (f"one{ending}", 42.33), (f"one{ending}two{ending}{ending}three", 86.33)):
                with self.subTest(repr(text)):
                    tree = [{"kind": "text", "title": text, "ordered": True}]
                    svg = render(tree, phone=True)
                    self.assertEqual(svg, render([{**tree[0], "title": text.replace(ending, "\n")}], phone=True))
                    self.assertNotIn("\ufffd", svg)
                    self.assertAlmostEqual(layout.positions(tree)[0]["rect"][3], height, delta=0.02)

    def test_breaks(self):
        def broken(string, room):
            return [line.rstrip() for line in text.lines(string, room, BODY)]

        self.assertEqual(broken("One two\n\nthree", 300), ["One two", "", "three"])
        self.assertEqual(broken("", 300), [""])
        self.assertEqual(broken("the state-of-the-art e-mail", 145), ["the", "state-of-the-art e-", "mail"])
        self.assertEqual(broken("你好，世界", 60), ["你好，", "世界"])
        for string in ("word " * 40, "x" * 300, "字" * 100, "🎉👩‍👩‍👧🇫🇷" * 20, "e\u0301" * 90, "a\nb " * 9):
            for room in (0, 1, 50, 333):
                self.assertEqual("".join(text.lines(string, room, BODY)), string.replace("\n", ""))

    def test_an_ellipsis_ends_the_last_allowed_line(self):
        string = "Cut off after a couple of lines, because this frame has no room for a third one"
        lines = text.lines(string, 200, BODY, 2)
        self.assertEqual(len(lines), 2)
        self.assertTrue(lines[1].endswith("…"))
        self.assertLessEqual(text.width(lines[1], BODY), 200.1)
        self.assertEqual(text.lines("Fits", 200, BODY, 1), ("Fits",))
        self.assertEqual(text.lines("A\nB", 200, BODY, 1), ("A…",))

    def test_text_that_inter_lacks_still_takes_room(self):
        for string in ("早上好", "안녕하세요", "صباح الخير", "שלום", "नमस्ते", "สวัสดี", "🎉", "Ⓐ", "\U0001F9FF", "\U00012000"):
            wide = text.width(string, BODY)
            self.assertGreater(wide, 5, string)
            self.assertLess(wide, 27 * len(string), string)
        family = text.width("👩‍👩‍👧", BODY)
        self.assertEqual(family, text.width("🎉", BODY))
        self.assertEqual(family, text.width("🇫🇷", BODY))
        self.assertAlmostEqual(text.width("e\u0301", BODY), text.width("e", BODY))

    def test_any_size_and_weight_has_a_width(self):
        widths = [text.width("Hello", text.Font(size / 4)) for size in range(4, 400)]
        self.assertEqual(widths, sorted(widths))
        for weight in range(100, 901, 100):
            self.assertGreater(text.width("Hello", text.Font(17, weight)), 30)

    def test_rounded_text_uses_inter_where_the_system_has_no_rounded_font(self):
        for draw in (render, layout.draw):
            svg = ET.fromstring(draw([{"kind": "text", "title": "01:40", "fontDesign": "rounded"}], phone=True))
            families = [element.get("font-family") for element in svg.iter() if "ui-rounded" in element.get("font-family", "")]
            self.assertEqual(families, ["ui-rounded, Inter, sans-serif"])

    def test_serif_text_is_drawn_in_the_font_it_is_measured_with(self):
        for draw in (render, layout.draw):
            for italic, family in (({}, "'Source Serif 4', Liberation Serif, serif"), ({"italic": True}, "Liberation Serif, serif")):
                with self.subTest(draw.__module__, **italic):
                    svg = ET.fromstring(draw([{"kind": "text", "title": "Good evening", "fontDesign": "serif", **italic}], phone=True))
                    self.assertEqual([found.get("font-family") for found in svg.iter() if "Serif" in found.get("font-family", "")], [family])

    def test_lines_in_a_style_are_further_apart(self):
        self.assertAlmostEqual(text.height(4, BODY), 86.33, 2)
        self.assertAlmostEqual(text.height(2, text.Font(17)), 40.67, 2)

    def test_the_drawing_uses_the_measured_lines_and_font(self):
        string = "The ferry leaves the harbor at a quarter past seven"
        for draw in (render, layout.draw):
            svg = ET.fromstring(draw([{"kind": "text", "title": string}], phone=True))
            self.assertTrue(svg.get("font-family").startswith("Inter,"))
            spans = list(svg.iter("{http://www.w3.org/2000/svg}tspan"))
            self.assertGreaterEqual(len(spans), 1)
            for span in spans:
                self.assertAlmostEqual(float(span.get("textLength")), text.width(span.text, BODY), 2)

    def test_a_headline_is_semibold_and_breaks_like_apples(self):
        """The frames of the TextWraps recording, where bold text takes a line more."""
        found = 0
        for (size, weight, style), room, string, (_, high) in APPLE["paragraphs"]:
            if style != "headline":
                continue
            tree = [{"kind": "text", "title": string, "font": style, "ordered": True, "steps": [["frame", room, None, ["leading", "center"]]]}]
            with self.subTest(string):
                self.assertIn(f'font-weight="{weight}"', render(tree, phone=True))
                self.assertAlmostEqual(layout.positions(tree)[0]["rect"][3], high, delta=0.02)
            found += 1
        self.assertGreater(found, 5)

    def test_joined_emoji_and_spaces_of_any_width_are_drawn_as_written(self):
        for string in ("👩‍👩‍👧 Family", "❤️‍🔥", "20\u2009°C", "a\u2003b", "co\u00adoperate", "\u200eab\u200f"):
            for ordered in ({}, {"ordered": True}):
                with self.subTest(string, **ordered):
                    svg = ET.fromstring(render([{"kind": "text", "title": string, **ordered}], phone=True))
                    self.assertEqual("".join(svg.itertext()).strip(), string)
        self.assertIn("\ufffd", render([{"kind": "text", "title": "a\x07b", "ordered": True}], phone=True))

    def test_a_secure_field_draws_its_dots_as_large_and_far_apart_as_iphones_do(self):
        """The dots of the SecureDots recording: 7 points wide and 10 apart in body text, 14 and 20 at 34 points."""
        for size, wide, apart in ((17, 7, 10.2), (34, 14, 20.4)):
            with self.subTest(size):
                field = {"kind": "field", "ordered": True, "fieldForm": "secure", "title": "Code", "value": "abcd", "fontSize": size}
                svg = render([field], phone=True)
                dots = [list(map(float, found)) for found in re.findall(r'<circle cx="([^"]*)" cy="([^"]*)" r="([^"]*)"', svg)]
                self.assertEqual(len(dots), 4)
                self.assertNotIn("abcd", svg)
                for (x, _, radius), (after, *_) in zip(dots, dots[1:]):
                    self.assertAlmostEqual(after - x, apart, delta=0.1)
                    self.assertAlmostEqual(2 * radius, wide, delta=0.2)

    def test_a_long_secret_shows_only_the_dots_that_fit(self):
        field = {"kind": "field", "ordered": True, "fieldForm": "secure", "title": "Code", "value": "a" * 40, "steps": [["frame", 100, None, ["center", "center"]]]}
        self.assertEqual(render([field], phone=True).count("<circle"), 9)
        self.assertNotIn("<circle", render([{**field, "redacted": True}], phone=True))

    def test_text_that_the_serif_font_lacks(self):
        serif = text.Font(17, design="serif")
        for string in ("Привет", "Ελλάδα", "早上好", "A🎉"):
            self.assertGreater(text.width(string, serif), 15, string)

    def test_only_serif_text_reads_the_serif_font(self):
        program = ("import sys; sys.path.insert(0, sys.argv[1]); import text; opened = []; read = text.Path.read_text\n"
                   "text.Path.read_text = lambda path: opened.append(path.name) or read(path)\n"
                   "text.width('Hello', text.Font(34)); print(sorted(opened)); text.width('Hello', text.Font(17, design='serif')); print(opened[2:])")
        found = subprocess.run([sys.executable, "-B", "-c", program, HOST], capture_output=True, text=True, check=True).stdout
        self.assertEqual(found.splitlines(), ["['fitted.json', 'metrics.json']", "['serif.json']"])

    def test_the_fonts_have_their_licences(self):
        for name in ("OFL.txt", "OFL-SourceSerif.txt"):
            self.assertIn("SIL Open Font License, Version 1.1", (HOST / "font" / name).read_text())
        for page in ("preview.css", "grid.css"):
            faces = re.findall(r"@font-face \{[^}]*\}", (HOST / "recorder" / page).read_text())
            for name, face in zip(("Inter", "SourceSerif"), faces, strict=True):
                self.assertEqual((HOST / f"font/{name}.woff2").read_bytes()[:4], b"wOF2")
                self.assertIn(f"/{name}.woff2", face)


if __name__ == "__main__":
    unittest.main()
