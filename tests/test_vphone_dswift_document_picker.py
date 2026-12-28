"""Check the stand-in for UIKit's document picker on Linux."""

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
    from support import Support, needed

APP = """import SwiftUI
import UniformTypeIdentifiers

struct Files: UIViewControllerRepresentable {
    let export: URL?
    let done: ([URL]) -> Void
    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let done: ([URL]) -> Void
        init(_ done: @escaping ([URL]) -> Void) { self.done = done }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { done(urls) }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { done([]) }
    }
    func makeCoordinator() -> Coordinator { Coordinator(done) }
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = export.map { UIDocumentPickerViewController(forExporting: [$0], asCopy: true) }
            ?? UIDocumentPickerViewController(forOpeningContentTypes: [.pdf, .folder], asCopy: true)
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = true
        picker.shouldShowFileExtensions = true
        picker.directoryURL = nil
        return picker
    }
    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
}

struct Import: View {
    @State private var picks = false
    @State private var result = "nothing yet"
    var body: some View { VStack {
        Text("Import page")
        Text(result)
        Button("Browse") { picks = true }
            .sheet(isPresented: $picks) { Files(export: nil) { result = "picked \\($0.count)"; picks = false } }
    } }
}

struct Root: View {
    @State private var imports = false
    @State private var exports = false
    @State private var saved = "not asked"
    var body: some View { VStack {
        Button("Import") { imports = true }.sheet(isPresented: $imports) { Import() }
        Button("Export") { exports = true }
            .sheet(isPresented: $exports) { Files(export: URL(fileURLWithPath: "/tmp/notes.txt")) { saved = "saved \\($0.count)" } }
        Text(saved)
    } }
}
"""


class Choice(unittest.TestCase):
    def test_only_apps_that_name_it_get_it(self):
        self.assertNotIn("VPhoneDocumentPicker", needed("import UIKit\nimport UniformTypeIdentifiers"))
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "App.swift"
            path.write_text("import SwiftUI\nlet picker = UIDocumentPickerViewController(forExporting: [])\n")
            self.assertLessEqual({"VPhoneDocumentPicker", "UniformTypeIdentifiers", "UIKit"}, set(Support([path]).modules))


@unittest.skipUnless(shutil.which("swiftc") and sys.platform == "linux", "Swift on Linux")
class Apps(unittest.TestCase):
    def test_a_person_can_only_cancel(self):
        """The delegate closes the picker itself here, and the sheet below it stays."""
        steps = [["tap", "Import"], ["tap", "Browse"], ["expect", "Files"], ["tap", "Cancel"], ["expect", "picked 0"], ["expect", "Import page"],
                 ["tap", "vphone.dismiss"], ["absent", "Import page"],
                 ["tap", "Export"], ["expect", "notes.txt"], ["tap", "Cancel"], ["absent", "notes.txt"], ["expect", "saved 0"]]
        with tempfile.TemporaryDirectory() as temp:
            temp = Path(temp)
            (temp / "Root.swift").write_text(APP)
            (temp / "checks.json").write_text(json.dumps({"pick": steps}))
            result = subprocess.run([ROOT / "vphone", "swift", temp / "Root.swift", "--view", "Root", "--checks", temp / "checks.json",
                                     "--output", temp / "out"], capture_output=True, text=True, timeout=900)
        output = result.stdout + result.stderr
        self.assertEqual(result.returncode, 0, output)
        self.assertIn("Not real: UIDocumentPickerViewController: there are no files to pick", output)


if __name__ == "__main__":
    unittest.main()
