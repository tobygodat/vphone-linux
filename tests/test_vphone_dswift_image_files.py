"""Check reading and writing picture files without `import ImageIO`, and bindings used as collections."""

import json
import os
import re
import shutil
import struct
import subprocess
import tempfile
import unittest
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
FILES = r"""import SwiftUI
import UIKit

struct Files: View {
    @State private var log = "none"
    var body: some View {
        Text(log)
        Button("Write") {
            let data = try! Data(contentsOf: Bundle.main.url(forResource: "a", withExtension: "png")!)
            let source = CGImageSourceCreateWithData(data as CFData, nil)!
            let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 20] as CFDictionary
            let small = CGImageSourceCreateThumbnailAtIndex(source, 0, options)!
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("b.png")
            let file = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
            CGImageDestinationAddImage(file, small, [kCGImageDestinationLossyCompressionQuality: 0.75] as CFDictionary)
            let wrote = CGImageDestinationFinalize(file)
            let memory = NSMutableData()
            let jpeg = CGImageDestinationCreateWithData(memory, "public.jpeg" as CFString, 1, nil)!
            CGImageDestinationAddImage(jpeg, small, nil)
            let refused = CGImageDestinationFinalize(jpeg)
            let drawn = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).image { $0.fill(CGRect(x: 0, y: 0, width: 4, height: 4)) }
            let drawing = CGImageDestinationCreateWithData(memory, "public.jpeg" as CFString, 1, nil)!
            CGImageDestinationAddImage(drawing, drawn.cgImage!, nil)
            let kept = CGImageDestinationFinalize(drawing)
            log = "small \(small.width)x\(small.height) wrote \(wrote) same \((try? Data(contentsOf: url)) == data) jpeg \(refused) drawing \(kept) \(memory.length > 0)"
        }
    }
}
struct Frames: UIViewRepresentable {
    func makeUIView(context: Context) -> UIImageView {
        let view = UIImageView()
        view.animationImages = [UIColor.red, .blue].map { color in
            UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40)).image { color.setFill(); $0.fill(CGRect(x: 0, y: 0, width: 40, height: 40)) }
        }
        view.animationDuration = 1
        view.startAnimating()
        return view
    }
    func updateUIView(_ view: UIImageView, context: Context) {}
}
struct Root: View {
    var body: some View {
        Files()
        Frames().frame(width: 40, height: 40)
    }
}
"""
ELEMENTS = r"""import SwiftUI

struct Item: Identifiable { let id: Int; var name: String }
final class Model: ObservableObject { @Published var items = [Item(id: 1, name: "one"), Item(id: 2, name: "two")] }
struct Root: View {
    @StateObject private var model = Model()
    var body: some View {
        VStack {
            ForEach($model.items) { $item in Text("row \(item.name)") }
            Text("\($model.items.count) items, last \(model.items.last?.name ?? "none")")
            Button("Save") { print("saved") }.disabled($model.items.isEmpty)
            Button("Rename") {
                for item in $model.items { item.wrappedValue.name += "!" }
                if let last = $model.items.last { last.wrappedValue.name = "end" }
                $model.items[0].name.wrappedValue += "?"
            }
            Button("Clear") { model.items = [] }
        }
    }
}
"""


def png(width, height):
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

    rows = b"".join(b"\0" + bytes([255, 120, 0]) * width for _ in range(height))
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b"")


@unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
class ImageFiles(unittest.TestCase):
    def drive(self, source, checks, resources=()):
        with tempfile.TemporaryDirectory() as temp:
            work = Path(temp)
            (work / "Root.swift").write_text(source)
            (work / "a.png").write_bytes(png(100, 50))
            (work / "check.json").write_text(json.dumps(checks))
            result = subprocess.run(
                [ROOT / "vphone", "swift", "Root.swift", "--view", "Root", "--checks", "check.json", "--output", "out", *resources],
                cwd=work, env=dict(os.environ, XDG_CACHE_HOME=str(work / "cache")), capture_output=True, text=True, timeout=300)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            run = work / "out/swift-host/0001"
            return result.stdout + result.stderr + (run / "app.log").read_text(), (run / "trace.json").read_text()

    def test_pictures_are_read_and_written(self):
        log, trace = self.drive(FILES, {"a": [
            ["tap", "Write"], ["expect", "small 20x10 wrote true same true jpeg false drawing true true"]]}, ("--resources", "a.png"))
        for call in ("CGImageDestinationFinalize", "UIImageView.startAnimating"):
            self.assertIn(call, log)
        self.assertTrue(re.search(r'"file":\s*"[0-9a-f]{24}\.svg"', trace))

    def test_a_binding_to_an_array_is_a_collection(self):
        self.drive(ELEMENTS, {"a": [
            ["expect", "2 items, last two"], ["tap", "Rename"], ["expect", "row one!?"], ["expect", "2 items, last end"],
            ["tap", "Clear"], ["expect", "0 items, last none"]]})


if __name__ == "__main__":
    unittest.main()
