"""Check what apps draw with Core Graphics and UIKit, as pixels in a browser."""

import json
import os
import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CHROMIUM = shutil.which("chromium")
SOURCE = r"""import SwiftUI
import UIKit

let size = CGSize(width: 100, height: 100)
let whole = CGRect(origin: .zero, size: size)
func drawn(opaque: Bool = false, _ actions: (CGContext) -> Void) -> UIImage {
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = opaque
    return UIGraphicsImageRenderer(size: size, format: format).image { actions($0.cgContext) }
}
func bitmap(_ actions: (CGContext) -> Void) -> UIImage {
    let context = CGContext(data: nil, width: 100, height: 100, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    actions(context)
    return UIImage(cgImage: context.makeImage()!)
}
/// Red at the top left, and nothing elsewhere.
@MainActor let corner = drawn { context in
    UIColor(red: 1, green: 0, blue: 0, alpha: 1).setFill()
    context.fill(CGRect(x: 0, y: 0, width: 50, height: 50))
}
@MainActor func pictures() -> [(String, UIImage)] {
    let blue = UIColor(red: 0, green: 0, blue: 1, alpha: 1), green = UIColor(red: 0, green: 1, blue: 0, alpha: 1)
    return [
        ("corner", corner),
        ("opaque", drawn(opaque: true) { _ in }),
        ("bitmap", bitmap { $0.setFillColor(blue.cgColor); $0.fill(CGRect(x: 0, y: 0, width: 50, height: 50)) }),
        ("bitmap image", bitmap { $0.draw(corner.cgImage!, in: CGRect(x: 0, y: 0, width: 50, height: 50)) }),
        ("upright", drawn { _ in corner.draw(in: CGRect(x: 50, y: 50, width: 50, height: 50)) }),
        ("turned", drawn { context in
            context.translateBy(x: 100, y: 0)
            context.rotate(by: .pi / 2)
            corner.draw(in: whole)
        }),
        ("tint", drawn { context in
            corner.draw(in: whole)
            context.setBlendMode(.sourceIn)
            context.setFillColor(green.cgColor)
            context.fill(whole)
        }),
        ("mask", drawn { context in
            context.saveGState()
            context.clip(to: CGRect(x: 0, y: 0, width: 100, height: 25))
            context.setFillColor(blue.cgColor)
            context.fill(whole)
            context.restoreGState()
            context.setFillColor(green.cgColor)
            context.fill(CGRect(x: 0, y: 75, width: 100, height: 25))
        }),
        ("clear", drawn { context in
            context.setFillColor(blue.cgColor)
            context.fill(whole)
            context.clear(CGRect(x: 0, y: 0, width: 50, height: 100))
        }),
        ("bezier", drawn { _ in
            blue.setFill()
            green.setStroke()
            let path = UIBezierPath(roundedRect: whole.insetBy(dx: 10, dy: 10), cornerRadius: 40)
            path.lineWidth = 10
            path.fill()
            path.stroke()
        }),
        ("holes", drawn { context in
            context.setFillColor(blue.cgColor)
            context.addRect(whole)
            context.addRect(CGRect(x: 20, y: 20, width: 60, height: 60))
            context.fillPath(using: .evenOdd)
        }),
        ("gradient", drawn { context in
            let colors = [UIColor.black.cgColor, UIColor.white.cgColor] as CFArray
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
            context.drawLinearGradient(gradient, start: CGPoint(x: 30, y: 0), end: CGPoint(x: 70, y: 0), options: [.drawsAfterEndLocation])
        }),
        ("shadow", drawn { context in
            context.setShadow(offset: CGSize(width: 0, height: 50), blur: 0, color: blue.cgColor)
            context.setFillColor(green.cgColor)
            context.fill(CGRect(x: 0, y: 0, width: 100, height: 25))
        }),
        ("old calls", {
            UIGraphicsBeginImageContextWithOptions(size, false, 1)
            defer { UIGraphicsEndImageContext() }
            corner.draw(in: whole)
            return UIImage(data: UIGraphicsGetImageFromCurrentImageContext()!.pngData()!)!
        }()),
    ]
}
struct Root: View {
    private let thumbnails = [CGSize(width: 100, height: 100), CGSize(width: 200, height: 100)].map { full in
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let picture = UIGraphicsImageRenderer(size: full, format: format).image { _ in }
        return [CGSize(width: 40, height: 20), CGSize(width: 20, height: 40), CGSize(width: 300, height: 300)].map {
            let made = picture.preparingThumbnail(of: $0)!.cgImage!
            return "\(made.width)x\(made.height)"
        }.joined(separator: " ")
    }
    var body: some View {
        VStack(spacing: 0) {
            ForEach(pictures(), id: \.0) { Image(uiImage: $0.1).resizable().frame(width: 20, height: 20).accessibilityLabel($0.0) }
            Text("sizes \(corner.size.width) \(corner.cgImage!.width) \(UIGraphicsImageRenderer(size: size).image { _ in }.cgImage!.width)")
            Text("square \(thumbnails[0]) \(corner.preparingThumbnail(of: .zero) == nil)")
            Text("wide \(thumbnails[1])")
            Text("context \(UIGraphicsGetCurrentContext() == nil)")
        }
    }
}
"""
# The colors at (25, 40), (75, 40), (25, 60) and (75, 60). A dash is transparent.
EXPECTED = {
    "corner": "ff0000 - - -",
    "opaque": "000000 000000 000000 000000",
    "bitmap": "- - 0000ff -",
    "bitmap image": "- - - -",
    "upright": "- - - -",
    "turned": "- ff0000 - -",
    "tint": "00ff00 - - -",
    "mask": "- - - -",
    "clear": "- 0000ff - 0000ff",
    "bezier": "0000ff 0000ff 0000ff 0000ff",
    "holes": "- - - -",
    "gradient": "- ffffff - ffffff",
    "shadow": "- - 0000ff 0000ff",
    "old calls": "ff0000 - - -",
}
# More points, as (x, y): color.
MORE = {
    "bitmap image": {(12, 62): "ff0000", (12, 88): "-", (38, 62): "-"},
    "upright": {(62, 62): "ff0000", (88, 62): "-"},
    "mask": {(50, 12): "0000ff", (50, 50): "-", (50, 88): "00ff00"},
    "bezier": {(50, 50): "0000ff", (50, 10): "00ff00", (12, 12): "-"},
    "holes": {(10, 50): "0000ff", (50, 50): "-"},
    "gradient": {(50, 50): "808080", (10, 50): "-"},
    "shadow": {(50, 12): "00ff00", (50, 62): "0000ff", (50, 40): "-"},
}
READ = """<body><script>
const images = %s;
Promise.all(images.map(source => new Promise((done, failed) => {
    const image = new Image();
    image.onload = () => {
        const canvas = document.createElement("canvas");
        [canvas.width, canvas.height] = [100, 100];
        const context = canvas.getContext("2d");
        context.drawImage(image, 0, 0);
        done(Array.from(context.getImageData(0, 0, 100, 100).data).map(v => v.toString(16).padStart(2, "0")).join(""));
    };
    image.onerror = failed;
    image.src = URL.createObjectURL(new Blob([source], {type: "image/svg+xml"}));
}))).then(all => document.body.innerHTML = "<pre>" + all.join(" ") + "</pre>");
</script>"""


@unittest.skipUnless(shutil.which("swiftc") and CHROMIUM, "needs Swift and chromium on PATH")
class Contexts(unittest.TestCase):
    def test_drawings_have_the_right_pixels(self):
        with tempfile.TemporaryDirectory() as temp:
            work = Path(temp)
            (work / "Root.swift").write_text(SOURCE)
            (work / "check.json").write_text(json.dumps({"a": [["expect", "sizes 100.000000 100 300"], ["expect", "square 40x40 40x40 300x300 true"], ["expect", "wide 40x20 40x20 300x150"], ["expect", "context true"]]}))
            result = subprocess.run(
                [ROOT / "vphone", "swift", "Root.swift", "--view", "Root", "--checks", "check.json", "--output", "out"],
                cwd=work, env=dict(os.environ, XDG_CACHE_HOME=str(work / "cache")), capture_output=True, text=True, timeout=300)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertIn("Not real: UIImage.pngData(): the bytes are a drawing that only this host can read, not a PNG file", result.stdout + result.stderr)
            trace = (work / "out/swift-host/0001/trace.json").read_text()
            files = re.findall(r'"file":\s*"([0-9a-f]{24}\.svg)"', trace)[:len(EXPECTED)]
            self.assertEqual(len(files), len(EXPECTED))
            page = work / "page.html"
            page.write_text(READ % json.dumps([(work / "out/swift-host/assets" / file).read_text() for file in files]).replace("</", "<\\/"))
            dom = subprocess.run([CHROMIUM, "--headless", "--no-sandbox", "--force-color-profile=srgb", "--virtual-time-budget=20000", "--dump-dom", page.as_uri()],
                                 capture_output=True, text=True, timeout=120).stdout
        pixels = re.search(r"<pre>([0-9a-f ]+)</pre>", dom)
        self.assertTrue(pixels, dom[-500:])
        for (name, corners), text in zip(EXPECTED.items(), pixels[1].split(), strict=True):
            data = bytes.fromhex(text)
            points = dict(zip([(25, 40), (75, 40), (25, 60), (75, 60)], corners.split(), strict=True)) | MORE.get(name, {})
            for (x, y), color in points.items():
                found = data[(y * 100 + x) * 4:][:4]
                with self.subTest(picture=name, x=x, y=y):
                    if color == "-":
                        self.assertLess(found[3], 8, found.hex())
                    else:
                        self.assertGreater(found[3], 247, found.hex())
                        self.assertTrue(all(abs(a - b) < 6 for a, b in zip(found, bytes.fromhex(color))), found.hex())


if __name__ == "__main__":
    unittest.main()
