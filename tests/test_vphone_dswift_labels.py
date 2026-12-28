"""Buttons, links, toggles and taps with labels of any views, and button styles."""

import json
import os
import re
import subprocess
import sys
import tempfile
import unittest
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "swift-host"))

import layout
from render import leaves, render


class Labels(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory(prefix="vphone-labels-")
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

    def test_labels_hold_any_views_and_checks_use_their_joined_texts(self):
        _, trees = self.exercise("""
            struct Root: View {
                @State private var log = "none"
                @State private var on = false
                var body: some View {
                    NavigationStack {
                        VStack {
                            Text("Log \\(log)")
                            Button { log = "card" } label: {
                                VStack(alignment: .leading) { Text("Top"); Text("under").font(.caption) }.padding()
                            }
                            Button { log = "row" } label: { HStack { Text("Send"); Spacer(); Image(systemName: "chevron.right") } }
                            Button { log = "dot" } label: { Circle().frame(width: 40, height: 40) }.accessibilityLabel("Record")
                            Button { log = "icons" } label: { Image(systemName: "star"); Image(systemName: "heart") }
                            Button { log = "id" } label: { VStack { Text("A"); Text("B") }.accessibilityIdentifier("both") }
                            Button { log = "off" } label: { VStack { Text("No"); Text("way") } }.disabled(true)
                            Toggle(isOn: $on) { VStack { Text("Wi-Fi"); Text("Home") } }
                            NavigationLink { Text("Inside") } label: { ZStack { Color.gray; Text("Open") } }
                        }
                    }
                }
            }
        """, [["tap", "Top, under"], ["expect", "Log card"], ["expect", "under"], ["tap", "Send"], ["expect", "Log row"],
              ["tap", "Record"], ["expect", "Log dot"], ["tap", "star"], ["expect", "Log icons"], ["tap", "both"], ["expect", "Log id"],
              ["tap", "Wi-Fi, Home"], ["value", "Wi-Fi, Home", "on"], ["value", "Send", "chevron.right"], ["tap", "Open"], ["expect", "Inside"]])
        found = self.named(trees[0])
        self.assertEqual({found[title]["kind"] for title in ("Top, under", "Send", "star", "Open")}, {"button"})
        self.assertEqual(found["Wi-Fi, Home"]["kind"], "toggle")
        places = {item["title"]: item["rect"] for item in layout.positions(trees[0])}
        self.assertEqual(places["Send"][2], 402)
        self.assertEqual(places[""][2:], [40, 40])
        # The text comes first, as written.
        self.assertRegex(render(trees[0], phone=True), r"(?s)>Send<.*</g>")

    def test_a_disabled_rich_button_does_nothing(self):
        failure, _ = self.exercise("""
            struct Root: View {
                var body: some View { Button {} label: { VStack { Text("No"); Text("way") } }.disabled(true) }
            }
        """, [["expect", "way"], ["tap", "No, way"]], status=1)
        self.assertEqual(failure, "No, way is disabled")

    def test_a_tap_anywhere_in_a_view_runs_its_action_but_controls_keep_theirs(self):
        _, trees = self.exercise("""
            struct Root: View {
                @State private var log = "none"
                var body: some View {
                    VStack {
                        Text("Log \\(log)")
                        VStack(spacing: 40) { Text("Card"); Button("Inner") { log = "inner" }; HStack { Text("Deep") }.onTapGesture { log = "deep" } }
                            .overlay(alignment: .top) { Text("Over") }
                            .onTapGesture { log = "card" }
                            .overlay(alignment: .bottom) { Text("After") }
                        Rectangle().frame(width: 60, height: 20).onTapGesture { log = "shape" }.accessibilityIdentifier("bar")
                        Button("Both") { log = "button" }.onTapGesture { log = "gesture" }
                        Text("Twice").onTapGesture { log = "first" }.onTapGesture { log = "second" }
                    }
                }
            }
        """, [["tap", "Card"], ["expect", "Log card"], ["tap", "Inner"], ["expect", "Log inner"], ["tap", "Deep"], ["expect", "Log deep"],
              ["tap", "Over"], ["expect", "Log card"], ["tap", "bar"], ["expect", "Log shape"],
              ["tap", "Both"], ["expect", "Log button"], ["tap", "Twice"], ["expect", "Log first"]])
        # A text that can be tapped keeps the look of text.
        self.assertEqual(render(trees[0]).count('fill="#14634a"'), 2)
        found = self.named(trees[0])
        self.assertEqual({title: node["kind"] for title, node in found.items() if title != "Log none"},
                         {"Card": "button", "Inner": "button", "Deep": "button", "Over": "button", "After": "text", "Both": "button", "Twice": "button"})

    def test_a_button_without_a_style_opens_the_link_of_its_list_row(self):
        """As recorded in NestedButtons: only in a list, only in a link, and only without a style."""
        source = """
            struct Root: View {
                @State private var log = "none"
                var body: some View {
                    NavigationStack {
                        NavigationLink { Text("Outside") } label: { HStack { Text("Free"); Button("Loose") { log = "loose" } } }
                        List {
                            NavigationLink { Text("Page g") } label: { HStack { Text("Link g"); Button("in g") { log = "g" } } }
                            NavigationLink { Text("Page h") } label: { HStack { Text("Link h"); Button("in h") { log = "h" }.buttonStyle(.plain) } }
                            NavigationLink { Text("Page o") } label: { HStack { Text("Link o").overlay { Button("in o") { log = "o" } }; Text("end") } }
                            Button { log = "row" } label: { HStack { Text("Button j"); Button("in j") { log = "j" } } }
                        }
                        Text("Log \\(log)")
                    }
                }
            }
        """
        self.exercise(source, [["tap", "Loose"], ["expect", "Log loose"], ["tap", "in h"], ["expect", "Log h"], ["tap", "in j"], ["expect", "Log j"],
                               ["tap", "in g"], ["expect", "Page g"], ["tap", "Back"], ["expect", "Log j"], ["tap", "in o"], ["expect", "Page o"]])

    def test_controls_in_a_label_take_the_touches_on_them(self):
        """As recorded in ButtonInside: the outer action runs for the rest of the label, and its name leaves out the inner buttons."""
        _, trees = self.exercise("""
            struct Root: View {
                @State private var log = "none"
                @State private var isOn = false
                var body: some View {
                    NavigationStack {
                        VStack {
                            Text("Log \\(log)")
                            Button { log = "card" } label: { HStack { Button("Save") { log = "save" }; Spacer(); Text("Card") } }.buttonStyle(.plain)
                            Button { log = "row" } label: { HStack { Text("Row"); Toggle("Wifi", isOn: $isOn) } }
                            Button { log = "tile" } label: { HStack { Text("Tile"); Text("Hint").onTapGesture { log = "hint" } } }.buttonStyle(.plain)
                            Button { log = "off" } label: { HStack { Text("Off"); Button("Deep") { log = "deep" } } }.disabled(true)
                        }
                        List { NavigationLink { Text("Page") } label: { HStack { Text("Link"); Button("Star") { log = "star" }.buttonStyle(.borderless) } } }
                    }
                }
            }
        """, [["tap", "Save"], ["expect", "Log save"], ["tap", "Card"], ["expect", "Log card"], ["tap", "Wifi"], ["value", "Wifi", "on"],
              ["expect", "Log card"], ["tap", "Row"], ["expect", "Log row"], ["tap", "Hint"], ["expect", "Log hint"], ["tap", "Tile, Hint"],
              ["expect", "Log tile"], ["tap", "Star"], ["expect", "Log star"], ["tap", "Link"], ["expect", "Page"]])
        drawn = ET.fromstring(render(trees[0], phone=True))
        named = [text for text in drawn.findall(".//{*}text") if "data-aside" not in text.attrib]
        self.named(trees[0])
        elements = [node["title"] for node, _ in leaves(trees[0])]
        self.assertEqual(elements, ["Log none", "Card", "Save", "Row", "Wifi", "Tile, Hint", "Hint", "Off", "Deep", "Link", "Star"])
        self.assertEqual(len(named), len(elements))
        self.assertEqual([title for title, text in zip(elements, named) if "".join(text.itertext()) == title], ["Log none", "Save", "Wifi", "Hint", "Deep", "Star"])
        self.assertEqual({node["title"] for node, disabled in leaves(trees[0]) if disabled}, {"Off", "Deep"})

    def test_rich_buttons_in_a_row_and_a_tool_bar(self):
        _, trees = self.exercise("""
            struct Root: View {
                @State private var log = "none"
                var body: some View {
                    NavigationStack {
                        List {
                            Text("Log \\(log)")
                            NavigationLink { Text("There") } label: { HStack { VStack { Text("Row"); Text("two") }; Spacer(); Text("$5") } }
                            Button { log = "cell" } label: { HStack { Image(systemName: "star"); VStack { Text("Cell"); Text("low") } } }
                        }
                        .toolbar { ToolbarItem { Button { log = "bar" } label: { HStack { Text("Up"); Image(systemName: "star") } } } }
                    }
                }
            }
        """, [["tap", "Cell, low"], ["expect", "Log cell"], ["tap", "Up"], ["expect", "Log bar"], ["tap", "Row, two, $5"], ["expect", "There"]])
        self.named(trees[0])
        places = {item["title"]: item["rect"] for item in layout.positions(trees[0])}
        # Both fill their cell, and the bar item keeps the bar's height.
        self.assertEqual([places[title][2] for title in ("Row, two, $5", "Cell, low")], [370, 370])
        self.assertEqual(places["Up"][3], 36)

    def test_styles(self):
        """The case that VPHO-95 recorded on iOS. Accessibility joins a primitive style's views into one button."""
        _, trees = self.exercise("""
            struct Wide: ButtonStyle {
                var color = Color.blue
                @Environment(\\.isEnabled) private var isEnabled
                func makeBody(configuration: Configuration) -> some View {
                    configuration.label.padding(.horizontal, 24).background(isEnabled ? color : .gray)
                        .foregroundStyle(.white).opacity(configuration.isPressed ? 0.5 : 1)
                }
            }
            struct Counted: ButtonStyle {
                @State private var seen = 7
                func makeBody(configuration: Configuration) -> some View {
                    HStack { configuration.label; Spacer(); Text("\\(seen)") }.onAppear { seen = configuration.role == nil ? 7 : 8 }
                }
            }
            struct Twice: PrimitiveButtonStyle {
                func makeBody(configuration: Configuration) -> some View {
                    VStack { configuration.label; Button("Trigger") { configuration.trigger() } }
                }
            }
            extension ButtonStyle where Self == Wide { static var wide: Wide { Wide(color: .green) } }
            struct Root: View {
                @State private var count = 0
                var body: some View {
                    NavigationStack {
                        VStack {
                            Text("Count \\(count)")
                            Button("One") { count += 1 }.buttonStyle(Wide())
                            Button("Two") { count += 2 }.buttonStyle(.wide).disabled(count > 2)
                            Button("Three", role: .destructive) { count += 3 }.buttonStyle(Wide(color: .red))
                            VStack {
                                Button("Five") { count += 5 }
                                Button("Nine", role: .cancel) {}
                                Button("Six") { count += 6 }.buttonStyle(.plain)
                                Button("Eight") {}.buttonStyle(.bordered)
                                NavigationLink("Go") { Text("There") }
                            }
                            .buttonStyle(Counted())
                            Button("Seven") { count += 7 }.buttonStyle(Twice())
                        }
                    }
                }
            }
        """, [["tap", "One"], ["tap", "Two"], ["tap", "Three"], ["expect", "Count 6"], ["expect", "Nine, 8"], ["tap", "Five, 7"], ["tap", "Six"],
              ["tap", "Seven, Trigger"], ["expect", "Count 24"], ["tap", "Go, 7"], ["expect", "There"]])
        found = self.named(trees[0])
        self.assertEqual([found[title].get("style") for title in ("One", "Six", "Eight")], ["plain", "plain", "bordered"])
        self.assertTrue(dict((node["title"], blocked) for node, blocked in leaves(trees[2]))["Two"])

    def test_disabled_controls_change_only_what_apple_changes(self):
        """The colors that swiftui-reference recorded for DisabledStyles."""
        _, trees = self.exercise("""
            struct Filled: ButtonStyle {
                func makeBody(configuration: Configuration) -> some View { configuration.label.background(Color.yellow).foregroundStyle(.white) }
            }
            struct Own: PrimitiveButtonStyle {
                func makeBody(configuration: Configuration) -> some View { configuration.label.foregroundStyle(.white) }
            }
            struct Root: View {
                @State private var on = true
                @State private var note = "Field"
                var body: some View {
                    VStack {
                        Button("Custom") {}.buttonStyle(Filled())
                        Button("Own") {}.buttonStyle(Own())
                        Button {} label: { Text("Colored").foregroundStyle(.white) }
                        Button("Default") {}
                        Button("Borderless") {}.buttonStyle(.borderless)
                        Button("Delete", role: .destructive) {}
                        Button("Plain") {}.buttonStyle(.plain)
                        Text("Tapped").onTapGesture {}
                        Text("Text")
                        TextField("Name", text: $note)
                        Toggle("Switch", isOn: $on)
                        DatePicker("Day", selection: .constant(Date(timeIntervalSince1970: 1_790_000_000)), displayedComponents: .date)
                    }
                    .disabled(true)
                }
            }
        """, [["expect", "Text"]])
        tree = trees[0]
        self.named(tree)

        def drawn():
            """The color of each text and switch, and how much the groups around it fade it."""
            found, knobs = {}, []
            def look(node, opacity):
                opacity *= float(node.get("opacity", 1))
                if node.tag.endswith("}text") and "".join(node.itertext()).strip():
                    found["".join(node.itertext()).strip()] = node.get("fill"), opacity
                if node.tag.endswith("}rect") and node.get("width") == "36":
                    knobs.append((node.get("fill"), opacity))
                for child in node:
                    look(child, opacity)
            look(ET.fromstring(render(tree, phone=True)), 1)
            return found, knobs

        for dark, gray, ink in ((False, "#3c3c434d", "#000"), (True, "#ebebf54d", "#fff")):
            if dark:
                tree[0]["dark"] = True
            found, knobs = drawn()
            whole = {name: found[name] for name in ("Custom", "Own", "Colored")}
            self.assertEqual({(color[:4], opacity) for color, opacity in whole.values()}, {("#fff", 1)}, whole)
            self.assertEqual({found[name] for name in ("Default", "Borderless", "Delete")}, {(gray, 1)})
            self.assertEqual({opacity for name, (_, opacity) in found.items() if name in ("Tapped", "Text", "Field", "Switch")}, {1})
            pill, = [opacity for name, (_, opacity) in found.items() if name.startswith("Sep ")]
            self.assertEqual((pill, found["Plain"][1]), (0.5, 0.5))
            self.assertTrue(found["Plain"][0].startswith(ink), found["Plain"])
            self.assertEqual(knobs, [("#fff", 0.5)])

    def test_disabled_titles_have_the_recorded_colors(self):
        """The `ink` colors that swiftui-reference recorded for DisabledMore and DisabledRows, each over the color behind the title."""
        lines = """
            Button("Bordered") {}.buttonStyle(.bordered)
            Button("Red") {}.buttonStyle(.bordered).tint(.red)
            Button("Filled") {}.buttonStyle(.borderedProminent)
            Button("Remove", role: .destructive) {}.buttonStyle(.bordered)
            Menu("Menu") { Button("Hidden") {} }
            Link("Link", destination: URL(string: "https://example.com")!)
            Button("Teal") {}.foregroundStyle(.teal)
            Button {} label: { Text("Faint").foregroundStyle(.secondary) }
            Picker("Pick", selection: .constant(1)) { Text("Small").tag(1) }.pickerStyle(.menu)
            Stepper("Step", value: .constant(1))
        """
        rows = """
            Button("Row") {}
            Button("Erase", role: .destructive) {}
            Button {} label: { Text("Black").foregroundStyle(Color.primary) }
            Text("Words")
            NavigationLink("Next") { Text("There") }
            Link("Site", destination: URL(string: "https://example.com")!)
            Button("Plain") {}.buttonStyle(.plain)
            Picker("Pick", selection: .constant(1)) { Text("Small").tag(1) }
        """
        bar = """.toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Bar") {}.disabled(true) } }"""
        _, trees = self.exercise(f"""
            struct Root: View {{
                @State private var isList = false
                var body: some View {{
                    if isList {{ NavigationStack {{ List {{ Section {{ {rows} }}.disabled(true) }}{bar} }} }}
                    else {{ VStack {{ Button("Rows") {{ isList = true }}; VStack {{ {lines} }}.disabled(true) }} }}
                }}
            }}
        """, [["tap", "Rows"], ["expect", "Words"]])
        signs = [node for node, _ in leaves(trees[0]) if node.get("label", "").startswith("Step, ")]
        self.assertEqual([node["fades"] for node in signs], [False, False], "Apple's signs stay black and white")
        gray, plain, alone = dict.fromkeys(("Bordered", "Red", "Filled", "Remove"), ("c2c2c5", "525257")), ("000000", "ffffff"), ("c5c5c7", "464649")
        views = {**gray, "Menu": alone, "Link": alone, "Small": alone, "Step": plain, "Teal": ("00c3d0", "00d2e0"), "Faint": ("8a8a8e", "8d8d93")}
        cells = {"Row": ("bfbfbf", "555556"), "Erase": ("bfbfbf", "555556"), "Black": plain, "Words": plain,
                 "Site": ("bfbfbf", "555556"), "Next": ("7f7f7f", "8e8e8f"), "Plain": ("7f7f7f", "8e8e8f"), "Pick": plain, "Bar": ("a8a8ac", "535353")}
        behind = {**dict.fromkeys(gray, ("e9e9eb", "262629")), **dict.fromkeys(cells, ("ffffff", "1c1c1e")), "Bar": ("fdfdfd", "202020")}

        def channels(color):
            color = color.lstrip("#")
            color = "".join(c * 2 for c in color) if len(color) in (3, 4) else color
            return bytes.fromhex(color)

        for tree, wanted in ((trees[0], views), (trees[1], cells)):
            for dark in (0, 1):
                tree[0]["dark"] = bool(dark)
                found = {}
                def look(node, opacity, fill):
                    opacity, fill = opacity * float(node.get("opacity", 1)), node.get("fill", fill)
                    if node.tag.endswith("}text"):
                        found["".join(node.itertext()).strip()] = fill, opacity
                    for child in node:
                        look(child, opacity, fill)
                look(ET.fromstring(render(tree, phone=True)), 1, "#000")
                for name, recorded in wanted.items():
                    fill, opacity = found[name]
                    red, green, blue, *alpha = channels(fill)
                    share = opacity * (alpha[0] / 255 if alpha else 1)
                    under = channels(behind.get(name, ("ffffff", "000000"))[dark])
                    drawn = [over * share + below * (1 - share) for over, below in zip((red, green, blue), under)]
                    off = max(abs(a - b) for a, b in zip(drawn, channels(recorded[dark])))
                    self.assertLess(off, 2, (name, "dark" if dark else "light", fill, opacity, drawn, recorded[dark]))


if __name__ == "__main__":
    unittest.main()
