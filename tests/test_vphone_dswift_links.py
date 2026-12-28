"""Check apps that show link previews, on Linux."""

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
    from support import Support


class Choice(unittest.TestCase):
    def test_only_apps_that_import_it_get_it(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "App.swift"
            for line, needed in (("// LinkPresentation", False), ("import LinkPresentation", True)):
                path.write_text(f"import SwiftUI\n{line}\n")
                self.assertEqual("LinkPresentation" in Support([path]).modules, needed, line)


@unittest.skipUnless(shutil.which("swiftc") and sys.platform == "linux", "Swift on Linux")
class Apps(unittest.TestCase):
    def test_no_page_is_loaded_and_the_card_shows_what_the_app_knows(self):
        app = """import SwiftUI
import LinkPresentation
struct Card: UIViewRepresentable {
    let metadata: LPLinkMetadata
    func makeUIView(context: Context) -> LPLinkView { LPLinkView(metadata: metadata) }
    func updateUIView(_ view: LPLinkView, context: Context) { view.metadata = metadata }
}
struct Root: View {
    @State private var said = "nothing"
    @State private var metadata: LPLinkMetadata = {
        let metadata = LPLinkMetadata()
        (metadata.title, metadata.url) = ("News", URL(string: "https://example.com/a"))
        return metadata
    }()
    var body: some View {
        VStack {
            Card(metadata: metadata).frame(height: 70)
            Text(said)
            Button("Fetch") {
                Task {
                    do { metadata = try await LPMetadataProvider().startFetchingMetadata(for: URL(string: "https://example.com")!) }
                    catch LPError.metadataFetchFailed { said = "failed" } catch { said = "other" }
                }
            }
            Button("Keep") {
                let data = try! NSKeyedArchiver.archivedData(withRootObject: metadata, requiringSecureCoding: true)
                let kept = try! NSKeyedUnarchiver.unarchivedObject(ofClass: LPLinkMetadata.self, from: data)
                said = "\\(kept?.title ?? "none") at \\(kept?.url?.absoluteString ?? "none")"
            }
        }
    }
}
"""
        checks = {"links": [["expect", "News"], ["expect", "example.com"], ["tap", "Fetch"], ["eventually", "failed", "5000"],
                            ["tap", "Keep"], ["expect", "News at https://example.com/a"]]}
        with tempfile.TemporaryDirectory() as temp:
            temp = Path(temp)
            (temp / "Root.swift").write_text(app)
            (temp / "checks.json").write_text(json.dumps(checks))
            result = subprocess.run([ROOT / "vphone", "swift", temp / "Root.swift", "--view", "Root", "--checks", temp / "checks.json",
                                     "--output", temp / "out"], capture_output=True, text=True, timeout=900)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        for line in ("LPMetadataProvider: no page is loaded", "LPLinkView: a card shows the title"):
            self.assertIn(line, result.stdout + result.stderr)


if __name__ == "__main__":
    unittest.main()
