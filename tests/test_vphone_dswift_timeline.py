import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "swift-host"))
import layout  # noqa: E402
import motion  # noqa: E402

TIMES = """
import SwiftUI
struct Every: TimelineSchedule {
    let step: Double
    func entries(from start: Date, mode: TimelineScheduleMode) -> AnyIterator<Date> {
        var count = -1.0
        return AnyIterator { count += 1; return start.addingTimeInterval(count * step) }
    }
}
struct Root: View {
    @State private var start = Date()
    @State private var paused = false
    @State private var frames = 0
    func tenths(_ date: Date) -> Int { Int((date.timeIntervalSince(start) * 10 + 0.01).rounded(.down)) }
    var body: some View {
        VStack {
            TimelineView(.animation) { context in Text("live \\(tenths(context.date))") }
            TimelineView(.animation(minimumInterval: 0.5, paused: paused)) { context in
                Text("half").onChange(of: context.date) { frames += 1 }
            }
            TimelineView(.periodic(from: start, by: 1)) { context in
                Text("second \\(tenths(context.date) / 10) \\(context.cadence == .live ? "live" : "slow")")
            }
            TimelineView(.everyMinute) { _ in Text("minute") }
            TimelineView(.explicit([start, start + 0.2, start + 0.4])) { context in Text("explicit \\(tenths(context.date))") }
            TimelineView(Every(step: 0.25)) { context in Text("own \\(tenths(context.date))") }
            Text("frames \\(frames)")
            Button("Pause") { paused.toggle() }
        }
    }
}
"""
TIME_CHECKS = {
    "still": [["expect", "live 0"], ["expect", "explicit 0"]],
    "pumped": [["expect", "live 0"], ["pump", 1250], ["expect", "live 12"], ["expect", "second 1 slow"], ["expect", "explicit 4"],
               ["expect", "own 12"], ["expect", "frames 2"]],
    "paused": [["pump", 1250], ["tap", "Pause"], ["pump", 2000], ["expect", "live 32"], ["expect", "frames 3"]],
    "waiting": [["expect", "second 0 slow"], ["eventually", "second 1 slow", "3000"]],
}
ANIMATORS = """
import SwiftUI
struct Pose { var x: CGFloat = 0; var size = CGSize.zero; var angle = Angle.zero }
struct Card: View { let name: String; var body: some View { Color.gray.accessibilityElement().accessibilityLabel(name) } }
struct Root: View {
    @Namespace private var space
    @State private var on = false
    @State private var keys = 0
    @State private var rounds = 0
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button("Go") { withAnimation(.linear(duration: 1)) { on.toggle() } }
            HStack { if !on { Card(name: "small").matchedGeometryEffect(id: "card", in: space).frame(width: 40, height: 40) }; Spacer() }.frame(height: 40)
            HStack { Spacer(); if on { Card(name: "large").matchedGeometryEffect(id: "card", in: space).frame(width: 120, height: 80) } }.frame(height: 80)
            Card(name: "early").matchedGeometryEffect(id: "bar", in: space, isSource: false).frame(width: 5, height: 5)
            Card(name: "bar").frame(width: 80, height: 30).matchedGeometryEffect(id: "bar", in: space)
            Button("Keys") { keys += 1 }
            Text("star").keyframeAnimator(initialValue: Pose(), trigger: keys) { view, pose in
                view.offset(pose.size).overlay(Text("x \\(Int(pose.x)) \\(Int(pose.angle.degrees)) \\(Int(pose.size.width))"))
            } keyframes: { _ in
                KeyframeTrack(\\.x) { LinearKeyframe(100, duration: 1); LinearKeyframe(50, duration: 1) }
                KeyframeTrack(\\.size) { CubicKeyframe(CGSize(width: 40, height: 10), duration: 1) }
                KeyframeTrack(\\.angle) { LinearKeyframe(.degrees(90), duration: 1) }
            }
            Text("spin").keyframeAnimator(initialValue: 0.0) { _, x in Text("spin \\(Int(x))") } keyframes: { _ in LinearKeyframe(10, duration: 1) }
            Button("Phases") { rounds += 1 }
            PhaseAnimator([0.0, 10, 20], trigger: rounds) { Text("once \\(Int($0))") } animation: { _ in .linear(duration: 0.5) }
            Text("beat").phaseAnimator([1, 2, 3]) { _, phase in Text("beat \\(phase)") } animation: { _ in .linear(duration: 0.4) }
        }.frame(width: 300)
    }
}
"""
ANIMATOR_CHECKS = {
    "hero": [["tap", "Go"], ["pump", 500], ["pump", 500], ["expect", "Go"]],
    "keys": [["tap", "Keys"], ["pump", 500], ["expect", "x 50 45 20"], ["pump", 1000], ["expect", "x 75 90 40"], ["pump", 1000], ["expect", "x 50 90 40"],
             ["tap", "Keys"], ["pump", 0], ["expect", "x 0 0 0"]],
    "at once": [["tap", "Keys"], ["expect", "x 50 90 40"], ["expect", "spin 0"], ["expect", "beat 1"], ["tap", "Phases"], ["expect", "once 0"]],
    "endless": [["pump", 500], ["expect", "spin 5"], ["expect", "beat 3"], ["pump", 500], ["expect", "spin 0"], ["pump", 250], ["expect", "beat 2"]],
    "phases": [["tap", "Phases"], ["pump", 100], ["expect", "once 10"], ["pump", 500], ["expect", "once 20"], ["pump", 500], ["expect", "once 0"],
               ["pump", 1000], ["expect", "once 0"]],
}
NUMBERS = """
import SwiftUI
struct Pose { var x = 0.0, scale = 1.0, angle = Angle.zero }
@MainActor func rows() -> [String] {
    let track = KeyframeTimeline(initialValue: Pose()) {
        KeyframeTrack(\\.x) { LinearKeyframe(100, duration: 0.4); CubicKeyframe(50, duration: 0.4); CubicKeyframe(80, duration: 0.4) }
        KeyframeTrack(\\.scale) {
            SpringKeyframe(2, duration: 0.3, spring: .bouncy)
            MoveKeyframe(0.5)
            LinearKeyframe(1, duration: 0.5, timingCurve: .easeInOut)
        }
        KeyframeTrack(\\.angle) { CubicKeyframe(.degrees(90), duration: 0.2); SpringKeyframe(.zero) }
    }
    let single = KeyframeTimeline(initialValue: 0.0) {
        CubicKeyframe(10, duration: 1)
        CubicKeyframe(0, duration: 1)
        CubicKeyframe(20, duration: 1, startVelocity: 0, endVelocity: 0)
    }
    let values = [track.duration] + (0...8).flatMap { step in
        let pose = track.value(time: Double(step) / 5)
        return [pose.x, pose.scale, pose.angle.degrees]
    } + (0...12).map { single.value(time: Double($0) / 4) }
    return values.map { "\\($0)" }
}
struct Root: View {
    @State private var state = "new"
    var body: some View { VStack { Text(rows().joined(separator: " ")); Text(state); Button("Read") { state = "read" } } }
}
"""
# The same program on iOS 27.2 (MotionValues in swiftui-reference).
APPLE = [1.6, 0, 1, 0, 50, 1.8737, 90, 100, 0.5408, 25.6126, 88.75, 0.8341, 3.5588, 50, 1, 0.4085, 63.75, 1, 0.0428, 80, 1, 0.0043,
         80, 1, 0.0004, 80, 1, 0,
         0, 1.5625, 5, 8.4375, 10, 8.4375, 5, 1.5625, 0, 3.125, 10, 16.875, 20]


@unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
class Timelines(unittest.TestCase):
    def play(self, source, checks):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        work = Path(temp.name)
        (work / "Root.swift").write_text(source)
        (work / "checks.json").write_text(json.dumps(checks))
        done = subprocess.run(
            [ROOT / "vphone", "swift", "Root.swift", "--view", "Root", "--checks", "checks.json", "--output", "out"],
            cwd=work, env=dict(os.environ, XDG_CACHE_HOME=str(work / "cache")), capture_output=True, text=True, timeout=300)
        report = work / "out/swift-host/report.json"
        self.assertTrue(report.exists(), done.stdout + done.stderr)
        frames = {}
        for result in json.loads(report.read_text())["results"]:
            with self.subTest(result["name"]):
                self.assertIsNone(result.get("error"))
            trace = json.loads((report.parent / result["directory"] / "trace.json").read_text())
            frames[result["name"]] = {frame["step"]: frame for frame in trace["frames"]}
        return frames

    def test_schedules_follow_the_clock(self):
        self.play(TIMES, TIME_CHECKS)

    def test_matched_views_keyframes_and_phases(self):
        frames = self.play(ANIMATORS, ANIMATOR_CHECKS)["hero"]
        first, last = ({node["label"]: node["rect"] for node in layout.positions(frames[step]["tree"]) if "label" in node} for step in (0, 3))
        between = dict(motion.positions(frames[2]["motion"]))
        self.assertNotIn("small", between)
        for now, a, b in zip(between["large"], first["small"], last["large"], strict=True):
            self.assertAlmostEqual(now, (a + b) / 2, delta=0.02)
        self.assertEqual(first["early"], first["bar"])

    def test_keyframes_have_the_numbers_of_ios(self):
        frames = self.play(NUMBERS, {"numbers": [["tap", "Read"], ["expect", "read"]]})
        title = frames["numbers"][0]["tree"][0]["children"][0]["title"]
        for ours, apple in zip(map(float, title.split()), APPLE, strict=True):
            self.assertAlmostEqual(ours, apple, delta=0.00011)


if __name__ == "__main__":
    unittest.main()
