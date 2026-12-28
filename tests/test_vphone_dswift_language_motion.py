"""Check the stand-ins for WatchConnectivity, CoreMotion, MetricKit and NaturalLanguage on Linux."""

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

NAMES = ("CoreMotion", "MetricKit", "NaturalLanguage", "WatchConnectivity")
APP = r"""import CoreMotion
import MetricKit
import NaturalLanguage
import SwiftUI
import WatchConnectivity

final class Phone: NSObject, ObservableObject, WCSessionDelegate, MXMetricManagerSubscriber, @unchecked Sendable {
    @Published var said = "ready"
    let motion = CMMotionManager(), steps = CMPedometer()

    func link() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }
    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        let state = "\(activationState == .activated) \(session.isPaired) \(session.isReachable) \(error == nil)"
        DispatchQueue.main.async { self.said = "watch \(state)" }
    }
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }
    func send() {
        var threw = 0
        do { try WCSession.default.updateApplicationContext(["water": 3]) } catch { threw = (error as NSError).code }
        let refused = threw
        WCSession.default.sendMessage(["water": 3], replyHandler: nil) { error in
            let code = (error as? WCError)?.code
            DispatchQueue.main.async { self.said = "sent \(code == .deviceNotPaired) \(refused)" }
        }
    }
    func tilt() {
        motion.deviceMotionUpdateInterval = 1 / 60
        motion.startDeviceMotionUpdates(to: .main) { data, _ in self.said = "\(data?.attitude.roll ?? 0)" }
        steps.queryPedometerData(from: .distantPast, to: .now) { data, error in
            let code = (error as NSError?)?.code ?? 0
            DispatchQueue.main.async { self.said = "motion \(self.motion.isDeviceMotionAvailable) \(self.motion.deviceMotion == nil) \(CMPedometer.isStepCountingAvailable()) \(code) \(data == nil)" }
        }
    }
    func measure() {
        MXMetricManager.shared.add(self)
        said = "reports \(MXMetricManager.shared.pastPayloads.count)"
    }
    func didReceive(_ payloads: [MXMetricPayload]) {
        for payload in payloads {
            let hangs = payload.applicationResponsivenessMetrics?.histogrammedApplicationHangTime.bucketEnumerator.allObjects.compactMap { $0 as? MXHistogramBucket<UnitDuration> }
            print(hangs?.first?.bucketStart.converted(to: .seconds).value ?? 0, payload.applicationExitMetrics?.backgroundExitData.cumulativeAppWatchdogExitCount ?? 0, payload.jsonRepresentation().count)
        }
    }
    func didReceive(_ payloads: [MXDiagnosticPayload]) { print(payloads.compactMap { $0.crashDiagnostics?.first?.callStackTree.jsonRepresentation() }) }
}

let note = "Dr. Smith didn't go home. He walked 3.5 km to bar.com!"
@MainActor func words() -> String {
    let tokens = NLTokenizer(unit: .word), sentences = NLTokenizer(unit: .sentence)
    (tokens.string, sentences.string) = (note, note)
    var found: [String] = []
    tokens.enumerateTokens(in: note.startIndex..<note.endIndex) { range, attributes in
        found.append(attributes.contains(.numeric) ? "#\(note[range])" : String(note[range]))
        return true
    }
    return "\(found.joined(separator: "|")) in \(sentences.tokens(for: note.startIndex..<note.endIndex).count)"
}
@MainActor func tags() -> String {
    let tagger = NLTagger(tagSchemes: [.tokenType, .nameType])
    tagger.string = note
    var found: [String] = []
    tagger.enumerateTags(in: note.startIndex..<note.endIndex, unit: .word, scheme: .nameType, options: [.omitPunctuation, .omitWhitespace, .joinNames]) { tag, range in
        found.append("\(note[range])\(tag == .personalName ? "!" : "")")
        return true
    }
    let recognizer = NLLanguageRecognizer()
    recognizer.processString("Der Zug nach Berlin ist nicht da")
    let vector = NLEmbedding.wordEmbedding(for: .english)?.vector(for: "dog")
    return "\(found.joined(separator: "|")) \(recognizer.dominantLanguage?.rawValue ?? "?") \(vector == nil)"
}

struct Root: View {
    @StateObject private var phone = Phone()
    @State private var text = ""
    var body: some View {
        VStack {
            Text(phone.said)
            Text(text)
            Button("Link") { phone.link() }
            Button("Send") { phone.send() }
            Button("Tilt") { phone.tilt() }
            Button("Measure") { phone.measure() }
            Button("Words") { text = words() }
            Button("Tags") { text = tags() }
        }
    }
}
"""
STEPS = [
    ["tap", "Send"],
    ["eventually", "sent false 7004", "5000"],
    ["tap", "Link"],
    ["eventually", "watch true false false true", "5000"],
    ["tap", "Send"],
    ["eventually", "sent true 7005", "5000"],
    ["tap", "Tilt"],
    ["eventually", "motion false true false 109 true", "5000"],
    ["tap", "Measure"],
    ["expect", "reports 0"],
    ["tap", "Words"],
    ["expect", "Dr|Smith|didn't|go|home|He|walked|#3.5|km|to|bar|com in 2"],
    ["tap", "Tags"],
    ["expect", "Dr.|Smith|did|n't|go|home|He|walked|3.5|km|to|bar.com de true"],
]


class Choice(unittest.TestCase):
    def test_only_apps_that_import_it_get_it(self):
        for name in NAMES:
            self.assertIn(name, needed(f"import {name}\n"))
            self.assertNotIn(name, needed(f"// {name}\nimport SwiftUI\n"))


@unittest.skipUnless(shutil.which("swiftc") and sys.platform == "linux", "Swift on Linux")
class Apps(unittest.TestCase):
    def test_no_watch_no_sensors_no_reports_and_words(self):
        with tempfile.TemporaryDirectory() as temp:
            work = Path(temp)
            (work / "Root.swift").write_text(APP)
            (work / "check.json").write_text(json.dumps({"check": STEPS}))
            result = subprocess.run(
                [ROOT / "vphone", "swift", "Root.swift", "--view", "Root", "--checks", "check.json", "--output", "out"],
                cwd=work, env=dict(os.environ, XDG_CACHE_HOME=str(work / "cache")), capture_output=True, text=True, timeout=300)
            output = result.stdout + result.stderr
            self.assertEqual(result.returncode, 0, output)
        for line in ("WCSession.activate: no watch is paired", "CoreMotion: there are no motion sensors", "MXMetricManager.add: nothing is measured",
                     "NLTagger: there is no language model, so NameType", "NLEmbedding: the device has no model"):
            self.assertIn("Not real: " + line, output)


if __name__ == "__main__":
    unittest.main()
