"""End-to-end tests. Requires the Linux Swift compiler on PATH."""

import json
import os
import runpy
import subprocess
import tempfile
import unittest
import xml.etree.ElementTree as ET
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch

HERE = Path(__file__).resolve().parent
RUN = HERE / "run"
EXAMPLES = HERE / "examples"
MARKET = [EXAMPLES / "Market.swift", "--checks", EXAMPLES / "market.json"]


class HostTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(cls.temp.cleanup)
        cls.base = Path(cls.temp.name)
        cls.env = dict(os.environ, XDG_CACHE_HOME=str(cls.base / "cache"))

    def setUp(self):
        self.work = self.base / self._testMethodName
        self.work.mkdir()
        self.output = self.work / "out"
        self.source = self.work / "Example.swift"
        self.checks = self.work / "checks.json"

    def invoke(self, *args, status=0):
        result = subprocess.run(
            [RUN, *args, "--output", self.output], env=self.env, capture_output=True, text=True, check=False
        )
        self.assertEqual(result.returncode, status, result.stderr + result.stdout)
        summary = json.loads(result.stdout)
        self.assertEqual(summary["ok"], status == 0)
        if status == 2:
            return summary["error"]
        return json.loads((self.output / "report.json").read_text())["results"]

    def test_a_different_mount_is_not_a_different_toolchain(self):
        toolchain = runpy.run_path(str(RUN))["toolchain"]
        driver = self.work / "swift-driver"
        clang = self.work / "clang"
        for path in (driver, clang, self.work / "swift-frontend"):
            path.touch()
        stat = SimpleNamespace(st_dev=1, st_ino=2, st_size=3, st_ctime_ns=4, st_mtime_ns=5)
        with patch.object(Path, "stat", return_value=stat):
            before = toolchain(driver, clang)
            stat.st_dev += 1
            self.assertEqual(toolchain(driver, clang), before)
            stat.st_mtime_ns += 1
            self.assertNotEqual(toolchain(driver, clang), before)

    def test_parallel_market(self):
        results = self.invoke(*MARKET, "--jobs", "2", "--repeat", "3")
        self.assertEqual(len(results), 6)
        self.assertEqual(len({r["pid"] for r in results}), 6)
        for r in results:
            self.assertEqual(r["completed"], len(r["steps"]))
            path = self.output / r["directory"]
            self.assertEqual(len(r["frames"]), 5 if r["name"] == "delivery" else 4)
            for frame in r["frames"]:
                ET.parse(path / frame)
            if r["name"] == "delivery":
                self.assertIn("For Mara", (path / "008.svg").read_text())
                self.assertIn("$24", (path / "000.svg").read_text())

    def test_notebook(self):
        results = self.invoke(
            EXAMPLES / "Notebook.swift", "--view", "Notebook", "--checks", EXAMPLES / "notes.json"
        )
        self.assertIn("Fir &amp; pine", (self.output / "0001" / results[0]["frames"][-1]).read_text())

    def test_host_build_only_exposes_swiftui(self):
        self.source.write_text(MARKET[0].read_text() + """
#if canImport(Host) || canImport(Views)
#error("Host compilation intermediates leaked into the app's module search path")
#endif
""")
        self.invoke(self.source, *MARKET[1:])

    def test_score_and_background_follow_each_child(self):
        result, = self.invoke(EXAMPLES / "Rally.swift", "--checks", EXAMPLES / "rally.json")
        path = self.output / result["directory"]
        frames = json.loads((path / "trace.json").read_text())["frames"]
        self.assertEqual([frame["step"] for frame in frames], [0, 2, 5, 8, 10])
        colors = {"indigo": "#4846a9", "green": "#14634a", "blue": "#075fc1", "mint": "#bcebcf"}
        expected = [("0 : 0", "indigo"), ("0 : 1", "blue"), ("1 : 1", "green"),
                    ("2 : 1", "green"), ("2 : 2", "blue")]
        for frame, (score, color) in zip(frames, expected, strict=True):
            stack, = frame["tree"]
            back, column = stack["children"]
            self.assertEqual((stack["kind"], back["foreground"]), ("layers", color))
            _, moss, bay = column["children"][1]["children"]
            fills = [team if team == color else "mint" for team in ("green", "blue")]
            self.assertEqual([[step[1] for step in button["steps"] if step[0] == "fill"] for button in (moss, bay)], [[fill] for fill in fills])
            svg = ET.parse(path / f'{frame["step"]:03d}.svg').getroot()
            masks = svg.findall(".//{*}clipPath/{*}rect")
            canvas, background, card, *buttons = [box for box in svg.findall(".//{*}rect") if box not in masks]
            self.assertEqual(background.attrib, dict(canvas.attrib, fill=colors[color]))
            self.assertEqual(card.get("fill"), "#fff")
            self.assertEqual([b.get("fill") for b in buttons], [colors[c] for c in fills])
            self.assertTrue(all(b.get("rx") == "14" and b.get("filter") for b in buttons))
            labels = svg.findall(".//{*}text")
            self.assertEqual("".join(labels[1].itertext()), f"Moss {score} Bay")
            self.assertEqual(["".join(t.itertext()) for t in labels[-2:]], ["Moss +1", "Bay +1"])
            self.assertEqual([t.get("fill") for t in labels[-2:]],
                             ["#182e28" if c == "mint" else "#ffffff" for c in fills])
            self.assertLess(list(svg).index(background), list(svg).index(labels[0]))

    def test_overlay_takes_extra_controls_and_partial_safe_area(self):
        self.source.write_text("""import SwiftUI
struct Example: View {
    @State private var more = false
    var body: some View {
        ZStack {
            Color.black
            Group {
                Button("More") { more = true }
                if more { Button("Other") {} }
            }
        }
    }
}
struct Partial: View {
    var body: some View { ZStack { Color.red.edgesIgnoringSafeArea(.top); Text("More") } }
}
struct Locked: View {
    var body: some View { ZStack { Color.blue; Button("More") {} }.disabled(true) }
}
""")
        self.checks.write_text('{"check":[["expect","More"],["tap","More"]]}')
        more = self.work / "more.json"
        more.write_text('{"check":[["absent","Other"],["tap","More"],["expect","Other"]]}')
        self.invoke(self.source, "--checks", more, "--view", "Example")
        self.checks.write_text('{"check":[["expect","More"]]}')
        self.output = self.work / "Partial"
        self.invoke(self.source, "--checks", self.checks, "--view", "Partial")
        self.checks.write_text('{"check":[["expect","More"],["tap","More"]]}')
        self.output = self.work / "Locked"
        case, = self.invoke(self.source, "--checks", self.checks, "--view", "Locked", status=1)
        self.assertEqual(case["failed_step"], 2)
        self.assertIn("disabled", case["error"])

    def test_price_regression(self):
        self.source.write_text(MARKET[0].read_text())
        args = [self.source, *MARKET[1:]]
        self.invoke(*args)
        self.source.write_text(self.source.read_text().replace("delivery ? 6", "delivery ? 9"))
        self.output = self.work / "regression"
        first, second = self.invoke(*args, status=1)
        self.assertEqual(first["failed_step"], 6)
        self.assertIn("$57", first["error"])
        self.assertTrue(second["ok"])

    def test_invalid_checks(self):
        for bad in [
            "{}",
            '{"a":[["expect","a"]],"a":[["expect","a"]]}',
            '{"a":[["tap","duplicate"]]}',
            '{"a":[["expect","ok"],["click","x"]]}',
        ]:
            self.checks.write_text(bad)
            self.assertTrue(self.invoke(MARKET[0], "--checks", self.checks, status=2))

    def test_controls(self):
        self.source.write_text("""import SwiftUI
struct Example: View {
    var body: some View {
        Button("Save") {}
        Button("Save") {}
        VStack { Button("Blocked") {} }.disabled(true)
    }
}
""")
        self.checks.write_text(
            json.dumps(
                {label: [["expect", "Save"], ["tap", label]] for label in ("Save", "Blocked", "Missing")}
            )
        )
        results = self.invoke(self.source, "--view", "Example", "--checks", self.checks, status=1)
        self.assertEqual(len(results), 3)
        for result, reason in zip(results, ("found 2", "disabled", "found 0"), strict=True):
            self.assertIn(reason, result["error"])

    def test_unsupported(self):
        self.checks.write_text('{"test":[["expect","Hello"]]}')
        self.source.write_text("import SwiftUI\nstruct Example: View { var body: some View { Map() } }")
        args = [self.source, "--checks", self.checks]
        self.assertIn("Map", self.invoke(*args, "--view", "Example", status=2))
        self.source.write_text("""import SwiftUI
struct Child: View {
    @State var greeting = "Hello"
    var body: some View {
        Text(greeting)
        Button("Change") { greeting = "Goodbye" }
    }
}
struct Example: View { var body: some View { Child() } }
struct Mirrored: View, CustomReflectable {
    @State var greeting = "Hello"
    nonisolated var customMirror: Mirror { Mirror(reflecting: "mirrored") }
    var body: some View { Text(greeting) }
}
struct Shared: View {
    var body: some View {
        let child = Mirrored()
        child
        child
    }
}
""")
        self.checks.write_text('{"test":[["expect","Hello"],["tap","Change"],["expect","Goodbye"],["absent","Hello"]]}')
        self.assertEqual(self.invoke(*args, "--view", "Example")[0]["completed"], 4)
        self.output = self.work / "shared"
        self.assertIn("@State", self.invoke(*args, "--view", "Shared", status=1)[0]["error"])
        self.output = self.work / "app"
        self.source.write_text("""import SwiftUI
@main struct Example: App {
    @State var greeting = "Hello"
    var body: some Scene { WindowGroup { VStack { Text(greeting); Button("Change") { greeting = "Goodbye" } } } }
}
""")
        self.assertEqual(self.invoke(*args)[0]["completed"], 4)

    def test_identifiable_row_keeps_state_but_updates_input(self):
        self.source.write_text("""import SwiftUI
struct Item: Identifiable {
    let id: Int
    let name: String
}
struct Editor: View {
    let item: Item
    @State private var draft: String

    init(item: Item) {
        self.item = item
        _draft = State(initialValue: item.name)
    }

    var body: some View {
        Text(item.name)
        TextField("Draft", text: $draft)
        Button("Reset") { draft = item.name }
    }
}
struct Example: View {
    @State private var item = Item(id: 1, name: "First")
    var body: some View {
        ForEach([item]) { row in Editor(item: row) }
        Button("Rename") { item = Item(id: 1, name: "Renamed") }
        Button("Replace") { item = Item(id: 2, name: "Second") }
    }
}
""")
        steps = [
            ["value", "Draft", "First"], ["enter", "Draft", "My note"], ["tap", "Rename"],
            ["expect", "Renamed"], ["value", "Draft", "My note"], ["tap", "Reset"],
            ["value", "Draft", "Renamed"], ["tap", "Replace"], ["value", "Draft", "Second"],
        ]
        self.checks.write_text(json.dumps({"editor": steps}))
        result, = self.invoke(self.source, "--view", "Example", "--checks", self.checks)
        self.assertEqual(result["completed"], len(steps))

    def test_worker(self):
        worker = self.work / "prepared app"
        subprocess.run([RUN, *MARKET, "--prepare", worker], check=True, env=self.env, capture_output=True)
        env = dict(self.env, VPHONE_ARTIFACTS=str(self.work), PATH="/usr/bin:/bin")
        subprocess.run([worker], env=env, check=True, capture_output=True)
        self.assertTrue(json.loads((self.work / "swift-host/report.json").read_text())["ok"])

    def test_process_failures(self):
        self.source.write_text("""import Glibc
import SwiftUI
struct Example: View {
    var body: some View {
        Button("Exit") { exit(0) }
        Button("Crash") { exit(42) }
        Button("Hang") { sleep(30) }
    }
}
""")
        self.checks.write_text(
            json.dumps({label: [["expect", "Exit"], ["tap", label]] for label in ("Exit", "Crash", "Hang")})
        )
        results = self.invoke(
            self.source,
            "--view",
            "Example",
            "--checks",
            self.checks,
            "--timeout",
            "1",
            "--jobs",
            "2",
            status=1,
        )
        for result, reason in zip(results, ("did not run", "exited 42", "Timed out"), strict=True):
            self.assertIn(reason, result["error"])


if __name__ == "__main__":
    unittest.main()
