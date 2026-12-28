"""Check the moments between two screens that a `pump` step shows."""

import copy
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from xml.etree import ElementTree

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "swift-host"))
import motion  # noqa: E402

SOURCE = """
import SwiftUI
struct Root: View {
    @State private var on = false
    @State private var beats = false
    @State private var isShown = false
    @State private var short = false
    @State private var ends = 0
    @State private var gone = 0
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button("Go") { withAnimation(.linear(duration: 1)) { on.toggle() } completion: { ends += 1 } }
            Button("Beat") { beats = true }
            Button("Endless") { withAnimation(.linear.repeatForever()) { beats = true } completion: { ends += 1 } }
            Button("Show") { withAnimation(.linear(duration: 1)) { isShown.toggle() } }
            Button("Cut") { withAnimation(.linear(duration: 1)) { short.toggle() } }
            Button("Jump") { on.toggle() }
            Text("ends \\(ends), gone \\(gone)")
            Counter(value: on ? 100 : 0)
            Text("box").frame(width: on ? 200 : 100, height: 20).offset(x: on ? 80 : 0)
            Text("late").offset(x: on ? 80 : 0).animation(.linear(duration: 1).delay(0.5), value: on)
            Text("quick").offset(x: on ? 80 : 0).animation(.linear(duration: 1).speed(2), value: on)
            Text("still").offset(x: on ? 80 : 0).animation(nil, value: on)
            Rectangle().trim(from: 0, to: on ? 1 : 0.5).fill(on ? Color(red: 1, green: 0, blue: 0) : Color(red: 0, green: 0, blue: 1))
                .frame(width: 30, height: 30)
            Counter(name: "beat", value: beats ? 10 : 0).animation(.linear(duration: 1).repeatForever(), value: beats)
            Counter(name: "usual", value: beats ? 10000 : 0).animation(.default, value: beats)
            Counter(name: "bouncy", value: beats ? 10000 : 0).animation(.bouncy, value: beats)
            ZStack(alignment: .leading) {
                Text("floor")
                if isShown {
                    Text("guest").frame(width: 100).transition(.asymmetric(insertion: .move(edge: .leading), removal: .opacity))
                        .onDisappear { gone += 1 }
                    Button {} label: { VStack { Text("door"); Text("knob") } }.transition(.opacity)
                }
            }
            List { ForEach(short ? [1, 3] : [1, 2, 3], id: \\.self) { Text("row \\($0)") } }.frame(height: 220)
        }.frame(width: 300)
    }
}
struct Counter: View, Animatable {
    var name = "count"
    var value: Double
    nonisolated var animatableData: Double { get { value } set { value = newValue } }
    var body: some View { Text("\\(name) \\(Int(value.rounded()))") }
}
"""
CHECKS = {
    "way": [["tap", "Go"], ["expect", "count 0"], ["pump", 250], ["expect", "count 25"], ["pump", 500], ["expect", "count 75"], ["expect", "ends 0, gone 0"],
            ["pump", 250], ["expect", "count 100"], ["expect", "ends 1, gone 0"]],
    "instant": [["tap", "Go"], ["expect", "count 100"], ["expect", "ends 1, gone 0"]],
    "rest": [["tap", "Go"], ["pump", 100], ["tap", "Beat"], ["expect", "count 100"]],
    "back": [["tap", "Go"], ["pump", 500], ["tap", "Jump"], ["expect", "count 0"]],
    "beat": [["tap", "Beat"], ["pump", 300], ["expect", "beat 3"], ["pump", 1000], ["expect", "beat 7"], ["pump", 1000], ["expect", "beat 3"]],
    "come": [["tap", "Show"], ["pump", 250], ["expect", "guest"], ["pump", 1000], ["tap", "Show"], ["pump", 250], ["absent", "guest"],
             ["expect", "ends 0, gone 0"], ["pump", 750], ["expect", "ends 0, gone 1"]],
    # Without an animation, the one that runs goes on around the new value.
    "shifted": [["tap", "Go"], ["pump", 500], ["tap", "Jump"], ["pump", 0], ["expect", "count -50"], ["pump", 500], ["expect", "count 0"]],
    "endless": [["tap", "Endless"], ["expect", "ends 0, gone 0"]],
    "again": [["tap", "Go"], ["pump", 500], ["tap", "Go"], ["expect", "count 50"], ["pump", 250], ["expect", "count 56"],
              ["pump", 500], ["expect", "count 25"], ["pump", 250], ["expect", "count 0"]],
    # The numbers of iOS 27.2, from a recording of the animations' own `animate`.
    "springs": [["tap", "Beat"], ["pump", 100], ["expect", "usual 3,708"], ["expect", "bouncy 4,387"],
                ["pump", 100], ["expect", "usual 7,213"], ["expect", "bouncy 8,805"], ["pump", 200], ["expect", "usual 9,574"], ["expect", "bouncy 10,360"]],
    "list": [["tap", "Cut"], ["pump", 500], ["expect", "row 3"]],
}


@unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
class SwiftMotion(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.base = Path(temp.name)
        (cls.base / "Root.swift").write_text(SOURCE)
        (cls.base / "checks.json").write_text(json.dumps(CHECKS))
        cls.result = subprocess.run(
            [ROOT / "vphone", "swift", "Root.swift", "--view", "Root", "--checks", "checks.json", "--output", "out"],
            cwd=cls.base, env=dict(os.environ, XDG_CACHE_HOME=str(cls.base / "cache")), capture_output=True, text=True, timeout=300)
        report = json.loads((cls.base / "out/swift-host/report.json").read_text())
        cls.results = {result["name"]: result for result in report["results"]}

    def frames(self, name):
        folder = self.base / "out/swift-host" / self.results[name]["directory"]
        return {frame["step"]: frame for frame in json.loads((folder / "trace.json").read_text())["frames"]}

    def left(self, frame, *names):
        spots = dict(motion.positions(frame["motion"]))
        return [spots[name][0] for name in names]

    def test_scenarios(self):
        for name, result in self.results.items():
            self.assertIsNone(result.get("error"), name)

    def test_views_are_between_their_two_places(self):
        frames = self.frames("way")
        start, quarter = (self.left(frames[step], "box", "late", "quick", "still") for step in (1, 3))
        box, late, quick, still = (b - a for a, b in zip(start, quarter))
        self.assertAlmostEqual(box, 0.25 * 80 + 0.25 * 50, delta=0.1)
        self.assertAlmostEqual(late, 0, delta=0.1)
        self.assertAlmostEqual(quick, 40, delta=0.1)
        self.assertAlmostEqual(still, 0, delta=0.1)
        self.assertIn("#5147d2", motion.draw(frames[3]["motion"]))
        folder = self.base / "out/swift-host" / self.results["way"]["directory"]
        self.assertEqual((folder / "003.svg").read_text(), motion.draw(frames[3]["motion"]))
        self.assertNotEqual((folder / "003.svg").read_text(), (folder / "005.svg").read_text())

    def test_without_pump_nothing_is_between(self):
        for frame in self.frames("instant").values():
            self.assertNotIn("motion", frame)
        ended, whole = self.frames("way"), self.frames("instant")
        self.assertEqual(ended[max(ended)]["tree"], whole[1]["tree"])

    def test_a_view_moves_in_and_fades_out(self):
        frames = self.frames("come")
        here, = self.left(frames[2], "floor")
        guest = dict(motion.positions(frames[2]["motion"]))["guest"]
        self.assertLess(guest[0], here)
        self.assertIn('opacity="0.75"', motion.draw(frames[6]["motion"]))

    def test_every_picture_can_be_read(self):
        pictures = list(self.base.glob("out/swift-host/*/*.svg"))
        self.assertGreater(len(pictures), 20)
        for picture in pictures:
            with self.subTest(picture.relative_to(self.base)):
                ElementTree.parse(picture)

    def test_rows_and_their_card_move_together(self):
        frames = self.frames("list")
        spots = dict(motion.positions(frames[2]["motion"]))
        rows = [spots[f"row {number}"][1] for number in (1, 3)]
        self.assertAlmostEqual(rows[1] - rows[0], 1.5 * 52, delta=0.1)
        self.assertIn('height="130"', motion.draw(frames[2]["motion"]))

    def test_a_replay_draws_the_moments_and_refuses_broken_ones(self):
        moment = self.frames("way")[3]["motion"]
        self.assertTrue(motion.checked(moment))
        for change in (lambda m: m["updates"].clear(), lambda m: m["updates"][0].update(outside=9),
                       lambda m: m["updates"][0].update(earlier=[[1, ["1"]]]),
                       lambda m: m["updates"][0]["parts"].__setitem__(0, "1"),
                       lambda m: m["now"][0].update(transit=[[["url", "x"]], [], None, None])):
            broken = copy.deepcopy(moment)
            change(broken)
            with self.assertRaises((ValueError, KeyError, TypeError)):
                motion.checked(broken)
        replay = subprocess.run([ROOT / "swift-host/replay", self.base / "out/swift-host", "--output", self.base / "replay.html"],
                                capture_output=True, text=True)
        self.assertEqual(replay.returncode, 0, replay.stderr)


PAIR = """
import SwiftUI
struct Root: View {
    @State private var on = false
    var body: some View {
        VStack {
            Spot(x: on ? 50 : 10, y: on ? 40 : 10).offset(x: on ? 20 : 0)
            Button("Go") { withAnimation(.linear(duration: 1)) { on.toggle() } }
        }
    }
}
struct Spot: View, Animatable {
    var x: CGFloat
    var y: CGFloat
    nonisolated var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(x, y) }
        set { (x, y) = (newValue.first, newValue.second) }
    }
    var body: some View { Text("at \\(Int(x)) \\(Int(y))").font(.custom("Boxes", size: 20)) }
}
"""


class OnlyPairs(unittest.TestCase):
    """The linker takes only what an app names, and this one never names the conformance of CGFloat."""

    @unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
    def test_a_pair_moves_in_the_font_of_the_app(self):
        with tempfile.TemporaryDirectory() as temp:
            work = Path(temp)
            (work / "Root.swift").write_text(PAIR)
            (work / "checks.json").write_text(json.dumps({"a": [["tap", "Go"], ["pump", 500], ["expect", "at 30 25"]]}))
            result = subprocess.run(
                [ROOT / "vphone", "swift", "Root.swift", "--view", "Root", "--resources", ROOT / "tests/fixtures/fonts/Boxes-Regular.ttf",
                 "--checks", "checks.json", "--output", "out"],
                cwd=work, env=dict(os.environ, XDG_CACHE_HOME=str(work / "cache")), capture_output=True, text=True, timeout=300)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            trace, = work.glob("out/swift-host/*/trace.json")
            self.assertIn("motion", json.loads(trace.read_text())["frames"][2])
            self.assertIn("@font-face", trace.with_name("002.svg").read_text())


LONG = """
import SwiftUI
struct Root: View {
    @State private var short = false
    @State private var on = false
    var body: some View {
        VStack {
            Button("Cut") { withAnimation(.linear(duration: 1)) { short = true; on = true } }
            Far(x: on ? 100 : 0)
            List { ForEach((0..<200).filter { !short || $0 != 9 }, id: \\.self) { Text("row \\($0)") } }.frame(height: 400)
        }
    }
}
struct Far: View, Animatable {
    var x: Double
    nonisolated var animatableData: Double {
        get { x }
        set { x = newValue }
    }
    var body: some View { Text("far \\(Int(x))") }
}
"""


class LongList(unittest.TestCase):
    """The screens before and after a change leave out the rows out of view, as the one that shows does."""

    @unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
    def test_rows_in_view_move_and_the_others_keep_their_room(self):
        with tempfile.TemporaryDirectory() as temp:
            work = Path(temp)
            (work / "Root.swift").write_text(LONG)
            (work / "checks.json").write_text(json.dumps({"a": [["scroll", "300"], ["tap", "Cut"], ["pump", 500], ["expect", "far 50"]]}))
            result = subprocess.run(
                [ROOT / "vphone", "swift", "Root.swift", "--view", "Root", "--checks", "checks.json", "--output", "out"],
                cwd=work, env=dict(os.environ, XDG_CACHE_HOME=str(work / "cache")), capture_output=True, text=True, timeout=300)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            trace, = work.glob("out/swift-host/*/trace.json")
            moment = json.loads(trace.read_text())["frames"][3]["motion"]

        def rooms(nodes):
            for node in nodes:
                if node["kind"] == "skip":
                    yield node["length"]
                yield from rooms(node.get("children", ()))

        update, = moment["updates"]
        before, after = (list(rooms(update[side])) for side in ("before", "after"))
        self.assertEqual(len(before), 2)
        self.assertEqual(before[0], after[0])
        self.assertGreater(before[0], 52)
        self.assertGreater(after[1], 100 * 52)
        spots = dict(motion.positions(moment))
        self.assertAlmostEqual(spots["row 8"][1] - spots["row 7"][1], 52, delta=0.1)
        self.assertAlmostEqual(spots["row 10"][1] - spots["row 8"][1], 1.5 * 52, delta=0.1)


SPOT = """
import SwiftUI
struct Root: View {
    @State private var on = false
    var body: some View {
        Button("Go") { withAnimation(.linear(duration: 1)) { on.toggle() } }
        Spot(point: on ? .bottomTrailing : .top)
    }
}
struct Spot: View, Animatable {
    var point: UnitPoint
    nonisolated var animatableData: UnitPoint.AnimatableData {
        get { point.animatableData }
        set { point.animatableData = newValue }
    }
    var body: some View { Text("at \\(Int(point.x * 100)) \\(Int(point.y * 100))") }
}
"""


class Points(unittest.TestCase):
    @unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
    def test_a_unit_point_moves(self):
        with tempfile.TemporaryDirectory() as temp:
            work = Path(temp)
            (work / "Root.swift").write_text(SPOT)
            (work / "checks.json").write_text(json.dumps({"a": [["tap", "Go"], ["pump", 500], ["expect", "at 75 50"], ["pump", 500], ["expect", "at 100 100"]]}))
            result = subprocess.run(
                [ROOT / "vphone", "swift", "Root.swift", "--view", "Root", "--checks", "checks.json", "--output", "out"],
                cwd=work, env=dict(os.environ, XDG_CACHE_HOME=str(work / "cache")), capture_output=True, text=True, timeout=300)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)


MODIFIED = """
import SwiftUI
struct Shown: AnimatableModifier {
    let name: String
    var animatableData: Double
    func body(content: Content) -> some View { VStack { content; Text("\\(name) \\(Int(animatableData))") } }
}
struct Root: View {
    @State private var on = false
    var body: some View { VStack {
        Button("Go") { on = true }
        Text("text").modifier(Shown(name: "inner", animatableData: on ? 200 : 100))
            .modifier(Shown(name: "outer", animatableData: on ? 200 : 100).animation(.linear(duration: 1)))
    } }
}
"""


class Modified(unittest.TestCase):
    @unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
    def test_an_animated_modifier_leaves_its_view_alone(self):
        """Shimmer is made this way."""
        with tempfile.TemporaryDirectory() as temp:
            work = Path(temp)
            (work / "Root.swift").write_text(MODIFIED)
            (work / "checks.json").write_text(json.dumps({"a": [["tap", "Go"], ["pump", 500], ["expect", "outer 150"], ["expect", "inner 200"], ["pump", 500], ["expect", "outer 200"]]}))
            result = subprocess.run(
                [ROOT / "vphone", "swift", "Root.swift", "--view", "Root", "--checks", "checks.json", "--output", "out"],
                cwd=work, env=dict(os.environ, XDG_CACHE_HOME=str(work / "cache")), capture_output=True, text=True, timeout=300)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)


GAUGES = """
import SwiftUI
struct Root: View {
    @State private var share = 0.0
    @State private var on = false
    var body: some View {
        VStack(spacing: 0) {
            Button("Go") { withAnimation(.linear(duration: 1)) { on.toggle(); share = 0.5 } }
            Button("Jump") { share = 0.5 }
            Color.gray.frame(height: on ? 100 : 0)
            Slider(value: $share) { Text("Level") } minimumValueLabel: { if on { Text("low") } } maximumValueLabel: { Text("high") }
            ProgressView("Load", value: share)
            ProgressView()
            Toggle("Wifi", isOn: $on)
        }.frame(width: 300)
    }
}
"""


class Gauges(unittest.TestCase):
    @unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
    def test_knobs_and_bars_move_with_their_value(self):
        with tempfile.TemporaryDirectory() as temp:
            work = Path(temp)
            (work / "Root.swift").write_text(GAUGES)
            (work / "checks.json").write_text(json.dumps({
                "way": [["expect", "high"], ["tap", "Go"], ["pump", 500], ["pump", 500], ["value", "Level", "50%"]],
                "still": [["expect", "high"], ["tap", "Jump"], ["pump", 0], ["value", "Level", "50%"]]}))
            result = subprocess.run(
                [ROOT / "vphone", "swift", "Root.swift", "--view", "Root", "--checks", "checks.json", "--output", "out"],
                cwd=work, env=dict(os.environ, XDG_CACHE_HOME=str(work / "cache")), capture_output=True, text=True, timeout=300)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            folders = {saved["name"]: work / "out/swift-host" / saved["directory"] for saved in json.loads((work / "out/swift-host/report.json").read_text())["results"]}
            moments = {frame["step"]: frame["motion"] for frame in json.loads((folders["way"] / "trace.json").read_text())["frames"] if "motion" in frame}
            motion.checked(moments[3])
            places = [dict(motion.positions(moments[step])) for step in (2, 3)]
            boxes = [{(rect.get("width"), rect.get("height")): rect for rect in ElementTree.parse(folders[name] / picture).iter("{http://www.w3.org/2000/svg}rect")}
                     for name, picture in (("way", "003.svg"), ("way", "004.svg"), ("still", "002.svg"))]
        knobs = [float(rects["38", "24"].get("x")) for rects in boxes]
        # Halfway the track is 16.5 points shorter than at first, and the knob is at 25% of it.
        self.assertAlmostEqual(knobs[0], 61.5 + (260.67 - 16.5 - 38) * 0.25, delta=0.1)
        self.assertGreater(knobs[2], 150)
        self.assertIn(("75", "4"), boxes[0])
        self.assertIn(("150", "4"), boxes[1])
        self.assertIn(("150", "4"), boxes[2])
        # A switch is 62 points wide, and its knob goes from 2 to 24.
        switches = [(float(rects["62", "28"].get("x")), float(rects["36", "24"].get("x"))) for rects in boxes]
        self.assertEqual([knob - track for track, knob in switches], [13, 24, 2])
        # The gray view between them grows by 50 points around the middle.
        for name, way in (("Jump", -25), ("Level", 25), ("high", 25), ("Load", 25), ("Wifi", 25)):
            self.assertAlmostEqual(places[1][name][1] - places[0][name][1], way, delta=0.1)


LOOKS = """
import SwiftUI
struct Root: View {
    @State private var on = false
    var body: some View {
        Button("Go") { withAnimation(.linear(duration: 1)) { on.toggle() } }
        Color.red.frame(width: 100, height: 40).brightness(on ? 0.6 : 0).rotation3DEffect(.degrees(on ? 120 : 0), axis: (x: 0, y: 1, z: 0))
        Color.red.frame(width: 100, height: 40).blendMode(on ? .multiply : .screen)
    }
}
"""


class Looks(unittest.TestCase):
    @unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
    def test_color_effects_move_and_a_blend_mode_changes_at_once(self):
        with tempfile.TemporaryDirectory() as temp:
            work = Path(temp)
            (work / "Root.swift").write_text(LOOKS)
            (work / "checks.json").write_text(json.dumps({"a": [["tap", "Go"], ["pump", 500], ["expect", "Go"]]}))
            result = subprocess.run(
                [ROOT / "vphone", "swift", "Root.swift", "--view", "Root", "--checks", "checks.json", "--output", "out"],
                cwd=work, env=dict(os.environ, XDG_CACHE_HOME=str(work / "cache")), capture_output=True, text=True, timeout=300)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            picture, = work.glob("out/swift-host/*/002.svg")
            drawn = picture.read_text()
            self.assertIn('feColorMatrix values="1 0 0 0 0.3 ', drawn)
            self.assertIn("mix-blend-mode:multiply", drawn)
            self.assertIn("<use ", drawn)


CHANGES = """
import SwiftUI
struct Root: View {
    @State private var on = false
    private func go(_ name: String, _ animation: Animation) -> some View { Button(name) { withAnimation(animation) { on.toggle() } } }
    var body: some View {
        VStack(alignment: .leading) {
            go("Smooth", .smooth(duration: 1))
            go("Bouncy", .bouncy(duration: 0.6))
            go("Physics", .interpolatingSpring(stiffness: 50, damping: 8))
            go("Linear", .linear(duration: 1))
            go("Ease", .easeInOut(duration: 1))
            Color.gray.frame(width: 20, height: 20).accessibilityElement().accessibilityLabel("box").offset(x: on ? 300 : 0)
            Reader(x: on ? 300 : 0)
        }.frame(width: 320, alignment: .leading)
    }
}
struct Reader: View, Animatable {
    var x: Double
    nonisolated var animatableData: Double { get { x } set { x = newValue } }
    var body: some View { Text("x \\(Int(x.rounded()))") }
}
"""
# Where iOS 27.2 has the box after each tenth of a second, from the recording HeldChange. None is a tap on the second button.
RECORDED = {
    ("Smooth", "Smooth"): ([41, 109.33, 170, None, 176.67, 139.67, 98.67, 64.67, 41.33], 5),
    ("Smooth", "Bouncy"): ([41, 109.33, 170, None, 138.33, 57.67, 9.33, -6.67, -6.33], 5),
    ("Physics", "Physics"): ([56.33, 162, 255, None, 253.33, 153.33, 49.67, -12.67], 0.5),
    ("Bouncy", "Linear"): ([102, 229.67, None, 266, 250, 217, 182.33], 0.5),
    # From RealChange, whose animations run in real time. Pairs have the milliseconds before each place.
    ("Ease", "Smooth"): ([(320, 62.5), (50, 84), None, (50, 80), (50, 73), (50, 63), (50, 53.5), (50, 44), (50, 36.5), (50, 29.5), (50, 24), (50, 19)], 3),
    ("Linear", "Bouncy"): ([(380, 110.5), (20, None), None, (30, 112.5), (50, 93.5), (50, 66.5), (50, 40.5), (50, 20.5), (50, 7.5), (50, -0.5), (50, -4), (50, -5)], 6),
}


class Interrupted(unittest.TestCase):
    @unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
    def test_an_animation_that_takes_over_moves_as_recorded(self):
        checks = {" ".join(pair): [["tap", pair[0]], *(["tap", pair[1]] if place is None else ["pump", place[0] if isinstance(place, tuple) else 100] for place in places), ["expect", "Smooth"]]
                  for pair, (places, _) in RECORDED.items()}
        with tempfile.TemporaryDirectory() as temp:
            work = Path(temp)
            (work / "Root.swift").write_text(CHANGES)
            (work / "checks.json").write_text(json.dumps(checks))
            result = subprocess.run(
                [ROOT / "vphone", "swift", "Root.swift", "--view", "Root", "--checks", "checks.json", "--output", "out"],
                cwd=work, env=dict(os.environ, XDG_CACHE_HOME=str(work / "cache")), capture_output=True, text=True, timeout=300)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            for saved in json.loads((work / "out/swift-host/report.json").read_text())["results"]:
                places, delta = RECORDED[tuple(saved["name"].split())]
                trace = json.loads((work / "out/swift-host" / saved["directory"] / "trace.json").read_text())
                frames = {frame["step"]: frame for frame in trace["frames"]}
                for step, place in enumerate(places, 2):
                    place = place[1] if isinstance(place, tuple) else place
                    if place is None:
                        continue
                    with self.subTest(saved["name"], step=step):
                        spots = motion.positions(frames[step]["motion"])
                        left = {name: box[0] for name, box in spots}
                        self.assertAlmostEqual(left["box"] - left["Smooth"], place, delta=delta)
                        number, = (int(name[2:]) for name, _ in spots if name.startswith("x "))
                        self.assertAlmostEqual(number, left["box"] - left["Smooth"], delta=0.6)


WEDGE = """
import SwiftUI
struct Wedge: Shape {
    var part: Double
    var animatableData: Double {
        get { part }
        set { part = newValue }
    }
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * part, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}
struct Root: View {
    @State private var on = false
    var body: some View {
        VStack {
            Button("Go") { withAnimation(.linear(duration: 1)) { on.toggle() } }
            Button("Jump") { on.toggle() }
            Wedge(part: on ? 1 : 0.2).fill(.blue).frame(width: on ? 200 : 100, height: 100)
            Wedge(part: on ? 1 : 0.2).scale(0.5).stroke(.red, lineWidth: 2).frame(width: 200, height: 50)
            Text("clip").frame(width: 100, height: 40).background(.green).clipShape(Wedge(part: on ? 1 : 0.2))
        }
    }
}
"""


class OwnShapes(unittest.TestCase):
    @unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
    def test_the_numbers_of_an_own_shape_move(self):
        with tempfile.TemporaryDirectory() as temp:
            work = Path(temp)
            (work / "Root.swift").write_text(WEDGE)
            (work / "checks.json").write_text(json.dumps({
                "way": [["expect", "clip"], ["tap", "Go"], ["pump", 0], ["pump", 500], ["pump", 500], ["expect", "clip"]],
                "still": [["expect", "clip"], ["tap", "Jump"], ["pump", 0], ["expect", "clip"]]}))
            result = subprocess.run(
                [ROOT / "vphone", "swift", "Root.swift", "--view", "Root", "--checks", "checks.json", "--output", "out"],
                cwd=work, env=dict(os.environ, XDG_CACHE_HOME=str(work / "cache")), capture_output=True, text=True, timeout=300)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            folders = {saved["name"]: work / "out/swift-host" / saved["directory"] for saved in json.loads((work / "out/swift-host/report.json").read_text())["results"]}

            def widths(name, picture):
                """How far the top edge of each wedge goes, in the order of the screen."""
                paths = [path.get("d") for path in ElementTree.parse(folders[name] / picture).iter("{http://www.w3.org/2000/svg}path")]
                corners = [[float(number) for number in re.findall(r"-?\d+(?:\.\d+)?", path)] for path in paths if path.count("L") == 3]
                return sorted(round(numbers[2] - numbers[0], 1) for numbers in corners)

            # The first one also gets wider, from 100 to 200, so halfway it goes to 0.6 of 150.
            self.assertEqual(widths("way", "003.svg"), [20, 20, 20])
            self.assertEqual(widths("way", "004.svg"), [60, 60, 90])
            self.assertEqual(widths("way", "005.svg"), [100, 100, 200])
            self.assertEqual(widths("still", "003.svg"), [100, 100, 200])


class UnusedCode(unittest.TestCase):
    @unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
    def test_an_app_without_animations_holds_none_of_this(self):
        with tempfile.TemporaryDirectory() as temp:
            result = subprocess.run(
                [ROOT / "vphone", "swift", ROOT / "swift-host/examples/Market.swift", "--checks", ROOT / "swift-host/examples/market.json",
                 "--output", "out"], cwd=temp, env=dict(os.environ, XDG_CACHE_HOME=temp), capture_output=True, text=True, timeout=300)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            app, = Path(temp).glob("vphone-swift-host/*/app")
            for name in (b"UnitCurve", b"AnyTransition", b"libFoundation.so"):
                self.assertNotIn(name, app.read_bytes())


ROLL = """
import SwiftUI
struct Root: View {
    @State private var count = 1
    var body: some View {
        VStack {
            Button("Go") { withAnimation(.linear(duration: 0.1)) { count = 7 } }
            Button("Jump") { count = 7 }
            Button("Slow") { withAnimation(.linear(duration: 2)) { count = 7 } }
            Text("\\(count)").contentTransition(.numericText()).font(.system(size: 60, weight: .bold))
            Text("a\\(count)").contentTransition(.numericText(countsDown: true))
            Text("b\\(120 + count)").contentTransition(.numericText(value: Double(-count)))
            VStack { Text("c\\(count)").contentTransition(.opacity) }.contentTransition(.numericText())
        }
    }
}
"""


class Digits(unittest.TestCase):
    def test_which_characters_change(self):
        self.assertEqual(motion.pairs("1", "7"), [(0, "7", "1")])
        self.assertEqual(motion.pairs("$199", "$200"), [(0, "$", None), (1, "2", "1"), (2, "0", "9"), (3, "0", "9")])
        self.assertEqual(motion.pairs("99", "100"), [(0, "1", " "), (1, "0", "9"), (2, "0", "9")])
        self.assertEqual(motion.pairs("100", "99"), [(0, "", "1"), (0, "9", "0"), (1, "9", "0")])

    def test_the_spring_swings_past_its_place_as_filmed(self):
        # The film: about 15 points of 36 left after 125 ms, past the end at 300 ms, back at 400 ms, still after 0.8 s.
        for time, low, high in ((0, 1, 1), (0.1, 0.3, 0.5), (0.27, -0.13, -0.04), (0.8, -0.01, 0.01)):
            self.assertTrue(low <= motion.recoil(time, 0.42, 0.57) <= high, time)

    @unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
    def test_digits_roll_whatever_the_animation_is(self):
        with tempfile.TemporaryDirectory() as temp:
            base = Path(temp)
            (base / "Root.swift").write_text(ROLL)
            (base / "checks.json").write_text(json.dumps({
                "roll": [["tap", "Go"], ["pump", 125], ["expect", "7"], ["pump", 800]], "jump": [["tap", "Jump"], ["pump", 125], ["expect", "7"]],
                "rest": [["tap", "Go"], ["expect", "7"]],
                "slow": [["tap", "Slow"], ["pump", 1000], ["expect", "7"]]}))
            result = subprocess.run([ROOT / "vphone", "swift", "Root.swift", "--view", "Root", "--checks", "checks.json", "--output", "out"],
                                    cwd=base, env=dict(os.environ, XDG_CACHE_HOME=temp), capture_output=True, text=True, timeout=300)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            report = json.loads((base / "out/swift-host/report.json").read_text())
            frames = {}
            for saved in report["results"]:
                trace = json.loads((base / "out/swift-host" / saved["directory"] / "trace.json").read_text())
                frames[saved["name"]] = {frame["step"]: frame for frame in trace["frames"]}
        moment = frames["roll"][2]["motion"]
        self.assertTrue(motion.checked(moment))
        self.assertIn("7", dict(motion.positions(moment)))
        picture = ElementTree.fromstring(motion.draw(moment))
        texts = {}

        def walk(element, groups):
            if element.tag.endswith("tspan"):
                texts.setdefault(element.text, []).append((float(element.get("y")), groups))
            for child in element:
                walk(child, groups + [child.attrib] if child.tag.endswith("}g") else groups)

        walk(picture, [])
        # In the first two texts, a new digit comes from below or above and the old one goes the other way.
        (up_new, _), (down_new, _), (value_new, _), *_ = texts["7"]
        (up_old, _), (down_old, _), (value_old, _), *_ = texts["1"]
        self.assertGreater(up_new, up_old)
        self.assertLess(down_new, down_old)
        self.assertLess(value_new, value_old)
        self.assertEqual(len(texts["b12"]), 1)
        self.assertIn("c7", texts)  # It is over, because its own transition fades in 0.1 seconds.
        self.assertIn("feGaussianBlur", motion.draw(moment))
        self.assertNotIn("motion", frames["roll"][4])
        self.assertNotIn("motion", frames["jump"][2])
        # After a second, the digits are in place, and only the text that fades with the animation still shows both.
        slow = motion.draw(frames["slow"][2]["motion"])
        self.assertNotIn(">1</tspan>", slow)
        self.assertIn(">7</tspan>", slow)
        self.assertIn(">c1</tspan>", slow)


@unittest.skipUnless(shutil.which("swiftc") and sys.platform == "linux", "Swift on Linux")
class AskedRounds(unittest.TestCase):
    """Rounds of a repeating animation that an app runs by hand. The numbers are Apple's, from CurveValues on iOS 27.2."""

    def test_a_round_begins_when_the_last_one_is_found_over(self):
        source = """import Foundation
import SwiftUI
struct Asker: CustomAnimation {
    nonisolated(unsafe) static var isDone = false
    func animate<V: VectorArithmetic>(value: V, time: TimeInterval, context: inout AnimationContext<V>) -> V? {
        guard !Self.isDone else { return nil }
        Self.isDone = true
        tell(.linear(duration: 0.4).repeatForever(), [40, 50, 75, 90, 130], value, context)
        tell(.linear(duration: 0.4).repeatCount(3, autoreverses: false), [40, 50, 90], value, context)
        tell(.linear(duration: 0.4).repeatCount(2, autoreverses: false).delay(0.2), [10, 60, 75, 100], value, context)
        return nil
    }
    private func tell<V: VectorArithmetic>(_ animation: Animation, _ frames: [Int], _ value: V, _ context: AnimationContext<V>) {
        var context = context, shown = ["asked"]
        for frame in 0...130 {
            guard let part = animation.base.animate(value: value, time: Double(frame) / 100, context: &context) else { shown.append("over \\(frame)"); break }
            if frames.contains(frame) { shown.append(String(format: "%.4f", (part.magnitudeSquared / value.magnitudeSquared).squareRoot())) }
        }
        print(shown.joined(separator: " "))
    }
}
struct Meter: ViewModifier, Animatable {
    var animatableData: CGFloat
    func body(content: Content) -> some View { content.opacity(animatableData / 100) }
}
struct Root: View {
    @State private var on = false
    var body: some View { VStack {
        Button("Go") { withAnimation(Animation(Asker())) { on = true } }
        Text("on \\(on)").modifier(Meter(animatableData: on ? 100 : 50))
    } }
}
"""
        with tempfile.TemporaryDirectory() as temp:
            work = Path(temp)
            (work / "Root.swift").write_text(source)
            (work / "check.json").write_text(json.dumps({"check": [["tap", "Go"], ["pump", 100], ["expect", "on true"]]}))
            result = subprocess.run([ROOT / "vphone", "swift", "Root.swift", "--view", "Root", "--checks", "check.json", "--output", "out"],
                                    cwd=work, env=dict(os.environ, XDG_CACHE_HOME=str(work / "cache")), capture_output=True, text=True, timeout=300)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            log = next((work / "out").rglob("app.log")).read_text()
        self.assertEqual(re.findall(r"^asked (.*)$", log, re.M),
                         ["1.0000 0.7750 0.1500 0.2250 0.8000", "1.0000 0.2250 0.2250 over 122", "0.0000 1.0000 0.3500 0.9750 over 101"])


class PumpStep(unittest.TestCase):
    def test_the_time_is_checked(self):
        import runpy

        runner = runpy.run_path(str(ROOT / "swift-host/run"))
        self.assertEqual(runner["plain"]([["pump", 250], ["pump", "16.5"], ["tap", "Go"]]), [["pump", "250"], ["pump", "16.5"], ["tap", "Go"]])
        for value in ("-1", "60001", "soon", "1e3"):
            with self.assertRaises(ValueError):
                runner["validate_step"]("check", 1, ["pump", value])


if __name__ == "__main__":
    unittest.main()
