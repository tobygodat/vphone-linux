"""Check the stand-in for the photo library on Linux."""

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

APP = """import Photos
import SwiftUI

struct Root: View {
    @State private var shown = "nothing"
    private func status(_ level: PHAccessLevel) -> String { "\\(PHPhotoLibrary.authorizationStatus(for: level))" }

    var body: some View {
        VStack {
            Text(shown)
            Button("Ask") {
                let before = PHPhotoLibrary.authorizationStatus()
                PHPhotoLibrary.requestAuthorization { answer in
                    Task { @MainActor in shown = "\\(before) \\(answer) \\(status(.readWrite)) \\(status(.addOnly))" }
                }
            }
            Button("Save") {
                Task {
                    let answer = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
                    do {
                        try await PHPhotoLibrary.shared().performChanges {
                            PHAssetCreationRequest.forAsset().addResource(with: .photo, data: Data(), options: nil)
                            PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: URL(fileURLWithPath: "/a.mp4"))
                        }
                        shown = "saved"
                    } catch { shown = "\\(answer) \\((error as? PHPhotosError)?.code == .accessUserDenied) \\((error as NSError).code)" }
                }
            }
            Button("Older") {
                PHPhotoLibrary.shared().performChanges({ fatalError() }) { saved, error in
                    Task { @MainActor in shown = "older \\(saved) \\(error != nil)" }
                }
            }
        }
    }
}
"""


class Choice(unittest.TestCase):
    def test_only_apps_that_import_it_get_it(self):
        self.assertIn("Photos", needed("import Photos"))
        self.assertNotIn("Photos", needed("import PhotosUI // Photos"))


@unittest.skipUnless(shutil.which("swiftc") and sys.platform == "linux", "Swift on Linux")
class Apps(unittest.TestCase):
    def test_the_library_is_refused(self):
        steps = [["tap", "Ask"], ["eventually", "notDetermined denied denied notDetermined", "5000"],
                 ["tap", "Save"], ["eventually", "denied true 3311", "5000"], ["tap", "Older"], ["eventually", "older false true", "5000"]]
        with tempfile.TemporaryDirectory() as temp:
            temp = Path(temp)
            (temp / "Root.swift").write_text(APP)
            (temp / "checks.json").write_text(json.dumps({"photos": steps}))
            result = subprocess.run([ROOT / "vphone", "swift", temp / "Root.swift", "--view", "Root", "--checks", temp / "checks.json",
                                     "--output", temp / "out"], capture_output=True, text=True, timeout=900)
        output = result.stdout + result.stderr
        self.assertEqual(result.returncode, 0, output)
        self.assertIn("Not real: PHPhotoLibrary: ", output)


if __name__ == "__main__":
    unittest.main()
