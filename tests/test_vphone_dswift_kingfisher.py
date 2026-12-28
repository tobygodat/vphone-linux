"""The picture API that image packages need, and Kingfisher itself. Set VPHONE_TEST_PACKAGES=1 to fetch and build it."""

import json
import os
import shutil
import struct
import subprocess
import sys
import tempfile
import unittest
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(ROOT / "swift-host"), str(ROOT / "tools")]
from adapted import ADAPTED  # noqa: E402

PICTURES = r"""import SwiftUI
import UIKit
import ImageIO

struct Pictures: View {
    var body: some View {
        let data = try! Data(contentsOf: Bundle.main.url(forResource: "a", withExtension: "png")!)
        let picture = UIImage(data: data, scale: 2)!
        let source = CGImageSourceCreateWithData(data, nil)!
        let small = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceThumbnailMaxPixelSize: 20])!
        let copy = UIImage(cgImage: picture.cgImage!, scale: 1, orientation: .up)
        Text("pixels \(picture.cgImage!.width)x\(picture.cgImage!.height)")
        Text("small \(small.width)x\(small.height) same \(UIImage(cgImage: small).pngData() == data)")
        Text("copy \(Int(copy.size.width))x\(Int(copy.size.height)) of \(CGImageSourceGetCount(source))")
        Text("other \(CGImageSourceGetCount(CGImageSourceCreateWithData(Data([1, 2]), nil)!))")
        let part = picture.cgImage!.cropping(to: CGRect(x: 60, y: 10, width: 40, height: 20))!
        Text("part \(part.width)x\(part.height) drawn \(Int(UIImage(cgImage: part).size.width)) outside \(picture.cgImage!.cropping(to: CGRect(x: 90, y: 0, width: 5, height: 5)) == nil)")
        let later = CGImageSourceCreateIncremental(nil)
        Text("before \(CGImageSourceGetCount(later)) \(CGImageSourceGetStatus(later) == .statusReadingHeader)")
        let _ = CGImageSourceUpdateDataProvider(later, CGDataProvider(data: data)!, true)
        Text("after \(CGImageSourceGetCount(later)) turned \((CGImageSourceCopyPropertiesAtIndex(later, 0, nil)![kCGImagePropertyOrientation] as! UInt32))")
        Image(decorative: picture.cgImage!, scale: 1, orientation: .up).resizable().frame(width: 30, height: 30)
        Image(uiImage: copy).resizable(capInsets: EdgeInsets()).frame(width: 30, height: 30)
    }
}
"""
LOADING = r"""import SwiftUI
import Kingfisher
@_spi(Resources) import CoreGraphics

struct Pictures: View {
    @State private var log = "none"
    @State private var changed = "none"
    var body: some View {
        VStack {
            KFImage(URL(string: "https://example.com/a.png"))
                .placeholder { Text("Loading") }
                .onSuccess { log = "size \(Int($0.image.size.width))x\(Int($0.image.size.height)) \($0.cacheType)" }
                .resizable().scaledToFit().frame(width: 200, height: 100)
            KFImage(URL(string: "https://example.com/missing.png")).placeholder { Text("No picture") }
            KFImage(URL(string: "https://example.com/a.png")).setProcessor(BlurImageProcessor(blurRadius: 4))
            KFImage(URL(string: "https://example.com/a.png"))
                .setProcessor(CroppingImageProcessor(size: CGSize(width: 30, height: 20)) |> RoundCornerImageProcessor(cornerRadius: 8))
                .onSuccess { changed = "changed \(Int($0.image.size.width))x\(Int($0.image.size.height)) drawn \($0.image.cgImage!.data.starts(with: Data("<svg".utf8)))" }
            Text(log)
            Text(changed)
        }
    }
}
"""


LAZY = """import Nuke
import NukeUI
import SwiftUI

struct Pictures: View {
    @State private var log = "none"
    var body: some View {
        VStack {
            LazyImage(url: URL(string: "https://example.com/a.png")) { state in
                if let image = state.image { image.resizable().scaledToFit() } else { Text("Loading") }
            }.frame(width: 200, height: 100)
            LazyImage(url: URL(string: "https://example.com/missing.png")) { state in
                if state.error != nil { Text("No picture") }
            }
            Text(log)
        }
        .task {
            let request = ImageRequest(url: URL(string: "https://example.com/a.png"), processors: [.resize(width: 10, unit: .pixels), .gaussianBlur()])
            do { let image = try await ImagePipeline.shared.image(for: request); log = "size \\(Int(image.size.width * image.scale))" } catch { log = "\\(error)" }
        }
    }
}
"""


def png(width, height):
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

    rows = b"".join(b"\0" + bytes([255, 120, 0]) * width for _ in range(height))
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b"")


class PictureTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.work = Path(tmp.name)
        (self.work / "a.png").write_bytes(png(80, 40))

    def test_left_out_files_and_edits(self):
        change = ADAPTED["Kingfisher"]
        for name, kept in (("KFImage.swift", True), ("ImageCache.swift", True), ("ImageDrawing.swift", True), ("Filter.swift", False),
                           ("PHPickerResultImageDataProvider.swift", False), ("UIButton+Kingfisher.swift", True)):
            self.assertEqual(change.keeps(Path(name)), kept, name)
        text = change.apply(Path("Image.swift"), "Kingfisher", "import Photos; import UIKit\n@preconcurrency import AVKit\n#if os(iOS)\nstruct KingfisherWrapper {\n"
                            "    public var normalized: X {\n        draw()\n    }\n}\n#endif\n", {"UIKit"})
        self.assertEqual(text, "import UIKit\n\n#if os(Linux)\nstruct KingfisherWrapper {\n    public var normalized: X {\n        return base\n    }\n}\n#endif\n")
        self.assertEqual([file.name for file in change.files("Kingfisher", [text])], ["Drawing.swift"])

    @unittest.skipUnless(shutil.which("swiftc"), "needs Swift")
    def test_pictures_have_sizes_and_keep_their_bytes(self):
        (self.work / "App.swift").write_text(PICTURES)
        (self.work / "checks.json").write_text(json.dumps({"sizes": [["expect", text] for text in (
            "pixels 80x40", "small 20x10 same true", "copy 80x40 of 1", "other 0", "part 20x20 drawn 20 outside true",
            "before 0 true", "after 1 turned 1")]}))
        result = subprocess.run([ROOT / "vphone", "swift", "App.swift", "--view", "Pictures", "--resources", "a.png", "--checks", "checks.json",
                                 "--json", "--output", "out"], cwd=self.work, capture_output=True, text=True, check=False)
        self.assertTrue(json.loads(result.stdout)["ok"], result.stdout + result.stderr[-2000:])

    @unittest.skipUnless(os.environ.get("VPHONE_TEST_PACKAGES") == "1", "set VPHONE_TEST_PACKAGES=1 (needs a network)")
    def test_nuke_loads_a_picture(self):
        from fetch import checkout, check_license
        from resources import compile_resources
        from responses import compile_responses

        folder = checkout(self.work / "packages", "https://github.com/kean/Nuke", "83e19143355b02e9261edb2323b3e1e93287ebb9")  # 12.9.0
        check_license(folder)
        manifest = {"name": "Nuke", "toolsVersion": {"_version": "6.0"}, "products": [], "targets": [
            {"name": "Nuke", "type": "regular"}, {"name": "NukeUI", "type": "regular", "dependencies": [{"byName": ["Nuke", None]}]}]}
        (self.work / "plan.json").write_text(json.dumps({"modules": ["Nuke", "NukeUI"], "problems": {}, "packages": {"nuke": [str(folder), manifest]}}))
        (self.work / "App.swift").write_text(LAZY)
        (self.work / "answers.json").write_text('{"GET https://example.com/a.png": {"file": "a.png"}}')
        compile_resources([], self.work / "resources", language="en", source="en", sources=[self.work / "App.swift"])
        compile_responses(self.work / "answers.json", self.work / "resources/bundle")
        (self.work / "checks.json").write_text('{"load": [["eventually", "size 10", "5000"], ["eventually", "No picture", "5000"], ["absent", "Loading"]]}')
        result = subprocess.run([ROOT / "swift-host/run", "App.swift", "--view", "Pictures", "--checks", "checks.json", "--packages", "plan.json",
                                 "--resources", self.work / "resources", "--output", "out"], cwd=self.work, capture_output=True, text=True, check=False)
        summary = json.loads(result.stdout)
        self.assertTrue(summary["ok"], result.stdout + result.stderr[-2000:])
        self.assertTrue(any("Nuke gaussianBlur" in call for call in summary["reached"]), summary)

    @unittest.skipUnless(os.environ.get("VPHONE_TEST_PACKAGES") == "1", "set VPHONE_TEST_PACKAGES=1 (needs a network)")
    def test_kingfisher_loads_a_picture(self):
        from fetch import checkout, check_license

        for commit in ("c75584ac759cbb16b204d0a7de3ebf53ea6b304d", "fa3609d1975791c0a6e6f75a56dc20a957967769"):  # 7.9.0 and 8.1.4
            with self.subTest(commit):
                folder = checkout(self.work / "packages", "https://github.com/onevcat/Kingfisher", commit)
                check_license(folder)
                manifest = {"name": "Kingfisher", "toolsVersion": {"_version": "5.1"}, "products": [],
                            "targets": [{"name": "Kingfisher", "type": "regular", "path": "Sources"}]}
                (self.work / "plan.json").write_text(json.dumps({"modules": ["Kingfisher"], "problems": {}, "packages": {"kingfisher": [str(folder), manifest]}}))
                (self.work / "App.swift").write_text(LOADING)
                (self.work / "answers.json").write_text('{"GET https://example.com/a.png": {"file": "a.png"}}')
                from resources import compile_resources
                from responses import compile_responses

                resources = self.work / f"resources-{commit}"
                compile_resources([], resources, language="en", source="en", sources=[self.work / "App.swift"])
                compile_responses(self.work / "answers.json", resources / "bundle")
                (self.work / "checks.json").write_text('{"load": [["eventually", "size 80x40 none", "5000"], ["eventually", "changed 30x20 drawn true", "5000"], ["expect", "No picture"]]}')
                result = subprocess.run([ROOT / "swift-host/run", "App.swift", "--view", "Pictures", "--checks", "checks.json", "--packages", "plan.json",
                                         "--resources", resources, "--output", f"out-{commit}"], cwd=self.work, capture_output=True, text=True, check=False)
                summary = json.loads(result.stdout)
                self.assertTrue(summary["ok"], result.stdout + result.stderr[-2000:])
                self.assertTrue(any("Kingfisher blur" in call for call in summary["reached"]), summary)
                self.assertFalse(any("round" in call or "crop" in call for call in summary["reached"]), summary)


if __name__ == "__main__":
    unittest.main()
