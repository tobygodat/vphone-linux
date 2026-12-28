"""Check the names that Foundation has on iOS and lacks on Linux."""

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
with patch.object(sys, "path", [str(ROOT / "swift-host"), *sys.path]):
    from support import needed


class Choice(unittest.TestCase):
    def test_only_apps_that_name_them_get_them(self):
        for line, module in (("Measurement(value: 1, unit: UnitLength.meters)", "VPhoneMeasurements"), ("MeasurementFormatter()", "VPhoneMeasurements"),
                             ("NSFileCoordinator()", "VPhoneFiles"), ("kCFBundleNameKey as String", "VPhoneFiles"), ("let measurements = 1", None)):
            self.assertEqual([name for name in needed(line) if name in ("VPhoneMeasurements", "VPhoneFiles")], [module] if module else [], line)


@unittest.skipUnless(shutil.which("swiftc") and sys.platform == "linux", "Swift on Linux")
class Apps(unittest.TestCase):
    def test_measurements_and_file_coordination(self):
        source = """import Foundation
import SwiftUI
struct Root: View {
    private let us = Locale(identifier: "en_US"), france = Locale(identifier: "en_FR")
    private let run = Measurement(value: 5000, unit: UnitLength.meters), heat = Measurement(value: 21.5, unit: UnitTemperature.celsius)
    @State private var copied = "nothing yet"
    private var unit: String {
        let formatter = MeasurementFormatter()
        formatter.unitStyle = .long
        return [UnitDuration.hours, .minutes, .seconds].map { formatter.string(from: $0) }.joined(separator: " ")
    }
    var body: some View { VStack {
        Text(run.formatted(.measurement(width: .abbreviated).locale(us)) + ", " + run.formatted(.measurement(width: .wide).locale(france)))
        Text(heat.formatted(.measurement(width: .abbreviated, usage: .weather).locale(us)))
        Text(heat.formatted(.measurement(width: .abbreviated, usage: .asProvided).locale(us)))
        Text(unit)
        Text(kCFBundleNameKey as String)
        Text(copied)
        Button("Copy") {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("routes", isDirectory: true)
            var error: NSError?
            NSFileCoordinator().coordinate(readingItemAt: folder, options: .forUploading, error: &error) { copied = $0.lastPathComponent }
        }
    } }
}
"""
        steps = [["expect", "3.1 mi, 5 kilometers"], ["expect", "71°F"], ["expect", "21.5°C"], ["expect", "hours minutes seconds"], ["expect", "CFBundleName"],
                 ["tap", "Copy"], ["expect", "routes"]]
        with tempfile.TemporaryDirectory() as temp:
            work = Path(temp)
            (work / "Root.swift").write_text(source)
            (work / "check.json").write_text(json.dumps({"check": steps}))
            result = subprocess.run(
                [ROOT / "vphone", "swift", "Root.swift", "--view", "Root", "--checks", "check.json", "--output", "out"],
                cwd=work, env=dict(os.environ, XDG_CACHE_HOME=str(work / "cache")), capture_output=True, text=True, timeout=300)
            output = result.stdout + result.stderr
            self.assertEqual(result.returncode, 0, output)
        self.assertIn("Not real: NSFileCoordinator.coordinate: a folder to upload is not zipped", output)


if __name__ == "__main__":
    unittest.main()
