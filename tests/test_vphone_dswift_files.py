"""Check apps that name file types and open files, on Linux."""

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
            for line, needed in (("// UniformTypeIdentifiers", False), ("import UniformTypeIdentifiers", True), ("@preconcurrency import UniformTypeIdentifiers", True)):
                path.write_text(f"import SwiftUI\n{line}\n")
                self.assertEqual("UniformTypeIdentifiers" in Support([path]).modules, needed, line)


@unittest.skipUnless(shutil.which("swiftc") and sys.platform == "linux", "Swift on Linux")
class Apps(unittest.TestCase):
    def test_types_are_known_and_no_file_browser_opens(self):
        source = """import SwiftUI
import MobileCoreServices
import UniformTypeIdentifiers
import simd
extension UTType { static let donut = UTType(exportedAs: "com.example.donut", conformingTo: .json) }
struct Note: Codable, Transferable {
    var text = "a"
    static var transferRepresentation: some TransferRepresentation { CodableRepresentation(contentType: .json) }
}
struct Picture: Transferable {
    let data: Data
    let name: String
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { $0.data }
            .suggestedFileName { $0.name }
        ProxyRepresentation { $0.name }
    }
}
struct Root: View {
    @State private var opening = false
    @State private var picking = false
    @State private var said = "ready"
    private var mime: String {
        let type = UTTypeCreatePreferredIdentifierForTag(kUTTagClassFilenameExtension, "png" as CFString, nil)!.takeRetainedValue()
        return UTTypeCopyPreferredTagWithClass(type, kUTTagClassMIMEType)!.takeRetainedValue() as String
    }
    var body: some View { VStack {
        Text("\\(UTType.png.conforms(to: .image)) \\(UTType.png.conforms(to: .movie)) \\(UTType(filenameExtension: "jpg")!.identifier) \\(UTType.pdf.preferredMIMEType!)")
        Text("\\(UTType.donut.identifier) \\(UTType(mimeType: "image/png") == .png) \\(UTType(filenameExtension: "epub")!.preferredFilenameExtension!) \\(mime)")
        Text("\\(simd_length(simd_float2(3, 4))) \\(mix(SIMD3<Float>(0, 0, 0), float3(2, 4, 6), t: 0.5).y)")
        Text("\\(UTType(filenameExtension: "jpg")!.preferredFilenameExtension!) \\(UTType(filenameExtension: "md")!.preferredMIMEType!) \\(UTType(mimeType: "audio/wav")!.preferredMIMEType!)")
        Text("\\(UTType(filenameExtension: "nosuchthing")!.isDynamic) \\(UTType(filenameExtension: "nosuchthing")!.preferredFilenameExtension!) \\(UTType("public.nothing") == nil)")
        Text("\\(UTType.folder.conforms(to: .data)) \\(UTType(filenameExtension: "png", conformingTo: .text)!.isDeclared) \\(UTType(mimeType: "text/plain") == .plainText)")
        ShareLink("Send", item: Picture(data: Data(), name: "a"), preview: SharePreview("A"))
        Text(said)
        Text(opening || picking ? "open" : "closed")
        Button("Import") { opening = true }
            .fileImporter(isPresented: $opening, allowedContentTypes: [.donut, .json]) { _ in said = "imported" }
        Button("Several") { picking = true }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.item], allowsMultipleSelection: true) { _ in said = "imported" } onCancellation: { said = "cancelled" }
    } }
}
"""
        steps = [["expect", "true false public.jpeg application/pdf"], ["expect", "com.example.donut true epub image/png"], ["expect", "5.000000 2.000000"],
                 ["expect", "jpeg text/markdown audio/vnd.wave"], ["expect", "true nosuchthing true"], ["expect", "false false true"],
                 ["tap", "Import"], ["eventually", "closed", "5000"], ["expect", "ready"], ["tap", "Several"], ["eventually", "cancelled", "5000"], ["expect", "closed"]]
        with tempfile.TemporaryDirectory() as temp:
            work = Path(temp)
            (work / "Root.swift").write_text(source)
            (work / "check.json").write_text(json.dumps({"check": steps}))
            result = subprocess.run(
                [ROOT / "vphone", "swift", "Root.swift", "--view", "Root", "--checks", "check.json", "--output", "out"],
                cwd=work, env=dict(os.environ, XDG_CACHE_HOME=str(work / "cache")), capture_output=True, text=True, timeout=300)
            output = result.stdout + result.stderr
            self.assertEqual(result.returncode, 0, output)
        self.assertIn("Not real: fileImporter: no file browser opens, as if the person had cancelled it", output)


if __name__ == "__main__":
    unittest.main()
