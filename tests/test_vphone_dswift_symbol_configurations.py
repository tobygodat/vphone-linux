"""Check UIImage.SymbolConfiguration and withTintColor on Linux."""

import json
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
APP = """import SwiftUI
import UIKit

typealias Look = UIImage.SymbolConfiguration
func star(_ look: Look?) -> Image { Image(uiImage: UIImage(systemName: "star", withConfiguration: look)!) }

struct Stars: UIViewRepresentable {
    func makeUIView(context: Context) -> UIStackView {
        let own = UIImageView(image: UIImage(systemName: "moon", withConfiguration: Look(pointSize: 30)))
        own.preferredSymbolConfiguration = Look(pointSize: 10, weight: .bold).applying(Look(scale: .large))
        let button = UIButton(type: .system)
        button.setImage(UIImage(systemName: "sun.max"), for: .normal)
        button.setPreferredSymbolConfiguration(Look(pointSize: 21, weight: .heavy), forImageIn: .normal)
        return UIStackView(arrangedSubviews: [own, button])
    }
    func updateUIView(_ view: UIStackView, context: Context) {}
}

struct Root: View {
    private var facts: String {
        let look = Look(pointSize: 20, weight: .bold), image = UIImage(systemName: "star", withConfiguration: look)!
        let same = image.withTintColor(.red).withRenderingMode(.alwaysTemplate).symbolConfiguration == look
        return "\\(same) \\(image.isSymbolImage) \\(UIImage().applyingSymbolConfiguration(look) == nil) \\(Look(scale: .small) == Look(scale: .large))"
    }
    var body: some View { VStack {
        Text(facts)
        VStack {
            star(Look(pointSize: 40, weight: .bold))
            star(Look(textStyle: .title1, scale: .small))
            star(Look(paletteColors: [.red, .blue]))
            star(Look(hierarchicalColor: .red))
            star(nil).font(.title)
            Image(uiImage: UIImage(systemName: "star")!.withTintColor(.red, renderingMode: .alwaysOriginal))
        }
        VStack {
            Image(systemName: "star").font(.system(size: 40, weight: .bold))
            Image(systemName: "star").font(.title).imageScale(.small)
            Image(systemName: "star").symbolRenderingMode(.palette).foregroundStyle(Color(UIColor.red), Color(UIColor.blue))
            Image(systemName: "star").symbolRenderingMode(.hierarchical).foregroundStyle(Color(UIColor.red))
            Image(systemName: "star").font(.title)
            Image(systemName: "star").symbolRenderingMode(.monochrome).foregroundStyle(Color(UIColor.red))
        }
        Stars().fixedSize()
    }.foregroundStyle(.green).font(.caption) }
}
"""


def symbols(node, found):
    if isinstance(node, list):
        for part in node:
            symbols(part, found)
    elif isinstance(node, dict):
        if node.get("title") in ("star", "moon", "sun.max") and node.get("isSymbol"):
            found.append(node)
        for part in node.values():
            symbols(part, found)
    return found


@unittest.skipUnless(shutil.which("swiftc") and sys.platform == "linux", "Swift on Linux")
class Apps(unittest.TestCase):
    def test_a_configured_symbol_looks_like_swiftuis(self):
        with tempfile.TemporaryDirectory() as temp:
            temp = Path(temp)
            (temp / "Root.swift").write_text(APP)
            (temp / "checks.json").write_text(json.dumps({"look": [["expect", "true true true false"]]}))
            result = subprocess.run([ROOT / "vphone", "swift", temp / "Root.swift", "--view", "Root", "--checks", temp / "checks.json",
                                     "--output", temp / "out"], capture_output=True, text=True, timeout=900)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            tree = json.loads((temp / "out/swift-host/0001/trace.json").read_text())["frames"][0]["tree"]
        found = symbols(tree, [])
        stars = [node for node in found if node["title"] == "star"]
        self.assertEqual(len(stars), 12)
        for ours, swiftui in zip(stars[:6], stars[6:]):
            with self.subTest(swiftui):
                self.assertEqual({key: ours.get(key) for key in ("font", "symbolMode", "symbolScale", "foreground", "paint")},
                                 {key: swiftui.get(key) for key in ("font", "symbolMode", "symbolScale", "foreground", "paint")})
        moon, sun = (json.dumps(next(node for node in found if node["title"] == name)) for name in ("moon", "sun.max"))
        self.assertIn('"fontSize": 30, "fontWeight": 700', moon)
        self.assertIn('"symbolScale": "large"', moon)
        self.assertIn('"fontSize": 21, "fontWeight": 800', sun)


if __name__ == "__main__":
    unittest.main()
