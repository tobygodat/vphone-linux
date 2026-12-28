"""Labeled values, disclosure groups and hidden labels. Expected places come from recordings of Apple's simulator."""

import json
import os
import re
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "swift-host"))

import layout
from render import leaves, render


class Labeled(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory(prefix="vphone-labeled-")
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

    def test_rows_of_a_form(self):
        _, trees = self.exercise(r"""
            struct Root: View {
                @State private var on = true
                @State private var choice = 1
                @State private var open = false
                @State private var name = ""
                var body: some View {
                    NavigationView {
                        Form {
                            Section("Fields") {
                                Toggle("Alerts", isOn: $on)
                                LabeledContent("Version", value: "1.2")
                                LabeledContent("Custom") { Text("three") }
                                LabeledContent("Switch") { Toggle("Wifi", isOn: $on).labelsHidden() }
                                LabeledContent { Text("trail") } label: { Text("Lead") }
                                Picker("Size", selection: $choice) { Text("One").tag(1); Text("Two").tag(2) }.labelsHidden()
                            }
                            DisclosureGroup("Group", isExpanded: $open) { Text("Inside"); Text("Second") }
                            DisclosureGroup("Own") { Text("Deep") }
                            Button("Save") { open.toggle() }.keyboardShortcut(.defaultAction).keyboardShortcut("s", modifiers: [.command, .shift])
                        }
                        .navigationTitle("Controls")
                        .refreshable { try? await Task.sleep(for: .seconds(1)) }
                        .onOpenURL { url in name = url.absoluteString }
                        .statusBar(hidden: true)
                    }.navigationViewStyle(.stack).navigationViewStyle(StackNavigationViewStyle())
                }
            }
        """, [["tap", "Save"], ["tap", "Own"], ["tap", "Wifi"], ["expect", "Deep"]])
        closed, opened, last = (self.places(trees[step]) for step in (0, 1, 3))
        for step in (0, 1, 3):
            self.named(trees[step])
        row = [16, 52]
        for name in ("Alerts", "Version, 1.2", "Custom, three", "Lead, trail", "Group", "Save"):
            self.assertEqual([closed[name][0], closed[name][3]], row, name)
        # A control in the value stays an element of its own.
        self.assertEqual(closed["Wifi"][2], 62)
        self.assertIn("Switch", closed)
        self.assertNotIn("Inside", closed)
        self.assertEqual([round(opened[name][1] - opened["Group"][1]) for name in ("Inside", "Second", "Own")], [52, 104, 156])
        self.assertIn("Deep", last)
        self.assertEqual(self.named(trees[3])["Alerts"]["value"], "off")
        # The hidden title still names the picker, as in the recording of SmallForms.
        self.assertEqual(self.named(trees[3])["Size"]["value"], "One")
        self.assertNotIn(">Size<", render(trees[0], phone=True))

    def test_places_outside_a_list(self):
        _, trees = self.exercise("""
            struct Root: View {
                @State private var on = true
                @State private var open = false
                var body: some View {
                    VStack(spacing: 12) {
                        HStack { Text("Ab"); Spacer(); Text("Cd") }.fixedSize()
                        HStack { Text("10").font(.system(size: 30)).bold(); Spacer() }.frame(width: 44)
                        HStack { Text("Wifi"); Toggle("Wireless", isOn: $on).labelsHidden(); Text("after") }
                        LabeledContent("Plain", value: "7")
                        LabeledContent("Custom") { Text("a"); Text("b") }
                        DisclosureGroup("More", isExpanded: $open) { Text("Inside") }
                        Text("End")
                    }
                }
            }
        """, [["tap", "More"]] + [["expect", "Inside"]])
        self.named(trees[1])
        places = self.places(trees[1])
        self.assertAlmostEqual(places["Cd"][0] - places["Ab"][0] - places["Ab"][2], 8, delta=0.02)
        self.assertEqual(places["10"][2:], [34, 36])
        self.assertAlmostEqual(places["Wireless"][0] - places["Wifi"][0] - places["Wifi"][2], 8, delta=0.02)
        self.assertEqual(places["Wireless"][2:], [62, 28])
        self.assertEqual([places["Plain, 7"][i] for i in (0, 2, 3)], [0, 402, 20.33])
        # As in TapForms, where VoiceOver reads the title with each text.
        for name, left in (("a", 374.67), ("b", 391.67)):
            self.assertAlmostEqual(places[name][0], left, delta=0.34)
        self.assertEqual([self.named(trees[1])[name]["label"] for name in ("a", "b")], ["Custom, a", "Custom, b"])
        more, inside, end = (places[name] for name in ("More", "Inside", "End"))
        self.assertEqual([more[0], more[2], more[3]], [0, 402, 28.33])
        self.assertAlmostEqual(inside[1] - more[1] - more[3], 0, delta=0.02)
        self.assertAlmostEqual(end[1] - inside[1] - inside[3], 12, delta=0.02)

    def test_group_boxes_and_scene_padding(self):
        """The places are those of Apple's recording SmallNames."""
        _, trees = self.exercise("""
            struct Root: View {
                var body: some View {
                    VStack(spacing: 20) {
                        GroupBox { Text("alone") }
                        GroupBox("Title") { Text("titled") }
                        GroupBox { Color.gray.frame(height: 20).accessibilityLabel("wide") } label: { Text("Label") }
                        Color.gray.frame(height: 20).accessibilityLabel("scene").scenePadding()
                    }
                }
            }
        """, [["expect", "alone"]])
        self.named(trees[0])
        places = self.places(trees[0])
        top = places["alone"][1]
        # In the recording, a button of 40 points is above these.
        expected = {"alone": (180.33, 0, 41.33), "Title": (16, 72.33, 35), "titled": (181.67, 94.67, 38.67), "Label": (16, 167, 43.33),
                    "wide": (16, 197.98, 370), "scene": (16, 269.98, 370)}
        for name, (x, y, width) in expected.items():
            for ours, theirs in zip((places[name][0], places[name][1] - top, places[name][2]), (x, y, width)):
                self.assertAlmostEqual(ours, theirs, delta=1, msg=name)

    def test_old_navigation_view_shows_its_title_without_links(self):
        _, trees = self.exercise("""
            struct Root: View {
                var body: some View {
                    NavigationView { VStack { List { Text("Row") }; Text("Under") }.navigationBarTitle(Text("Talk")) }
                }
            }
        """, [["expect", "Talk"]])
        self.assertEqual(self.places(trees[0])["Talk"][:2], [16, 119.67])

    def test_an_image_without_a_name_takes_its_room(self):
        _, trees = self.exercise("""
            struct Root: View {
                var body: some View {
                    VStack(spacing: 0) { Text("Top"); Image("").resizable().frame(width: 300, height: 200); Image(systemName: ""); Text("Low") }
                }
            }
        """, [["expect", "Low"]])
        places = self.places(trees[0])
        self.assertEqual(list(places), ["Top", "Low"])
        self.assertAlmostEqual(places["Low"][1] - places["Top"][1] - places["Top"][3], 200, delta=0.02)

    def test_a_repeated_id_may_show_nothing(self):
        source = """
            struct Root: View {
                let names: [String?] = ["Salt", nil, nil]
                var body: some View {
                    VStack { ForEach(names, id: \\.self) { name in if let name { Text(name) } SHOWN } }
                }
            }
        """
        _, trees = self.exercise(source.replace("SHOWN", ""), [["expect", "Salt"]])
        self.assertEqual([node["title"] for node, _ in leaves(trees[0])], ["Salt"])
        # A repeated ID shows the first of its rows again.
        _, trees = self.exercise(source.replace("SHOWN", 'else { Text("None") }'), [["expect", "Salt"]])
        self.assertEqual([node["title"] for node, _ in leaves(trees[0])], ["Salt", "None", "None"])


if __name__ == "__main__":
    unittest.main()
