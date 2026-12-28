"""Picker styles and paged tabs. Expected places and printed lines come from recordings of Apple's simulator."""

import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import test_vphone_dswift_bars as bars
from render import render


class Pages(unittest.TestCase):
    setUpClass = classmethod(bars.Bars.setUpClass.__func__)
    exercise, places = bars.Bars.exercise, bars.Bars.places

    def near(self, found, expected):
        for title, box in expected.items():
            for ours, theirs in zip(found[title], box):
                self.assertAlmostEqual(ours, theirs, delta=1, msg=title)

    def test_picker_styles(self):
        log, trees = self.exercise("""
            struct Root: View {
                @State private var size = 2
                @State private var step = 0
                var body: some View {
                    VStack(spacing: 10) {
                        Text("size \\(size) step \\(step)")
                        Button("Next") { step += 1 }
                        switch step {
                        case 0: picker.pickerStyle(SegmentedPickerStyle())
                        case 1: picker.pickerStyle(.menu)
                        case 2: picker.pickerStyle(.wheel)
                        case 3: VStack { picker; picker.pickerStyle(.menu) }.pickerStyle(.segmented)
                        default: HStack { Text("Beside"); picker.pickerStyle(.segmented).frame(width: 200) }
                        }
                    }.padding().onChange(of: size) { print("size \\(size)") }
                }
                private var picker: some View {
                    Picker("Size", selection: $size) { Text("Small").tag(1); Text("Medium").tag(2); Text("Extra large").tag(3) }
                }
            }
        """, [["value", "Medium", "selected"], ["absent", "Size"], ["tap", "Small"], ["value", "Small", "selected"], ["tap", "Next"],
              ["value", "Size", "Small"], ["tap", "Next"], ["tap", "Medium"], ["value", "Medium", "selected"], ["tap", "Small"],
              ["tap", "Next"], ["value", "Small", "selected"], ["value", "Size", "Small"], ["tap", "Next"]])
        self.assertEqual(log, ["size 1", "size 2", "size 1"])
        self.near(self.places(trees[0]), {"Next": [183.33, 435.67, 35.67, 20.33], "Small": [16, 466, 123.33, 32],
                                          "Medium": [139.33, 466, 123.33, 32], "Extra large": [262.67, 466, 123.33, 32]})
        self.near(self.places(trees[5]), {"Size": [160, 464.33, 82, 34.33]})
        self.near(self.places(trees[7]), {"Next": [183.33, 343, 35.67, 20.33], "Small": [176, 468.67, 50, 25.33]})
        self.near(self.places(trees[14]), {"Beside": [71.17, 471.17, 51.67, 20.33], "Small": [130.67, 466, 66.78, 32], "Medium": [197.44, 466, 66.78, 32]})
        for tree in trees.values():
            render(tree, phone=True)

    def test_picker_styles_in_a_form(self):
        _, trees = self.exercise("""
            struct Root: View {
                @State private var choice = 1
                @State private var symbol = "star"
                var body: some View {
                    NavigationStack {
                        Form {
                            Button("Next") { choice = 1 }
                            Section("Pickers") {
                                Picker("Menu", selection: $choice) { choices }
                                Picker("Link", selection: $choice) { choices }.pickerStyle(.navigationLink)
                                Picker("Segments", selection: $choice) { Text("A").tag(1); Text("B").tag(2) }.pickerStyle(.segmented)
                            }
                            Picker("Inline", selection: $choice) { Text("In").tag(1); Text("Out").tag(2) }.pickerStyle(.inline)
                            Section("Held") {
                                Picker("Inside", selection: $choice) { Text("Up").tag(1); Text("Down").tag(2) }.pickerStyle(.inline)
                                Picker("Symbol", selection: $symbol) { Image(systemName: "star").tag("star"); Image(systemName: "moon").tag("moon") }
                                    .pickerStyle(.segmented)
                            }
                        }.navigationTitle("Controls")
                    }
                }
                @ViewBuilder private var choices: some View { Text("One").tag(1); Text("Two").tag(2) }
            }
        """, [["value", "Menu", "One"], ["value", "Link", "One"], ["value", "In", "selected"], ["tap", "Out"], ["value", "B", "selected"],
              ["value", "Down", "selected"], ["value", "Link", "Two"], ["tap", "moon"], ["value", "moon", "selected"],
              ["tap", "Menu"], ["tap", "One"], ["value", "Menu", "One"]])
        found = self.places(trees[0])
        # The recorded form has five more rows' heights between these views, so only their places in the section are compared.
        top = found["Pickers"][1]
        self.near({title: [x, y - top, w, h] for title, (x, y, w, h) in found.items()}, {
            "Menu": [36, 287 - 237.67, 330, 34.33], "Link": [16, 330 - 237.67, 370, 52], "A": [36, 397 - 237.67, 165, 32],
            "B": [201, 397 - 237.67, 165, 32], "Inline": [16, 460.33 - 237.67, 370, 40.33], "In": [16, 500.67 - 237.67, 370, 52],
            "Out": [16, 552.67 - 237.67, 370, 52]})

    def test_picker_labels(self):
        _, trees = self.exercise("""
            struct Root: View {
                @State private var size = 2
                @State private var isForm = false
                var body: some View {
                    VStack(spacing: 10) {
                        Text("size \\(size)")
                        Button("Next") { isForm = true }
                        if isForm {
                            Form {
                                Picker(selection: $size, label: Text("Old label")) { options }
                                Picker(selection: $size) { options } label: { Label("New label", systemImage: "star") }
                                Picker(selection: $size) { options } label: { Text("Title"); Text("Subtitle") }
                                Picker("Current", selection: $size) { options } currentValueLabel: { Text("Now \\(size)") }
                            }
                        } else {
                            Picker(selection: $size) { options } label: { Label("New label", systemImage: "star") }
                            Picker(selection: $size, label: HStack { Text("Two"); Text("parts") }) { options }
                        }
                    }
                }
                @ViewBuilder private var options: some View { Text("Small").tag(1); Text("Medium").tag(2); Text("Large").tag(3) }
            }
        """, [["value", "New label", "Medium"], ["value", "Two, parts", "Medium"], ["tap", "New label"], ["tap", "Large"],
              ["value", "New label", "Large"], ["tap", "New label"], ["tap", "Medium"], ["tap", "Next"],
              ["value", "New label", "Medium"], ["value", "Title, Subtitle", "Medium"], ["value", "Current", "Now 2"]])
        self.near({title: box[2:] for title, box in self.places(trees[0]).items()}, {"New label": [102, 34.33], "Two, parts": [102, 34.33]})
        self.near(self.places(trees[8]), {"Next": [183.33, 92.33, 35.67, 20.33], "Old label": [36, 166.67, 330, 34.33], "New label": [36, 218.67, 330, 34.33],
                                          "Title, Subtitle": [36, 276.67, 330, 42.33], "Current": [36, 343, 330, 34.33]})
        for tree in trees.values():
            render(tree, phone=True)

    def test_pages(self):
        log, trees = self.exercise("""
            struct Leaf: View {
                let name: String
                @State private var count = 0
                var body: some View {
                    VStack { Text("\\(name) count \\(count)"); Button("Add \\(name)") { count += 1 } }
                        .onAppear { print("appear \\(name)") }.onDisappear { print("disappear \\(name)") }
                }
            }
            struct Root: View {
                @State private var page = 1
                @State private var style = 0
                var body: some View {
                    VStack(spacing: 0) {
                        Text("page \\(page) style \\(style)")
                        HStack { Button("Third") { page = 3 }; Button("First") { page = 1 }; Button("Style") { style += 1 } }
                        switch style {
                        case 0: pages.tabViewStyle(.page)
                        case 1: pages.tabViewStyle(PageTabViewStyle(indexDisplayMode: .never))
                        default: pages.tabViewStyle(.page).indexViewStyle(PageIndexViewStyle(backgroundDisplayMode: .always)).frame(height: 200)
                        }
                    }.onChange(of: page) { print("page \\(page)") }
                }
                private var pages: some View {
                    TabView(selection: $page) {
                        Leaf(name: "one").tag(1)
                        Leaf(name: "two").tabItem { Label("Two", systemImage: "star") }.tag(2)
                        Leaf(name: "three").tag(3)
                    }
                }
            }
        """, [["value", "page dots", "1 of 3"], ["absent", "Two"], ["tap", "Add one"], ["swipe", "one count 1", "left"], ["value", "page dots", "2 of 3"],
              ["swipe", "two count 0", "left"], ["swipe", "three count 0", "left"], ["tap", "First"], ["expect", "one count 1"], ["tap", "Third"],
              ["tap", "Style"], ["absent", "page dots"], ["tap", "First"], ["swipe", "one count 0", "left"], ["tap", "Style"]])
        self.assertEqual(log, [
            "appear one", "appear two", "page 2", "disappear one", "appear three", "page 3", "disappear two",
            "page 1", "disappear three", "appear one", "page 3", "disappear one", "appear three", "disappear three", "appear three",
            "page 1", "disappear three", "appear one", "appear two", "page 2", "disappear one", "disappear two", "appear two"])
        self.near(self.places_and_dots(trees[0]), {"one count 0": [155.5, 450, 91, 20.33], "Add one": [169.33, 472.33, 63.33, 20.33],
                                                   "page dots": [0, 799, 402, 29]})
        self.near(self.places_and_dots(trees[15]), {"two count 0": [155.83, 450, 90.33, 20.33], "page dots": [0, 530.33, 402, 29]})
        for tree in trees.values():
            render(tree, phone=True)

    def places_and_dots(self, tree):
        list(bars.layout.checked(tree))
        return {item.get("title", item.get("label")): item["rect"] for item in bars.layout.positions(tree)}

    def test_a_drag_turns_a_page_unless_a_gesture_takes_it(self):
        _, log = self.exercise("""
            struct Root: View {
                @State private var page = 1
                var body: some View {
                    TabView(selection: $page) {
                        Text("one").tag(1)
                        VStack { Text("two"); Text("Mine").gesture(DragGesture().onEnded { print("dragged \\(Int($0.translation.width))") }) }.tag(2)
                        Text("three").tag(3)
                    }.tabViewStyle(.page).onChange(of: page) { print("page \\(page)") }
                }
            }
        """, [["drag", "one", "-30 0"], ["drag", "one", "-190 0"], ["expect", "two"], ["drag", "Mine", "-190 0"], ["expect", "two"], ["drag", "two", "-120 190"],
              ["expect", "two"], ["drag", "two", "-190 0 0.5"], ["drag", "three", "-190 0"], ["expect", "three"], ["drag", "three", "190 0"], ["expect", "two"]])
        self.assertEqual(log, ["page 2", "dragged -190", "page 3", "page 2"])

    def test_each_row_of_a_foreach_is_a_page(self):
        self.exercise("""
            struct Card: Identifiable { let id: String }
            struct Root: View {
                @State private var cards = ["ash", "elm", "oak"].map { Card(id: $0) }
                @State private var card = "elm"
                @State private var fixed = 0
                var body: some View {
                    VStack {
                        Text("at \\(card)")
                        Button("Drop ash") { cards.removeFirst() }
                        TabView(selection: $card) {
                            ForEach(cards) { card in VStack { ForEach(1..<3) { Text("\\(card.id) \\($0)") } } }
                            Text("End").tag("end")
                        }.tabViewStyle(.page)
                        TabView { ForEach(["x", "y"], id: \\.self) { Text($0) } }.tabViewStyle(.page(indexDisplayMode: .never))
                        TabView(selection: .constant(0)) { Text("Stays").tag(0); Text("Never").tag(1) }.tabViewStyle(.page(indexDisplayMode: .never))
                        TabView(selection: $fixed) { ForEach(4..<7) { Text("leaf \($0)") } }.tabViewStyle(.page(indexDisplayMode: .never))
                        Text("fixed \(fixed)")
                    }
                }
            }
        """, [["swipe", "leaf 4", "left"], ["expect", "leaf 5"], ["expect", "fixed 1"], ["expect", "elm 2"], ["absent", "ash 1"], ["value", "page dots", "2 of 4"], ["swipe", "elm 1", "right"], ["expect", "at ash"],
              ["swipe", "ash 1", "right"], ["expect", "at ash"], ["swipe", "ash 1", "left"], ["tap", "Drop ash"], ["value", "page dots", "1 of 3"],
              ["swipe", "elm 1", "left"], ["swipe", "oak 1", "left"], ["expect", "at end"], ["swipe", "x", "left"], ["expect", "y"], ["absent", "x"],
              ["swipe", "Stays", "left"], ["expect", "Stays"], ["absent", "Never"]])

    def test_an_if_that_shows_nothing_gets_no_page_and_no_tab(self):
        log, _ = self.exercise("""
            struct Root: View {
                @State private var shown: Set<Int> = [1, 4, 5]
                @State private var extra = false
                var body: some View {
                    VStack {
                        Button("Fewer") { shown = [5] }
                        Button("None") { shown = [] }
                        Button("Extra") { extra.toggle() }
                        TabView {
                            ForEach(0..<7) { index in
                                if shown.contains(index) { Text("leaf \\(index)").onAppear { print("appear \\(index)") } }
                            }
                        }.tabViewStyle(.page(indexDisplayMode: .always))
                        TabView {
                            if extra { Text("Hidden body").tabItem { Text("Hidden") } }
                            Text("Home body").tabItem { Text("Home") }
                            Text("Last body").tabItem { Text("Last") }
                        }
                    }
                }
            }
        """, [["expect", "leaf 1"], ["value", "page dots", "1 of 3"], ["swipe", "leaf 1", "left"], ["expect", "leaf 4"], ["value", "page dots", "2 of 3"],
              ["swipe", "leaf 4", "left"], ["swipe", "leaf 5", "left"], ["expect", "leaf 5"], ["value", "page dots", "3 of 3"],
              ["tap", "Fewer"], ["expect", "leaf 5"], ["value", "page dots", "1 of 1"], ["tap", "None"], ["absent", "page dots"],
              ["expect", "Home body"], ["absent", "Hidden"], ["tap", "Last"], ["expect", "Last body"], ["tap", "Home"], ["tap", "Extra"], ["expect", "Hidden"]])
        self.assertEqual(log[:2], ["appear 1", "appear 4"])

    def test_swiping_a_row_with_actions_leaves_the_page(self):
        self.exercise("""
            struct Root: View {
                var body: some View {
                    TabView {
                        List { Text("Mail").swipeActions { Button("Flag") {} }; Text("Plain") }
                        Text("Next page")
                    }.tabViewStyle(.page)
                }
            }
        """, [["swipe", "Mail", "left"], ["expect", "Flag"], ["swipe", "Plain", "left"], ["expect", "Next page"], ["absent", "Mail"]])


if __name__ == "__main__":
    unittest.main()
