"""Check the room that the keyboard takes, what closes it, and selectable text. Places and lines come from KeyboardScrolls, KeyboardToolbar,
KeyboardDismissal and TextSelects in swiftui-reference."""

import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "swift-host"))
import layout

APP = r'''import SwiftUI

struct Scrolls: View {
    @State private var mode = "none"
    @State private var list = false
    @State private var street = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button("List") { list = true }
                ForEach(["automatic", "immediately", "interactively", "never"], id: \.self) { name in Button(name) { mode = name } }
            }.frame(height: 40)
            TextField("Street", text: $street).focused($focused).frame(height: 40)
            switch mode {
            case "automatic": rows.scrollDismissesKeyboard(.automatic)
            case "immediately": rows.scrollDismissesKeyboard(.immediately)
            case "interactively": rows.scrollDismissesKeyboard(.interactively)
            case "never": rows.scrollDismissesKeyboard(.never)
            default: rows
            }
            Text("Foot").frame(height: 30)
        }
        .overlay(alignment: .top) {
            Color.clear.frame(width: 200, height: 100).accessibilityElement().accessibilityLabel("Area").padding(.top, 180).allowsHitTesting(false)
        }
        .onChange(of: focused) { print("focused \(focused)") }
    }

    @ViewBuilder private var rows: some View {
        if list {
            List(0..<60, id: \.self) { Text("row \($0)") }
        } else {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(0..<60, id: \.self) { index in
                        if index == 3 {
                            Text("held").frame(height: 50).onLongPressGesture { print("held") }
                        } else {
                            Text("row \(index)").frame(maxWidth: .infinity).frame(height: 50)
                        }
                    }
                }
            }
        }
    }
}

struct Bar: View {
    @State private var text = ""
    @State private var stacked = false
    @FocusState private var focused: Bool

    var body: some View {
        if stacked { NavigationStack { form } } else { form }
    }

    private var form: some View {
        VStack {
            TextField("Field", text: $text).focused($focused)
            Button("Focus") { focused = true }
            Button("Stack") { stacked = true }
            Button("Unfocus") { focused = false }
            Text(focused ? "focused" : "not focused")
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Text("Hint")
                Button("Done") { focused = false }
            }
        }
    }
}

struct Inside: View {
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        GeometryReader { place in
            VStack {
                TextField("Field", text: $text).focused($focused)
                Text("room \(Int(place.size.height)) under \(Int(place.safeAreaInsets.bottom))")
            }
        }
    }
}

struct Selects: View {
    var body: some View {
        VStack(spacing: 20) {
            Text("Plain words").onTapGesture { print("tap plain") }.onLongPressGesture { print("long plain") }
            Text("Chosen words").textSelection(.enabled).onTapGesture { print("tap chosen") }
            VStack { Text("Inner words") }.textSelection(.enabled).onTapGesture { print("tap around") }
            Button { print("button") } label: { Text("Button words").textSelection(.enabled) }
            Text("Held words").textSelection(.enabled).onLongPressGesture { print("long held") }
            Text("Refused words").textSelection(.disabled).textSelection(.enabled).onLongPressGesture { print("long refused") }
        }
    }
}
'''

# Something that each view always shows, since a check has to expect something.
ANY = {"Scrolls": "Foot", "Bar": "Unfocus", "Inside": "Field", "Selects": "Plain words"}


class Keyboard(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.work = Path(temp.name)
        (cls.work / "App.swift").write_text(APP)

    def run_view(self, view, *steps):
        """The trees after each step that changes the screen, and what the app printed."""
        shutil.rmtree(self.work / view, ignore_errors=True)
        (self.work / "checks.json").write_text(json.dumps({"all": [*steps, ["expect", ANY[view]]]}))
        result = subprocess.run(
            [ROOT / "vphone", "swift", "App.swift", "--view", view, "--checks", "checks.json", "--output", view],
            cwd=self.work, env=dict(os.environ, XDG_CACHE_HOME=str(self.work / "cache")), capture_output=True, text=True, timeout=300,
        )
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        host = self.work / view / "swift-host"
        folder = host / json.loads((host / "report.json").read_text())["results"][0]["directory"]
        trees = [frame["tree"] for frame in json.loads((folder / "trace.json").read_text())["frames"]]
        return trees, (folder / "app.log").read_text().splitlines()

    def places(self, tree):
        return {item.get("title"): item["rect"] for item in layout.positions(tree)}

    def closes(self, *steps):
        """After which steps the bottom of the screen is back in its place."""
        trees, log = self.run_view("Scrolls", *steps)
        tops = [round(self.places(tree)["Foot"][1], 2) for tree in trees]
        self.assertLessEqual(set(tops), {814.83, 520.83})
        return [top > 800 for top in tops], log

    def test_the_bottom_moves_above_the_keyboard_and_back(self):
        trees, _ = self.run_view("Scrolls", ["tap", "Street"])
        before, after = map(self.places, trees)
        self.assertEqual([round(place["Foot"][1], 2) for place in (before, after)], [814.83, 520.83])
        self.assertEqual(before["Street"], after["Street"])
        self.assertIn('data-keyboard="" y="546"', layout.draw(trees[1], phone=True))
        self.assertNotIn("data-keyboard", layout.draw(trees[0], phone=True))

    def test_typing_keeps_the_keyboard(self):
        self.assertEqual(self.closes(["enter", "Street", "Elm"])[0], [True, False])

    def test_scrolling_closes_the_keyboard_by_mode(self):
        up, down = ["drag", "Area", "0 -60"], ["drag", "Area", "0 550"]
        for list in ([], [["tap", "List"]]):
            for mode, closed in (("automatic", [False, False]), ("immediately", [True, True]), ("interactively", [False, True]), ("never", [False, False])):
                with self.subTest(mode=mode, list=bool(list)):
                    found, log = self.closes(*list, ["tap", mode], ["tap", "Street"], up, down)
                    self.assertEqual(found[-3:], [False, *closed])
                    self.assertEqual(log, ["focused true"] + ["focused false"] * closed[1])

    def test_a_short_drag_down_keeps_the_keyboard(self):
        self.assertEqual(self.closes(["tap", "interactively"], ["tap", "Street"], ["drag", "row 4", "0 100"])[0][-1], False)

    def test_a_page_says_when_the_finger_lifts_over_the_keyboard(self):
        opened = ["tap", "interactively"], ["tap", "Street"], ["pan", "1", "to 0 60 0 -200"]
        self.assertEqual(self.closes(*opened, ["pan", "1", "end"])[0][-1], False)
        self.assertEqual(self.closes(*opened, ["pan", "1", "end 0 -400 keyboard"])[0][-1], True)

    def test_a_finger_on_a_gesture_closes_it_too(self):
        steps = lambda y: [["tap", "interactively"], ["tap", "Street"], ["pointer", "1", "begin 5 5 0"], ["pointer", "1", f"move 5 {y} 100"],
                           ["pointer", "1", f"end 5 {y} 200"]]
        self.assertEqual(self.closes(*steps(200))[0][-1], False)
        self.assertEqual(self.closes(*steps(270))[0][-1], True)

    def test_items_stand_above_the_keyboard(self):
        trees, _ = self.run_view("Bar", ["tap", "Focus"], ["tap", "Done"], ["tap", "Stack"], ["tap", "Focus"], ["tap", "Unfocus"])
        rest, typing, closed, stack, high, low = map(self.places, trees)
        for before, after in ((rest, typing), (stack, high)):
            self.assertAlmostEqual(before["Field"][1] - after["Field"][1], 154, places=1)
            self.assertAlmostEqual(after["Done"][1], 504, places=1)
            self.assertAlmostEqual(after["Done"][3], 36, places=1)
        self.assertNotIn("Done", closed)
        self.assertEqual(rest["Field"], closed["Field"])
        self.assertEqual(stack["Field"], low["Field"])

    def test_the_app_reads_the_new_safe_area(self):
        self.run_view("Inside", ["expect", "room 778 under 34"], ["tap", "Field"], ["expect", "room 484 under 328"])

    def test_selectable_text_takes_a_long_press_and_passes_a_tap(self):
        names = ["Plain words", "Chosen words", "Inner words", "Button words"]
        _, log = self.run_view("Selects", *(["tap", name] for name in names), *(["press", name, "1"] for name in ("Plain words", "Chosen words", "Held words", "Refused words", "Button words")))
        self.assertEqual(log, ["tap plain", "tap chosen", "tap around", "button", "long plain", "long refused", "button"])


if __name__ == "__main__":
    unittest.main()
