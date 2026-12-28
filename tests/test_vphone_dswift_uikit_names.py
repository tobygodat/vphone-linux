"""Check UIView.animate and small UIKit types on Linux."""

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
final class Box { var view: UIView? }
struct Show: UIViewRepresentable {
    let box: Box
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .red
        box.view = view
        return view
    }
    func updateUIView(_ view: UIView, context: Context) {}
}
final class Turned: UIViewController {
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .landscape }
    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }
}
struct Root: View {
    @State private var box = Box()
    @State private var state = "start"
    @State private var turn = "upright"
    private var alert: String {
        let alert = UIAlertController(title: "T", message: "M", preferredStyle: .alert)
        alert.addTextField { $0.placeholder = "Name" }
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in })
        return "\(alert.title ?? "") \(alert.actions.count) \(alert.textFields?.count ?? 0)"
    }
    private var popover: String {
        let sheet = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)
        let before = sheet.popoverPresentationController == nil
        sheet.isModalInPresentation = true
        sheet.additionalSafeAreaInsets.top = 10
        sheet.modalPresentationStyle = UIModalPresentationStyle.popover
        sheet.popoverPresentationController?.sourceRect = CGRect(x: 5, y: 0, width: 0, height: 0)
        sheet.popoverPresentationController?.permittedArrowDirections = [.up, .down]
        let kept = sheet.popoverPresentationController
        return "\(before) \(kept?.sourceRect.minX ?? 0) \(kept?.permittedArrowDirections.rawValue ?? 0) \(Turned().preferredStatusBarStyle.rawValue)"
    }
    var body: some View { VStack {
        Text(popover)
        Show(box: box).frame(width: 100, height: 100)
        Text(state)
        Text(turn)
        Text(alert)
        Text(verbatim: "\(NSDataAsset(name: "gif") == nil) \(Turned().supportedInterfaceOrientations.contains(.portrait)) \(UIBackgroundFetchResult.noData.rawValue)")
        Button("Fade") { UIView.animate(withDuration: 1, delay: 0, options: .curveLinear) { box.view?.alpha = 0 } completion: { state = "done \($0)" } }
        Button("Turn") {
            let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene
            scene?.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight)) { _ in turn = "refused" }
        }
    } }
}
"""


@unittest.skipUnless(shutil.which("swiftc") and sys.platform == "linux", "Swift on Linux")
class Names(unittest.TestCase):
    def test_an_app_that_uses_them(self):
        steps = [["expect", "T 1 1"], ["expect", "true false 1"], ["expect", "true 5.0 3 1"], ["tap", "Turn"], ["eventually", "refused", "5000"],
                 ["tap", "Fade"], ["pump", 500], ["expect", "start"], ["eventually", "done true", "5000"]]
        with tempfile.TemporaryDirectory() as temp:
            temp = Path(temp)
            (temp / "Root.swift").write_text(APP)
            (temp / "checks.json").write_text(json.dumps({"names": steps}))
            result = subprocess.run([ROOT / "vphone", "swift", temp / "Root.swift", "--view", "Root", "--checks", temp / "checks.json",
                                     "--output", temp / "out"], capture_output=True, text=True, timeout=900)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            frames = json.loads((temp / "out/swift-host/0001/trace.json").read_text())["frames"]
        self.assertIn("NSDataAsset: the data set gif was not found", result.stdout + result.stderr)
        self.assertIn("UIAlertController.additionalSafeAreaInsets", result.stdout + result.stderr)
        halfway = next(frame for frame in frames if frame["step"] == 7)
        self.assertIn("motion", halfway, [sorted(frame) for frame in frames])
        with_picture = sys.path[:]
        try:
            sys.path.insert(0, str(ROOT / "swift-host"))
            import motion
            drawn = motion.draw(halfway["motion"])
        finally:
            sys.path[:] = with_picture
        self.assertRegex(drawn, r'opacity="0\.[456]')


if __name__ == "__main__":
    unittest.main()
