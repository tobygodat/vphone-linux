"""`AsyncImage` with the answers of `--responses`."""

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


def png(width, height):
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    rows = zlib.compress((b"\0" + b"\x20\x80\xe0" * width) * height)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)) + chunk(b"IDAT", rows) + chunk(b"IEND", b"")


class AsyncImages(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory(prefix="vphone-async-")
        cls.addClassCleanup(temp.cleanup)
        cls.base = Path(temp.name)
        cls.env = {**os.environ, "VPHONE_DATA_DIR": str(cls.base / "data")}

    def exercise(self, source, steps, answers):
        work = Path(tempfile.mkdtemp(dir=self.base))
        (work / "Main.swift").write_text("import SwiftUI\n" + source)
        (work / "wide.png").write_bytes(png(80, 40))
        (work / "tall.png").write_bytes(png(40, 80))
        (work / "answers.json").write_text(json.dumps({f"GET https://a.example/{name}": answer for name, answer in answers.items()}))
        (work / "check.json").write_text(json.dumps({"check": steps}))
        result = subprocess.run(
            [ROOT / "vphone", "swift", "Main.swift", "--view", "Root", "--checks", "check.json", "--responses", "answers.json", "--output", "out"],
            cwd=work, env=self.env, capture_output=True, text=True, timeout=180,
        )
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        trace = json.loads((work / "out/swift-host/0001/trace.json").read_text())
        return {frame["step"]: frame["tree"] for frame in trace["frames"]}

    def places(self, tree):
        return {item.get("label") or item.get("title"): item["rect"] for item in layout.positions(tree)}

    def test_a_picture_loads_and_a_new_address_starts_over(self):
        trees = self.exercise("""
            struct Root: View {
                @State private var name = "wide"
                var body: some View {
                    VStack {
                        AsyncImage(url: URL(string: "https://a.example/\\(name)")) { $0.accessibilityLabel("Picture") } placeholder: { Text("Loading") }
                        AsyncImage(url: URL(string: "https://a.example/wide"), scale: 2) { $0.accessibilityLabel("Half") } placeholder: { ProgressView() }
                        Button("Next") { name = "tall" }
                    }
                }
            }
        """, [["expect", "Picture"], ["absent", "Loading"], ["tap", "Next"], ["expect", "Loading"], ["absent", "Picture"],
              ["eventually", "Picture", "2000"], ["absent", "Loading"]],
            {"wide": {"file": "wide.png"}, "tall": {"file": "tall.png", "wait": 100}})
        first, last = self.places(trees[0]), self.places(trees[max(trees)])
        self.assertEqual([first["Picture"][2:], first["Half"][2:], last["Picture"][2:]], [[80, 40], [40, 20], [40, 80]])

    def test_phases(self):
        self.exercise("""
            struct Phase: View {
                let name: String
                let url: URL?
                var body: some View {
                    AsyncImage(url: url, transaction: Transaction(animation: .easeIn)) { phase in
                        switch phase {
                        case .empty: Text("\\(name) empty")
                        case .success(let image): image.resizable().frame(width: 20, height: 20).accessibilityLabel("\\(name) shown")
                        case .failure(let error): Text("\\(name) \\((error as? URLError)?.code == .timedOut ? "late" : "failed") \\(phase.image == nil)")
                        @unknown default: EmptyView()
                        }
                    }
                }
            }
            struct Root: View {
                var body: some View {
                    VStack {
                        Phase(name: "None", url: nil)
                        Phase(name: "Good", url: URL(string: "https://a.example/wide"))
                        Phase(name: "Slow", url: URL(string: "https://a.example/slow"))
                        Phase(name: "Words", url: URL(string: "https://a.example/words"))
                    }
                }
            }
        """, [["expect", "None empty"], ["expect", "Good shown"], ["expect", "Slow late true"], ["expect", "Words failed true"]],
            {"wide": {"file": "wide.png"}, "slow": {"error": "timedOut"}, "words": {"text": "no picture"}})

    def test_an_app_can_pass_its_own_closures(self):
        self.exercise("""
            struct Cached<Content: View>: View {
                let url: URL?
                @ViewBuilder let content: (AsyncImagePhase) -> Content
                var body: some View { AsyncImage(url: url, scale: 1, transaction: Transaction(), content: show) }
                private func show(phase: AsyncImagePhase) -> some View { content(phase) }
            }
            struct Pair<Picture: View, Waiting: View>: View {
                let url: URL?
                let picture: (Image) -> Picture
                let waiting: () -> Waiting
                var body: some View { AsyncImage(url: url, content: picture, placeholder: waiting) }
            }
            struct Root: View {
                let url = URL(string: "https://a.example/wide")
                var body: some View {
                    VStack {
                        Cached(url: url) { phase in
                            if let image = phase.image { image.accessibilityLabel("Cached") } else { Text("Loading") }
                        }
                        Pair(url: url, picture: { $0.accessibilityLabel("Pair") }, waiting: { Text("Waiting") })
                    }
                }
            }
        """, [["expect", "Cached"], ["expect", "Pair"], ["absent", "Loading"], ["absent", "Waiting"]], {"wide": {"file": "wide.png"}})


if __name__ == "__main__":
    unittest.main()
