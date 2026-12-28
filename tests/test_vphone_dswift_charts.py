"""Check apps that import Swift Charts on Linux."""

import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
EXAMPLES = ROOT / "swift-host/examples"
with patch.object(sys, "path", [str(ROOT / "swift-host"), *sys.path]):
    from support import Support


class Choice(unittest.TestCase):
    def test_only_apps_that_import_charts_get_it(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "App.swift"
            for line, isBuilt in (("struct Chart {} // Charts", False), ("import SwiftUICharts", False), ("import Charts", True)):
                path.write_text(f"import SwiftUI\n{line}\n")
                self.assertEqual("Charts" in Support([path]).modules, isBuilt, line)


@unittest.skipUnless(shutil.which("swiftc") and sys.platform == "linux", "Swift on Linux")
class Charts(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.base = Path(temp.name)

    def run_checks(self, source, checks, *view):
        out = Path(tempfile.mkdtemp(dir=self.base)) / "out"
        result = subprocess.run([ROOT / "vphone", "swift", source, *view, "--checks", checks, "--output", out],
                                env=dict(os.environ, XDG_CACHE_HOME=str(self.base / "cache")), capture_output=True, text=True, timeout=600)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        return out / "swift-host"

    def run_view(self, body, steps, more=""):
        work = Path(tempfile.mkdtemp(dir=self.base))
        (work / "Root.swift").write_text(f"import Charts\nimport SwiftUI\n{more}\nstruct Root: View {{\n{body}\n}}\n")
        (work / "check.json").write_text(json.dumps({"check": steps}))
        folder = self.run_checks(work / "Root.swift", work / "check.json", "--view", "Root") / "0001"
        return (folder / "app.log").read_text().splitlines()

    def test_the_example(self):
        report = json.loads((self.run_checks(EXAMPLES / "Orchard.swift", EXAMPLES / "orchard.json") / "report.json").read_text())
        self.assertTrue(report["ok"])

    def test_the_plot_is_where_apple_puts_it(self):
        """The numbers are from ChartScreens and, for a hidden axis, ChartPlaces in tobygodat/swiftui-reference, recorded on iOS 27.2."""
        log = self.run_view("""
    var body: some View {
        VStack {
            Text("ready")
            Chart(0..<3, id: \\.self) { i in
                LineMark(x: .value("X", Double(i)), y: .value("Y", [2.0, 7, 9][i])).foregroundStyle(by: .value("Kind", "Red"))
            }.told("line").frame(width: 300, height: 200)
            Chart(0..<3, id: \\.self) { i in PointMark(x: .value("X", Double(i)), y: .value("Y", [2.0, 7, 9][i])) }
                .chartYAxis(.hidden).told("points").frame(width: 300, height: 200)
        }
    }""", [["expect", "ready"]], """
extension View {
    func told(_ name: String) -> some View {
        chartOverlay { proxy in
            GeometryReader { geometry in
                let area = geometry[proxy.plotFrame!]
                Color.clear.onAppear {
                    print(name, area.width, area.height, proxy.position(forX: 1.0)!, proxy.position(forY: 9.0)!)
                }
            }
        }
    }
}""")
        found = {line.split()[0]: [float(word) for word in line.split()[1:]] for line in log if line.startswith(("line", "points"))}
        for name, apple in (("line", (283, 164.6, 141.5, 16.5)), ("points", (300, 182, 150, 0))):
            for ours, theirs in zip(found[name], apple, strict=True):
                self.assertAlmostEqual(ours, theirs, delta=1, msg=f"{name}: {found[name]}")

    def test_automatic_axes_mark_what_ios_marks(self):
        """From ChartNumbers, ChartDates, ChartSpans, ChartMarkKinds and ChartNotes in tobygodat/swiftui-reference, recorded on iOS 27.2."""
        numbers = [([1, 3, 2], "0 1 2 3"), ([4, 7, 5], "0 2 4 6 8"), ([12, 23], "0 10 20 30"), ([60, 97], "0 25 50 75 100"), ([90, 140], "0 50 100 150"),
                   ([800, 1234], "0 500 1000 1500"), ([0.1, 0.42], "0 0.2 0.4 0.6"), ([-50, 80], "-50 0 50 100"), ([-3, -8], "-8 -6 -4 -2 0"), ([20, 45], "0 20 40 60"), ([30, 65], "0 25 50 75"), ([20, 80], "0 20 40 60 80")]
        hours = [(1, "0 0.25 0.5 0.75 1"), (6, "0 3 6"), (24, "0 6 12 18 24"), (30, "0 12 24"), (72, "0 24 48 72"), (168, "0 48 96 144"), (336, "144 312"),
                 (720, "144 312 480 648"), (2160, "312 648 984 1320 1656 1992"), (8760, "2184 4392 6576 8736"), (43800, "7320 16080 24864 33624 42384")]
        # These start at 7:20, and their marks are rounded to the hour.
        later = [(16, "3 6 9 12 15"), (36, "12 24 36"), (120, "17 41 65 89 113"), (960, "137 305 473 641 809"), (1800, "305 641 977 1313 1649"),
                 (4380, "713 1433 2177 2897 3641"), (6570, "1433 2897 4385 5849"), (13140, "4385 8729"), (70080, "16073 33617 51137 68681"),
                 (175200, "42377 86201 130049 173873")]
        log = self.run_view("""
    var body: some View {
        ScrollView {
            Text("ready")
            ForEach([%s], id: \\.self) { list in
                Chart(list, id: \\.self) { BarMark(x: .value("X", "\\($0)"), y: .value("Y", $0)) }
                    .chartYAxis { AxisMarks { v in mark("n", list, v.index, v.count, v.as(Double.self)!) } }.frame(width: 340, height: 200)
            }
            ForEach([%s], id: \\.self) { (hours: Double) in
                Chart([0.0, 1], id: \\.self) { LineMark(x: .value("X", start.addingTimeInterval($0 * hours * 3600)), y: .value("Y", $0)) }
                    .chartXAxis { AxisMarks { v in mark("h", [hours], v.index, v.count, v.as(Date.self)!.timeIntervalSince(start) / 3600) } }.frame(width: 340, height: 200)
            }
            ForEach([%s], id: \\.self) { (hours: Double) in
                Chart([0.0, 1], id: \\.self) { LineMark(x: .value("X", late.addingTimeInterval($0 * hours * 3600)), y: .value("Y", $0)) }
                    .chartXAxis { AxisMarks { v in mark("l", [hours], v.index, v.count, (v.as(Date.self)!.timeIntervalSince(late) / 3600).rounded()) } }.frame(width: 340, height: 200)
            }
            Chart([40.0, 90], id: \\.self) { value in
                BarMark(x: .value("X", "\\(value)"), y: .value("Y", value)).annotation(position: .top) { Text("note") }
            }.chartOverlay { let _ = print("noted", $0.yDomain(dataType: Double.self)); Color.clear }.frame(width: 340, height: 220)
        }
    }""" % (", ".join(map(str, (list(map(float, values)) for values, _ in numbers))), *(", ".join(str(float(count)) for count, _ in cases) for cases in (hours, later))), [["expect", "ready"]], """
let start = Calendar.current.date(from: DateComponents(year: 2026, month: 3, day: 2))!, late = start.addingTimeInterval(7 * 3600 + 20 * 60)
@MainActor func mark(_ kind: String, _ list: [Double], _ index: Int, _ count: Int, _ value: Double) -> AxisGridLine {
    print(kind, list, index, value)
    return AxisGridLine()
}""")
        found = {}
        for line in log:
            if line[:3] in ("n [", "h [", "l ["):
                key, _, rest = line.partition("] ")
                index, value = rest.split()
                found.setdefault(key + "]", {})[int(index)] = f"{float(value):g}"
        for kind, cases in (("n", [(values, marks) for values, marks in numbers]), ("h", [([count], marks) for count, marks in hours]), ("l", [([count], marks) for count, marks in later])):
            for values, marks in cases:
                key = f"{kind} {list(map(float, values))}"
                self.assertEqual(" ".join(value for _, value in sorted(found[key].items())), marks, key)
        self.assertIn("noted [0.0, 150.0]", log)

    def test_names_stand_inside_the_plot_at_its_left(self):
        """From ChartNames in tobygodat/swiftui-reference: ink left of 34 points, at the line above each band and not in its middle."""
        log = self.run_view("""
    var body: some View {
        Text("ready")
        Chart(["Wide", "Name"], id: \\.self) { BarMark(x: .value("Count", 5), y: .value("Name", $0)) }
            .chartXAxis(.hidden)
            .chartYAxis { AxisMarks { v in
                AxisValueLabel { Text(v.as(String.self)!).background(GeometryReader { g in
                    let _ = print("name", v.index, g.frame(in: .named("plot")).minX, g.frame(in: .named("plot")).midY, g.size.width)
                    Color.clear
                }) }
            } }
            .chartOverlay { let _ = print("plot", $0.plotSize.width, $0.plotSize.height); Color.clear }
            .frame(width: 340, height: 120).coordinateSpace(name: "plot")
    }""", [["expect", "ready"]])
        self.assertIn("plot 340.0 120.0", log)
        names = {int(line.split()[1]): [float(word) for word in line.split()[2:]] for line in log if line.startswith("name ")}
        for index, line in ((0, 0), (1, 60)):
            left, middle, width = names[index]
            self.assertTrue(0 <= left and left + width <= 34, names)
            self.assertAlmostEqual(middle, line, delta=3, msg=str(names))

    def test_names_get_the_colors_that_ios_gives_them(self):
        """From ChartColors in tobygodat/swiftui-reference, recorded in dark mode on iOS 27.2."""
        work = Path(tempfile.mkdtemp(dir=self.base))
        (work / "Root.swift").write_text("""import Charts
import SwiftUI
struct Root: View {
    var body: some View {
        VStack {
            Text("ready")
            Chart(0..<8, id: \\.self) { BarMark(x: .value("Name", "n\\($0)"), y: .value("Count", 4)).foregroundStyle(by: .value("Name", "n\\($0)")) }
        }.preferredColorScheme(.dark)
    }
}
""")
        (work / "check.json").write_text(json.dumps({"check": [["expect", "ready"]]}))
        screen = (self.run_checks(work / "Root.swift", work / "check.json", "--view", "Root") / "0001/000.svg").read_text()
        apple = ["#0091ff", "#30d158", "#ff9230", "#db34f2", "#ff4245", "#00d2e0", "#ffd600"]
        self.assertEqual(sorted(apple, key=screen.find), apple)
        self.assertNotIn("#3cd3fe", screen)
        self.assertNotIn(-1, map(screen.find, apple))

    def test_a_selection_lasts_as_long_as_the_touch(self):
        log = self.run_view("""
    @State private var name: String?
    @State private var share: Int?
    var body: some View {
        VStack {
            Chart(0..<3, id: \\.self) { BarMark(x: .value("Name", ["Ada", "Bob", "Cleo"][$0]), y: .value("Count", $0 + 1)) }
                .chartXSelection(value: $name).accessibilityLabel("Bars")
            Chart([50, 30, 20], id: \\.self) { SectorMark(angle: .value("Share", $0)) }.chartAngleSelection(value: $share).accessibilityLabel("Pie")
            Text(name ?? "none")
        }
        .onChange(of: name) { print("name", name ?? "none") }
        .onChange(of: share) { print("share", share ?? -1) }
    }""", [["press", "Bars", "1"], ["drag", "Bars", "110 0"], ["drag", "Pie", "0 -20"], ["expect", "none"]])
        self.assertEqual([line for line in log if line.startswith("name")], ["name Bob", "name none", "name Bob", "name Cleo", "name none"])
        shares = [int(line.split()[1]) for line in log if line.startswith("share")]
        self.assertEqual((len(shares) > 1, shares[-1]), (True, -1))


if __name__ == "__main__":
    unittest.main()
