"""Check apps that read and write health data, on Linux."""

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
    from support import Support


class Choice(unittest.TestCase):
    def test_only_apps_that_import_it_get_it(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "App.swift"
            for line, needed in (("// HealthKit", False), ("import HealthKit", True), ("@preconcurrency import HealthKit", True)):
                path.write_text(f"import SwiftUI\n{line}\n")
                self.assertEqual("HealthKit" in Support([path]).modules, needed, line)


@unittest.skipUnless(shutil.which("swiftc") and sys.platform == "linux", "Swift on Linux")
class Apps(unittest.TestCase):
    def test_the_store_is_empty_and_refuses(self):
        source = """import CoreLocation
import HealthKit
import SwiftUI
struct Root: View {
    @State private var said = "ready"
    private let store = HKHealthStore()
    private let steps = HKQuantityType(.stepCount)
    private let shared: Set<HKSampleType> = [HKQuantityType(.stepCount), HKSeriesType.workoutRoute(), HKSeriesType.workoutType()]
    private var sample: HKQuantitySample { HKQuantitySample(type: steps, quantity: HKQuantity(unit: .count(), doubleValue: 12), start: .now, end: .now) }
    private func tell(_ text: String) { DispatchQueue.main.async { said = text } }
    private var units: String {
        let mile = HKQuantity(unit: .mile(), doubleValue: 1).doubleValue(for: .meter())
        let pulse = HKQuantity(unit: HKUnit(from: "count/min"), doubleValue: 60).doubleValue(for: HKUnit.count().unitDivided(by: .second()))
        let heat = HKQuantity(unit: .degreeCelsius(), doubleValue: 100).doubleValue(for: .degreeFahrenheit())
        let ride = HKWorkout(activityType: .cycling, start: Date(timeIntervalSince1970: 0), end: Date(timeIntervalSince1970: 60), workoutEvents: nil, totalEnergyBurned: nil,
                             totalDistance: HKQuantity(unit: .meterUnit(with: .kilo), doubleValue: 2), metadata: nil)
        return "\\(mile) \\(pulse) \\(Int(heat.rounded())) \\(ride.duration) \\(ride.totalDistance!.doubleValue(for: .meter())) \\(HKWorkoutActivityType.swimBikeRun.rawValue)"
    }
    private var order: String {
        let samples = [2.0, 3, 1].map { HKQuantitySample(type: steps, quantity: HKQuantity(unit: .count(), doubleValue: $0), start: .now, end: Date(timeIntervalSince1970: $0)) }
        let sorted = (samples as NSArray).sortedArray(using: [NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)]) as! [HKQuantitySample]
        return sorted.map { "\\(Int($0.quantity.doubleValue(for: .count())))" }.joined(separator: ">")
    }
    var body: some View { VStack {
        Text(said)
        Text(order)
        Button("Build") {
            let builder = HKWorkoutBuilder(healthStore: store, configuration: HKWorkoutConfiguration(), device: .local())
            builder.beginCollection(withStart: .now) { began, _ in
                builder.finishWorkout { workout, error in tell("built \\(began) \\(workout == nil) \\(error != nil)") }
            }
        }
        Text(units)
        Button("Status") { Task {
            let status = try await store.statusForAuthorizationRequest(toShare: shared, read: shared)
            said = "\\(HKHealthStore.isHealthDataAvailable()) \\(status == .shouldRequest) \\(store.authorizationStatus(for: steps) == .notDetermined) \\(store.authorizationStatus(for: steps) == .sharingDenied)"
        } }
        Button("Ask") { store.requestAuthorization(toShare: shared, read: shared) { done, error in tell("asked \\(done) \\(error == nil)") } }
        Button("Read") {
            store.execute(HKSampleQuery(sampleType: .workoutType(), predicate: HKQuery.predicateForSamples(withStart: nil, end: .now), limit: HKObjectQueryNoLimit,
                                        sortDescriptors: [.init(keyPath: \\HKSample.startDate, ascending: false)]) { _, samples, error in
                tell("found \\(samples!.count) \\(error == nil)")
            })
        }
        Button("Sum") {
            store.execute(HKStatisticsQuery(quantityType: steps, quantitySamplePredicate: nil, options: .cumulativeSum) { _, result, error in
                tell("sum \\(result?.sumQuantity() == nil) \\((error as? HKError)?.code == .errorNoData)")
            })
        }
        Button("Save") { Task {
            do { try await store.save(sample); said = "saved" }
            catch { said = "refused \\((error as? HKError)?.code == .errorAuthorizationDenied)" }
        } }
    } }
}
"""
        steps = [["expect", "1609.344 1.0 212 60.0 2000.0 82"], ["tap", "Status"], ["eventually", "true true true false", "5000"],
                 ["tap", "Ask"], ["eventually", "asked true true", "5000"], ["tap", "Status"], ["eventually", "true false false true", "5000"],
                 ["tap", "Read"], ["eventually", "found 0 true", "5000"], ["tap", "Sum"], ["eventually", "sum true true", "5000"],
                 ["tap", "Save"], ["eventually", "refused true", "5000"],
                 ["expect", "3>2>1"], ["tap", "Build"], ["eventually", "built true true true", "5000"]]
        with tempfile.TemporaryDirectory() as temp:
            work = Path(temp)
            (work / "Root.swift").write_text(source)
            (work / "check.json").write_text(json.dumps({"check": steps}))
            result = subprocess.run(
                [ROOT / "vphone", "swift", "Root.swift", "--view", "Root", "--checks", "check.json", "--output", "out"],
                cwd=work, env=dict(os.environ, XDG_CACHE_HOME=str(work / "cache")), capture_output=True, text=True, timeout=300)
            output = result.stdout + result.stderr
            self.assertEqual(result.returncode, 0, output)
        for line in ("requestAuthorization: health data is refused", "execute: there is no health data, so a query finds nothing", "save: nothing is saved, so it fails"):
            self.assertIn("Not real: HKHealthStore." + line, output)


if __name__ == "__main__":
    unittest.main()
