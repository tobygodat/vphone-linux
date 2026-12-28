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
from render import leaves, render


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
                    if style == "navigationLink" and around == "VStack": continue
                    text = source(style, around) + ("}" if "Form" in around else "")
                    closed = style in ("menu", "navigationLink")
                    steps = [["tap", "Look"]] * closed + [["tap", "Dark"], ["expect", "Uses Dark"]] + [["value", "Look", "Dark"]] * closed
                    _, trees = self.exercise(text, steps)
                    open_tree = json.dumps(trees[1] if closed else trees[0])
                    self.assertEqual("moon" in open_tree, style != "segmented")
                    if closed: self.assertIn("moon", json.dumps(trees[2]))

    def test_options_can_be_images_and_stacks(self):
        """Names, places and choices are those of LabelPicks."""
        _, trees = self.exercise("""
            struct Root: View {
                @State private var page = 0
                @State private var theme = 1
                var body: some View {
                    if page == 0 {
                        VStack(spacing: 24) {
                            Picker(selection: $theme) { labels } label: { Label("Theme", systemImage: "paintpalette") }.pickerStyle(.menu)
                            Picker("Rows", selection: $theme) { rows }.pickerStyle(.menu)
                            Picker("Images", selection: $theme) { images }.pickerStyle(.menu)
                            Picker("Row segments", selection: $theme) { rows }.pickerStyle(.segmented)
                            Button("Next") { page = 1 }
                        }
                    } else if page == 2 {
                        Picker("Wheel", selection: $theme) { rows }.pickerStyle(.wheel)
                    } else {
                        Form {
                            Picker("Rows", selection: $theme) { rows }
                            Picker("Images", selection: $theme) { images }
                            Picker("Inline rows", selection: $theme) { rows }.pickerStyle(.inline)
                            Button("Turn") { page = 2 }
                        }
                    }
                }
                @ViewBuilder private var labels: some View {
                    Label("Sunny", systemImage: "sun.max").tag(1)
                    Label("Cloudy", systemImage: "cloud").tag(2)
                }
                @ViewBuilder private var rows: some View {
                    HStack { Image(systemName: "sun.max"); Text("Bright") }.tag(1)
                    HStack { Circle().fill(.red).frame(width: 12, height: 12); Text("Red dot") }.tag(2)
                    VStack(alignment: .leading) { Text("Upper"); Text("Lower") }.tag(3)
                }
                @ViewBuilder private var images: some View { Image(systemName: "sun.max").tag(1); Image(systemName: "cloud").tag(2) }
            }
        """, [["value", "sun.max", "selected"], ["tap", "Rows"], ["absent", "Lower"], ["tap", "Upper"], ["value", "Rows", "Upper"], ["value", "Upper", "selected"],
              ["tap", "Lower"], ["tap", "Images"], ["tap", "cloud"], ["value", "Rows", "Red dot"], ["value", "Theme", "Cloudy"], ["tap", "Next"],
              ["value", "Red dot", "selected"], ["tap", "Upper, Lower"], ["value", "Rows", "Upper"], ["tap", "Turn"], ["value", "Upper, Lower", "selected"], ["tap", "Bright"], ["value", "Bright", "selected"]])
        first = self.places(trees[0])
        for title, width in (("Theme", 115), ("Rows", 114), ("Images", 68)):
            self.assertAlmostEqual(first[title][2], width, delta=1)
            self.assertAlmostEqual(first[title][3], 34.33, delta=0.1)
        for index, title in enumerate(("sun.max", "Bright", "Red dot", "Upper", "Lower")):
            self.assertAlmostEqual(first[title][0], 80.4 * index, places=2)
        form = self.places(trees[12])
        self.assertEqual([round(form[title][3]) for title in ("Bright", "Red dot", "Upper, Lower")], [52, 52, 73])
        for tree in trees.values():
            self.named(tree)

if __name__ == "__main__":
    unittest.main()
