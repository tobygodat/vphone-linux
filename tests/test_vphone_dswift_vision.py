"""Check the stand-ins for Vision and VisionKit on Linux."""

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

APP = r"""import SwiftUI
import Vision
import VisionKit

final class Reader: NSObject, ObservableObject, VNDocumentCameraViewControllerDelegate {
    @Published var said = "ready"
    func read(_ image: UIImage) {
        let request = VNRecognizeTextRequest(completionHandler: found)
        (request.recognitionLevel, request.revision) = (.accurate, VNRecognizeTextRequestRevision3)
        let boxes = VNDetectRectanglesRequest { request, _ in print((request.results as? [VNRectangleObservation])?.max { $0.boundingBox.width < $1.boundingBox.width } as Any) }
        let before = request.results == nil
        try! VNImageRequestHandler(cgImage: image.cgImage!).perform([request, boxes])
        said += " \(before) \(request.results!.isEmpty)"
    }
    func found(request: VNRequest, error: Error?) {
        guard let observations = request.results as? [VNRecognizedTextObservation] else { return }
        said = "read \(observations.compactMap { $0.topCandidates(1).first?.string }.count)"
    }
    func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
        said = "cancelled"
        controller.dismiss(animated: true, completion: nil)
    }
}
struct Camera: UIViewControllerRepresentable {
    let reader: Reader
    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let camera = VNDocumentCameraViewController()
        camera.delegate = reader
        return camera
    }
    func updateUIViewController(_ controller: VNDocumentCameraViewController, context: Context) {}
}
struct Root: View {
    @StateObject private var reader = Reader()
    @State private var scans = false
    var body: some View { VStack {
        Text(reader.said)
        Button("Read") { reader.read(UIGraphicsImageRenderer(size: CGSize(width: 9, height: 9)).image { $0.fill(CGRect(x: 0, y: 0, width: 9, height: 9)) }) }
        Button("Live") {
            let scanner = DataScannerViewController(recognizedDataTypes: [.text(languages: ["en"]), .barcode()], qualityLevel: .accurate)
            do { try scanner.startScanning() } catch { reader.said = "\(DataScannerViewController.isSupported) \(error) \(scanner.isScanning)" }
        }
        Button("Scan") { scans = true }
    }.sheet(isPresented: $scans) { Camera(reader: reader) } }
}
"""


class Choice(unittest.TestCase):
    def test_only_apps_that_import_it_get_it(self):
        for name in ("Vision", "VisionKit"):
            self.assertIn(name, needed(f"import {name}\n"))
            self.assertNotIn(name, needed(f"// {name}\nimport SwiftUI\n"))
        self.assertNotIn("Vision", needed("import VisionKit\n"))


@unittest.skipUnless(shutil.which("swiftc") and sys.platform == "linux", "Swift on Linux")
class Apps(unittest.TestCase):
    def test_a_reader_finds_nothing_and_a_scan_can_be_cancelled(self):
        steps = [["tap", "Read"], ["expect", "read 0 true true"], ["tap", "Live"], ["expect", "false unsupported false"],
                 ["tap", "Scan"], ["expect", "Document camera"], ["tap", "Cancel"], ["eventually", "cancelled", "5000"]]
        with tempfile.TemporaryDirectory() as temp:
            work = Path(temp)
            (work / "Root.swift").write_text(APP)
            (work / "check.json").write_text(json.dumps({"check": steps}))
            result = subprocess.run(
                [ROOT / "vphone", "swift", "Root.swift", "--view", "Root", "--checks", "check.json", "--output", "out"],
                cwd=work, env=dict(os.environ, XDG_CACHE_HOME=str(work / "cache")), capture_output=True, text=True, timeout=300)
            output = result.stdout + result.stderr
            self.assertEqual(result.returncode, 0, output)
        for line in ("Vision.VNRecognizeTextRequest: nothing looks at the picture", "DataScannerViewController.startScanning: it fails",
                     "VNDocumentCameraViewController: a placeholder is shown"):
            self.assertIn("Not real: " + line, output)


if __name__ == "__main__":
    unittest.main()
