"""Menus, links, password fields and text editors. Expected places come from recordings of Apple's simulator."""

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


class Menus(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory(prefix="vphone-menus-")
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

    def test_menu_styles(self):
        _, trees = self.exercise(r"""
            struct Boxed: MenuStyle {
                @State private var opened = 0
                func makeBody(configuration: Configuration) -> some View {
                    VStack {
                        Text("Style \(opened)")
                        Menu(configuration).buttonStyle(.bordered)
                        Button("Count") { opened += 1 }
                    }
                }
            }
            struct Root: View {
                @State private var last = "none"
                var body: some View {
                    VStack {
                        Text("Last \(last)")
                        Menu("Own") {
                            Button("First") { last = "first" }
                            Menu("More") { Button("Deep") { last = "deep" } }
                        }.menuStyle(Boxed())
                        VStack {
                            Menu("Pale") { Button("Second") { last = "second" } }.menuStyle(.borderlessButton)
                            Menu("Strong") { Button("Third") { last = "third" } }.menuStyle(.button).buttonStyle(.borderedProminent)
                        }.buttonStyle(.bordered)
                    }.menuIndicator(.hidden)
                }
            }
        """, [["tap", "Count"], ["expect", "Style 1"], ["tap", "Own"], ["tap", "First"], ["expect", "Last first"],
              ["tap", "Own"], ["tap", "More"], ["tap", "Deep"], ["expect", "Last deep"], ["expect", "Style 1"],
              ["tap", "Pale"], ["tap", "Second"], ["expect", "Last second"], ["tap", "Strong"], ["tap", "Third"], ["expect", "Last third"]])
        named = self.named(trees[0])
        self.assertEqual([named[title].get("style") for title in ("Own", "Pale", "Strong")], ["bordered", "borderless", "borderedProminent"])

    def test_menu_items_run_their_actions_and_close_the_menu(self):
        _, trees = self.exercise(r"""
            struct Root: View {
                @State private var last = "none"
                @State private var size = 1
                @State private var isOn = false
                var body: some View {
                    VStack(spacing: 16) {
                        Text("Last \(last)")
                        Text("Size \(size), \(isOn ? "on" : "off")")
                        Menu("Add") {
                            Button("Note") { last = "note" }
                            Button("Photo", systemImage: "photo") { last = "photo" }
                            Divider()
                            Button("Remove", role: .destructive) { last = "remove" }
                            Button("Never") { last = "never" }.disabled(true)
                        }
                        Menu {
                            Picker("Size", selection: $size) { Text("Small").tag(1); Text("Large").tag(2) }
                            Toggle("Bold", isOn: $isOn)
                            Section("More") { Button("Extra") { last = "extra" } }
                            Menu("Inside") { Button("Deep") { last = "deep" } }
                        } label: { Label("Options", systemImage: "gear") }
                        Menu("Quick") { Button("Slow") { last = "slow" } } primaryAction: { last = "quick" }
                        Menu("Off") { Button("Hidden") {} }.disabled(true)
                    }
                }
            }
        """, [["tap", "Add"], ["expect", "Note"], ["absent", "Last none"], ["tap", "Photo"], ["expect", "Last photo"], ["absent", "Note"],
              ["tap", "Options"], ["value", "Small", "selected"], ["tap", "Large"], ["expect", "Size 2, off"],
              ["tap", "Options"], ["tap", "Bold"], ["expect", "Size 2, on"], ["tap", "Options"], ["value", "Bold", "selected"],
              ["tap", "Inside"], ["tap", "Deep"], ["expect", "Last deep"], ["absent", "Extra"],
              ["tap", "Options"], ["tap", "vphone.dismiss"], ["expect", "Last deep"], ["tap", "Quick"], ["expect", "Last quick"]])
        for tree in trees.values():
            self.named(tree)
        for title, y in (("Note", 10), ("Photo", 52), ("Remove", 115), ("Never", 157)):
            box, button = self.places(trees[1])[title], self.places(trees[0])["Add"]
            self.assertAlmostEqual(box[1] - button[1], y, delta=1)
            self.assertEqual(box[2:], [250, 42])
        order = self.places(trees[7])
        self.assertEqual(sorted(order, key=lambda title: order[title][1]), ["Inside", "More", "Extra", "Bold", "Large", "Small"])

    def test_a_menu_in_a_tool_bar_opens_below_its_button(self):
        _, trees = self.exercise(r"""
            struct Root: View {
                @State private var last = "none"
                var body: some View {
                    NavigationStack {
                        Text("Last \(last)").toolbar { ToolbarItem(placement: .topBarTrailing) { Menu("More") { Button("Copy") { last = "copy" } } } }
                    }
                }
            }
        """, [["tap", "More"], ["expect", "Copy"], ["tap", "Copy"], ["expect", "Last copy"]])
        x, y, width, _ = self.places(trees[1])["Copy"]
        self.assertLess(y, 120)
        self.assertEqual(x + width, 386)

    def test_links_call_the_nearest_open_url_action(self):
        _, trees = self.exercise(r"""
            struct Root: View {
                @State private var opened = "nothing"
                private let site = URL(string: "https://example.com/a")!
                var body: some View {
                    VStack {
                        Text("Opened \(opened)")
                        Link("Site", destination: site)
                        Link(destination: site) { VStack { Text("Mail"); Text("us") } }
                        Link("Inner", destination: site).environment(\.openURL, OpenURLAction { _ in .discarded })
                    }
                    .environment(\.openURL, OpenURLAction { opened = $0.absoluteString; return .handled })
                }
            }
        """, [["tap", "Inner"], ["expect", "Opened nothing"], ["tap", "Mail, us"], ["expect", "Opened https://example.com/a"]])
        self.assertTrue(self.named(trees[0])["Site"]["link"])

    def test_fields(self):
        _, trees = self.exercise(r"""
            struct Root: View {
                @State private var password = ""
                @State private var text = "First line\nSecond line"
                var body: some View {
                    VStack {
                        Text("Has \(password.count)")
                        SecureField("Password", text: $password)
                        SecureField("", text: $password, prompt: Text("Prompted"))
                        TextField("Tall", text: $text, axis: .vertical)
                        TextEditor(text: $text).frame(height: 120).accessibilityLabel("Notes")
                        Text("Lines \(text.split(separator: "\n").count)")
                        VStack { Button("Quiet") { password = "" } }.allowsHitTesting(false)
                    }
                    .onSubmit { password = "" }.submitLabel(.done).autocorrectionDisabled().textInputAutocapitalization(.never)
                }
            }
        """, [["enter", "Password", "s3cret"], ["expect", "Has 6"], ["value", "Prompted", "s3cret"], ["enter", "Notes", "a\nb\nc"],
              ["expect", "Lines 3"], ["value", "Tall", "a\nb\nc"]])
        picture = render(trees[1], phone=True)
        self.assertNotIn("s3cret", picture)
        self.assertEqual(picture.count("•" * 6), 2)
        found = self.places(trees[0])
        self.assertEqual([found["Password"][3], found["Tall"][3], found["Notes"][2:]], [21, 44, [402, 120]])
        self.assertEqual(self.places(trees[4])["Tall"][3], 66)

    def test_a_menu_over_labels_of_several_views(self):
        """A picture with a mistake in it does not open."""
        self.exercise("""
            struct Root: View {
                var body: some View {
                    VStack {
                        Button {} label: { VStack { Text("Top"); Text("under") } }
                        VStack { Text("Card"); Text("inside") }.onTapGesture {}
                        Menu("More") { Button("Item") {} }
                    }
                }
            }
        """, [["tap", "More"], ["expect", "Item"]])

    def test_a_view_that_ignores_touches_has_no_controls(self):
        failure, _ = self.exercise(r"""
            struct Root: View { var body: some View { VStack { Button("Quiet") {} }.allowsHitTesting(false) } }
        """, [["expect", "Quiet"], ["tap", "Quiet"]], status=1)
        self.assertIn("found 0", failure)


if __name__ == "__main__":
    unittest.main()
