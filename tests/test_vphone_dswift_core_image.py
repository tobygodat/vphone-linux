"""Check Core Image and pixel buffers on Linux. The expected numbers were read from Apple's on macOS."""

import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
with patch.object(sys, "path", [str(ROOT / "swift-host"), *sys.path]):
    from support import Support, needed, rewrite

APP = """import CoreImage.CIFilterBuiltins
import CoreMedia
import SwiftUI
import UIKit

@MainActor let context = CIContext(options: [.workingColorSpace: NSNull()])
/// A gray, two colors and white.
func pixels() -> CVPixelBuffer {
    var buffer: CVPixelBuffer?
    CVPixelBufferCreate(kCFAllocatorDefault, 4, 1, kCVPixelFormatType_32BGRA, [kCVPixelBufferCGImageCompatibilityKey: true], &buffer)
    CVPixelBufferLockBaseAddress(buffer!, [])
    defer { CVPixelBufferUnlockBaseAddress(buffer!, []) }
    let start = CVPixelBufferGetBaseAddress(buffer!)!.assumingMemoryBound(to: UInt8.self)
    for (index, value) in ([60, 60, 60, 255, 30, 40, 200, 255, 210, 60, 20, 255, 255, 255, 255, 255] as [UInt8]).enumerated() { start[index] = value }
    return buffer!
}
@MainActor func say(_ name: String, _ image: CIImage?) {
    guard let image else { return print("VALUE \\(name) nil") }
    var bytes = [UInt8](repeating: 0, count: 16)
    context.render(image, toBitmap: &bytes, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 4, height: 1), format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
    print("VALUE \\(name) \\(bytes.enumerated().filter { $0.offset % 4 != 3 }.map(\\.element))")
}
@MainActor func compare() {
    let chart = CIImage(cvPixelBuffer: pixels())
    for (name, values) in [
        ("CIColorControls", ["inputSaturation": 1.4, "inputBrightness": 0.1, "inputContrast": 1.2]), ("CIExposureAdjust", [kCIInputEVKey: -0.7]), ("CIHueAdjust", ["inputAngle": 2.2]),
        ("CIColorInvert", [:]), ("CISepiaTone", ["inputIntensity": 0.7]), ("CIFalseColor", [:]),
        ("CITemperatureAndTint", ["inputNeutral": CIVector(x: 6500, y: 0), "inputTargetNeutral": CIVector(x: 4000, y: 0)]), ("CIVibrance", ["inputAmount": 1.0]),
    ] as [(String, [String: Any])] { say(name, chart.applyingFilter(name, parameters: values)) }
    let blend = CIFilter.blendWithMask(), mask = CIFilter.linearGradient()
    (mask.point0, mask.point1, mask.color0, mask.color1) = (.zero, CGPoint(x: 4, y: 0), .black, .white)
    say("gradient", mask.outputImage)
    say("empty", blend.outputImage)
    (blend.inputImage, blend.backgroundImage, blend.maskImage) = (chart, CIImage(color: .blue), mask.outputImage)
    say("masked", blend.outputImage)
    print("VALUE unknown \\(CIFilter(name: "CINope") == nil) \\(CIFilter.gaussianBlur().radius)")

    let small = CIFilter.lanczosScaleTransform()
    (small.inputImage, small.scale) = (CIImage(color: .red).cropped(to: CGRect(x: 3, y: 5, width: 11, height: 7)), 0.5)
    let size = small.outputImage!.extent, times = [CMTime(value: 3, timescale: 2), CMTime(value: 1, timescale: 1)]
    print("VALUE scaled \\([size.minX, size.minY, size.width, size.height]) \\(CMTimeMultiply(CMTimeMaximum(times[0], times[1]), multiplier: 2).seconds)")
    let code = CIQRCodeDescriptor(payload: Data([1]), symbolVersion: 2, maskPattern: 3, errorCorrectionLevel: .levelM) as CIBarcodeDescriptor?
    print("VALUE code \\((code as? CIQRCodeDescriptor)?.symbolVersion ?? 0)")

    var format: CMVideoFormatDescription?, sample: CMSampleBuffer?, timing = CMSampleTimingInfo()
    _ = CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pixels(), formatDescriptionOut: &format)
    _ = CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pixels(), formatDescription: format!, sampleTiming: &timing, sampleBufferOut: &sample)
    print("VALUE sample \\(CMSampleBufferGetImageBuffer(sample!).map(CVPixelBufferGetWidth) ?? 0) \\(format!.dimensions.width)")
}

struct Root: View {
    @State private var said = ""
    let picture = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40)).image { UIColor.red.setFill(); $0.fill(CGRect(x: 0, y: 0, width: 40, height: 40)) }
    func code(_ scale: CGFloat) -> UIImage {
        let filter = CIFilter.qrCodeGenerator()
        filter.setValue(Data("hello".utf8), forKey: "inputMessage")
        let image = filter.outputImage!.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        return UIImage(cgImage: context.createCGImage(image, from: image.extent)!)
    }
    var body: some View { VStack {
        Button("Compare") { compare(); said = "\\(code(1).size.width) \\(code(10).size.width) \\(code(10).pngData()!.prefix(4).map { $0 })" }
        Text(said)
        Image(uiImage: code(1)).resizable().frame(width: 100, height: 100)
        Image(uiImage: UIImage(ciImage: CIImage(image: picture)!.clampedToExtent().applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 4]).cropped(to: CGRect(x: 0, y: 0, width: 40, height: 40))))
    } }
}
"""
APPLE = {
    "CIColorControls": [66, 66, 66, 244, 0, 0, 0, 54, 255, 255, 255, 255], "CIExposureAdjust": [46, 46, 46, 161, 30, 22, 14, 46, 169, 206, 206, 206],
    "CIHueAdjust": [60, 60, 60, 0, 143, 0, 200, 0, 0, 255, 255, 255], "CIColorInvert": [250, 250, 250, 174, 253, 254, 254, 250, 161, 0, 0, 0],
    "CISepiaTone": [78, 55, 33, 154, 83, 38, 89, 69, 123, 255, 254, 249], "CIFalseColor": [95, 53, 46, 124, 93, 82, 107, 71, 62, 255, 229, 204],
    "CITemperatureAndTint": [70, 58, 42, 212, 28, 0, 55, 67, 162, 255, 249, 190],
    # The host leaves this one alone.
    "CIVibrance": [60, 60, 60, 200, 40, 30, 20, 60, 210, 255, 255, 255],
}


class Choice(unittest.TestCase):
    def test_only_apps_that_use_it_get_it(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "App.swift"
            for line, modules in (("// CoreImage", set()), ("import CoreVideo", {"CoreVideo"}), ("import CoreImage", {"CoreImage", "CoreVideo"}),
                                  ("let image: CIImage? = nil", {"CoreImage", "CoreVideo"}), ("import CoreMedia", {"CoreVideo"})):
                path.write_text(f"import SwiftUI\n{line}\n")
                self.assertEqual(set(Support([path]).modules) & {"CoreImage", "CoreVideo"}, modules, line)

    def test_an_import_of_the_typed_filters_is_the_whole_module(self):
        text = rewrite("import CoreImage.CIFilterBuiltins\n")
        self.assertEqual((text.rstrip(), len(text)), ("import CoreImage", len("import CoreImage.CIFilterBuiltins\n")))
        self.assertIn("CoreImage", needed(text))


@unittest.skipUnless(shutil.which("swiftc") and sys.platform == "linux", "Swift on Linux")
class Apps(unittest.TestCase):
    def test_filters_give_apples_colors_and_a_code_is_drawn(self):
        with tempfile.TemporaryDirectory() as temp:
            work = Path(temp)
            (work / "Root.swift").write_text(APP)
            steps = [["tap", "Compare"], ["expect", "23.0 230.0 [137, 80, 78, 71]"]]
            (work / "check.json").write_text(json.dumps({"check": steps}))
            result = subprocess.run([ROOT / "vphone", "swift", "Root.swift", "--view", "Root", "--checks", "check.json", "--output", "out"],
                                    cwd=work, env=dict(os.environ, XDG_CACHE_HOME=str(work / "cache")), capture_output=True, text=True, timeout=600)
            output = result.stdout + result.stderr
            self.assertEqual(result.returncode, 0, output)
            lines = [line[6:].split(" ", 1) for line in next((work / "out").rglob("app.log")).read_text().splitlines() if line.startswith("VALUE ")]
            drawings = [path.read_text() for path in (work / "out/swift-host/assets").glob("*.svg")]
        said = dict(lines)
        for name, wanted in APPLE.items():
            for ours, theirs in zip(json.loads(said[name]), wanted, strict=True):
                self.assertLessEqual(abs(ours - theirs), 3, f"{name}: {said[name]} instead of {wanted}")
        self.assertEqual(json.loads(said["gradient"])[::3], [99, 165, 207, 240])
        self.assertEqual((said["empty"], said["unknown"], said["sample"]), ("nil", "true 10.0", "4 4"))
        self.assertEqual((said["scaled"], said["code"]), ("[1.0, 2.0, 6.0, 4.0] 3.0", "2"))
        self.assertEqual(json.loads(said["masked"])[-3:], [240, 240, 255])
        self.assertIn("Not real: CIFilter CIVibrance: the picture stays as it is", output)
        self.assertTrue(any("image-rendering:pixelated" in drawing for drawing in drawings))
        self.assertTrue(any(re.search(r'color-interpolation-filters="linearRGB"><feGaussianBlur stdDeviation="4"', drawing) for drawing in drawings))


if __name__ == "__main__":
    unittest.main()
