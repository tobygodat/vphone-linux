"""Check CADisplayLink and CATransaction on Linux."""

import json
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
APP = """import SwiftUI
import QuartzCore

@MainActor final class Meter: NSObject, ObservableObject {
    @Published var state = "still"
    private var link: CADisplayLink?
    private var times: [CFTimeInterval] = []
    private var isSlow = false
    private var stopped = 0

    func start(slow: Bool) {
        (times, isSlow, state) = ([], slow, "running")
        let link = CADisplayLink(target: self, selector: #selector(step(_:)))
        if slow { link.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 30, preferred: 20) }
        link.add(to: .main, forMode: .common)
        self.link = link
    }
    @objc private func step(_ link: CADisplayLink) {
        times.append(link.timestamp)
        guard times.count == 5 else { return }
        let grows = zip(times, times.dropFirst()).allSatisfy { $0 < $1 } && abs(CACurrentMediaTime() - link.timestamp) < 1
        state = "\\(isSlow ? "slow" : "quick") \\(grows) \\(Int(((link.targetTimestamp - link.timestamp) * 1000).rounded()))"
        link.isPaused = true
    }
    func check() {
        let count = times.count
        link?.isPaused = false
        link?.invalidate()
        link = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { self.state = "\\(count) then \\(self.times.count)" }
    }
}

struct Root: View {
    @StateObject private var meter = Meter()
    @State private var log = ""
    private func group() {
        log = ""
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.5)
        CATransaction.setCompletionBlock { log += " done" }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        log += "\\(CATransaction.animationDuration()) \\(CATransaction.disableActions()) \\(CATransaction.completionBlock() == nil)"
        CATransaction.commit()
        log += " \\(CATransaction.disableActions())"
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeIn))
        var point: [Float] = [0, 0]
        CATransaction.animationTimingFunction()?.getControlPoint(at: 1, values: &point)
        log += " \\(point[0])"
        CATransaction.commit()
        log += " \\(CATransaction.animationDuration()) end"
    }
    var body: some View { VStack {
        Text(meter.state)
        Button("Quick") { meter.start(slow: false) }
        Button("Slow") { meter.start(slow: true) }
        Button("Stop") { meter.check() }
        Text(log)
        Button("Group") { group() }
    } }
}
"""


@unittest.skipUnless(shutil.which("swiftc") and sys.platform == "linux", "Swift on Linux")
class Apps(unittest.TestCase):
    def test_an_app_that_uses_them(self):
        steps = [["tap", "Quick"], ["eventually", "quick true 17", "5000"], ["tap", "Stop"], ["eventually", "5 then 5", "5000"],
                 ["tap", "Slow"], ["eventually", "slow true 50", "5000"], ["tap", "Stop"], ["eventually", "5 then 5", "5000"],
                 ["tap", "Group"], ["eventually", "0.5 true true false 0.42 0.25 end done", "5000"]]
        with tempfile.TemporaryDirectory() as temp:
            temp = Path(temp)
            (temp / "Root.swift").write_text(APP)
            (temp / "checks.json").write_text(json.dumps({"time": steps}))
            result = subprocess.run([ROOT / "vphone", "swift", temp / "Root.swift", "--view", "Root", "--checks", temp / "checks.json",
                                     "--output", temp / "out"], capture_output=True, text=True, timeout=900)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)


if __name__ == "__main__":
    unittest.main()
