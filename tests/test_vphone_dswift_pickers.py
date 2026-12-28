"""Pickers in each style. Expected places come from the FormControls and SmallForms recordings of Apple's simulator."""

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

    def test_styles_in_a_form(self):
        _, trees = self.exercise(r"""
            struct Root: View {
                @State private var choice = 1
                var body: some View {
                    NavigationStack {
                        Form {
                            Section("Pickers") {
                                Picker("Menu", selection: $choice) { choices }
                                Picker("Link", selection: $choice) { choices }.pickerStyle(.navigationLink)
                                Picker("Segments", selection: $choice) { choices }.pickerStyle(SegmentedPickerStyle())
                            }
                            Picker("Inline", selection: $choice) { choices }.pickerStyle(.inline)
                        }
                        .navigationTitle("Controls")
                    }
                }
                @ViewBuilder var choices: some View { Text("One").tag(1); Label("Two", systemImage: "gear").tag(2) }
            }
        """, [["value", "Menu", "One"], ["tap", "Link"], ["tap", "Two"], ["value", "Menu", "Two"], ["value", "Link", "Two"],
              ["tap", "Menu"], ["tap", "vphone.dismiss"], ["value", "Menu", "Two"]])
        found = [(n["kind"], n.get("label") or n["title"], n.get("value"), n["rect"]) for n in layout.positions(trees[0])]
        top = found[1][3][1] + 40.33
        for (kind, name, value, rect), expected in zip(found[2:], [
            ("button", "Menu, One", None, [36, 9, 330, 34.33]), ("button", "Link", "One", [16, 52, 370, 52]),
            ("button", "One", None, [36, 119, 165, 32]), ("button", "Two", "gear", [201, 119, 165, 32]),
            ("text", "Inline", None, [16, 182.33, 370, 40.33]),
            ("button", "One", "selected", [16, 222.67, 370, 52]), ("button", "Two", None, [16, 274.67, 370, 52]),
        ], strict=True):
            self.assertEqual((kind, name, value), expected[:3])
            for own, recorded in zip([rect[0], rect[1] - top, *rect[2:]], expected[3]):
                self.assertAlmostEqual(own, recorded, delta=1.2, msg=name)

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
        self.assertEqual(button["label"], "Size, Small")
        self.assertAlmostEqual(button["rect"][2], 82, delta=1)
        self.assertAlmostEqual(button["rect"][3], 34.33, delta=0.1)

    def test_segments_share_the_width_and_only_the_chosen_one_is_selected(self):
        _, trees = self.exercise("""
            struct Root: View {
                @State private var side = "Left"
                var body: some View {
                    Picker("Side", selection: $side) { ForEach(["Left", "Right", "Both"], id: \\.self) { Text($0) } }
                        .pickerStyle(.segmented).frame(width: 240)
                }
            }
        """, [["value", "Left", "selected"], ["tap", "Both"], ["value", "Both", "selected"]])
        self.assertEqual([[round(v) for v in n["rect"][2:]] for n in layout.positions(trees[2])], [[80, 32]] * 3)
        self.assertEqual([node.get("selected", False) for node, _ in leaves(trees[2])], [False, False, True])

    def test_a_wheel_is_refused(self):
        for style in ".wheel", ".inline":
            with self.subTest(style=style):
                failure, _ = self.exercise(f"""
                    struct Root: View {{
                        var body: some View {{ Picker("Size", selection: .constant(1)) {{ Text("One").tag(1) }}.pickerStyle({style}) }}
                    }}
                """, [["expect", "One"]], status=1)
                self.assertIn("as a wheel", failure)


if __name__ == "__main__":
    unittest.main()
