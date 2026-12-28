"""Check the stand-ins for Quick Look, films in a row and particles on Linux."""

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

APP = """import AVFoundation
import QuartzCore
import QuickLook
import SwiftUI

final class Scan: NSObject, QLPreviewItem {
    var previewItemURL: URL? = URL(fileURLWithPath: "/tmp/scan.jpg")
    var previewItemTitle: String? = "Receipt"
}
struct Preview: UIViewControllerRepresentable {
    @Binding var closed: Bool
    final class Coordinator: NSObject, QLPreviewControllerDataSource, QLPreviewControllerDelegate {
        let parent: Preview
        init(_ parent: Preview) { self.parent = parent }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem { Scan() }
        func previewControllerDidDismiss(_ controller: QLPreviewController) { parent.closed = true }
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIViewController(context: Context) -> UINavigationController {
        let controller = QLPreviewController()
        (controller.dataSource, controller.delegate) = (context.coordinator, context.coordinator)
        controller.setEditing(true, animated: true)
        return UINavigationController(rootViewController: controller)
    }
    func updateUIViewController(_ controller: UINavigationController, context: Context) {}
}
final class Confetti: UIView {
    func start() {
        let emitter = CAEmitterLayer(), cell = CAEmitterCell()
        cell.birthRate = 40
        cell.velocity = CGFloat(cell.birthRate)
        emitter.emitterShape = .line
        emitter.emitterCells = [cell]
        layer.addSublayer(emitter)
    }
}
struct Particles: UIViewRepresentable {
    func makeUIView(context: Context) -> Confetti { let view = Confetti(); view.start(); return view }
    func updateUIView(_ view: Confetti, context: Context) {}
}

struct Root: View {
    @State private var guide: URL?
    @State private var isScanned = false
    @State private var closed = false
    @State private var film = "no film"
    private let started = CACurrentMediaTime()

    func sound(_ seconds: Int) throws -> AVAsset {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\\(seconds).wav")
        let format = AVAudioFormat(standardFormatWithSampleRate: 8000, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(8000 * seconds))!
        buffer.frameLength = buffer.frameCapacity
        try AVAudioFile(forWriting: file, settings: format.settings).write(from: buffer)
        return AVAsset(url: file)
    }
    func join() throws -> String {
        let composition = AVMutableComposition()
        for seconds in [1, 2] {
            let asset = try sound(seconds)
            try composition.insertTimeRange(CMTimeRange(start: .zero, duration: asset.duration), of: asset, at: composition.duration)
        }
        let item = AVPlayerItem(asset: composition)
        do { try composition.insertTimeRange(.zero, of: AVAsset(url: URL(string: "https://example.com/a.mp4")!), at: .zero) }
        catch { return "\\(item.duration.seconds) \\(item.status == .readyToPlay) refused" }
        return "taken"
    }

    var body: some View { VStack {
        Button("Guide") { guide = URL(fileURLWithPath: "/tmp/guide.pdf") }.quickLookPreview($guide)
        Text(guide == nil ? "no guide" : "guide")
        Button("Scan") { isScanned = true }.sheet(isPresented: $isScanned) { Preview(closed: $closed) }
        Text(closed ? "closed" : "not closed")
        Button("Join") { film = (try? join()) ?? "failed" }
        Text(film)
        Text(CACurrentMediaTime() >= started ? "time runs" : "time stands")
        Particles().frame(width: 50, height: 50)
    } }
}
"""


class Choice(unittest.TestCase):
    def test_only_apps_that_import_them_get_them(self):
        for name in ("QuickLook", "QuartzCore"):
            self.assertIn(name, needed(f"import {name}"))
            self.assertNotIn(name, needed(f"// {name}"))


@unittest.skipUnless(shutil.which("swiftc") and sys.platform == "linux", "Swift on Linux")
class Apps(unittest.TestCase):
    def test_an_app_that_uses_them(self):
        steps = [["expect", "time runs"], ["tap", "Guide"], ["expect", "guide.pdf"], ["tap", "Done"], ["expect", "no guide"],
                 ["tap", "Scan"], ["expect", "Receipt"], ["tap", "Done"], ["expect", "closed"], ["tap", "Join"], ["expect", "3.0 true refused"]]
        with tempfile.TemporaryDirectory() as temp:
            temp = Path(temp)
            (temp / "Root.swift").write_text(APP)
            (temp / "checks.json").write_text(json.dumps({"look": steps}))
            result = subprocess.run([ROOT / "vphone", "swift", temp / "Root.swift", "--view", "Root", "--checks", temp / "checks.json",
                                     "--output", temp / "out"], capture_output=True, text=True, timeout=900)
        output = result.stdout + result.stderr
        self.assertEqual(result.returncode, 0, output)
        for line in ("Not real: QLPreviewController: ", "Not real: CAEmitterLayer: "):
            self.assertIn(line, output)


if __name__ == "__main__":
    unittest.main()
