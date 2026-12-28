"""`WebImage` with the answers of `--responses`."""

import json
import os
import struct
import subprocess
import sys
import tempfile
import unittest
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "swift-host"))

import layout
from support import Support


def png(width, height):
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    rows = zlib.compress((b"\0" + b"\x20\x80\xe0" * width) * height)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)) + chunk(b"IDAT", rows) + chunk(b"IEND", b"")


class Choice(unittest.TestCase):
    def test_only_apps_that_import_a_package_get_it(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "App.swift"
            path.write_text("import SwiftUI\nimport UIKit\n")
            self.assertNotIn("VPhoneRemoteImages", Support([path]).modules)
            for name in ("SDWebImageSwiftUI",):
                path.write_text(f"import SwiftUI\nimport {name}\n")
                built = [module for module, _ in Support([path]).built()]
                self.assertLess(built.index("VPhoneRemoteImages"), built.index(name))
                self.assertLess(built.index("UIKit"), built.index("VPhoneRemoteImages"))


class ImagePackages(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory(prefix="vphone-image-packages-")
        cls.addClassCleanup(temp.cleanup)
        cls.base = Path(temp.name)
        cls.env = {**os.environ, "VPHONE_DATA_DIR": str(cls.base / "data")}

    def exercise(self, source, steps, answers):
        work = Path(tempfile.mkdtemp(dir=self.base))
        (work / "Main.swift").write_text("import SwiftUI\n" + source)
        (work / "wide.png").write_bytes(png(80, 40))
        (work / "answers.json").write_text(json.dumps({f"GET https://a.example/{name}": answer for name, answer in answers.items()}))
        (work / "check.json").write_text(json.dumps({"check": steps}))
        result = subprocess.run(
            [ROOT / "vphone", "swift", "Main.swift", "--view", "Root", "--checks", "check.json", "--responses", "answers.json", "--output", "out"],
            cwd=work, env=self.env, capture_output=True, text=True, timeout=240,
        )
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        trace = json.loads((work / "out/swift-host/0001/trace.json").read_text())
        return {frame["step"]: frame["tree"] for frame in trace["frames"]}

    def places(self, tree):
        return {item.get("label") or item.get("title"): item["rect"] for item in layout.positions(tree)}

    def test_a_new_address_shows_its_own_picture(self):
        self.exercise("""
            import SDWebImageSwiftUI
            struct Root: View {
                @State private var name = "first"
                var body: some View {
                    WebImage(url: URL(string: "https://a.example/\\(name)")).placeholder { Text("Waiting") }.accessibilityLabel("Shown")
                    Button("Next") { name = "second" }
                }
            }
        """, [["expect", "Shown"], ["tap", "Next"], ["expect", "Waiting"], ["eventually", "Shown", "2000"], ["absent", "Waiting"]],
            {"first": {"file": "wide.png"}, "second": {"file": "wide.png", "wait": 200}})

    def test_web_image(self):
        trees = self.exercise("""
            import SDWebImageSwiftUI
            func url(_ name: String) -> URL? { URL(string: "https://a.example/\\(name)") }
            struct Root: View {
                @State private var log: [String] = []
                var body: some View {
                    VStack {
                        WebImage(url: url("wide")).onSuccess { image, data, kind in log.append("\\(Int(image.size.width)) \\(data != nil) \\(kind)") }
                            .resizable().scaledToFill().frame(width: 50, height: 50).clipped().cornerRadius(50).accessibilityLabel("Round")
                        WebImage(url: url("slow")).resizable().placeholder { Text("Waiting") }.indicator(.activity).frame(width: 60, height: 30).accessibilityLabel("Slow")
                        WebImage(url: url("late")).onFailure { log.append(($0 as? URLError)?.code == .timedOut ? "late" : "other") }.placeholder { Text("Still here") }
                        Text(log.sorted().joined(separator: ", "))
                    }
                }
            }
        """, [["expect", "Round"], ["expect", "Waiting"], ["expect", "80 true none, late"], ["expect", "Still here"],
              ["eventually", "Slow", "2000"], ["absent", "Waiting"]],
            {"wide": {"file": "wide.png"}, "slow": {"file": "wide.png", "wait": 200}, "late": {"error": "timedOut"}})
        places = self.places(trees[max(trees)])
        self.assertEqual([places["Round"][2:], places["Slow"][2:]], [[100, 50], [60, 30]])


if __name__ == "__main__":
    unittest.main()
