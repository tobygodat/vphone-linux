"""Check apps that import Swift Charts on Linux."""

import json
import os
import re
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
        """The numbers are from ChartScreens in tobygodat/swiftui-reference, recorded on iOS 27.2."""
        log = self.run_view("""
    let kinds: Bool = true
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
                    print(name, Int(area.width * 10), Int(area.height * 10), Int(proxy.position(forX: 1.0)!), Int(proxy.position(forY: 9.0)! * 10))
                }
            }
        }
    }
}""")
        self.assertIn("line 2830 1646 141 164", log)
        self.assertIn("points 3000 1820 150 182", log)


if __name__ == "__main__":
    unittest.main()
