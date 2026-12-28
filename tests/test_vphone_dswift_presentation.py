"""Sheets, covers, alerts and dialogs. Expected lines and places come from recordings of Apple's simulator."""

import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "swift-host"))

import layout
from render import render


class Presentation(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory(prefix="vphone-present-")
        cls.addClassCleanup(temp.cleanup)
        cls.base = Path(temp.name)
        cls.env = {**os.environ, "VPHONE_DATA_DIR": str(cls.base / "data")}

    def exercise(self, source, steps, error=None):
        """Run the steps. Returns what the app printed and the tree after each step."""
        work = Path(tempfile.mkdtemp(dir=self.base))
        (work / "Main.swift").write_text("import SwiftUI\n" + source)
        (work / "check.json").write_text(json.dumps({"check": steps}))
        result = subprocess.run(
            [ROOT / "vphone", "swift", "Main.swift", "--view", "Root", "--checks", "check.json", "--output", "out"],
            cwd=work, env=self.env, capture_output=True, text=True, timeout=180,
        )
        self.assertEqual(result.returncode, int(error is not None), result.stdout + result.stderr)
        out = work / "out/swift-host"
        if error:
            self.assertIn(error, json.loads((out / "report.json").read_text())["results"][0]["error"])
        frames = json.loads((out / "0001/trace.json").read_text())["frames"]
        return (out / "0001/app.log").read_text().splitlines(), {frame["step"]: frame["tree"] for frame in frames}

    def places(self, tree):
        list(layout.checked(tree))
        return {item["title"]: item["rect"] for item in layout.positions(tree)}

    def near(self, found, expected):
        self.assertEqual(list(found), list(expected))
        for title, rect in expected.items():
            for mine, apple in zip(found[title], rect):
                self.assertAlmostEqual(mine, apple, delta=1, msg=title)

    def test_sheet_hides_the_screen_and_starts_again(self):
        log, trees = self.exercise("""
            struct Page: View {
                @State private var count = 0
                @Environment(\\.dismiss) private var dismiss
                var body: some View {
                    VStack { Text("Page \\(count)"); Button("Add") { count += 1 }; Button("Close") { dismiss() } }
                        .onAppear { print("page appear") }.onDisappear { print("page disappear") }.task { print("page task") }
                }
            }
            struct Root: View {
                @State private var shown = false
                var body: some View {
                    Button("Open") { shown = true }
                        .sheet(isPresented: $shown, onDismiss: { print("onDismiss \\(shown)") }) { Page() }
                        .onChange(of: shown) { print("shown \\(shown)") }
                }
            }
        """, [["tap", "Open"], ["absent", "Open"], ["tap", "Add"], ["expect", "Page 1"], ["tap", "Close"], ["absent", "Page 1"],
              ["tap", "Open"], ["expect", "Page 0"], ["tap", "vphone.dismiss"], ["expect", "Open"]])
        self.assertEqual(log, ["shown true", "page appear", "page task", "shown false", "onDismiss false", "page disappear"] * 2)
        self.assertIn(">Open</tspan>", render(trees[1], phone=True))
        self.assertEqual(render(trees[1], phone=True).count("data-hit"), 2)

    def test_new_item_replaces_the_sheet(self):
        log, _ = self.exercise("""
            struct Item: Identifiable { let id: Int }
            struct Page: View {
                let id: Int
                @Binding var item: Item?
                @State private var count = 0
                @State private var nested = false
                var body: some View {
                    VStack {
                        Text("Item \\(id) count \\(count)"); Button("Add") { count += 1 }
                        Button("Next") { item = Item(id: 2) }; Button("Nested") { nested = true }
                    }
                    .sheet(isPresented: $nested) { Button("Back to \\(id)") { nested = false } }
                    .onAppear { print("appear \\(id)") }.onDisappear { print("disappear \\(id)") }
                }
            }
            struct Root: View {
                @State private var item: Item?
                var body: some View {
                    Button("Open") { item = Item(id: 1) }
                        .sheet(item: $item, onDismiss: { print("onDismiss") }) { Page(id: $0.id, item: $item) }
                }
            }
        """, [["tap", "Open"], ["tap", "Add"], ["tap", "Next"], ["expect", "Item 2 count 0"], ["tap", "Add"], ["tap", "Nested"],
              ["absent", "Add"], ["tap", "Back to 2"], ["expect", "Item 2 count 1"]])
        self.assertEqual(log, ["appear 1", "onDismiss", "disappear 1", "appear 2"])

    def test_a_screen_that_had_to_wait_comes_when_the_other_is_gone(self):
        # Nothing that Waits reads changes, so it has to hear of the free place.
        self.exercise("""
            struct First: View {
                @State private var shown = true
                var body: some View { Text("first").sheet(isPresented: $shown) { Button("Close first") { shown = false } } }
            }
            struct Waits: View { var body: some View { Text("waits").sheet(isPresented: .constant(true)) { Text("Second") } } }
            struct Root: View { var body: some View { VStack { First(); Waits() } } }
        """, [["absent", "Second"], ["tap", "Close first"], ["expect", "Second"]])

    def test_alert(self):
        log, trees = self.exercise("""
            struct Root: View {
                @State private var ask = false
                @State private var only = false
                @State private var old = false
                var body: some View {
                    VStack {
                        Button("Ask") { ask = true }.alert("Really?", isPresented: $ask) {
                            Button("Cancel", role: .cancel) {}
                            Button("Delete", role: .destructive) { print("delete \\(ask)") }
                            Button("Keep") {}
                        } message: { Text("It cannot be undone.") }
                        Button("Only") { only = true }.alert("Only", isPresented: $only) { Button("Remove", role: .destructive) {} }
                        Button("Old") { old = true }.alert(isPresented: $old) {
                            Alert(title: Text("Old title"), dismissButton: .default(Text("Got it")) { print("got it \\(old)") })
                        }
                    }
                }
            }
        """, [["tap", "Ask"], ["expect", "Really?"], ["absent", "Ask"], ["tap", "Delete"], ["tap", "Only"], ["tap", "Cancel"], ["tap", "Old"], ["tap", "Got it"],
              ["tap", "Ask"], ["tap", "vphone.dismiss"]], error="No sheet or dialog can be dismissed")
        self.assertEqual(log, ["delete true", "got it false"])
        self.near(self.places(trees[1]), {
            "Really?": [71, 341, 260, 20.33], "It cannot be undone.": [71, 368.67, 260, 18],
            "Delete": [57, 407, 288, 48], "Keep": [57, 463, 288, 48], "Cancel": [57, 519, 288, 48]})
        self.near(self.places(trees[5]), {
            "Only": [71, 409.67, 260, 20.33], "Cancel": [57, 450, 140, 48], "Remove": [205, 450, 140, 48]})

    def test_alerts_with_an_error(self):
        self.exercise("""
            struct Failure: LocalizedError { let errorDescription: String?; let failureReason: String? }
            struct Root: View {
                @State private var error: Failure?
                @State private var short = false
                @State private var long = false
                var body: some View {
                    VStack {
                        Button("Short") { error = Failure(errorDescription: "No room", failureReason: nil); short = true }
                            .alert(isPresented: $short, error: error) { Button("Fine") {} }
                        Button("Long") { error = Failure(errorDescription: "No network", failureReason: "The cable is out"); long = true }
                            .alert(isPresented: $long, error: error) { _ in Button("Later") {} } message: { Text(verbatim: $0.failureReason ?? "") }
                    }
                }
            }
        """, [["tap", "Short"], ["expect", "No room"], ["tap", "Fine"], ["absent", "No room"],
              ["tap", "Long"], ["expect", "No network"], ["expect", "The cable is out"], ["tap", "Later"], ["expect", "Long"]])

    def test_partial_sheets_and_alert_fields_stand_where_apple_puts_them(self):
        _, trees = self.exercise("""
            struct Page: View {
                @Environment(\\.dismiss) private var dismiss
                var body: some View { VStack(spacing: 0) { Text("Page"); Color.blue; Button("Close") { dismiss() } } }
            }
            struct Root: View {
                @State private var medium = false
                @State private var low = false
                @State private var rename = false
                @State private var name = "Ann"
                var body: some View {
                    VStack {
                        Button("Medium") { medium = true }.sheet(isPresented: $medium) { Page().presentationDetents([.large, .medium]) }
                        Button("Low") { low = true }.sheet(isPresented: $low) { Page().presentationDetents([.height(200)]) }
                        Button("Rename") { rename = true }.alert("Two", isPresented: $rename) {
                            TextField("Name", text: $name); TextField("Note", text: $name); Button("Done") { print(name) }
                        }
                    }
                }
            }
        """, [["tap", "Medium"], ["expect", "Page"], ["tap", "Close"], ["tap", "Low"], ["tap", "Close"], ["tap", "Rename"],
              ["enter", "Name", "Bo"], ["tap", "Done"]])
        for step, top in ((1, 415.03), (4, 641.31)):
            found = self.places(trees[step])
            self.assertAlmostEqual(found["Page"][1], top, delta=0.1)
            self.assertAlmostEqual(found["Close"][1], 813.83, delta=0.1)
            self.assertAlmostEqual(found["Page"][3], 19.52, delta=0.1)
        self.near(self.places(trees[6]), {
            "Two": [71, 206.67, 260, 20.33], "Name": [71, 250, 260, 35], "Note": [71, 298, 260, 35], "Done": [57, 359, 288, 48]})

    def test_a_sheet_over_a_sheet_starts_lower_and_the_screen_stays_as_dark(self):
        """The places and colors of the NestedSheets recording."""
        _, trees = self.exercise("""
            struct Second: View {
                var body: some View {
                    ScrollViewReader { reader in
                        ScrollView { VStack(spacing: 0) { Color.blue.frame(height: 900); Button("End") { reader.scrollTo("end", anchor: .bottom) }.id("end") } }
                            .onAppear { reader.scrollTo("end", anchor: .bottom) }
                    }
                }
            }
            struct First: View {
                @State private var full = false
                @State private var half = false
                var body: some View {
                    VStack { Text("First"); Button("Full") { full = true }; Button("Half") { half = true } }
                        .sheet(isPresented: $full) { Second() }
                        .sheet(isPresented: $half) { Text("Low").presentationDetents([.medium]) }
                }
            }
            struct Root: View {
                @State private var first = false
                var body: some View { Button("Open") { first = true }.sheet(isPresented: $first) { First() } }
            }
        """, [["tap", "Open"], ["expect", "First"], ["tap", "Full"], ["tap", "End"], ["tap", "vphone.dismiss"], ["tap", "Half"], ["expect", "Low"]])
        self.near({"First": self.places(trees[1])["First"]}, {"First": [184.33, 418.5, 33.33, 20.33]})
        self.assertAlmostEqual(sum(self.places(trees[4])["End"][1::2]), 840, delta=0.1)
        second = [{**trees[4][0], "children": [{"kind": "text", "title": "Second"}]}]
        self.near(self.places(second), {"Second": [172, 445.83, 58, 20.33]})
        dims = '<rect x="0" y="0" width="402" height="874" rx="0" fill="{}"/>'
        for dark, screen, sheet in ((False, "#0003", "#0000001f"), (True, "#0000007a", "#00000049")):
            for step, covered in ((1, 0), (4, 1), (6, 1)):
                with self.subTest(dark=dark, step=step):
                    svg = render([{**trees[step][0], "dark": dark}], phone=True)
                    self.assertEqual(svg.count(dims.format(screen)), 1)
                    self.assertEqual(svg.count(f'<rect x="0" y="62" width="402" height="812" rx="0" fill="{sheet}"/>'), covered)

    def test_preferences_come_before_other_actions(self):
        log, _ = self.exercise("""
            struct Amount: PreferenceKey {
                static let defaultValue = 0
                static func reduce(value: inout Int, nextValue: () -> Int) { value += nextValue() }
            }
            struct Root: View {
                @State private var value = 1
                var body: some View {
                    VStack {
                        Text("\\(value)").preference(key: Amount.self, value: value).onChange(of: value) { print("change text") }
                            .onPreferenceChange(Amount.self) { print("text \\($0)") }.onAppear { print("appear text") }
                        Button("Add") { value += 1 }
                    }
                    .onPreferenceChange(Amount.self) { print("parent \\($0)") }.onChange(of: value) { print("change parent") }
                }
            }
        """, [["tap", "Add"], ["expect", "2"]])
        self.assertEqual(log, ["parent 1", "text 1", "appear text", "parent 2", "text 2", "change text", "change parent"])

    def test_dialog_on_a_full_screen_is_centered(self):
        tree = [{"kind": "presentation", "ordered": True, "presentation": "dialog", "indicator": False,
                 "backdrop": [{"kind": "fill", "foreground": "white", "anchor": True}],
                 "children": [{"kind": "text", "title": "Question", "font": "headline"},
                              {"kind": "button", "title": "Normal"},
                              {"kind": "button", "title": "Delete", "role": "destructive"}]}]
        self.near(self.places(tree), {
            "Question": [111, 382, 180, 20.33], "Normal": [97, 420.33, 208, 48], "Delete": [97, 476.33, 208, 48]})
        for dark, colors in ((False, ("#fdfeff", "#dfdfdf", "#f22f32")), (True, ("#1f2121", "#3c3c3c", "#ff686b"))):
            svg = render([{**tree[0], "dark": dark}], phone=True)
            for color in colors:
                self.assertIn(color, svg)
            self.assertNotIn('fill="#0000007a"', svg)
            self.assertNotIn('fill="#0003"', svg)

    def test_alert_and_partial_sheet_colors(self):
        """Background, panel, buttons and ink from the light and dark PresentationColors recordings."""
        panel = {"kind": "presentation", "ordered": True, "indicator": False, "backdrop": []}
        alert = [{"kind": "text", "title": "Notice", "font": "headline"}, {"kind": "text", "title": "Message"},
                 {"kind": "button", "title": "Delete", "role": "destructive"}]
        for dark, dim, fill, button, ink, red, sheet in (
            (False, "#0003", "#e9ecee", "#cecece", "#878787", "#eb2a2d", "#e6e6e7"),
            (True, "#0000007a", "#1f2223", "#3c3c3c", "#6d6d6d", "#ff686b", "#202020"),
        ):
            svg = render([dict(panel, presentation="alert", children=alert, dark=dark)], phone=True)
            for color in (dim, fill, button, ink, red):
                self.assertIn(color, svg)
            svg = render([dict(panel, presentation="sheet", children=[], dark=dark, detent=469.67)], phone=True)
            self.assertIn(dim, svg)
            self.assertIn(sheet, svg)

    def test_dialog_points_at_its_view(self):
        log, trees = self.exercise("""
            struct Root: View {
                @State private var choose = false
                var body: some View {
                    Button("Choose") { choose = true }.confirmationDialog("Hidden", isPresented: $choose) {
                        Button("Cancel", role: .cancel) { print("cancel \\(choose)") }
                        Button("Copy") { print("copy \\(choose)") }
                        Button("Delete", role: .destructive) {}
                    }
                }
            }
        """, [["tap", "Choose"], ["absent", "Hidden"], ["absent", "Cancel"], ["tap", "Copy"], ["tap", "Choose"], ["tap", "vphone.dismiss"],
              ["expect", "Choose"]])
        self.assertEqual(log, ["copy true", "cancel true"])
        button = self.places(trees[0])["Choose"] if trees[0][0].get("ordered") else [172, 440.83, 58, 20.33]
        top = button[1] - 29 - 104
        self.near(self.places(trees[1]), {"Copy": [97, top, 208, 48], "Delete": [97, top + 56, 208, 48]})

    def test_a_popover_can_stay_one(self):
        """Places from the SmallNames recording. Below a view near the top, and a sheet or cover if the content asks for that."""
        source = """
            struct Root: View {
                @State private var isOpen = false
                var body: some View {
                    VStack(spacing: 0) {
                        Button("Next") {}.frame(height: 40)
                        Button("Open") { isOpen = true }.popover(isPresented: $isOpen) {
                            VStack { Text("inside"); Button("Close") { isOpen = false } }.padding()
                                .background(Color.clear.onGeometryChange(for: String.self) { proxy in
                                    let box = proxy.frame(in: .global)
                                    return "\\(Int(box.minX.rounded())) \\(Int(box.minY.rounded())) \\(Int(box.width.rounded())) \\(Int(box.height.rounded()))"
                                } action: { print($0) })
                                .presentationCompactAdaptation(.ADAPTATION)
                        }
                        SPACER
                    }
                }
            }
        """
        steps = [["tap", "Open"], ["absent", "Next"], ["tap", "vphone.dismiss"], ["tap", "Open"], ["tap", "Close"], ["expect", "Next"]]
        for adaptation, spacer, place in (("popover", "", [178.33, 389.33, 45, 20.33]), ("none", "Spacer()", None)):
            with self.subTest(adaptation):
                log, trees = self.exercise(source.replace("ADAPTATION", adaptation).replace("SPACER", spacer), steps)
                self.assertEqual(trees[1][0]["presentation"], "popover")
                places = self.places(trees[1])
                button = self.places(trees[0])["Open"]
                if place:
                    self.near(places, {"inside": place, "Close": [179.33, 411.67, 43, 20.33]})
                else:
                    self.assertAlmostEqual(places["inside"][1], button[1] + button[3] + 13 + 16, delta=1)
                x, y, _, _ = places["inside"]
                measured = [int(value) for value in log[-1].split()]
                for one, other in zip(measured, (x - 16, y - 16, 77, 74.67)):
                    self.assertAlmostEqual(one, other, delta=1.5)
        for adaptation, style in (("automatic", "sheet"), ("sheet", "sheet"), ("fullScreenCover", "cover")):
            with self.subTest(adaptation):
                _, trees = self.exercise(source.replace("ADAPTATION", adaptation).replace("SPACER", ""), [["tap", "Open"], ["expect", "inside"]])
                self.assertEqual(trees[1][0]["presentation"], style)

    def test_a_popover_finds_room_beside_its_view(self):
        """Places from the PopoverPlaces recording: above, else below, else beside. A sheet can become a cover."""
        source = """
            struct Root: View {
                @State private var isOpen = false
                func told(_ view: some View) -> some View {
                    view.background(Color.clear.onGeometryChange(for: String.self) { proxy in
                        let box = proxy.frame(in: .global)
                        return "at \\(box.minX) \\(box.minY) \\(box.width) \\(box.height)"
                    } action: { print($0) })
                }
                var body: some View { SCREEN }
            }
        """
        opener = 'Button("Open") { isOpen = true }.STYLE(isPresented: $isOpen) { told(CONTENT).presentationCompactAdaptation(.KIND) }'
        for name, screen, content, kind, place in (
            ("below", "VStack { OPENER; Spacer() }", 'Text("content").padding()', "popover", (155.33, 103.17, 90.33, 52.33)),
            ("left", "HStack { OPENER; Spacer() }", "Color.yellow.frame(width: 200, height: 60)", "popover", (54.67, 421, 200, 60)),
            ("long", "OPENER", 'Text("This is a long text that is much wider than the screen of any phone, so it has to break somewhere")', "popover", (27, 361.83, 348, 64.33)),
            ("tall", "OPENER", "Color.yellow.frame(width: 100, height: 700)", "popover", (235, 101, 100, 700)),
            ("sheet", "OPENER", 'Text("content").frame(maxWidth: .infinity, maxHeight: .infinity)', "fullScreenCover", (0, 62, 402, 778)),
        ):
            with self.subTest(name):
                shown = opener.replace("STYLE", "sheet" if name == "sheet" else "popover").replace("CONTENT", content).replace("KIND", kind)
                log, trees = self.exercise(source.replace("SCREEN", screen.replace("OPENER", shown)), [["expect", "Open"], ["tap", "Open"], ["absent", "Open"]])
                self.assertEqual(trees[2][0]["presentation"], "cover" if name == "sheet" else "popover")
                told = [line for line in log if line.startswith("at ")]
                for one, other in zip(told[-1].split()[1:], place, strict=True):
                    self.assertAlmostEqual(float(one), other, delta=1.1)
                if "content" in content:
                    text = self.places(trees[2])["content"]
                    self.assertAlmostEqual(text[1] + text[3] / 2, place[1] + place[3] / 2, delta=1)

    def test_unsafe_presentation_is_refused(self):
        good = {"kind": "presentation", "presentation": "sheet", "backdrop": [], "children": []}
        list(layout.checked([good]))
        for bad in ({"presentation": "window"}, {"backdrop": 1}, {"backdrop": [{"kind": "script"}]}, {"background": "url(x)"},
                    {"detent": -1}, {"indicator": "x"}):
            with self.subTest(bad), self.assertRaises(ValueError):
                list(layout.checked([{**good, **bad}]))


if __name__ == "__main__":
    unittest.main()
