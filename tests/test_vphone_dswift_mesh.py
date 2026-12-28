"""Mesh gradients against the MeshPixels recordings of Apple's simulator, at 25 places of each."""

import base64
import json
import os
import re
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
from render import render

SPOTS = [5, 45, 90, 135, 175]
SOURCE = """import SwiftUI
struct Root: View {
    private let even: [SIMD2<Float>] = [[0, 0], [0.5, 0], [1, 0], [0, 0.5], [0.5, 0.5], [1, 0.5], [0, 1], [0.5, 1], [1, 1]]
    private let bent: [SIMD2<Float>] = [[0, 0], [0.3, 0], [1, 0], [0, 0.6], [0.8, 0.3], [1, 0.4], [0, 1], [0.6, 1], [1, 1]]
    private let colors: [Color] = [.red, .yellow, .green, .blue, .white, .orange, .black, .purple, .cyan]
    private let square: [SIMD2<Float>] = [[0, 0], [1, 0], [0, 1], [1, 1]]
    var body: some View {
        VStack(spacing: 10) {
            Text("Meshes").frame(height: 20)
            HStack(spacing: 10) {
                MeshGradient(width: 2, height: 2, points: square, colors: [.red, .blue, .green, .white]).frame(width: 180, height: 180)
                MeshGradient(width: 2, height: 2, points: square, colors: [.red, .blue, .green, .white], smoothsColors: false).frame(width: 180, height: 180)
            }
            HStack(spacing: 10) {
                MeshGradient(width: 3, height: 3, points: even, colors: colors).frame(width: 180, height: 180)
                MeshGradient(width: 3, height: 3, points: even, colors: colors, smoothsColors: false).frame(width: 180, height: 180)
            }
            HStack(spacing: 10) {
                MeshGradient(width: 3, height: 3, points: bent, colors: colors).frame(width: 180, height: 180)
                Rectangle().fill(MeshGradient(
                    width: 3, height: 3, points: [[0.2, 0.2], [0.5, 0], [1, 0], [0, 0.5], [0.5, 0.5], [1, 0.5], [0, 1], [0.5, 1], [0.8, 0.8]],
                    colors: colors, background: .gray)).frame(width: 180, height: 180)
            }
        }
    }
}
"""


def pixels(data):
    """The rows of a PNG that mesh.py wrote."""
    wide, high = struct.unpack(">II", data[16:24])
    at, body = 33, b""
    while data[at + 4:at + 8] == b"IDAT":
        size = struct.unpack(">I", data[at:at + 4])[0]
        body, at = body + data[at + 8:at + 8 + size], at + 12 + size
    raw = zlib.decompress(body)
    return [[raw[y * (4 * wide + 1) + 1 + 4 * x:][:4] for x in range(wide)] for y in range(high)]


class Meshes(unittest.TestCase):
    def run_app(self, source, status=0):
        with tempfile.TemporaryDirectory() as temp:
            work = Path(temp)
            (work / "Main.swift").write_text(source)
            (work / "check.json").write_text(json.dumps({"check": [["expect", "Meshes"]]}))
            result = subprocess.run(
                [ROOT / "vphone", "swift", "Main.swift", "--view", "Root", "--checks", "check.json", "--output", "out"],
                cwd=work, env={**os.environ, "VPHONE_DATA_DIR": str(work / "data")}, capture_output=True, text=True, timeout=180)
            self.assertEqual(result.returncode, status, result.stdout + result.stderr)
            if status:
                return result.stdout + result.stderr
            return json.loads((work / "out/swift-host/0001/trace.json").read_text())["frames"][-1]["tree"]

    def test_colors_match_apple(self):
        tree = self.run_app(SOURCE)
        list(layout.checked(tree))
        images = [pixels(base64.b64decode(data)) for data in re.findall(r"data:image/png;base64,([^\"]+)", render(tree, phone=True))]
        apple = json.loads((ROOT / "tests/fixtures/drawing/mesh.json").read_text())
        self.assertEqual(len(images), len(apple))
        for (name, colors), rows in zip(apple.items(), images):
            for index, color in enumerate(colors):
                x, y = SPOTS[index % 5], SPOTS[index // 5]
                ours = rows[int(y * len(rows) / 180)][int(x * len(rows[0]) / 180)]
                with self.subTest(mesh=name, x=x, y=y):
                    worst = max(abs(a - b) for a, b in zip(ours, bytes.fromhex(color[1:])))
                    self.assertLessEqual(worst, 3 if name.startswith("plain") else 13, (ours.hex(), color))
                    self.assertEqual(ours[3], 255)

    def test_a_grid_without_enough_points_is_refused(self):
        source = 'import SwiftUI\nstruct Root: View { var body: some View { VStack { Text("Meshes"); MeshGradient(width: 3, height: 2, points: [[0, 0]], colors: [.red]) } } }'
        self.assertIn("A MeshGradient needs a point and a color for each place", self.run_app(source, 1))


if __name__ == "__main__":
    unittest.main()
