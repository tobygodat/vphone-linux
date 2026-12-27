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
        for name in ("Alerts", "Version, 1.2", "Custom, three", "Lead, trail", "One", "Group", "Save"):
            self.assertEqual([closed[name][0], closed[name][3]], row, name)
        # A control in the value stays an element of its own.
        self.assertEqual(closed["Wifi"][2], 62)
        self.assertIn("Switch", closed)
        self.assertNotIn("Inside", closed)
        self.assertEqual([round(opened[name][1] - opened["Group"][1]) for name in ("Inside", "Second", "Own")], [52, 104, 156])
        self.assertIn("Deep", last)
        self.assertEqual(self.named(trees[3])["Alerts"]["value"], "off")
        self.assertIn("Size", {node.get("label") for node, _ in leaves(trees[3])})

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

    def test_a_repeated_id_may_only_show_nothing(self):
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
        failure, _ = self.exercise(source.replace("SHOWN", 'else { Text("None") }'), [["expect", "Salt"]], status=1)
        self.assertIn("duplicate or invalid ID", failure)


if __name__ == "__main__":
    unittest.main()
