"""Check UIKit's gesture recognizers on Linux."""

import json
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
APP = r"""import SwiftUI
import UIKit
final class Model: NSObject, ObservableObject, UIGestureRecognizerDelegate {
    @Published var log = ""
    var allows = true
    @objc func tapped(_ tap: UITapGestureRecognizer) { log += "tapped \(tap.state == .ended) \((tap.view as? UILabel)?.text ?? "") " }
    @objc func pressed(_ press: UILongPressGestureRecognizer) { log += press.state == .began ? "began " : "ended " }
    @objc func moved() { log += "moved " }
    func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool { allows }
}
final class Own: UIGestureRecognizer {
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) { state = .began }
}
struct Show: UIViewRepresentable {
    let make: () -> UIView
    func makeUIView(context: Context) -> UIView { make() }
    func updateUIView(_ view: UIView, context: Context) {}
}
struct Root: View {
    @StateObject private var model = Model()
    var body: some View { VStack {
        Text("log " + model.log)
        Button("Refuse") { model.allows = false }
        Show {
            let label = UILabel()
            label.text = "Label"
            let tap = UITapGestureRecognizer(target: model, action: #selector(Model.tapped(_:)))
            tap.delegate = model
            label.addGestureRecognizer(tap)
            label.addGestureRecognizer(UIPanGestureRecognizer(target: model, action: #selector(Model.moved)))
            label.addGestureRecognizer(Own(target: model, action: #selector(Model.moved)))
            return label
        }.frame(height: 40)
        Show {
            let label = UILabel()
            label.text = "Held"
            label.addGestureRecognizer(UILongPressGestureRecognizer(target: model, action: #selector(Model.pressed(_:))))
            return label
        }.frame(height: 40)
    } }
}
"""


@unittest.skipUnless(shutil.which("swiftc") and sys.platform == "linux", "Swift on Linux")
class Gestures(unittest.TestCase):
    def test_a_tap_reaches_its_method(self):
        checks = {"tap": [["tap", "Label"], ["expect", "log tapped true Label "], ["press", "Held", "0.8"], ["expect", "log tapped true Label began ended "],
                          ["tap", "Refuse"], ["tap", "Label"],
                          ["expect", "log tapped true Label began ended "]]}
        with tempfile.TemporaryDirectory() as temp:
            temp = Path(temp)
            (temp / "Root.swift").write_text(APP)
            (temp / "checks.json").write_text(json.dumps(checks))
            result = subprocess.run([ROOT / "vphone", "swift", temp / "Root.swift", "--view", "Root", "--checks", temp / "checks.json",
                                     "--output", temp / "out"], capture_output=True, text=True, timeout=900)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        for name in ("UIPanGestureRecognizer", "Own"):
            self.assertIn(f"{name}: no gesture reaches it", result.stdout + result.stderr)


if __name__ == "__main__":
    unittest.main()
