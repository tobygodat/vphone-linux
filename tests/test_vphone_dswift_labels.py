"""Check labels: their styles, titles and icons of any view, and where they stand on a screen."""

import json
import os
import runpy
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
with patch.object(sys, "path", [str(ROOT / "swift-host"), *sys.path]):
    POSITIONS = runpy.run_path(str(ROOT / "swift-host/layout.py"))["positions"]


@unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
class SwiftLabels(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.base = Path(temp.name)

    def frames(self, source, steps):
        work = Path(tempfile.mkdtemp(dir=self.base))
        (work / "Root.swift").write_text("import SwiftUI\n" + source)
        (work / "check.json").write_text(json.dumps({"check": steps}))
        proc = subprocess.run([ROOT / "vphone", "swift", "Root.swift", "--view", "Root", "--checks", "check.json", "--output", "out"],
                              cwd=work, env=dict(os.environ, XDG_CACHE_HOME=str(self.base / "cache")), capture_output=True, text=True, timeout=120)
        self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
        return [frame["tree"] for frame in json.loads((work / "out/swift-host/0001/trace.json").read_text())["frames"]]

    def test_places_are_those_of_ios(self):
        # Widths, heights and gaps recorded in SymbolRows on an iPhone 17 Pro with iOS 27.2. An image has the size without the room around it.
        tree, = self.frames("""
struct Root: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack { Image(systemName: "star.fill").accessibilityLabel("star"); Text("Centered") }
            Label { Text("Plain") } icon: { Image(systemName: "star.fill") }
            Label { Text("Hidden title") } icon: { Image(systemName: "star.fill") }.labelStyle(.iconOnly)
            Label { Text("Hidden icon") } icon: { Image(systemName: "star.fill") }.labelStyle(.titleOnly)
            HStack {
                Button { } label: { Image(systemName: "plus") }
                Button { } label: { Label("Send", systemImage: "paperplane.fill") }
                Button { } label: { Label("Bordered", systemImage: "paperplane.fill") }.buttonStyle(.bordered)
                Button("Star", systemImage: "star") { }.labelStyle(.iconOnly).buttonStyle(.borderedProminent)
            }
        }
    }
}
""", [["expect", "Centered"]])[:1]
        found = {node.get("label") or node["title"]: node["rect"] for node in POSITIONS(tree) if node["title"] != "star.fill" or "label" in node}
        left = found["star"][0] - 1.67
        for name, x, width, height in (
            ("star", 1.67, 18.67, 18), ("Centered", 30, 70.67, 20.33), ("Plain", 30, 37, 20.33), ("Hidden title", 1.67, 18.67, 18),
            ("Hidden icon", 0, 91.33, 20.33), ("plus", 0, 18, 16.67), ("Send", 26, 68.33, 20.67), ("Bordered", 102.33, 123.67, 34.67), ("Star", 234, 46, 34.67),
        ):
            with self.subTest(name=name):
                for ours, apple in zip((found[name][0] - left, *found[name][2:]), (x, width, height)):
                    self.assertAlmostEqual(ours, apple, delta=0.7)

    def test_a_style_of_the_app(self):
        trees = self.frames("""
struct Tight: LabelStyle {
    let gap: Double
    func makeBody(configuration: Configuration) -> some View { HStack(spacing: gap) { configuration.title; configuration.icon } }
}
struct Boxed: LabelStyle {
    func makeBody(configuration: Configuration) -> some View { Label(configuration).padding(6) }
}
extension LabelStyle where Self == Tight { static var tight: Tight { Tight(gap: 3) } }
struct Counter: View {
    @State private var count = 0
    var body: some View { VStack { Text("Count \\(count)"); Button("Add") { count += 1 } } }
}
struct Root: View {
    @State private var narrow = false
    var body: some View {
        VStack {
            Label("First", systemImage: "star").labelStyle(.tight)
            Label("Second", systemImage: "bell").labelStyle(Boxed()).labelStyle(.titleOnly)
            Label { Counter() } icon: { Circle().frame(width: 20, height: 20) }.labelStyle(Tight(gap: narrow ? 1 : 9))
            Toggle("Narrow", isOn: $narrow)
        }
    }
}
""", [["tap", "Add"], ["expect", "Count 1"], ["tap", "Narrow"], ["expect", "Count 1"], ["absent", "bell"]])
        rows = [node for node in trees[-1][0]["children"] if node["kind"] == "row"]
        self.assertEqual([[child.get("title") for child in row["children"]] for row in rows[:1]], [["First", "star"]])
        self.assertEqual([row["gap"] for row in rows], [3, 1])
        self.assertEqual(trees[-1][0]["children"][1]["title"], "Second")

    def test_a_label_without_its_title_is_still_named(self):
        self.frames("""
struct Root: View {
    @State private var on = false
    var body: some View {
        Button { on.toggle() } label: { Label(on ? "Stop" : "Start", systemImage: "power") }.labelStyle(.iconOnly)
    }
}
""", [["tap", "Start"], ["expect", "Stop"], ["expect", "power"], ["absent", "Start"]])


if __name__ == "__main__":
    unittest.main()
