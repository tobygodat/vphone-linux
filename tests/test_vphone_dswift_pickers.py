"""Closed pickers, which open a menu, and the older calls of `TextField`."""

import json
import os
import re
import subprocess
import sys
import tempfile
import unittest
import xml.etree.ElementTree as xml
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "swift-host"))

import layout
from render import leaves


class Pickers(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory(prefix="vphone-pickers-")
        cls.addClassCleanup(temp.cleanup)
        cls.base = Path(temp.name)
        cls.env = {**os.environ, "VPHONE_DATA_DIR": str(cls.base / "data")}

    def exercise(self, source, steps, status=0):
        work = Path(tempfile.mkdtemp(dir=self.base))
        (work / "Main.swift").write_text("import SwiftUI\n" + source)
        (work / "check.json").write_text(json.dumps({"check": steps}))
        result = subprocess.run(
            [ROOT / "vphone", "swift", "Main.swift", "--view", "Root", "--checks", "check.json", "--output", "out"],
            cwd=work, env=self.env, capture_output=True, text=True, timeout=180,
        )
        self.assertEqual(result.returncode, status, result.stdout + result.stderr)
        trace = json.loads((work / "out/swift-host/0001/trace.json").read_text())
        for picture in (work / "out/swift-host/0001").glob("*.svg"):
            xml.parse(picture)
        return trace.get("failure"), {frame["step"]: frame["tree"] for frame in trace["frames"]}

    def named(self, tree):
        list(layout.checked(tree))
        for phone in (False, True):
            picture = render(tree, phone=phone)
            # The preview page pairs each element with one text that is not an aside.
            self.assertEqual(len(re.findall(r"<text(?! data-aside)", picture)), len([*leaves(tree)]))
        return {node["title"]: node for node, _ in leaves(tree)}

    def places(self, tree):
        return {item.get("title") or item.get("label"): item["rect"] for item in layout.positions(tree)}

    def test_outside_a_form_a_menu_picker_shows_only_its_value(self):
        _, trees = self.exercise("""
            struct Root: View {
                @State private var size = 1
                var body: some View {
                    VStack {
                        HStack { Text("Pick"); Picker("Size", selection: $size) { Text("Small").tag(1); Text("Large").tag(2) }; Text("next") }
                        Text("Size \\(size)")
                    }.pickerStyle(MenuPickerStyle())
                }
            }
        """, [["tap", "Size"], ["tap", "Large"], ["expect", "Size 2"], ["value", "Size", "Large"]])
        button = next(n for n in layout.positions(trees[0]) if n["kind"] == "button")
        self.assertEqual((button["title"], button["value"]), ("Size", "Small"))
        self.assertAlmostEqual(button["rect"][2], 82, delta=1)
        self.assertAlmostEqual(button["rect"][3], 34.33, delta=0.1)

    def test_a_picker_in_a_form_opens_its_options_over_the_screen(self):
        _, trees = self.exercise("""
            struct Root: View {
                @State private var choice = 1
                var body: some View {
                    NavigationStack {
                        Form {
                            Picker("Size", selection: $choice) { Text("One").tag(1); Text("Two").tag(2) }
                            Text("Below")
                        }
                    }
                }
            }
        """, [["tap", "Size"], ["value", "One", "selected"], ["tap", "vphone.dismiss"], ["value", "Size", "One"],
              ["tap", "Size"], ["tap", "Two"], ["value", "Size", "Two"], ["absent", "One"]])
        self.assertEqual([node["presentation"] for node in trees[1] if "presentation" in node], ["menu"])
        self.assertEqual(self.places(trees[0])["Below"], self.places(trees[6])["Below"])

    def test_older_fields_take_actions_that_never_run(self):
        self.exercise("""
            struct Root: View {
                @State private var city = ""
                var body: some View {
                    VStack {
                        TextField("City", text: $city) { city = "wrong" }
                        TextField("Both", text: $city, onEditingChanged: { _ in city = "wrong" }, onCommit: { city = "wrong" })
                        TextField("Edits", text: $city, onEditingChanged: { _ in city = "wrong" })
                    }
                }
            }
        """, [["enter", "City", "Oslo"], ["value", "Both", "Oslo"], ["value", "Edits", "Oslo"]])

    def test_options_can_be_labels(self):
        def source(style, around):
            return """
                enum Look: String, CaseIterable { case light = "Light", dark = "Dark" }
                struct Root: View {
                    @State private var look = Look.light
                    var body: some View {
                        AROUND {
                            Picker("Look", selection: $look) {
                                ForEach(Look.allCases, id: \\.self) { Label($0.rawValue, systemImage: $0 == .dark ? "moon" : "sun.max").tag($0) }
                            }.pickerStyle(.STYLE)
                            Text("Uses \\(look.rawValue)")
                        }
                    }
                }
            """.replace("AROUND", around).replace("STYLE", style)

        for style in ("segmented", "inline", "wheel", "menu", "navigationLink"):
            for around in ("VStack", "NavigationStack { Form"):
                with self.subTest(style=style, around=around):
                    text = source(style, around) + ("}" if "Form" in around else "")
                    closed = style in ("menu", "navigationLink")
                    if closed and style == "navigationLink" and around == "VStack": continue
                    steps = [["tap", "Look"]] * closed + [["tap", "Dark"], ["expect", "Uses Dark"]] + [["value", "Look", "Dark"]] * closed
                    _, trees = self.exercise(text, steps)
                    open_tree = json.dumps(trees[1] if closed else trees[0])
                    self.assertEqual("moon" in open_tree, style != "segmented")
                    if closed: self.assertNotIn("moon", json.dumps(trees[len(steps)]))

if __name__ == "__main__":
    unittest.main()
