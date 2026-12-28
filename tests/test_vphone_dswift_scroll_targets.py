import json
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
FIXTURES = ROOT / "tests/fixtures/scrolling"

APP = '''import SwiftUI

struct Fixed: ScrollTargetBehavior {
    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        print("from \\(Int(context.originalTarget.rect.minY)) to \\(Int(target.rect.minY)) in \\(Int(context.containerSize.height)) of \\(Int(context.contentSize.height))")
        target.rect.origin.y = 120
    }
}

struct Snaps: View {
    let kind: String
    @State private var row: Int?

    var body: some View {
        VStack(spacing: 0) {
            Button("To 7") { row = 7 }
            Text(verbatim: "row \\(row ?? -1)")
            Group {
                switch kind {
                case "paging": ScrollView { rows }.scrollTargetBehavior(.paging)
                case "aligned": ScrollView { rows.scrollTargetLayout() }.scrollTargetBehavior(.viewAligned).scrollPosition(id: $row)
                case "one": ScrollView { rows.scrollTargetLayout() }.scrollTargetBehavior(.viewAligned(limitBehavior: .always)).scrollPosition(id: $row)
                case "own": ScrollView { rows }.scrollTargetBehavior(Fixed())
                case "lazy": ScrollView { LazyVStack(spacing: 0) { cells }.scrollTargetLayout() }.scrollTargetBehavior(.viewAligned).scrollPosition(id: $row)
                default: ScrollView { rows.scrollTargetLayout() }.scrollPosition(id: $row)
                }
            }
            .frame(height: 300)
            Spacer()
        }
    }

    var rows: some View { VStack(spacing: 0) { cells } }
    var cells: some View {
        ForEach(0..<20, id: \\.self) { Text("s \\($0)").frame(height: 80).frame(maxWidth: .infinity) }
    }
}

struct Paging: View { var body: some View { Snaps(kind: "paging") } }
struct Aligned: View { var body: some View { Snaps(kind: "aligned") } }
struct One: View { var body: some View { Snaps(kind: "one") } }
struct Own: View { var body: some View { Snaps(kind: "own") } }
struct Lazy: View { var body: some View { Snaps(kind: "lazy") } }
struct Plain: View { var body: some View { Snaps(kind: "plain") } }

struct Shelves: View {
    @State private var first: Int? = 3
    @State private var second: Int?

    var body: some View {
        VStack {
            Text(verbatim: "first \\(first ?? -1) second \\(second ?? -1)")
            shelf("a", $first)
            shelf("b", $second)
        }
    }

    func shelf(_ name: String, _ place: Binding<Int?>) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                ForEach(0..<8, id: \\.self) { Text("\\(name) \\($0)").frame(width: 200, height: name == "a" ? 90 : 60) }
            }
            .scrollTargetLayout()
        }
        .contentMargins(.horizontal, 20, for: .scrollContent)
        .scrollTargetBehavior(.viewAligned)
        .scrollPosition(id: place)
    }
}

struct Left: View {
    @State private var position = ScrollPosition(edge: .bottom)
    var body: some View {
        VStack {
            Button("Up") { position.scrollTo(edge: .top) }
            Text(verbatim: "edge \\(position.edge.map { "\\($0)" } ?? "none"), by hand \\(position.isPositionedByUser)")
            ScrollView { VStack { ForEach(0..<30, id: \\.self) { Text("l \\($0)").frame(height: 40) } } }
                .scrollPosition($position)
                .onScrollPhaseChange { old, new in print("\\(old) to \\(new)") }
                .frame(height: 300)
        }
    }
}
'''


APP += '''
struct Free: View {
    let anchor: UnitPoint?
    @State private var row: Int?
    var body: some View {
        VStack(spacing: 0) {
            Text(verbatim: "row \\(row ?? -1)")
            ScrollView(.horizontal) {
                HStack(spacing: 10) { ForEach(0..<12, id: \\.self) { Text("s \\($0)").frame(width: 200, height: 200) } }.scrollTargetLayout()
            }
            .scrollPosition(id: $row, anchor: anchor)
        }
    }
}
struct Near: View { var body: some View { Free(anchor: nil) } }
struct Middle: View { var body: some View { Free(anchor: .center) } }
'''


class ScrollTargets(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(cls.temp.cleanup)
        cls.work = Path(cls.temp.name)
        (cls.work / "App.swift").write_text(APP)

    def run_view(self, view, *steps):
        """The spots of the scroll views after each step, and what the app printed."""
        (self.work / "checks.json").write_text(json.dumps({"all": steps}))
        result = subprocess.run(
            [ROOT / "vphone", "swift", "App.swift", "--view", view, "--checks", "checks.json", "--output", view],
            cwd=self.work, env=dict(os.environ, XDG_CACHE_HOME=str(self.work / "cache")), capture_output=True, text=True, timeout=300,
        )
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        host = self.work / view / "swift-host"
        folder = host / json.loads((host / "report.json").read_text())["results"][0]["directory"]
        frames = json.loads((folder / "trace.json").read_text())["frames"]
        return [list(self.spots(frame["tree"])) for frame in frames], (folder / "app.log").read_text().splitlines()

    def spots(self, nodes):
        for node in nodes:
            if node.get("kind") == "scroll":
                yield [round(value, 3) for value in node.get("offset", [0, 0])]
            yield from self.spots(node.get("children") or [])

    def test_what_a_scroll_view_reports_is_what_apple_recorded(self):
        """A person's scroll is left out: the recorder moved the content itself, and a check's `scroll` stands for a finger.
        So is the one text whose width our font misses by a point."""
        shutil.copy(FIXTURES / "ScrollNumbers.swift", self.work)
        recorded = json.loads((FIXTURES / "numbers.json").read_text())
        checks = {name: [step for action, texts in steps for step in [action, *(["expect", text] for text in texts)]] for name, steps in recorded.items()}
        (self.work / "numbers.json").write_text(json.dumps(checks))
        result = subprocess.run(
            [ROOT / "vphone", "swift", "ScrollNumbers.swift", "--view", "ScrollNumbers", "--checks", "numbers.json", "--output", "numbers"],
            cwd=self.work, env=dict(os.environ, XDG_CACHE_HOME=str(self.work / "cache")), capture_output=True, text=True, timeout=300,
        )
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_a_scroll_by_hand_has_phases_and_leaves_the_position(self):
        _, log = self.run_view("Left", ["expect", "edge bottom, by hand false"], ["scroll", "-200"], ["expect", "edge none, by hand true"],
                               ["tap", "Up"], ["expect", "edge top, by hand false"])
        self.assertEqual(log, ["idle to idle", "idle to interacting", "interacting to decelerating", "decelerating to idle"])

    def test_a_short_swipe_turns_one_page(self):
        places, _ = self.run_view("Paging", ["scroll", "60"], ["scroll", "900"], ["scroll", "-60"], ["expect", "s 4"])
        self.assertEqual(places, [[[0, 0]], [[0, 300]], [[0, 600]], [[0, 300]]])

    def test_the_position_is_the_nearest_view(self):
        """As in Apple's ScrollStops recording: cards 200 wide and 10 apart, in a view 402 wide."""
        self.run_view("Near", ["scroll", "49.67"], ["expect", "row 0"], ["scroll", "69.33"], ["expect", "row 1"], ["scroll", "-49.67"], ["expect", "row 0"])
        self.run_view("Middle", ["scroll", "49.67"], ["expect", "row 1"], ["scroll", "69.33"], ["expect", "row 1"], ["scroll", "-49.67"], ["expect", "row 1"])

    def test_a_swipe_stops_where_a_view_starts(self):
        places, _ = self.run_view("Aligned", ["scroll", "230"], ["expect", "row 3"], ["scroll", "20"], ["expect", "row 4"],
                                  ["scroll", "-90"], ["expect", "row 3"], ["tap", "To 7"], ["expect", "row 7"])
        self.assertEqual(places, [[[0, 0]], [[0, 240]], [[0, 320]], [[0, 240]], [[0, 340]]])

    def test_a_limited_swipe_moves_by_one_view(self):
        self.run_view("One", ["scroll", "230"], ["expect", "row 1"], ["scroll", "230"], ["expect", "row 2"])

    def test_an_own_behavior_chooses_the_place(self):
        places, log = self.run_view("Own", ["scroll", "60"], ["expect", "s 2"])
        self.assertEqual(places, [[[0, 0]], [[0, 120]]])
        self.assertIn("from 0 to 60 in 300 of 1600", log)

    def test_a_lazy_stack_stops_at_rows_that_were_not_built(self):
        places, _ = self.run_view("Lazy", ["scroll", "1100"], ["expect", "row 14"], ["scroll", "-1100"], ["expect", "row 0"])
        self.assertEqual(places, [[[0, 0]], [[0, 1120]], [[0, 0]]])

    def test_a_position_follows_without_a_behavior(self):
        self.run_view("Plain", ["scroll", "95"], ["expect", "row 1"])

    def test_each_shelf_keeps_its_own_place(self):
        places, _ = self.run_view("Shelves", ["expect", "first 3 second -1"], ["scroll", "30"], ["expect", "first 3 second -1"],
                                  ["scroll", "30"], ["expect", "first 4 second -1"])
        self.assertEqual(places, [[[468, 0], [0, 0]], [[630, 0], [0, 0]], [[840, 0], [0, 0]]])


if __name__ == "__main__":
    unittest.main()
