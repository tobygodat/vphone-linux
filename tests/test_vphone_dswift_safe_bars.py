"""Bars in the safe area. Places come from the recordings InsetFrames and SafeBars of Apple's simulator."""

import json
import os
import subprocess
import sys
import tempfile
import unittest
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "swift-host"))

import layout
from render import render

SOURCE = """import SwiftUI
struct Box: View {
    let name: String
    init(_ name: String) { self.name = name }
    var body: some View { Color.gray.accessibilityElement().accessibilityLabel(name) }
}
struct Root: View {
    @State private var page = 0
    private var next: some View { Button("Next") { page += 1 } }
    var body: some View {
        switch page {
        case 0:
            pages { Box("a content").safeAreaInset(edge: .bottom) { Box("a bar").frame(height: 50) } }
        case 1:
            pages {
                Box("b content")
                    .safeAreaInset(edge: .top, spacing: 0) { Box("b bar").frame(height: 40) }
                    .safeAreaInset(edge: .bottom, alignment: .trailing, spacing: 10) { Box("b corner").frame(width: 80, height: 50) }
            }
        case 2:
            pages {
                ScrollView { VStack(spacing: 0) { ForEach(0..<4) { Box("c \\($0)").frame(height: 60) } } }
                    .safeAreaInset(edge: .top) { Box("c bar").frame(height: 44) }
            }
        case 3:
            pages {
                Box("d content").frame(height: 100).safeAreaInset(edge: .leading) { Box("d side").frame(width: 60) }
                Box("e content").frame(width: 200, height: 100).safeAreaInset(edge: .bottom) { Box("e bar").frame(height: 30) }
                Box("f padded").safeAreaPadding(.horizontal, 20).frame(height: 60)
                Box("g padded").safeAreaPadding(10).frame(height: 60)
            }
        case 4:
            ScrollView { VStack(spacing: 0) { ForEach(0..<20, id: \\.self) { Box("row \\($0)").frame(height: 60) } } }
                .safeAreaBar(edge: .bottom, spacing: 0) { next.frame(height: 50).frame(maxWidth: .infinity).background(Box("bottom bar")) }
                .safeAreaBar(edge: .top) { Text("Top").frame(height: 40).background(Box("top bar")) }
        case 5:
            Box("content").safeAreaBar(edge: .bottom, alignment: .trailing, spacing: 12) { next.frame(width: 90, height: 50).background(Box("trailing bar")) }
        case 6:
            Box("content").safeAreaBar(edge: .leading) { next.frame(width: 60).background(Box("side bar")) }
        case 7:
            Text("Behind").frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.red)
                .safeAreaInset(edge: .top) { Text("Over").frame(height: 40) }
                .safeAreaInset(edge: .bottom) { next.frame(height: 50) }
        default: Text("Last")
        }
    }
    private func pages(@ViewBuilder _ content: () -> some View) -> some View { VStack(spacing: 20) { next; content() } }
}
"""
PLACES = [
    {"a content": [0, 102.33, 402, 679.67], "a bar": [0, 790, 402, 50]},
    {"b bar": [0, 102.33, 402, 40], "b content": [0, 142.33, 402, 637.67], "b corner": [322, 790, 80, 50]},
    {"c bar": [0, 102.33, 402, 44], "c 0": [0, 154.33, 402, 60], "c 3": [0, 334.33, 402, 60]},
    {"d side": [0, 102.33, 60, 419.67], "d content": [68, 262.33, 334, 100], "e content": [101, 542, 200, 100],
     "e bar": [0, 650, 402, 30], "f padded": [20, 700, 362, 60], "g padded": [10, 790, 382, 40]},
    {"Top": [186.83, 71.83, 28.33, 20.33], "top bar": [187, 62, 28.33, 40], "row 0": [0, 102, 402, 60], "row 11": [0, 762, 402, 60],
     "bottom bar": [0, 790, 402, 50], "Next": [183.33, 805, 35.67, 20.33], "row 12": [0, 822, 402, 60]},
    {"content": [0, 62, 402, 716], "trailing bar": [312, 790, 90, 50]},
    {"side bar": [0, 441, 60, 20.33], "content": [60, 62, 342, 778]},
]


class SafeBars(unittest.TestCase):
    def test_bars_and_what_is_beside_them_are_where_apple_puts_them(self):
        steps = [["expect", "Next"], *[["tap", "Next"]] * 8, ["expect", "Last"]]
        with tempfile.TemporaryDirectory() as temp:
            work = Path(temp)
            (work / "Main.swift").write_text(SOURCE)
            (work / "check.json").write_text(json.dumps({"check": steps}))
            result = subprocess.run(
                [ROOT / "vphone", "swift", "Main.swift", "--view", "Root", "--checks", "check.json", "--output", "out"],
                cwd=work, env={**os.environ, "VPHONE_DATA_DIR": str(work / "data")}, capture_output=True, text=True, timeout=180)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            frames = json.loads((work / "out/swift-host/0001/trace.json").read_text())["frames"]
        pages = [frame["tree"] for frame in frames]
        for index, (tree, places) in enumerate(zip(pages, PLACES)):
            list(layout.checked(tree))
            found = {item.get("label") or item.get("title"): item["rect"] for item in layout.positions(tree)}
            for name, place in places.items():
                with self.subTest(page=index, view=name):
                    for ours, recorded in zip(found[name], place):
                        self.assertAlmostEqual(ours, recorded, delta=1)
        # A background beside bars fills the screen behind them.
        red = [part for part in ET.fromstring(render(pages[7], phone=True)).iter() if part.get("fill") == "#ff383c"]
        tops = [float(part.get("y")) if part.get("y") else float(part.get("d").split()[1].split("h")[0]) for part in red]
        ends = [float(part.get("y")) + float(part.get("height")) if part.get("y") else float(part.get("d").split("V")[1].split("h")[0]) for part in red]
        self.assertEqual((min(tops), max(ends)), (0, 874))


if __name__ == "__main__":
    unittest.main()
