"""Check the stand-in for WeatherKit on Linux."""

import json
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

APP = """import CoreLocation
import SwiftUI
import WeatherKit

struct Root: View {
    @State private var answer = "not asked"
    @State private var condition: WeatherCondition = .partlyCloudy
    private let place = CLLocation(latitude: 41.9, longitude: -87.6)

    var body: some View {
        VStack {
            Text(verbatim: "\\(condition.description), \\(UVIndex.ExposureCategory.veryHigh.description)")
            Text(answer)
            Button("Now") {
                Task {
                    do {
                        let weather = try await WeatherService.shared.weather(for: place)
                        condition = weather.currentWeather.condition
                    } catch { answer = "all: \\(error as? WeatherError == .unknown)" }
                }
            }
            Button("Hours") {
                Task {
                    do {
                        let (hours, days) = try await WeatherService.shared.weather(for: place, including: .hourly, .daily)
                        answer = "\\(hours.forecast.count) \\(days.first?.highTemperature.value ?? 0)"
                    } catch { answer = "hours: \\(error as? WeatherError == .unknown)" }
                }
            }
        }
    }
}
"""


class Choice(unittest.TestCase):
    def test_only_apps_that_import_it_get_it(self):
        self.assertIn("WeatherKit", needed("@preconcurrency import WeatherKit"))
        self.assertNotIn("WeatherKit", needed("// WeatherKit"))


@unittest.skipUnless(shutil.which("swiftc") and sys.platform == "linux", "Swift on Linux")
class Apps(unittest.TestCase):
    def test_no_weather_comes(self):
        for button, answer in (("Now", "all: true"), ("Hours", "hours: true")):
            with self.subTest(button):
                self.ask([["expect", "Partly Cloudy, Very High"], ["tap", button], ["eventually", answer, "5000"]])

    def ask(self, steps):
        with tempfile.TemporaryDirectory() as temp:
            temp = Path(temp)
            (temp / "Root.swift").write_text(APP)
            (temp / "checks.json").write_text(json.dumps({"weather": steps}))
            result = subprocess.run([ROOT / "vphone", "swift", temp / "Root.swift", "--view", "Root", "--checks", temp / "checks.json",
                                     "--output", temp / "out"], capture_output=True, text=True, timeout=900)
        output = result.stdout + result.stderr
        self.assertEqual(result.returncode, 0, output)
        self.assertIn("Not real: WeatherService: ", output)


if __name__ == "__main__":
    unittest.main()
