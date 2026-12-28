"""Gauges. Sizes, names and values come from the recording GaugeForms of Apple's simulator."""

import json
import os
import re
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "swift-host"))

import layout
from render import render

SOURCE = r"""import SwiftUI
struct Told: GaugeStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(spacing: 0) {
            configuration.label
            Text(verbatim: "value \(configuration.value)")
            if configuration.currentValueLabel != nil { Text("has current") }
            if configuration.minimumValueLabel != nil { Text("has least") }
            if configuration.maximumValueLabel != nil { Text("has most") }
        }
    }
}
struct Root: View {
    @State private var page = 0
    @ViewBuilder private var gauges: some View {
        Gauge(value: 0.25) { Text("Plain") }
        Gauge(value: 30, in: 0...40) { Text("Now") } currentValueLabel: { Text("30") }
        Gauge(value: 5, in: 0...10) { Text("All") } currentValueLabel: { Text("5") } minimumValueLabel: { Text("0") } maximumValueLabel: { Text("10") }
    }
    var body: some View {
        VStack(spacing: 20) {
            Button("Next") { page += 1 }
            switch page {
            case 0: gauges
            case 1: gauges.gaugeStyle(.linearCapacity)
            case 2: gauges.gaugeStyle(.accessoryLinear)
            case 3: gauges.gaugeStyle(.accessoryLinearCapacity)
            case 4: gauges.gaugeStyle(.accessoryCircular)
            case 5: gauges.gaugeStyle(.accessoryCircularCapacity)
            case 6:
                Gauge(value: 50, in: 0...40) { Text("Over") }.gaugeStyle(Told())
                Gauge(value: -5, in: 0...40) { Text("Under") }.gaugeStyle(Told())
                Gauge(value: 5, in: 0...10) { Text("All") } currentValueLabel: { Text("5") } minimumValueLabel: { Text("0") } maximumValueLabel: { Text("10") }.gaugeStyle(Told())
            default:
                Gauge(value: 0.5) { Text("Bar") }.tint(.red)
                Gauge(value: 0.5) { Text("Shaded") }.gaugeStyle(.accessoryCircular).tint(Gradient(colors: [.green, .red]))
                Gauge(value: 0.5) { Text("Across") }.gaugeStyle(.accessoryLinear)
                    .tint(LinearGradient(colors: [.red, .gray, .green], startPoint: .leading, endPoint: .trailing))
            }
        }.padding(.horizontal, 20)
    }
}
"""
LINEAR = {"Plain": (362, 46.9), "Now, 30": (362, 73.74), "All, 5": (362, 78.08)}
SIZES = [
    LINEAR, LINEAR, {"Plain": (362, 16), "Now, 30": (362, 20.33), "All, 5": (362, 20.33)},
    {"Plain": (362, 28.33), "Now, 30": (362, 46.67), "0, All, 5, 10": (362, 46.67)},
    {"Plain": (58.24, 56.97), "Now, 30": (58.24, 56.97), "All, 5": (58, 59.37)}, {"Plain": (58, 58), "30": (58, 58), "5": (58, 58)},
    {"Over, value 1.0": (65.67, 40.67), "Under, value 0.0": (68.33, 40.67),
     "All, value 0.5, has current, has least, has most": (86.67, 101.67)},
]


class Gauges(unittest.TestCase):
    def test_sizes_names_and_values_are_those_recorded(self):
        steps = [["value", "Plain", "25%"], ["value", "Now, 30", "75%"], ["value", "All, 5", "50%"], *[["tap", "Next"]] * 6,
                 ["value", "Over, value 1.0", "100%"], ["value", "Under, value 0.0", "0%"], ["tap", "Next"], ["value", "Shaded", "50%"]]
        with tempfile.TemporaryDirectory() as temp:
            work = Path(temp)
            (work / "Main.swift").write_text(SOURCE)
            (work / "check.json").write_text(json.dumps({"check": steps}))
            result = subprocess.run(
                [ROOT / "vphone", "swift", "Main.swift", "--view", "Root", "--checks", "check.json", "--output", "out"],
                cwd=work, env={**os.environ, "VPHONE_DATA_DIR": str(work / "data")}, capture_output=True, text=True, timeout=180)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            frames = json.loads((work / "out/swift-host/0001/trace.json").read_text())["frames"]
        pages = [frames[0]["tree"]] + [frame["tree"] for frame in frames if frame["step"] and steps[frame["step"] - 1] == ["tap", "Next"]]
        self.assertEqual(len(pages), 8)
        for page, sizes in zip(pages, SIZES):
            list(layout.checked(page))
            found = {item.get("label") or item.get("title"): item["rect"][2:] for item in layout.positions(page)}
            for name, size in sizes.items():
                with self.subTest(gauge=name):
                    for ours, recorded in zip(found[name], size):
                        # Our text is up to 3% wider than Apple's.
                        self.assertAlmostEqual(ours, recorded, delta=max(1, recorded * 0.03 if page is pages[6] else 0))
        svg = render(pages[7], phone=True)
        # A gradient without a direction starts at the least value, at the lower left, and ends at the most.
        ring = re.findall(r'<path d="M([\d.]+) [^"]*" fill="none" stroke="(#\w+)" stroke-width="6"', svg)
        self.assertEqual([ring[0][1], ring[-1][1]], ["#34c759", "#ff383c"])
        self.assertLess(float(ring[0][0]), float(ring[-1][0]))
        self.assertIn("linearGradient", svg)
        self.assertIn('fill="#ff383c"', svg)


if __name__ == "__main__":
    unittest.main()
