"""Slider, Stepper, DatePicker, ColorPicker and the accent color. Values, orders and places are from recordings of Apple's simulator."""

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


class Controls(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory(prefix="vphone-controls-")
        cls.addClassCleanup(temp.cleanup)
        cls.base = Path(temp.name)

    def play(self, state, body, steps, status=0):
        """Run the steps on a view in a column. Returns what it printed and the tree after each step, or the failure."""
        work = Path(tempfile.mkdtemp(dir=self.base))
        (work / "Main.swift").write_text(
            f"import SwiftUI\nstruct Root: View {{\n{state}\nvar body: some View {{ VStack(spacing: 12) {{\n{body}\n}} }} }}")
        (work / "check.json").write_text(json.dumps({"check": steps}))
        result = subprocess.run(
            [ROOT / "vphone", "swift", "Main.swift", "--view", "Root", "--checks", "check.json", "--output", "out"],
            cwd=work, capture_output=True, text=True, timeout=180, env=dict(os.environ, TZ="UTC"),
        )
        self.assertEqual(result.returncode, status, result.stdout + result.stderr)
        out = work / "out/swift-host/0001"
        if status:
            return json.loads((out.parent / "report.json").read_text())["results"][0]["error"]
        frames = json.loads((out / "trace.json").read_text())["frames"]
        subprocess.run([ROOT / "swift-host/replay", out.parent, "--output", work / "replay.html"], check=True, capture_output=True)
        return (out / "app.log").read_text().splitlines(), {frame["step"]: frame["tree"] for frame in frames}

    def places(self, tree):
        return {node.get("label") or node["title"]: node["rect"] for node in layout.positions(tree) if "title" in node}

    def near(self, mine, apple, delta=1.01):
        for a, b in zip(mine, apple, strict=True):
            self.assertAlmostEqual(a, b, delta=delta)

    def test_sliders(self):
        log, trees = self.play("""
            @State private var plain = 0.25
            @State private var ranged = 40.0
            @State private var stepped = 3.4
            @State private var tens = 0.0
            @State private var outside = 12.0
            @State private var float: Float = 0.5
        """, """
            Slider(value: $plain) { Text("Volume") } onEditingChanged: { print("editing \\($0) at \\(plain)") }
                .onChange(of: plain) { print("plain \\($0) to \\($1)") }
            Text("Ranged \\(ranged)")
            Slider(value: $ranged, in: 0...80).accessibilityLabel("Heat")
            Slider(value: $stepped, in: 0...10, step: 2) { Text("Speed") }
            Slider(value: $tens, in: 5...50, step: 10) { Text("Tens") }
            Text("Outside \\(outside)")
            Slider(value: $outside, in: 0...10) { Text("Far") }
            Slider(value: $float).accessibilityIdentifier("float")
            Slider(value: $ranged, in: 0...80) { Text("Ends") } minimumValueLabel: { Text("0") } maximumValueLabel: { Text("80") }
            Slider(value: $plain).disabled(true)
        """, [
            ["value", "Volume", "25%"], ["slide", "Volume", "0.5"], ["value", "Volume", "50%"], ["slide", "Heat", "0.4125"],
            ["expect", "Ranged 33.000000"], ["value", "Heat", "33"], ["value", "Speed", "3.4"], ["slide", "Speed", "0.7"], ["value", "Speed", "6"],
            ["slide", "Speed", "0.95"], ["value", "Speed", "10"], ["adjust", "Speed", "down"], ["value", "Speed", "8"], ["value", "Tens", "5"],
            ["slide", "Tens", "0.4889"], ["value", "Tens", "25"], ["slide", "Tens", "1"], ["value", "Tens", "45"], ["value", "Far", "10"],
            ["expect", "Outside 12.000000"], ["slide", "Far", "0.3"], ["expect", "Outside 3.000000"], ["slide", "float", "0.3"], ["value", "float", "30%"],
            ["value", "Slider", "50%"],
        ])
        self.assertEqual(log, ["editing true at 0.25", "editing false at 0.5", "plain 0.25 to 0.5"])
        found = self.places(trees[0])
        self.near(found["Volume"][2:], (402, 31))
        self.near((found["0"][0], found["Ends"][0], found["Ends"][2], found["80"][0]), (0, 18.33, 354.67, 381))
        self.assertIn('opacity=".5"', render(trees[0], phone=True))

    def test_steppers(self):
        log, trees = self.play("""
            @State private var plain = 1
            @State private var ranged = 9
            @State private var stepped = 3
            @State private var amount = 0.5
            @State private var own = 0
        """, """
            Text("\\(plain) \\(ranged) \\(stepped) \\(amount) \\(own)")
            Stepper("Plain", value: $plain).frame(width: 370)
            Stepper("Ranged", value: $ranged, in: 0...10)
            Stepper("Stepped", value: $stepped, in: 0...10, step: 4)
            Stepper("Amount", value: $amount, in: 0...1, step: 0.25)
            Stepper("Own") { own += 5; print("up") } onDecrement: { own -= 1; print("down") } onEditingChanged: { print("editing \\($0)") }
            Stepper("Only up", onIncrement: { own += 100 }, onDecrement: nil)
            Stepper(value: $plain, in: 0...3) { Text("Hidden") }.labelsHidden()
            Stepper("Ideal", value: $plain).fixedSize()
        """, [
            ["adjust", "Plain", "up"], ["adjust", "Ranged", "up"], ["adjust", "Ranged", "up"], ["adjust", "Stepped", "up"],
            ["adjust", "Stepped", "up"], ["value", "Stepped", "10"], ["adjust", "Stepped", "down"], ["adjust", "Amount", "down"],
            ["adjust", "Amount", "down"], ["adjust", "Amount", "down"], ["adjust", "Own", "up"], ["adjust", "Own", "down"],
            ["adjust", "Only up", "down"], ["expect", "2 10 6 0.000000 4"], ["tap", "Plain, Increment"], ["absent", "Hidden"], ["value", "Hidden", "3"],
        ])
        self.assertEqual(log, ["editing true", "up", "editing false", "editing true", "down", "editing false"])
        found = self.places(trees[0])
        self.near((found["Plain, Decrement"][0], *found["Plain, Increment"][2:]), (292, 47, 32))
        self.near((found["Ideal"][0], found["Ideal, Decrement"][0]), (132, 176.33))
        self.near((found["Hidden, Decrement"][0], found["Hidden, Increment"][0]), (154, 201))

    def test_stepping_at_numeric_limits(self):
        self.play("""
            @State private var kids: UInt = 0
            @State private var bits: UInt8 = 254
        """, """
            Stepper("Kids", value: $kids, in: 0...10)
            Stepper("Bits", value: $bits, in: 0...255, step: 4)
        """, [
            ["adjust", "Kids", "down"], ["value", "Kids", "0"], ["adjust", "Bits", "up"], ["value", "Bits", "255"],
            ["adjust", "Kids", "up"], ["value", "Kids", "1"], ["adjust", "Bits", "down"], ["value", "Bits", "251"],
        ])

    def test_markdown_labels(self):
        self.play("""
            @State private var count = 1
            @State private var date = Date(timeIntervalSince1970: 1_790_000_000)
            @State private var color = Color.red
        """, """
            Stepper("**Guests**", value: $count)
            DatePicker("*Day*", selection: $date, displayedComponents: .date)
            ColorPicker("Hat &amp; scarf", selection: $color)
        """, [
            ["adjust", "Guests", "up"], ["value", "Guests", "2"], ["value", "Day", "Sep 21, 2026"],
            ["pick", "Hat & scarf", "#00c853"], ["value", "Hat & scarf", "#00c853"],
        ])

    def test_slider_with_end_labels_keeps_its_names(self):
        self.play("@State private var speed = 0.0", """
            Slider(value: $speed) { Text("Speed") } minimumValueLabel: { Text("Min") } maximumValueLabel: { Text("Max") }
                .accessibilityLabel("Pace")
                .accessibilityIdentifier("rate")
        """, [["slide", "rate", "0.6"], ["value", "Pace", "60%"], ["slide", "Speed", "1"], ["value", "rate", "100%"]])

    def test_a_slider_that_ignores_touches_does_not_hide_another(self):
        log, _ = self.play("@State var first = 0.0; @State var second = 0.0", """
            VStack { Slider(value: $first) { Text("Volume") } }.allowsHitTesting(false)
            Slider(value: $second) { Text("Volume") }
            Text("Levels \\(Int(first * 100)) \\(Int(second * 100))")
        """, [["slide", "Volume", "0.75"], ["expect", "Levels 0 75"]])
        self.assertEqual(log, [])

    def test_dates_and_colors(self):
        _, trees = self.play("""
            @State private var date = Date(timeIntervalSince1970: 1_790_000_000)
            @State private var color = Color.red
        """, """
            Text("\\(date.timeIntervalSince1970)")
            Group {
                DatePicker("Both", selection: $date)
                DatePicker("Day", selection: $date, displayedComponents: .date)
                DatePicker("Limited", selection: $date, in: Date(timeIntervalSince1970: 1_790_050_000)..., displayedComponents: .date)
                ColorPicker("Color", selection: $color)
            }.padding(.horizontal)
            DatePicker("Calendar", selection: $date, displayedComponents: .date).datePickerStyle(.graphical).frame(width: 370).tint(.green)
        """, [
            ["value", "Both", "Sep 21, 2026 2:13\u202fPM"], ["value", "Limited", "Sep 22, 2026"], ["pick", "Day", "1790300000"],
            ["value", "Both", "Sep 25, 2026 1:33\u202fAM"], ["pick", "Limited", "2026-09-02"], ["expect", "1,790,050,000.000000"],
            ["pick", "Both", "2026-09-21 14:13:20"], ["expect", "1,790,000,000.000000"], ["pick", "Day", "2026-09-10"], ["value", "Both", "Sep 10, 2026 2:13\u202fPM"],
            ["tap", "Friday, September 25"], ["value", "Day", "Sep 25, 2026"], ["tap", "Next Month"], ["expect", "October 2026"],
            ["tap", "Saturday, October 31"], ["value", "Both", "Oct 31, 2026 2:13\u202fPM"],
            ["value", "Color", "red"], ["pick", "Color", "#00c853"], ["value", "Color", "#00c853"],
        ])
        found = self.places(trees[0])
        self.near(found["Sep 21, 2026"][2:], (124.33, 36))
        self.near(found["2:13\u202fPM"], (299.67, found["2:13\u202fPM"][1], 86.33, 36))
        self.near(found["Tuesday, September 1"][3:], (45.67,))
        self.assertRegex(render(trees[0], phone=True), '<text fill="#34c759"[^>]*><tspan[^>]*>21</tspan>')
        self.assertAlmostEqual(found["Monday, September 21"][1] - found["Tuesday, September 1"][1], 3 * 45.67, delta=0.1)

    def test_what_a_step_cannot_do(self):
        state = "@State private var a = 0.5\n@State private var b = 1\n@State private var c = Date()"
        body = 'Slider(value: $a); Slider(value: $a); Stepper("Off", value: $b).disabled(true); DatePicker("Day", selection: $c)'
        for step, why in (
            (["slide", "Slider", "0.5"], "found 2"), (["slide", "Slider 2", "1.5"], "from 0 to 1"), (["adjust", "Slider 1", "up"], "no step"),
            (["adjust", "Off", "up"], "Off is disabled"), (["pick", "Day", "2026-02-30"], "pick takes a date"), (["slide", "Day", "1"], "Use pick"),
        ):
            with self.subTest(step):
                self.assertIn(why, self.play(state, body, [step, ["expect", "Off"]], status=1))
        self.assertIn("no slider, stepper or picker", self.play("", 'Text("a")', [["slide", "a", "1"], ["expect", "a"]], status=1))

    def test_accent_color(self):
        """A tint wins over an accent color everywhere but in `Color.accentColor`, in either order."""
        _, trees = self.play("", """
            VStack { Button("a") {}; Text("b").foregroundColor(.accentColor); Text("c").foregroundColor(.accentColor.opacity(0.5)) }.accentColor(.red)
            VStack { Button("d") {}; Text("e").foregroundColor(.accentColor) }.tint(.green).accentColor(.red)
            VStack { Button("f") {}; Text("g").foregroundColor(.accentColor) }.accentColor(.red).tint(.green)
            Button("h") {}.accentColor(nil).accentColor(.red)
        """, [["expect", "a"]])
        drawing = render(trees[0], phone=True)
        red, green, blue = "#ff383c", "#34c759", "#0088ff"
        for text, color in zip("abcdefgh", (red, red, red + "80", green, red, green, red, blue), strict=True):
            self.assertRegex(drawing, f'<text fill="{color}"[^>]*><tspan[^>]*>{text}</tspan>')


if __name__ == "__main__":
    unittest.main()
