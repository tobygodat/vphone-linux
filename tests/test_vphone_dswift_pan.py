import json
import os
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

APP = '''import SwiftUI

struct Nested: View {
    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                ScrollView { VStack(spacing: 0) { ForEach(0..<6) { Text("in \\($0)").frame(width: 200, height: 50) } } }.frame(height: 200)
                ScrollView(.horizontal) { HStack(spacing: 0) { ForEach(0..<6) { Text("side \\($0)").frame(width: 100, height: 50) } } }
                ForEach(0..<20) { Text("out \\($0)").frame(height: 50) }
            }
        }.frame(width: 300, height: 400)
    }
}

struct Locked: View {
    @State private var isLocked = true
    var body: some View {
        VStack {
            Button("Unlock") { isLocked = false }
            ScrollView { VStack(spacing: 0) { ForEach(0..<20) { Text("row \\($0)").frame(height: 50) } } }
                .frame(height: 200).scrollDisabled(isLocked)
        }
    }
}

struct Pages: View {
    @State private var row: Int?
    var body: some View {
        VStack {
            Text("row \\(row ?? -1)")
            ScrollView { VStack(spacing: 0) { ForEach(0..<8, id: \\.self) { Text("p \\($0)").frame(width: 200, height: 300) } }.scrollTargetLayout() }
                .scrollTargetBehavior(.paging).scrollPosition(id: $row).frame(height: 300)
        }
    }
}

struct Pull: View {
    @State private var fresh = 0
    @State private var last = 0
    var body: some View {
        VStack {
            Text("fresh \\(fresh) last \\(last)")
            List(0..<100) { index in Text("row \\(index)").onAppear { last = max(last, index) } }
                .refreshable { await Task.yield(); fresh += 1 }
        }
    }
}

struct Rows: View {
    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                Text("tap").frame(width: 200, height: 50)
                Text("hold").frame(width: 200, height: 50).onLongPressGesture { print("held") } onPressingChanged: { print("pressing \\($0)") }
                Text("drag").frame(width: 200, height: 50).gesture(DragGesture().onEnded { print("dragged \\(Int($0.translation.height))") })
                Text("both").frame(width: 200, height: 50)
                    .simultaneousGesture(DragGesture().onEnded { print("both \\(Int($0.translation.height))") })
                ForEach(0..<20) { Text("row \\($0)").frame(height: 50) }
            }
        }.frame(height: 200)
    }
}

struct Bare: View { var body: some View { Text("bare") } }
'''


class Pan(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(cls.temp.cleanup)
        cls.work = Path(cls.temp.name)
        (cls.work / "App.swift").write_text(APP)

    def run_view(self, view, *steps, status=0):
        """The places of the scroll views after each step, and what the app printed. Or why it failed."""
        out = tempfile.mkdtemp(dir=self.work) + "/out"
        (self.work / "checks.json").write_text(json.dumps({"all": steps}))
        result = subprocess.run(
            [ROOT / "vphone", "swift", "App.swift", "--view", view, "--checks", "checks.json", "--output", out],
            cwd=self.work, env=dict(os.environ, XDG_CACHE_HOME=str(self.work / "cache")), capture_output=True, text=True, timeout=300,
        )
        self.assertEqual(result.returncode, status, result.stdout + result.stderr)
        if status == 2:
            return result.stderr
        host = self.work / out / "swift-host"
        run = json.loads((host / "report.json").read_text())["results"][0]
        if status:
            return run["error"]
        folder = host / run["directory"]
        frames = json.loads((folder / "trace.json").read_text())["frames"]
        self.assertNotIn('"pan"', (folder / "trace.json").read_text(), "only a page needs the numbers")
        return [list(self.places(frame["tree"])) for frame in frames], (folder / "app.log").read_text().splitlines()

    def places(self, nodes):
        for node in nodes:
            if node.get("kind") == "scroll" or node.get("list"):
                yield [round(value, 3) for value in node.get("offset", [0, 0])]
            yield from self.places(node.get("children") or [])

    def test_the_innermost_view_with_room_moves_until_the_end(self):
        places, _ = self.run_view(
            "Nested", ["pan", "2", "by 0 60 0 80"], ["pan", "2", "end"], ["pan", "2", "by 0 50"], ["pan", "2", "by 0 -20"], ["pan", "2", "end"],
            ["pan", "2", "by 0 -500"], ["pan", "2", "end"], ["pan", "3", "to 70 10"], ["pan", "3", "to 40 90"], ["pan", "3", "end"], ["pan", "3", "to 10 70"],
            ["expect", "out 3"])
        self.assertEqual([[outer[1], inner[1], side[0]] for outer, inner, side in places], [
            [0, 0, 0], [0, 100, 0], [0, 100, 0], [50, 100, 0], [30, 100, 0], [30, 100, 0],
            [30, 0, 0], [30, 0, 0], [30, 0, 70], [30, 0, 40], [30, 0, 40], [100, 0, 40]])

    def test_a_finger_past_the_end_comes_back_to_where_it_was(self):
        places, _ = self.run_view("Nested", ["pan", "2", "to 0 300 0 80"], ["pan", "2", "end"], ["pan", "2", "by 0 300 0 -20"], ["pan", "2", "end"], ["expect", "in 0"])
        self.assertEqual([inner[1] for _, inner, _ in places], [0, 80, 80, 80, 80])
        self.assertEqual([outer[1] for outer, *_ in places], [0, 0, 0, 0, 0])

    def test_an_exact_diagonal_scrolls_sideways(self):
        places, _ = self.run_view("Nested", ["pan", "3", "to 30 30"], ["pan", "3", "end"], ["expect", "in 0"])
        self.assertEqual([[outer[1], side[0]] for outer, _, side in places], [[0, 0], [0, 30], [0, 30]])

    def test_a_disabled_scroll_view_has_no_number(self):
        places, _ = self.run_view("Locked", ["tap", "Unlock"], ["pan", "1", "by 0 120"], ["expect", "row 5"])
        self.assertEqual(places[-1], [[0, 120]])
        self.assertIn("this screen has 0", self.run_view("Locked", ["pan", "1", "by 0 120"], ["expect", "row 5"], status=1))

    def test_a_page_turns_when_the_finger_lifts(self):
        places, _ = self.run_view(
            "Pages", ["pan", "1", "to 0 40 0 170"], ["pan", "1", "end"], ["expect", "row 1"], ["pan", "1", "to 0 900"], ["pan", "1", "end 0 900"], ["expect", "row 2"],
            ["pan", "1", "to 0 -30"], ["pan", "1", "end 0 -800"], ["expect", "row 1"])
        self.assertEqual([place[0][1] for place in places], [0, 170, 300, 1200, 600, 570, 300])

    def test_a_drag_step_scrolls_unless_a_gesture_takes_it(self):
        """The scroll view takes the finger at 10 points, which are lost, as recorded on iOS 27.2."""
        places, printed = self.run_view(
            "Rows", ["drag", "tap", "0 -70"], ["drag", "drag", "0 -60"], ["drag", "row 1", "0 -8"], ["drag", "row 1", "0 30"], ["expect", "row 1"])
        self.assertEqual([place[0][1] for place in places], [0, 60, 60, 60, 40])
        self.assertEqual(printed, ["dragged -60"])
        places, _ = self.run_view("Nested", ["drag", "side 2", "-50 0"], ["drag", "in 1", "0 -60"], ["expect", "in 1"])
        self.assertEqual([[outer[1], inner[1], side[0]] for outer, inner, side in places], [[0, 0, 0], [0, 0, 40], [0, 50, 40]])
        self.assertIn("no view with a gesture", self.run_view("Nested", ["drag", "in 1", "50 0"], ["expect", "in 1"], status=1))
        self.assertIn("drag takes how far", self.run_view("Nested", ["drag", "in 1", "far"], ["expect", "in 1"], status=1))

    def test_a_drag_step_pulls_a_list_down(self):
        """On iOS 27.2 a finger that moves 120 points does not refresh, and one that moves 140 does."""
        places, _ = self.run_view(
            "Pull", ["drag", "row 0", "0 120"], ["expect", "fresh 0 last 14"], ["drag", "row 0", "0 320"], ["expect", "fresh 1 last 14"])
        self.assertEqual(places[-1], [[0, 0]])

    def test_pulling_down_at_the_top_refreshes_once(self):
        self.run_view("Pull", ["pan", "1", "to 0 -90"], ["pan", "1", "end"], ["expect", "fresh 0 last 14"], ["pan", "1", "to 0 -110"], ["pan", "1", "end"], ["expect", "fresh 0 last 14"], ["pan", "1", "to 0 -90 0 -130 0 -90 0 -200"], ["pan", "1", "end"],
                      ["expect", "fresh 1 last 14"], ["pan", "1", "by 0 300"], ["pan", "1", "end"], ["pan", "1", "by 0 -900"], ["pan", "1", "end"], ["expect", "row 0"])

    def test_a_drag_scrolls_unless_a_gesture_takes_it(self):
        def drag(number):
            return [["pointer", number, "begin 20 40 0"], ["pointer", number, "move 20 25 20"], ["pointer", number, "move 20 -20 60"], ["pointer", number, "end 20 -20 400"]]

        for number, scrolled, said in (("1", 50, ["pressing true", "pressing false"]), ("2", 0, ["dragged -60"]), ("3", 0, ["both -60"])):
            with self.subTest(number):
                places, log = self.run_view("Rows", *drag(number), ["absent", "nothing"], ["expect", "row 5"])
                self.assertEqual(places[-1], [[0, scrolled]])
                self.assertEqual(log, said)

    def test_errors(self):
        for step in (["pan", "1", "by 5"], ["pan", "1", "by"], ["pan", "1", "over 1 1"], ["pan", "1", "end 1"], ["pan", "1", "to nan 1"]):
            with self.subTest(step):
                self.assertIn("pan needs", self.run_view("Rows", step, ["expect", "tap"], status=2))
        self.assertIn("no list or scroll view", self.run_view("Bare", ["pan", "1", "by 0 1"], ["expect", "bare"], status=1))


if __name__ == "__main__":
    unittest.main()
