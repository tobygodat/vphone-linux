"""Taps, long presses and drags. Who hears a touch, in which order and where, is from recordings of Apple's simulator with real touches."""

import json
import os
import runpy
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "swift-host"))

import render

FORMS = """
func short(_ point: CGPoint) -> String { "\\(Int(point.x.rounded())),\\(Int(point.y.rounded()))" }
func short(_ size: CGSize) -> String { "\\(Int(size.width.rounded())),\\(Int(size.height.rounded()))" }
struct Pad: View {
    let name: String
    init(_ name: String) { self.name = name }
    var body: some View { Text(name).frame(width: 300, height: 50).background(Color.yellow) }
}
"""


class Gestures(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory(prefix="vphone-gestures-")
        cls.addClassCleanup(temp.cleanup)
        cls.base = Path(temp.name)

    def run_host(self, state, body, checks, status=0):
        work = Path(tempfile.mkdtemp(dir=self.base))
        (work / "Main.swift").write_text(
            f"import SwiftUI\n{FORMS}\nstruct Root: View {{\n{state}\nvar body: some View {{ VStack(spacing: 10) {{\n{body}\n}} }} }}")
        (work / "check.json").write_text(json.dumps(checks))
        result = subprocess.run(
            [ROOT / "vphone", "swift", "Main.swift", "--view", "Root", "--checks", "check.json", "--output", "out"],
            cwd=work, capture_output=True, text=True, timeout=240, env=dict(os.environ, TZ="UTC"),
        )
        log = work / "out/swift-host/0001/app.log"
        self.assertEqual(result.returncode, status, result.stdout + result.stderr + (log.read_text()[-2000:] if log.is_file() else ""))
        return work / "out/swift-host"

    def printed(self, state, body, steps):
        """What each step printed. The app names the step it is at by the texts it shows, so the log is cut by a mark."""
        marked = [["expect", "log"]]
        for step in steps:
            marked += [["tap", "mark"], step]
        out = self.run_host(state, 'Button("mark") { print("--") }\nText("log")\n' + body, {"check": marked}) / "0001"
        subprocess.run([ROOT / "swift-host/replay", out.parent, "--output", out / "replay.html"], check=True, capture_output=True)
        return [part.split("\n")[1:-1] for part in ("\n" + (out / "app.log").read_text()).split("--")[1:]], json.loads((out / "trace.json").read_text())["frames"]

    def test_pointer_keeps_the_grab_and_resets_on_cancel_or_another_step(self):
        move = ["pointer", "1", "move 65 19 45"]
        down = ["pointer", "1", "begin 12 7 0"]
        out = self.run_host(r"""
            @GestureState private var down = false
            @State private var moves = 0
            @State private var drops = 0
        """, r"""
            Text(down ? "down" : "up").frame(width: 300, height: 50)
                .gesture(DragGesture(minimumDistance: 0)
                    .updating($down) { _, s, _ in s = true }
                    .onChanged { value in
                        moves += 1
                        print("from \(short(value.startLocation)) by \(short(value.translation))")
                    }
                    .onEnded { value in drops += 1; print("end \(short(value.location))") })
            Text("Moves \(moves) drops \(drops)")
            Button("Reset") { print(down ? "still down" : "cancelled") }
        """, {"check": [down, move, ["pointer", "1", "move 105 39 60"], ["pointer", "1", "end 105 39 100"],
                        ["expect", "up"], ["expect", "Moves 3 drops 1"], down, move, ["pointer", "1", "cancel 65 19 80"],
                        ["expect", "up"], down, ["tap", "Reset"], ["expect", "up"], ["expect", "Moves 6 drops 1"]]}) / "0001"
        self.assertEqual((out / "app.log").read_text().splitlines(), [
            "from 12,7 by 0,0", "from 12,7 by 53,12", "from 12,7 by 93,32", "end 105,39",
            "from 12,7 by 0,0", "from 12,7 by 53,12", "from 12,7 by 0,0", "cancelled",
        ])
        frames = json.loads((out / "trace.json").read_text())["frames"]
        self.assertEqual([next(render.leaves(f["tree"]))[0]["title"] for f in frames[:5]], ["up", "down", "down", "down", "up"])
        subprocess.run([ROOT / "swift-host/replay", out.parent, "--output", out / "replay.html"], check=True, capture_output=True)

    def test_cancelling_a_finished_hold_does_not_end_it_again(self):
        down = ["pointer", "1", "begin 10 10 0"]
        out = self.run_host("", r"""
            Text("Hold").onLongPressGesture(minimumDuration: 0.3) { print("held") }
                onPressingChanged: { print("pressing \($0)") }
        """, {"check": [down, ["pointer", "1", "move 10 10 320"], ["pointer", "1", "cancel 10 10 350"],
                        down, ["pointer", "1", "cancel 10 10 150"], ["expect", "Hold"]]}) / "0001"
        self.assertEqual((out / "app.log").read_text().splitlines(), [
            "pressing true", "held", "pressing false", "pressing true", "pressing false",
        ])

    def test_two_fingers(self):
        body = r"""
            Color.red.frame(width: 200, height: 100).accessibilityLabel("Both")
                .gesture(MagnifyGesture().onChanged { print("size \(two($0.magnification)) at \(two($0.startAnchor.x)),\(two($0.startAnchor.y)) \(short($0.startLocation))") }
                    .onEnded { print("sized \(two($0.magnification))") }
                    .simultaneously(with: RotateGesture().onEnded { print("turned \(two($0.rotation.degrees))") }))
            Text("Old").frame(width: 100, height: 100)
                .gesture(MagnificationGesture(minimumScaleDelta: 0.4).onEnded { print("old \(two($0))") })
            Text("Turn").onTapGesture { print("tap") }.gesture(RotationGesture().onChanged { print("turn \(two($0.degrees))") })
        """
        lines, _ = self.printed(state := r'func two(_ value: Double) -> String { "\((value * 100).rounded() / 100)" }', body, [
            ["pinch", "Both", "1.9 45"], ["rotate", "Both", "-90"], ["pinch", "Both", "1.005"], ["pinch", "Old", "0.5"], ["pinch", "Old", "1.3"],
            ["rotate", "Turn", "9"], ["tap", "Turn"], ["drag", "Both", "50 0"]])
        self.assertEqual(lines[0], [f"size {1 + i / 10} at 0.5,0.5 100,50" for i in range(1, 10)] + ["turned 45.0", "sized 1.9"])
        self.assertEqual(lines[1:5], [["turned -90.0"], [], ["old 0.5"], []])
        self.assertEqual(lines[5:8], [[f"turn {i}.0" for i in range(1, 10)], ["tap"], []])
        out = self.run_host(state, body, {"check": [
            ["spread", "2", "begin 30 40 0"], ["spread", "2", "move 1.2 0 20 1.6 0 40"], ["spread", "2", "end 1.7 0 60"],
            ["spread", "1", "begin 50 25 0"], ["spread", "1", "move 1.5 0 20"], ["spread", "1", "cancel 1.5 0 30"],
            ["spread", "1", "begin 50 25 0"], ["tap", "Turn"], ["expect", "Turn"]]}) / "0001"
        self.assertEqual((out / "app.log").read_text().splitlines(), ["old 1.7", "size 1.5 at 0.25,0.25 50,25", "tap"])

    def test_a_pinch_and_a_turn_at_once(self):
        """Apple's PinchTurns: both come in one change and one end, and the turn's own actions run before the pinch's."""
        body = r"""
            Color.red.frame(width: 200, height: 100).accessibilityLabel("Whole")
                .gesture(MagnifyGesture().simultaneously(with: RotateGesture())
                    .onChanged { print("changed", $0.first != nil, $0.second != nil) }
                    .onEnded { print("ended", $0.first.map { two($0.magnification) } ?? "-", $0.second.map { two($0.rotation.degrees) } ?? "-") })
            Color.blue.frame(width: 200, height: 100).accessibilityLabel("Halves")
                .gesture(MagnifyGesture().onChanged { _ in print("size") }.onEnded { _ in print("size ended") }
                    .simultaneously(with: RotateGesture().onChanged { _ in print("turn") }.onEnded { _ in print("turn ended") }))
        """
        state = r'func two(_ value: Double) -> String { "\((value * 100).rounded() / 100)" }'
        lines, _ = self.printed(state, body, [["pinch", "Whole", "1.9 45"], ["rotate", "Whole", "45"], ["pinch", "Whole", "1.9"],
                                              ["pinch", "Halves", "1.9 45"], ["pinch", "Halves", "1.9"]])
        self.assertEqual(lines, [["changed true true"] * 9 + ["ended 1.9 45.0"], ["changed false true"] * 9 + ["ended - 45.0"],
                                 ["changed true false"] * 9 + ["ended 1.9 -"], ["turn", "size"] * 9 + ["turn ended", "size ended"],
                                 ["size"] * 9 + ["size ended"]])
        out = self.run_host(state, body, {"check": [
            ["spread", "1", "begin 60 40 0"], ["spread", "1", "move 1.005 5 20 1.2 6 40"], ["spread", "1", "end 1.4 9 60"], ["expect", "Whole"]]}) / "0001"
        self.assertEqual((out / "app.log").read_text().splitlines(), ["changed false true", "changed true true", "changed true true", "ended 1.4 9.0"])

    def test_two_fingers_have_a_speed_while_they_move(self):
        """iOS gives none in the first change, then the change per second."""
        lines, _ = self.printed("", r"""
            Text("Size").frame(width: 100, height: 100)
                .gesture(MagnifyGesture().onChanged { print(Int(($0.velocity * 100).rounded())) }.onEnded { print("end \(Int($0.velocity))") })
            Text("Turn").frame(width: 100, height: 100)
                .gesture(RotateGesture().onChanged { print(Int($0.velocity.degrees.rounded())) }.onEnded { print("end \(Int($0.velocity.degrees))") })
        """, [["pinch", "Size", "1.9"], ["rotate", "Turn", "-45"]])
        self.assertEqual(lines, [["0"] + ["500"] * 8 + ["end 0"], ["0"] + ["-250"] * 8 + ["end 0"]])

    def test_rejects_invalid_two_finger_steps(self):
        begin = ["spread", "1", "begin 5 5 0"]
        invalid = {"scale": [["pinch", "Hold", "0"]], "words": [["rotate", "Hold", "a lot"]], "target": [["spread", "2", "begin 5 5 0"]],
                   "missing": [["spread", "1", "move 2 0 5"]], "backwards": [begin, ["spread", "1", "move 2 0 50 2 0 40"]], "short": [begin, ["spread", "1", "move 2 0"]]}
        checks = {name: [["expect", "Hold"], *steps] for name, steps in invalid.items()}
        out = self.run_host("", 'Text("Hold").gesture(MagnifyGesture())', checks, status=1)
        errors = {r["name"]: r["error"] for r in json.loads((out / "report.json").read_text())["results"]}
        for name, reason in (("scale", "pinch takes a scale"), ("words", "rotate takes degrees"), ("target", "No pinch or rotation"),
                             ("missing", "No fingers down"), ("backwards", "backwards"), ("short", "spread takes")):
            self.assertIn(reason, errors[name])

    def test_rejects_invalid_pointer_steps(self):
        down = ["pointer", "1", "begin 10 10 0"]
        move = ["pointer", "1", "move 11 12 40"]
        invalid = {
            "missing": [move], "negative": [["pointer", "1", "begin 10 10 -1"]],
            "nonfinite": [["pointer", "1", "begin nan 2 0"]], "target": [["pointer", "2", "begin 1 1 0"]],
            "phase": [down, ["pointer", "1", "other 2 2 10"]],
            "backwards": [down, move, ["pointer", "1", "move 12 13 39"]],
        }
        checks = {name: [["expect", "Hold"], *steps] for name, steps in invalid.items()}
        out = self.run_host("", 'Text("Hold").onLongPressGesture { print("held") }', checks, status=1)
        errors = {r["name"]: r["error"] for r in json.loads((out / "report.json").read_text())["results"]}
        for name, reason in (("missing", "No pointer down"), ("negative", "milliseconds"), ("nonfinite", "milliseconds"),
                             ("target", "No gesture"), ("phase", "Unknown pointer phase"), ("backwards", "backwards")):
            self.assertIn(reason, errors[name])

    def test_explore_does_not_count_controls_that_ignore_touches(self):
        screen = runpy.run_path(str(ROOT / "swift-host/run"))["screen"]
        button = {"kind": "button", "title": "Add"}
        slider = {"kind": "slider", "title": "", "value": "50%", "fraction": 0.5}
        off, add, behind, disabled, active = screen([
            dict(button, touch=[]), button, dict(slider, touch=[]), dict(slider, disabled=True), slider,
        ])
        for item in (off, behind):
            self.assertTrue(item["disabled"])
            self.assertIsNone(item["target"])
        self.assertEqual((add["action"], add["target"]), ("tap", "Add"))
        self.assertEqual(disabled["target"], "Slider 1")
        self.assertEqual((active["action"], active["target"]), ("slide", "Slider 2"))

    def test_each_gesture(self):
        steps = [["tap", "tap"], ["tap", "twice"], ["taps", "twice", "2"], ["tap", "both"], ["taps", "both", "2"], ["taps", "both", "3"],
                 ["tap", "located"], ["press", "long", "0.8"], ["press", "long", "0.1"], ["press", "long parts", "0.5"],
                 ["drag", "drag", "60 20"], ["drag", "drag", "4 0"], ["drag", "drag at once", "4 0"], ["press", "hold", "0.6"], ["drag", "tap", "60 0"]]
        log, frames = self.printed("""
            @GestureState private var pull = CGSize.zero
            @GestureState private var holds = false
            @State private var moved = CGSize.zero
            @State private var dragging = false
        """, """
            Text("pull \\(short(pull)) moved \\(short(moved)) holds \\(holds ? "yes" : "no")")
                .onChange(of: holds) { print("holds \\($1)") }
            Pad("tap").onTapGesture { print("tap") }
            Pad("twice").onTapGesture(count: 2) { print("two taps") }
            Pad("both").onTapGesture(count: 2) { print("both: two") }.onTapGesture { print("both: one") }
            Pad("located").onTapGesture { point in print("tap at \\(short(point))") }
            Pad("long").onLongPressGesture { print("long press") }
            Pad("long parts").onLongPressGesture(minimumDuration: 0.2, maximumDistance: 5) { print("long 0.2") } onPressingChanged: { print("pressing \\($0)") }
            Pad("drag").gesture(DragGesture()
                .updating($pull) { value, state, _ in state = value.translation }
                .onChanged { if !dragging { dragging = true; print("drag starts at \\(short($0.startLocation))") } }
                .onEnded { dragging = false; print("drag ends \\(short($0.translation)) at \\(short($0.location))"); moved = $0.translation })
            Pad("drag at once").gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { if !dragging { dragging = true; print("at once \\(short($0.translation))") } }
                .onEnded { dragging = false; print("at once ends \\(short($0.translation))") })
            Pad("hold").gesture(LongPressGesture(minimumDuration: 0.3).updating($holds) { value, state, _ in state = value }.onEnded { print("hold \\($0)") })
        """, steps)
        self.assertEqual(log, [
            ["tap"], [], ["two taps"], ["both: one"], ["both: two"], ["both: two", "both: one"], ["tap at 150,25"], ["long press"], [],
            ["pressing true", "long 0.2", "pressing false"], ["drag starts at 150,25", "drag ends 60,20 at 210,45"], [],
            ["at once 0,0", "at once ends 4,0"], ["holds true", "hold true", "holds false"], []])
        self.assertIn("pull 0,0 moved 60,20 holds no", json.dumps(frames[-1]["tree"]))

    def test_nested(self):
        steps = [["tap", "child"], ["tap", "high child"], ["tap", "same child"], ["tap", "button child"], ["tap", "a gap"], ["tap", "high button"],
                 ["press", "sequence", "0.4"], ["drag", "sequence", "60 20 0.4"], ["drag", "sequence", "60 20"], ["tap", "subviews"],
                 ["tap", "only this"], ["tap", "card"], ["press", "waits", "0.8"], ["tap", "waits"], ["drag", "Gesture 1", "0 30"]]
        log, _ = self.printed("", """
            VStack { Pad("child").onTapGesture { print("child") } }.onTapGesture { print("parent") }
            VStack { Pad("high child").onTapGesture { print("high child") } }.highPriorityGesture(TapGesture().onEnded { print("high parent") })
            VStack { Pad("same child").onTapGesture { print("same child") } }.simultaneousGesture(TapGesture().onEnded { print("same parent") })
            VStack { Button("button child") { print("button child") } }.onTapGesture { print("button parent") }
            HStack { Text("a gap"); Spacer(); Text("side") }.frame(width: 300).onTapGesture { print("only text") }
            Button("high button") { print("button") }.highPriorityGesture(TapGesture().onEnded { print("gesture") })
            Pad("sequence").gesture(LongPressGesture(minimumDuration: 0.2).sequenced(before: DragGesture()).onEnded { value in
                if case .second(let pressed, let drag) = value { print("sequence \\(pressed) \\(short(drag?.translation ?? .zero))") }
            })
            Pad("subviews").onTapGesture { print("inner") }.gesture(TapGesture().onEnded { print("outer") }, including: .subviews)
            Pad("only this").onTapGesture { print("inner") }.gesture(TapGesture().onEnded { print("outer") }, including: .gesture)
            VStack { Text("in a card").padding() }.accessibilityIdentifier("card").onTapGesture { print("card") }
            Pad("waits").onTapGesture { print("short") }.onLongPressGesture { print("long") }
            Circle().frame(width: 40, height: 40).gesture(DragGesture(coordinateSpace: .named("page")).onEnded { print("ball \\(short($0.translation))") })
        """, steps)
        self.assertEqual(log, [
            ["child"], ["high parent"], ["same parent", "same child"], ["button child"], ["only text"], ["gesture"], [], ["sequence true 53,18"], [],
            ["inner"], ["outer"], ["card"], ["long"], ["short"], ["ball 0,30"]])

    def test_a_touch_beside_a_view(self):
        """As recorded in TapReach and GestureForms: 20 points above a view still reach it, 20 points below don't."""
        steps = [["touch", "small", "0 30"], ["touch", "small", "0 34"], ["touch", "small", "0 -30"], ["touch", "tall", "0 59"], ["touch", "tall", "0 60"],
                 ["touch", "tall", "0 -60"], ["touch", "tall", "0 -61"], ["touch", "tall", "70 0"], ["touch", "tall", "69 0"],
                 ["touch", "inside", "0 30"], ["touch", "inside", "0 34"], ["touch", "a gap", "100 0"], ["touch", "a shape", "100 0"], ["touch", "at", "0 40"],
                 ["touch", "off", "0 0"], ["touch", "no hits", "0 0"]]
        log, _ = self.printed("", """
            VStack(spacing: 50) {
                Button("small") { print("small") }
                Text("tall").frame(width: 100, height: 80).background(Color.yellow).onTapGesture { print("tall") }
                VStack(spacing: 100) { Button("inside") { print("inside") }; Text("low") }
                    .frame(width: 300).contentShape(Rectangle()).onTapGesture { print("parent") }
                VStack(spacing: 10) {
                    HStack { Text("a gap"); Spacer(); Text("side") }.frame(width: 300).onTapGesture { print("only text") }
                    HStack { Text("a shape"); Spacer(); Text("edge") }.frame(width: 300).contentShape(Rectangle()).onTapGesture { print("whole row") }
                }
                Pad("at").onTapGesture { print("at \\(short($0))") }
                Button("off") { print("off") }.disabled(true)
                Button("no hits") { print("no hits") }.allowsHitTesting(false)
            }
        """, steps)
        self.assertEqual(log, [["small"], [], ["small"], ["tall"], [], ["tall"], [], [], ["tall"], ["inside"], ["parent"], ["whole row"], ["whole row"],
                               ["at 150,65"], [], []])

    def test_a_touch_on_a_screen_without_gestures(self):
        log, _ = self.printed("", 'Spacer().frame(height: 100); Button("alone") { print("alone") }', [["touch", "alone", "0 26"], ["touch", "alone", "0 34"]])
        self.assertEqual(log, [["alone"], []])

    def test_a_tap_beside_a_view_inside(self):
        """As recorded in TapForms: the text of a card is touched, but a button near it runs."""
        steps = [["tap", "Card"], ["tap", "Inner"], ["tap", "End"], ["tap", "Outer"], ["tap", "Far card"], ["tap", "Far deep"], ["tap", "Above"]]
        log, _ = self.printed("", """
            VStack { Text("Card"); Button("Inner") { print("inner") }; Text("End") }.padding().background(Color.yellow).onTapGesture { print("card") }
            VStack { Text("Outer"); Text("Deep").onTapGesture { print("deep") } }.onTapGesture { print("outer") }
            VStack(spacing: 50) { Text("Far card"); Button("Far inner") { print("far inner") } }.onTapGesture { print("far card") }
            VStack(spacing: 50) { Text("Far outer"); Text("Far deep").onTapGesture { print("far deep") } }.onTapGesture { print("far outer") }
            VStack { Text("Above"); Button("Not now") { print("not now") }.disabled(true) }.onTapGesture { print("above") }
        """, steps)
        self.assertEqual(log, [["inner"], ["inner"], ["inner"], ["deep"], ["far card"], ["far deep"], ["above"]])

    def test_presses(self):
        steps = [["press", "tap", "0.6"], ["press", "tap", "1.5"], ["tap", "long then tap"], ["press", "long then tap", "0.8"], ["tap", "dragged"],
                 ["drag", "dragged", "60 0"], ["tap", "same"], ["taps", "one inside two", "2"], ["tap", "one inside two"], ["tap", "off inside"],
                 ["press", "hold", "0.6"], ["press", "hold", "0.1"], ["press", "long parts", "0.1"], ["drag", "drag", "60 20"]]
        log, _ = self.printed("@GestureState private var holds = false; @GestureState private var pull = CGSize.zero; @State private var seen = false", r"""
            Pad("tap").onTapGesture { print("tap") }
            Pad("long then tap").onLongPressGesture { print("long") }.onTapGesture { print("tap") }
            VStack { Pad("dragged").onTapGesture { print("child") } }
                .gesture(DragGesture(minimumDistance: 0).onEnded { print("parent ends \(short($0.translation))") })
            Button("same") { print("button") }.simultaneousGesture(TapGesture().onEnded { print("gesture") })
            Pad("one inside two").onTapGesture { print("one") }.onTapGesture(count: 2) { print("two") }
            Pad("off inside").disabled(true).onTapGesture { print("off inside") }
            Pad("hold").gesture(LongPressGesture(minimumDuration: 0.3).onEnded { print("ended \($0), state \(holds)") }
                .updating($holds) { value, state, _ in print("updating \(value)"); state = value }.onChanged { print("changed \($0)") })
            Pad("long parts").onLongPressGesture { print("long") } onPressingChanged: { print("pressing \($0)") }
            Pad("drag").gesture(DragGesture().updating($pull) { value, state, _ in state = value.translation }
                .onChanged { _ in if !seen { seen = true; print("changed, state \(pull == .zero ? "zero" : "moved")") } }
                .onEnded { print("ended \(short($0.translation)), state \(short(pull))") })
                .onChange(of: pull == .zero) { print("state is \(pull == .zero ? "zero" : "moved")") }
        """, steps)
        self.assertEqual(log, [
            ["tap"], [], ["tap"], ["long"], ["child"], ["parent ends 60,0"], ["gesture", "button"], ["two"], ["one"], ["off inside"],
            ["updating true", "changed true", "ended true, state false"], ["updating true", "changed true"], ["pressing true", "pressing false"],
            ["changed, state moved", "state is moved", "ended 60,20, state 0,0", "state is zero"]])

    def test_values(self):
        """What each kind of two gestures at once reports, and state that a touch finds after the one before."""
        log, _ = self.printed("@State private var count = 0; @GestureState(resetTransaction: Transaction()) var start: CGPoint?", """
            let now = count
            Pad("adds").onTapGesture { count = now + 1; print("count \\(count)") }
            Pad("two").gesture(TapGesture().simultaneously(with: LongPressGesture(minimumDuration: 0.2)).onEnded { value in
                print("tap \\(value.first != nil) long \\(value.second != nil)")
            })
            Pad("either").gesture(LongPressGesture().exclusively(before: TapGesture()).onEnded { value in
                switch value { case .first: print("long"); case .second: print("tap") }
            })
            Pad("mapped").gesture(DragGesture().map { $0.translation.width }.onEnded { print("width \\($0)") })
            Pad("moves").gesture(DragGesture().updating($start) { value, start, _ in start = start ?? value.startLocation })
                .onChange(of: start) { print("start \\($1.map(short) ?? "nil")") }
        """, [["taps", "adds", "3"], ["press", "two", "0.5"], ["press", "either", "0.6"], ["tap", "either"], ["drag", "mapped", "-40 0"], ["drag", "moves", "40 0"]])
        self.assertEqual(log, [["count 1", "count 2", "count 3"], ["tap true long true"], ["long"], ["tap"], ["width -40.0"], ["start 150,25", "start nil"]])

    def test_simultaneous_taps_without_a_second_listener(self):
        log, _ = self.printed("", """
            Pad("twice").simultaneousGesture(TapGesture(count: 2).onEnded { print("twice") })
            Pad("three").gesture(TapGesture(count: 3).onEnded { print("three") })
        """, [["tap", "twice"], ["taps", "twice", "2"], ["taps", "twice", "4"], ["taps", "three", "3"]])
        self.assertEqual(log, [[], ["twice"], ["twice", "twice"], ["three"]])

    def test_steps_suggested_for_overlays(self):
        out = self.run_host("", """
            Text("inside").onLongPressGesture { print("inner") }
                .overlay(Text("between")).onTapGesture(count: 2) { print("outer") }
                .background(Text("outside"))
            VStack { Text("child") }.onLongPressGesture { print("stack") }
            Button("blocked") {}.allowsHitTesting(false)
        """, {"check": [["expect", "inside"], ["press", "inside", "1"], ["taps", "between", "2"], ["press", "child", "1"]]}) / "0001"
        self.assertEqual((out / "app.log").read_text().splitlines(), ["inner", "outer", "stack"])
        tree = json.loads((out / "trace.json").read_text())["frames"][0]["tree"]
        heard = {node["title"]: (set(node.get("touch", [])), disabled) for node, disabled in render.leaves(tree)}
        self.assertEqual(heard, {
            "inside": ({"press", "taps"}, False), "between": ({"taps"}, False), "outside": (set(), False),
            "child": ({"press"}, False), "blocked": (set(), True),
        })

    def test_what_takes_no_touch(self):
        out = self.run_host("", """
            Pad("off").onTapGesture { print("off") }.disabled(true)
            Pad("no hits").onTapGesture { print("no hits") }.allowsHitTesting(false)
            Pad("plain")
            Pad("tap").onTapGesture { print("tap") }
        """, {"off": [["expect", "tap"], ["tap", "off"]], "no hits": [["expect", "tap"], ["tap", "no hits"]], "plain": [["expect", "tap"], ["drag", "plain", "9 9"]],
              "many": [["expect", "tap"], ["taps", "tap", "0"]], "way": [["expect", "tap"], ["drag", "tap", "up"]]}, status=1)
        errors = {result["name"]: result["error"] for result in json.loads((out / "report.json").read_text())["results"]}
        for name, text in {"off": "off is disabled", "no hits": "allowsHitTesting(false)", "plain": "found 0", "many": "from 1 to 100", "way": '"60 20"'}.items():
            self.assertIn(text, errors[name])
        self.assertNotIn("Fatal", (out / "0001/app.log").read_text())

    def test_a_field_shares_a_tap_with_its_gesture(self):
        log, frames = self.printed("""
            enum Name: Hashable { case first, second }
            @FocusState private var focus: Name?
            @State private var plain = ""
            @State private var first = ""
            @State private var second = ""
        """, """
            Text("focus \\(focus.map { "\\($0)" } ?? "none")")
            TextField("Plain", text: $plain).onTapGesture { print("plain") }
            TextField("First", text: $first).focused($focus, equals: .first).onTapGesture { print("first") }
            TextField("Second", text: $second).onTapGesture { print("second") }.focused($focus, equals: .second)
        """, [["tap", "Plain"], ["enter", "Plain", "a"], ["tap", "First"], ["expect", "focus first"], ["tap", "Second"], ["expect", "focus second"],
              ["enter", "First", "b"], ["expect", "focus first"]])
        self.assertEqual(log, [["plain"], [], ["first"], [], ["second"], [], [], []])
        values = {item["title"]: item.get("value") for item in frames[-1]["tree"][0]["children"] if item["kind"] == "field"}
        self.assertEqual(values, {"Plain": "a", "First": "b", "Second": ""})

    def test_place_in_a_scrolled_list(self):
        log, _ = self.printed("", """
            List(0..<40) { row in
                HStack { Text("Row \\(row)"); Spacer(); Text("end \\(row)") }.onTapGesture { point in print("\\(row) at \\(point.x < 60 ? "start" : "end")") }
            }
        """, [["tap", "Row 2"], ["tap", "end 2"], ["scroll", "Row 30"], ["tap", "Row 30"]])
        self.assertEqual(log, [["2 at start"], ["2 at end"], [], ["30 at start"]])

    def test_ignoring_touches_leaves_only_the_control_outside(self):
        out = self.run_host('@State var name = ""; @State var amount = 0.0', """
            VStack {
                Button("Add") { print("wrong") }
                TextField("Name", text: $name)
                Slider(value: $amount) { Text("Rate") }
            }.allowsHitTesting(false).overlay(Button("Add") { print("added") })
        """, {
            "outside": [["expect", "Add"], ["tap", "Add"]],
            "field": [["expect", "Add"], ["enter", "Name", "A"]],
            "slider": [["expect", "Add"], ["slide", "Rate", "0.5"]],
        }, status=1)
        results = {result["name"]: result for result in json.loads((out / "report.json").read_text())["results"]}
        self.assertTrue(results["outside"]["ok"], results["outside"])
        self.assertEqual((out / results["outside"]["directory"] / "app.log").read_text().splitlines(), ["added"])
        for name in ("field", "slider"):
            self.assertIn("found 0", results[name]["error"])


if __name__ == "__main__":
    unittest.main()
