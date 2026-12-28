"""Tabs and tool bars. Expected places come from recordings of Apple's simulator."""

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
from render import render


class Bars(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory(prefix="vphone-bars-")
        cls.addClassCleanup(temp.cleanup)
        cls.base = Path(temp.name)
        cls.env = {**os.environ, "VPHONE_DATA_DIR": str(cls.base / "data")}

    def exercise(self, source, steps):
        """Run the steps. Returns what the app printed and the tree after each step."""
        work = Path(tempfile.mkdtemp(dir=self.base))
        (work / "Main.swift").write_text("import SwiftUI\n" + source)
        (work / "check.json").write_text(json.dumps({"check": steps}))
        result = subprocess.run(
            [ROOT / "vphone", "swift", "Main.swift", "--view", "Root", "--checks", "check.json", "--output", "out"],
            cwd=work, env=self.env, capture_output=True, text=True, timeout=180,
        )
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        out = work / "out/swift-host/0001"
        frames = json.loads((out / "trace.json").read_text())["frames"]
        return (out / "app.log").read_text().splitlines(), {frame["step"]: frame["tree"] for frame in frames}

    def places(self, tree):
        list(layout.checked(tree))
        return {item["title"]: item["rect"] for item in layout.positions(tree)}

    def test_tabs_take_their_values_from_the_type_of_the_selection(self):
        self.exercise("""
            enum Place: String, CaseIterable { case home, search, more }
            struct Root: View {
                @State private var place = Place.search
                @State private var other: Place? = .home
                @State private var isOptional = false
                @AppStorage("tabs") private var customization: TabViewCustomization
                var body: some View {
                    if isOptional {
                        TabView(selection: $other) {
                            Tab("Home", systemImage: "house", value: .home) { Text("other \\(other?.rawValue ?? "none")") }
                            Tab("More", systemImage: "gear", value: Place.more) { Text("more \\(other?.rawValue ?? "none")") }
                        }
                    } else {
                        TabView(selection: $place) {
                            Tab("Home", systemImage: "house", value: .home) { Button("Turn") { isOptional = true } }.customizationID("home")
                            Tab(value: .search, role: .search) { Text("at \\(place.rawValue)") }
                            ForEach(Place.allCases.suffix(1), id: \\.self) { place in Tab("Last", systemImage: "gear", value: place) { Text("last") } }
                        }.tabViewCustomization($customization)
                    }
                }
            }
        """, [["expect", "at search"], ["tap", "Last"], ["expect", "last"], ["tap", "Home"], ["tap", "Turn"], ["expect", "other home"],
              ["tap", "More"], ["expect", "more more"]])

    def test_an_overflow_menu_stands_in_the_bar(self):
        self.exercise("""
            struct Root: View {
                @State private var isOn = false
                var body: some View {
                    NavigationStack {
                        Text(isOn ? "on" : "off").toolbar {
                            ToolbarItem { Button("Add") {} }.visibilityPriority(.high)
                            ToolbarOverflowMenu { Toggle("Totals", isOn: $isOn) }
                        }
                    }
                }
            }
        """, [["tap", "More"], ["tap", "Totals"], ["expect", "on"]])

    def test_a_bar_item_without_the_shared_background_has_no_glass(self):
        _, trees = self.exercise("""
            struct Root: View {
                @State private var isShown = true
                var body: some View {
                    NavigationStack {
                        Text("Page").toolbar {
                            ToolbarItem(placement: .topBarLeading) { Button("One") {} }
                            ToolbarItem(placement: .topBarLeading) { Button("Two") {} }
                                .sharedBackgroundVisibility(isShown ? .visible : .hidden)
                            ToolbarItem(placement: .topBarTrailing) { Button("Turn") { isShown.toggle() } }
                        }
                    }
                }
            }
        """, [["tap", "Turn"], ["tap", "Two"], ["expect", "Two"]])
        before, after = (render(trees[step], phone=True) for step in (0, 1))
        places = self.places(trees[1])
        self.assertGreater(places["Two"][0], places["One"][0] + places["One"][2])
        glasses = [re.findall(r'<rect x="[-0-9.]+" y="[-0-9.]+" width="[-0-9.]+" height="44"', picture) for picture in (before, after)]
        self.assertEqual([len(found) for found in glasses], [2, 2])
        self.assertNotEqual(*glasses)

    def test_labels_of_bar_buttons_with_a_look_of_their_own(self):
        """The places are those of BarLabels, except that the plain button at the end is 40 high there and starts at 64."""
        _, trees = self.exercise("""
            struct Root: View {
                @State private var page = 0
                var pill: some View { Text("Save").bold().foregroundColor(.white).padding(10).background(Color.green).frame(height: 30).cornerRadius(15) }
                @ViewBuilder var item: some View {
                    switch page {
                    case 0: Button {} label: { pill }
                    case 1: Button {} label: { Image(systemName: "plus").frame(width: 60, height: 60).accessibilityLabel("Save") }
                    case 2: Button {} label: { Text("Save").padding(.horizontal, 20) }
                    case 3: Button("Save") {}.padding(.horizontal, 20)
                    case 4: Button("Save") {}.background(Color.green)
                    default: Button {} label: { pill }.buttonStyle(.plain)
                    }
                }
                var body: some View {
                    NavigationStack {
                        Button("Next") { page += 1 }.toolbar { ToolbarItem(placement: .topBarTrailing) { item } }
                    }
                }
            }
        """, [["expect", "Save"], *[["tap", "Next"]] * 5])
        boxes, trees = [], list(trees.values())
        self.assertEqual(len(trees), 6)
        for tree in trees:
            place, = [item["rect"] for item in layout.positions(tree) if "Save" in (item["title"], item.get("label"))]
            boxes.append(place)
        # Texts are the width of "Save" here, and 24 points of room beside it.
        for box, (right, height, room) in zip(boxes, ((382, 36, 44), (382, 36, None), (382, 36, 64), (362, 36, 24), (382, 36, 24), (382, 36, 20))):
            self.assertAlmostEqual(box[0] + box[2], right, delta=0.7)
            self.assertAlmostEqual(box[3], height, delta=0.7)
            if room is None:
                self.assertAlmostEqual(box[2], 64, delta=0.7)
            else:
                self.assertAlmostEqual(box[2] - room, 38, delta=3)
        for index, shown in enumerate((True, False, False, False, True, True)):
            self.assertEqual("#34c759" in render(trees[index], phone=True), shown)

    def test_a_view_above_the_tab_bar(self):
        """The places are those of the recording BottomAccessory."""
        _, trees = self.exercise("""
            struct Shown: View {
                @Environment(\\.tabViewBottomAccessoryPlacement) private var placement
                var body: some View {
                    HStack { Text(placement == .expanded ? "Playing" : "Other"); Spacer(); Button("Stop") {} }.padding(.horizontal, 14)
                }
            }
            struct Root: View {
                @State private var isOn = true
                var body: some View {
                    TabView {
                        Tab("Home", systemImage: "house") { Button("Turn") { isOn.toggle() } }
                        Tab("Other", systemImage: "star") { Text("Second") }
                    }
                    .tabViewBottomAccessory(isEnabled: isOn) { Shown() }
                }
            }
        """, [["tap", "Turn"], ["absent", "Playing"], ["tap", "Turn"], ["tap", "Other"], ["expect", "Playing"]])
        with_view, without = self.places(trees[0]), self.places(trees[1])
        for name, apples in (("Playing", (35, 748.83, 55, 20.33)), ("Stop", (331.33, 749, 35.67, 20)), ("Home", (25, 795, 176, 54)), ("Other", (201, 795, 176, 54))):
            for ours, theirs in zip(with_view[name], apples):
                self.assertAlmostEqual(ours, theirs, delta=1.7)
        self.assertEqual([without[name][0] for name in ("Home", "Other")], [111, 197])
        self.assertAlmostEqual(without["Turn"][1] - with_view["Turn"][1], 28, delta=0.4)

    def test_a_pinned_item_stands_right_of_the_overflow_menu(self):
        """The places are those of OverflowMenus."""
        _, trees = self.exercise("""
            struct Root: View {
                var body: some View {
                    NavigationStack {
                        Text("Page").toolbar {
                            ToolbarItem(placement: .topBarPinnedTrailing) { Button("Settings", systemImage: "gear") {} }
                            ToolbarOverflowMenu { Button("About", systemImage: "info") {} }
                            ToolbarItem(placement: .topBarLeading) { Button("Both", systemImage: "star") {}.labelStyle(.titleAndIcon) }
                        }
                    }
                }
            }
        """, [["expect", "More"], ["expect", "Settings"], ["tap", "More"], ["expect", "About"]])
        self.assertGreater(self.places(trees[0])["Both"][2], 60)
        places = {item.get("label") or item["title"]: item["rect"] for item in layout.positions(trees[0])}
        for name, apples in (("More", (285, 66, 38, 36)), ("Settings", (339, 66, 43, 36))):
            for ours, other in zip(places[name], apples):
                self.assertAlmostEqual(ours, other, delta=0.7)

    def test_toolbar_spacers_part_the_glass(self):
        """The first bar is that of ToolbarPlaces, as wide as the texts are here."""
        _, trees = self.exercise("""
            struct Root: View {
                @State private var page = 0
                var body: some View {
                    NavigationStack {
                        Button("Next") { page += 1 }.toolbar {
                            ToolbarItemGroup(placement: .topBarTrailing) { Button("G1") {}; Button("G2") {} }
                            if page == 0 { ToolbarSpacer(.fixed, placement: .topBarTrailing) }
                            ToolbarItem(placement: .topBarTrailing) { Button("G3") {} }
                            ToolbarSpacer(placement: .topBarTrailing)
                            ToolbarItem(placement: .bottomBar) { Button("B1") {} }
                            ToolbarSpacer(page == 0 ? .flexible : .fixed, placement: .bottomBar)
                            ToolbarItem(placement: .bottomBar) { Button("B2") {} }
                        }
                    }
                }
            }
        """, [["expect", "G3"], ["tap", "Next"]])
        first, second = (self.places(tree) for tree in list(trees.values())[-2:])
        def gap(places, left, right):
            return places[right][0] - places[left][0] - places[left][2]
        self.assertAlmostEqual(first["G3"][0] + first["G3"][2], 382, delta=0.7)
        self.assertAlmostEqual(gap(first, "G1", "G2"), 17, delta=1)
        self.assertAlmostEqual(gap(first, "G2", "G3"), 20, delta=0.7)
        self.assertAlmostEqual(gap(second, "G2", "G3"), 16, delta=0.7)
        self.assertGreater(gap(first, "B1", "B2"), 200)
        self.assertAlmostEqual(gap(second, "B1", "B2"), 22, delta=0.7)

    def test_symbols_in_bars_stand_where_they_were_recorded(self):
        """The places are those of ToolbarSpaces and ToolbarPlaces."""
        _, trees = self.exercise("""
            struct Root: View {
                @State private var page = 0
                var star: some View { Button("Star", systemImage: "star") { page += 1 } }
                var heart: some View { Button("Heart", systemImage: "heart") {} }
                var body: some View {
                    TabView {
                        NavigationStack {
                            Text("Page \\(page)").toolbar {
                                ToolbarItem(placement: .topBarTrailing) { star }
                                if page > 0 { ToolbarSpacer(page == 1 ? .fixed : .flexible, placement: .topBarTrailing) }
                                ToolbarItem(placement: .topBarTrailing) { heart }
                                ToolbarItem(placement: .bottomBar) { Button("Low", systemImage: "star") {} }
                                if page > 0 { ToolbarSpacer(page == 1 ? .fixed : .flexible, placement: .bottomBar) }
                                ToolbarItem(placement: .bottomBar) { Button("Lower", systemImage: "heart") {} }
                            }
                        }.tabItem { Text("One") }
                    }
                }
            }
        """, [["expect", "Page 0"], ["tap", "Star"], ["tap", "Star"], ["expect", "Page 2"]])
        for tree, expected in zip((trees[0], trees[2], trees[3]), (
            {"Star": (282.67, 66, 42.33, 36), "Heart": (341, 66, 41, 36), "Low": (150.33, 803, 44.33, 38), "Lower": (208.67, 803, 43, 38)},
            {"Star": (290, 66, 36, 36), "Heart": (346, 66, 36, 36), "Low": (152, 803, 38, 38), "Lower": (212, 803, 38, 38)},
            {"Star": (290, 66, 36, 36), "Heart": (346, 66, 36, 36), "Low": (33, 803, 38, 38), "Lower": (331, 803, 38, 38)},
        )):
            places = {item.get("label") or item["title"]: item["rect"] for item in layout.positions(tree)}
            for name, place in expected.items():
                for ours, apples in zip(places[name], place):
                    self.assertAlmostEqual(ours, apples, delta=1, msg=f"{name} {places[name]} {place}")

    def test_a_subtitle_stands_under_the_title(self):
        """The places are those of Subtitles."""
        _, trees = self.exercise("""
            struct Root: View {
                @State private var page = 0
                var next: some View { Button("Next") { page += 1 } }
                var body: some View {
                    NavigationStack {
                        switch page {
                        case 0: List { next }.navigationTitle("Large").navigationSubtitle("Below large").navigationSubtitle("Outer")
                        case 1: List { next }.navigationTitle("Inline").navigationSubtitle("Below inline").navigationBarTitleDisplayMode(.inline)
                        case 2:
                            List { next }.navigationTitle("Title").navigationBarTitleDisplayMode(.inline)
                                .navigationSubtitle(Text("A much longer subtitle that needs all of the room it can get").bold())
                                .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Save") {} } }
                        case 3: List { next }.navigationSubtitle("Alone")
                        default: List { Text("Row") }.navigationTitle("Outer").navigationSubtitle("")
                        }
                    }
                }
            }
        """, [["expect", "Below large"], ["absent", "Outer"], ["tap", "Next"], ["expect", "Below inline"], ["tap", "Next"], ["tap", "Next"], ["tap", "Next"]])
        pages = [self.places(trees[step]) for step in sorted(trees)]
        pages = [page for index, page in enumerate(pages) if not index or page != pages[index - 1]]
        for page, apples in zip(pages, (
            {"Large": (16, 122.67, 90, 40.67), "Below large": (16.17, 161, 62.33, 13.33), "Next": (16, 187.33, 370, 52)},
            {"Inline": (181.67, 67.67, 38.67, 18.33), "Below inline": (167.33, 85.67, 67.33, 14.67), "Next": (16, 151, 370, 52)},
            {"Title": (16, 67.67, 31.67, 18.33), "A much longer subtitle that needs all of the room it can get": (16, 85.67, None, 14.67)},
            {"Next": (16, 97, 370, 52)},
            {"Outer": (16, 119.67, 90.33, 40.67), "Row": (16, 168, 370, 52)},
        ), strict=True):
            for name, place in apples.items():
                for ours, theirs in zip(page[name], place):
                    # A text that is cut off ends up to 4 points earlier here.
                    if theirs is not None:
                        self.assertAlmostEqual(ours, theirs, delta=1.1, msg=name)
        self.assertNotIn("Alone", pages[3])

    def test_a_bare_bar_item_reaches_the_margin(self):
        """The places are those of ToolbarGroups."""
        _, trees = self.exercise("""
            struct Root: View {
                var body: some View {
                    NavigationStack {
                        Text("Page").toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Bare") {} }.sharedBackgroundVisibility(.hidden) }
                    }
                }
            }
        """, [["expect", "Bare"]])
        for ours, apples in zip(self.places(trees[0])["Bare"], (318, 66, 68, 36)):
            self.assertAlmostEqual(ours, apples, delta=0.7)

    def test_an_item_that_shows_nothing_gets_no_glass(self):
        _, trees = self.exercise("""
            struct Root: View {
                @State private var count = 0
                var body: some View {
                    NavigationStack {
                        Text("Books").navigationTitle("Library").toolbar {
                            ToolbarItem(placement: .topBarLeading) { if count > 0 { Text("Count") } }
                            ToolbarItem(placement: .topBarTrailing) { Button("Add") { count += 1 } }
                        }
                    }
                }
            }
        """, [["tap", "Add"], ["expect", "Count"]])
        self.assertEqual([[item["slot"] for item in trees[step][0]["children"][0]["children"] if "slot" in item] for step in (0, 1)],
                         [["trailing"], ["leading", "trailing"]])

    def test_a_visible_background_colors_the_bar_as_recorded(self):
        """Colors of the bar and its title from the recordings BarFills and TabFills."""
        _, trees = self.exercise("""
            struct Look: ViewModifier {
                let page: Int
                func body(content: Content) -> some View {
                    switch page {
                    case 0: content.toolbarBackground(Color.red, for: .navigationBar)
                    case 1: content.toolbarBackground(Color.red, for: .navigationBar).toolbarBackground(.visible, for: .navigationBar)
                    case 2: content.toolbarBackground(.red).toolbarBackgroundVisibility(.visible).toolbarColorScheme(.dark)
                    case 3: content.toolbarBackground(.hidden, for: .navigationBar)
                    case 4: content.toolbarColorScheme(.dark, for: .navigationBar)
                    case 5: content.toolbarBackground(.visible, for: .navigationBar).toolbarColorScheme(.dark, for: .navigationBar)
                    case 6: content.toolbarBackground(Color.red, for: .navigationBar).toolbarBackground(Color.green, for: .navigationBar).toolbarBackground(.visible, for: .navigationBar)
                    default: content.toolbarBackground(Color.red, for: .tabBar).toolbarBackground(.visible, for: .tabBar)
                    }
                }
            }
            struct Root: View {
                @State private var page = 0
                @State private var isLarge = false
                var body: some View {
                    NavigationStack {
                        VStack { Button("Next") { page += 1 }; Button("Large") { isLarge.toggle() } }
                            .navigationTitle("Bars").navigationBarTitleDisplayMode(isLarge ? .large : .inline).modifier(Look(page: page))
                    }
                }
            }
        """, [["tap", "Next"], ["tap", "Large"], ["tap", "Large"], ["tap", "Next"], *[["tap", "Next"]] * 5, ["expect", "Bars"]])
        def drawn(step):
            svg = render(trees[step], phone=True)
            bar = re.search(r'<rect x="0" y="0" width="402" height="116" rx="0" fill="(#\w+)"/>', svg)
            return bar and bar[1], re.search(r'<text fill="(#\w+)"', svg)[1]
        self.assertEqual({step: drawn(step) for step in trees}, {
            0: (None, "#000000"), 1: ("#ff383c", "#000000"), 2: ("#ff383c", "#000000"), 3: ("#ff383c", "#000000"),
            4: ("#ff4245", "#ffffff"), 5: (None, "#000000"), 6: (None, "#000000"),
            7: (None, "#ffffff"), 8: ("#34c759", "#000000"), 9: (None, "#000000"),
        })

    def test_tabs_are_built_on_the_first_visit_and_keep_state(self):
        log, trees = self.exercise("""
            struct Page: View {
                let name: String
                @Binding var selection: String
                @State private var count = 0
                var body: some View {
                    VStack { Text("\\(name) \\(count)"); Button("Add") { count += 1 }; Button("Third") { selection = "c" }; Button("Lost") { selection = "x" } }
                        .onAppear { print("appear \\(name)") }.onDisappear { print("disappear \\(name)") }
                }
            }
            struct Root: View {
                @State private var selection = "a"
                var body: some View {
                    TabView(selection: $selection) {
                        Page(name: "a", selection: $selection).tabItem { Label("Home", systemImage: "house") }.tag("a")
                        Page(name: "b", selection: $selection).tag("b").tabItem { Image(systemName: "star"); Text("Search") }
                        Page(name: "c", selection: $selection).tabItem { Text("Last") }.tag("c").onAppear { print("tab c") }
                    }
                }
            }
        """, [["tap", "Add"], ["tap", "Search"], ["absent", "a 1"], ["expect", "b 0"], ["tap", "Home"], ["expect", "a 1"],
              ["tap", "Third"], ["expect", "c 0"], ["tap", "Lost"], ["expect", "a 1"]])
        self.assertEqual(sorted(log), sorted(["appear a", "appear b", "disappear a", "appear a", "disappear b", "appear c", "tab c", "disappear a", "appear a", "disappear c"]))
        self.assertEqual(log[0], "appear a")
        found = self.places(trees[0])
        for title, x in (("Home", 68), ("Search", 154), ("Last", 240)):
            self.assertEqual(found[title], [x, 795, 94, 54])
        self.assertIn(">Home</tspan>", render(trees[0], phone=True))

    def test_values_and_tabs_without_selection(self):
        self.exercise("""
            struct Root: View {
                @State private var tab = 1
                var body: some View {
                    VStack {
                        TabView(selection: $tab) {
                            Tab("One", systemImage: "1.circle", value: 1) { Text("First") }
                            Tab("Two", systemImage: "2.circle", value: 2) { Text("Second \\(tab)") }
                        }
                        TabView { Text("Left").tabItem { Text("L") }; Text("Right").tabItem { Text("R") } }
                    }
                }
            }
        """, [["expect", "First"], ["expect", "Left"], ["absent", "Right"], ["tap", "Two"], ["expect", "Second 2"], ["tap", "R"],
              ["expect", "Right"], ["absent", "Left"]])

    def test_the_search_tab_stands_last(self):
        """As in Apple's RoleTabs recording: the first tab in the code is shown, and the bar puts it last."""
        _, trees = self.exercise("""
            struct Root: View {
                @State private var tab = 3
                var body: some View {
                    TabView(selection: $tab) {
                        Tab(value: 3, role: .search) { Text("Looking \\(tab)") }
                        Tab("One", systemImage: "star", value: 1) { Text("First") }
                        Tab("Two", systemImage: "heart", value: 2, role: nil) { Text("Second") }
                    }
                }
            }
        """, [["expect", "Looking 3"], ["tap", "Two"], ["expect", "Second"], ["tap", "Search"], ["expect", "Looking 3"]])
        found = self.places(trees[0])
        for title, x in (("One", 68), ("Two", 154), ("Search", 240)):
            self.assertEqual(found[title], [x, 795, 94, 54])

    def test_tool_bar_places(self):
        _, trees = self.exercise("""
            struct Page: View {
                @Environment(\\.dismiss) private var dismiss
                @Binding var log: String
                var body: some View {
                    NavigationStack {
                        Text("Body").navigationTitle("Form").navigationBarTitleDisplayMode(.inline).toolbar {
                            ToolbarItem(placement: .confirmationAction) { Button("Done") { log = "done"; dismiss() } }
                            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                        }
                    }
                }
            }
            struct Root: View {
                @State private var log = "none"
                @State private var sheet = false
                var body: some View {
                    NavigationStack {
                        VStack { Text(log); Button("Sheet") { sheet = true } }
                            .navigationTitle("Bars").navigationBarTitleDisplayMode(.inline)
                            .toolbar {
                                ToolbarItem(placement: .topBarLeading) { Button("Lead") { log = "lead" } }
                                ToolbarItem(placement: .topBarTrailing) { Button("Trail") { log = "trail" } }
                                ToolbarItem(placement: .bottomBar) { Button("Bottom") { log = "bottom" } }
                                ToolbarItem(placement: .principal) { Text("Principal") }
                                ToolbarItem { Button("Bare") { log = "bare" } }
                            }
                            .sheet(isPresented: $sheet) { Page(log: $log) }
                    }
                }
            }
        """, [["absent", "Bars"], ["tap", "Lead"], ["expect", "lead"], ["tap", "Bottom"], ["expect", "bottom"], ["tap", "Sheet"],
              ["absent", "Lead"], ["tap", "Done"], ["expect", "done"]])
        # Estimated text widths move the inner edges, so only the outer ones are exact.
        found = self.places(trees[0])
        self.assertEqual(found["Lead"][:2], [20, 66])
        self.assertAlmostEqual(found["Trail"][0] + found["Trail"][2], 382, delta=0.1)
        self.assertLess(found["Bare"][0], found["Trail"][0])
        self.assertAlmostEqual(found["Principal"][1], 73.83, delta=0.1)
        self.assertAlmostEqual(found["Bottom"][1], 804, delta=0.1)
        self.assertAlmostEqual(found["none"][1], 430.67, delta=1)
        sheet = self.places(trees[6])
        self.assertEqual(sheet["Cancel"][:2], [20, 82])
        self.assertAlmostEqual(sheet["Done"][0] + sheet["Done"][2], 382, delta=0.1)
        self.assertAlmostEqual(sheet["Body"][1], 475.83, delta=0.1)

    def test_bottom_items_without_a_navigation_stack(self):
        _, trees = self.exercise("""
            struct Barred: View {
                let name: String
                var body: some View {
                    Text("Body \\(name)").toolbar { ToolbarItem(placement: .bottomBar) { Button("Below \\(name)") {} } }
                }
            }
            struct Root: View {
                @State private var tabs = false
                var body: some View {
                    if tabs {
                        TabView {
                            Barred(name: "tab").tabItem { Text("One") }
                            NavigationStack { Barred(name: "other") }.tabItem { Text("Two") }
                        }
                    } else {
                        VStack { Button("Next") { tabs = true }; Barred(name: "plain") }
                    }
                }
            }
        """, [["expect", "Below plain"], ["tap", "Next"], ["absent", "Below other"], ["tap", "Two"], ["absent", "Below tab"]])
        for step, name, y in ((0, "plain", 798), (2, "tab", 749), (4, "other", 804)):
            x, top, width, height = self.places(trees[step])[f"Below {name}"]
            self.assertAlmostEqual(top, y, delta=0.1)
            self.assertAlmostEqual(x + width / 2, 201, delta=0.1)
            self.assertEqual(height, 36)

    def test_items_that_no_bar_shows(self):
        source = """
            struct Barred: View {
                let name: String
                var body: some View {
                    Text("Body \\(name)").toolbar {
                        Button("Plain \\(name)") {}
                        ToolbarItem(placement: .bottomBar) { Button("Below \\(name)") {} }
                    }
                }
            }
            struct Root: View {
                @State private var shown = false
                var body: some View {
                    NavigationStack {
                        VStack { Button("Open") { shown = true }; Barred(name: "stack") }
                            .sheet(isPresented: $shown) { Barred(name: "sheet") }
                    }
                }
            }
        """
        self.exercise(source, [["expect", "Plain stack"], ["tap", "Open"], ["absent", "Plain sheet"], ["expect", "Below sheet"],
                               ["tap", "vphone.dismiss"], ["expect", "Plain stack"], ["absent", "Plain sheet"]])
        for last, explained in ((["tap", "Plain sheet"], True), (["expect", "Plain sheet"], True), (["tap", "Other"], False)):
            with self.assertRaises(AssertionError) as failure:
                self.exercise(source, [["expect", "Open"], *([["tap", "Open"]] if explained else []), last])
            self.assertEqual("without a NavigationStack around it" in str(failure.exception), explained)

    def test_keyboard_items_need_no_navigation_stack(self):
        self.exercise("""
            struct Root: View {
                @State private var note = ""
                @FocusState private var editing: Bool
                var body: some View {
                    TextField("Note", text: $note).focused($editing).toolbar {
                        ToolbarItemGroup(placement: .keyboard) { Button("Done") { editing = false } }
                    }
                }
            }
        """, [["absent", "Done"], ["enter", "Note", "x"], ["expect", "Done"], ["tap", "Done"], ["absent", "Done"]])

    def test_hidden_bars_and_own_content(self):
        self.exercise("""
            struct Items: ToolbarContent {
                let add: () -> Void
                var body: some ToolbarContent {
                    ToolbarItemGroup(placement: .primaryAction) { Button("Plus", action: add); Button("Other") {} }
                }
            }
            struct Root: View {
                @State private var count = 0
                @State private var note = ""
                @FocusState private var editing: Bool
                var body: some View {
                    NavigationStack {
                        VStack {
                            Text("Count \\(count)")
                            TextField("Note", text: $note).focused($editing)
                            NavigationLink("Open") {
                                VStack { Text("Inside") }.navigationTitle("Hidden").navigationBarBackButtonHidden().toolbar(.hidden, for: .navigationBar)
                            }
                        }
                        .toolbar { Items { count += 1 }; ToolbarItem(placement: .keyboard) { Button("Finish") { editing = false } } }
                    }
                }
            }
        """, [["tap", "Plus"], ["expect", "Count 1"], ["absent", "Finish"], ["enter", "Note", "a"], ["tap", "Finish"], ["absent", "Finish"],
              ["tap", "Open"], ["expect", "Inside"], ["absent", "Hidden"], ["absent", "Back"]])

    def test_badges(self):
        _, trees = self.exercise("""
            struct Root: View {
                @State private var count = 3
                private let none: String? = nil
                var body: some View {
                    TabView {
                        NavigationStack {
                            List {
                                Button("Clear") { count = 0 }
                                Text("Inbox").badge(count)
                                Text("Drafts").badge("New")
                                Label("Junk", systemImage: "trash").badge("Few")
                                Text("Sent").badge(none)
                                NavigationLink("Trash") { Text("Trash page") }.badge(Text("Old"))
                            }
                        }
                        .tabItem { Label("Mail", systemImage: "envelope") }.badge(count)
                        Text("Second page").badge("Hot").tabItem { Text("News") }
                    }
                }
            }
        """, [["value", "Inbox", "3"], ["value", "Trash", "Old"], ["value", "Mail", "3 items"], ["value", "News", "Hot"], ["value", "Junk", "Few"],
              ["tap", "Clear"], ["value", "Mail", "selected"], ["tap", "News"], ["expect", "Second page"]])

        def badges(nodes):
            for node in nodes:
                if "badge" in node:
                    yield node.get("title"), node["badge"]
                yield from badges(node.get("children", ()))

        self.assertEqual(dict(badges(trees[0])), {None: "Few", "Inbox": "3", "Drafts": "New", "Trash": "Old", "Mail": "3", "News": "Hot"})
        self.assertEqual(dict(badges(trees[6])), {None: "Few", "Drafts": "New", "Trash": "Old", "News": "Hot"})
        self.assertEqual(dict(badges(trees[8]))["News"], "Hot")
        # A row is as high with a badge as without, and its badge is no element of its own.
        found = self.places(trees[0])
        self.assertEqual({found[title][3] for title in ("Clear", "Inbox", "Sent", "Trash")}, {52})
        self.assertNotIn("New", found)
        self.assertIn(">New</tspan>", render(trees[0], phone=True))
        # A tab keeps its symbol, though checks don't read it as the value.
        mail = next(node for node in trees[6][0]["children"][-1]["children"] if node.get("title") == "Mail")
        self.assertEqual(mail.get("value"), "envelope")
        shown = render(trees[6], phone=True)
        del mail["value"]
        self.assertNotEqual(render(trees[6], phone=True), shown)

    def test_picker_tags_and_title_mode(self):
        _, trees = self.exercise("""
            enum Size: String { case small, large }
            struct Scheme: View { @Environment(\\.colorScheme) private var scheme; var body: some View { Text(scheme == .dark ? "dark" : "light") } }
            struct Root: View {
                @State private var size = Size.small
                @State private var page: Int? = 1
                var body: some View {
                    NavigationView {
                        VStack {
                            Picker("Size", selection: $size) { Text("S").tag(Size.small); Text("L").tag(Size.large) }.pickerStyle(.segmented)
                            Picker(selection: $page, label: Text("Page")) {
                                ForEach(1..<3) { Text("Page \\($0)").tag(Optional($0)) }
                            }
                            Text("\\(size.rawValue) \\(page ?? 0)")
                            Scheme().preferredColorScheme(.dark)
                        }.navigationBarTitle("Title", displayMode: .inline).navigationBarItems(trailing: Button("Go") { page = nil })
                    }
                }
            }
        """, [["expect", "small 1"], ["tap", "L"], ["tap", "Page"], ["tap", "Page 2"], ["expect", "large 2"], ["value", "Page", "Page 2"],
              ["expect", "dark"], ["tap", "Go"], ["expect", "large 0"]])
        self.assertAlmostEqual(self.places(trees[0])["Title"][1], 73.83, delta=0.1)


if __name__ == "__main__":
    unittest.main()
