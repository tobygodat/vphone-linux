"""Check the results of Accelerate's functions on Linux."""

import cmath
import json
import math
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
with patch.object(sys, "path", [str(ROOT / "swift-host"), *sys.path]):
    from support import needed

APP = """import Accelerate
import SwiftUI

struct Root: View {
    func text(_ values: some Sequence<Float>) -> String { values.map { String(format: "%.3f", Double($0)) }.joined(separator: " ") }
    func say(_ name: String, _ values: [Float]) { print("result", name, text(values)) }

    func spectrum(_ values: [Float], back: Bool = false) -> [Float] {
        let log2n = vDSP_Length(3), half = values.count / 2
        var real = [Float](repeating: 0, count: half), imag = real, result = values
        let setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))!
        defer { vDSP_destroy_fftsetup(setup) }
        real.withUnsafeMutableBufferPointer { r in imag.withUnsafeMutableBufferPointer { i in
            var split = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
            values.withUnsafeBytes { vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, vDSP_Length(half)) }
            vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
            guard back else { return }
            vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_INVERSE))
            result.withUnsafeMutableBytes { vDSP_ztoc(&split, 1, $0.bindMemory(to: DSPComplex.self).baseAddress!, 2, vDSP_Length(half)) }
        } }
        return back ? result : real + imag
    }

    func run() {
        let a: [Float] = [1, -2, 3, 4, 0, 5, -6, 7]
        say("fft", spectrum(a))
        say("back", spectrum(a, back: true))

        var one: Float = 0, place: vDSP_Length = 0, half: Float = 0.5, four = [Float](repeating: 0, count: 4)
        vDSP_rmsqv(a, 1, &one, 8); say("rms", [one])
        vDSP_maxvi(a, 2, &one, &place, 4); say("maxvi", [one, Float(place)])
        vDSP_vsmul(a, 2, &half, &four, 1, 4); say("vsmul", four)
        vDSP_vsub([1, 2, 3, 4], 1, [5, 5, 5, 5], 1, &four, 1, 4); say("vsub", four)
        vDSP_vdiv([1, 2, 4, 5], 1, [8, 8, 8, 10], 1, &four, 1, 4); say("vdiv", four)
        vDSP_desamp(a, 2, [0.5, 0.5], &four, 3, 2); say("desamp", Array(four.prefix(3)))
        let filter: [Float] = [1, 2, 3]
        filter.withUnsafeBufferPointer { vDSP_conv(a, 1, $0.baseAddress! + 2, -1, &four, 1, 4, 3) }; say("conv", four)
        var six = [Float](repeating: 0, count: 6)
        vDSP_mtrans([1, 2, 3, 4, 5, 6], 1, &six, 1, 3, 2); say("mtrans", six)
        vDSP_hann_window(&four, 4, Int32(vDSP_HANN_NORM)); say("hann", four)
        vDSP_vqint([0, 1, 4, 9, 16], [1.5, 2.5], 1, &four, 1, 2, 5); say("vqint", Array(four.prefix(2)))

        say("window", vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: 4, isHalfWindow: false))
        say("sums", vDSP.slidingWindowSum(a, usingWindowLength: 3))
        say("between", vDSP.linearInterpolate([0, 10] as [Float], [10, 20] as [Float], using: 0.25))
        say("vForce", vForce.exp([0, 1] as [Float]) + vForce.pow(bases: [2] as [Float], exponents: [3] as [Float]))
        var count: Int32 = 2, power = [Float](repeating: 0, count: 2)
        vvpowf(&power, [3, 2], [2, 5], &count); say("vvpow", power)
        vvnintf(&power, [2.5, 3.5], &count); say("vvnint", power)

        var product = [Float](repeating: 9, count: 4)
        cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasNoTrans, 2, 2, 3, 1, [1, 2, 3, 4, 5, 6], 3, [1, 0, 0, 1, 1, 1], 2, 0, &product, 2); say("gemm", product)
        var turned = [Float](repeating: 0, count: 3)
        cblas_sgemv(CblasRowMajor, CblasTrans, 2, 3, 1, [1, 2, 3, 4, 5, 6], 3, [1, 1], 1, 0, &turned, 1); say("gemv", turned)

        var matrix: [Double] = [0, 2, 1, 1, 1, 0, 3, 0, 1], size: Int32 = 3, info: Int32 = 9, swaps = [Int32](repeating: 0, count: 3), room: Int32 = 9
        var work = [Double](repeating: 0, count: 9)
        var (rows, columns) = (size, size), high = size
        dgetrf_(&rows, &columns, &matrix, &high, &swaps, &info)
        dgetri_(&size, &matrix, &high, &swaps, &work, &room, &info)
        say("inverse", matrix.map { Float($0) } + [Float(info)])
    }

    var body: some View { Button("Run", action: run) }
}
"""


def spectrum(values):
    """Twice the transform, with the last frequency in the first imaginary part."""
    count = len(values)
    found = [2 * sum(v * cmath.exp(-2j * math.pi * k * n / count) for n, v in enumerate(values)) for k in range(count // 2 + 1)]
    return [z.real for z in found[:-1]] + [found[-1].real] + [z.imag for z in found[1:-1]]


A = [1, -2, 3, 4, 0, 5, -6, 7]
W = math.sqrt(2 / 3)
EXPECTED = {
    "fft": spectrum(A), "back": [16 * value for value in A], "rms": [math.sqrt(sum(v * v for v in A) / 8)], "maxvi": [3, 2],
    "vsmul": [0.5, 1.5, 0, -3], "vsub": [4, 3, 2, 1], "vdiv": [8, 4, 2, 2], "desamp": [-0.5, 3.5, 2.5],
    "conv": [3 - 4 + 3, -6 + 6 + 4, 9 + 8 + 0, 12 + 0 + 5], "mtrans": [1, 4, 2, 5, 3, 6], "hann": [0, W, 2 * W, W], "vqint": [2.25, 6.25],
    "window": [0, 0.5, 1, 0.5], "sums": [2, 5, 7, 9, -1, 6], "between": [2.5, 12.5], "vForce": [1, math.e, 8], "vvpow": [8, 25], "vvnint": [2, 4],
    "gemm": [4, 5, 10, 11], "gemv": [5, 7, 9],
    # The matrix by columns is 0 2 1, 1 1 0, 3 0 1.
    "inverse": [-0.2, 0.4, 0.2, 0.2, 0.6, -0.2, 0.6, -1.2, 0.4, 0],
}


class Choice(unittest.TestCase):
    def test_only_apps_that_import_it_get_it(self):
        self.assertIn("Accelerate", needed("import Accelerate"))
        self.assertNotIn("Accelerate", needed("// Accelerate"))


@unittest.skipUnless(shutil.which("swiftc") and sys.platform == "linux", "Swift on Linux")
class Results(unittest.TestCase):
    def test_known_answers(self):
        with tempfile.TemporaryDirectory() as temp:
            temp = Path(temp)
            (temp / "Root.swift").write_text(APP)
            (temp / "checks.json").write_text(json.dumps({"run": [["tap", "Run"], ["expect", "Run"]]}))
            result = subprocess.run([ROOT / "vphone", "swift", temp / "Root.swift", "--view", "Root", "--checks", temp / "checks.json",
                                     "--output", temp / "out"], capture_output=True, text=True, timeout=900)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            lines = (temp / "out/swift-host/0001/app.log").read_text().splitlines()
        found = {line.split()[1]: [float(part) for part in line.split()[2:]] for line in lines if line.startswith("result ")}
        self.assertEqual(found.keys(), EXPECTED.keys())
        for name, values in EXPECTED.items():
            self.assertEqual(len(found[name]), len(values), name)
            for got, wanted in zip(found[name], values):
                self.assertAlmostEqual(got, wanted, delta=0.002, msg=f"{name}: {found[name]}")


if __name__ == "__main__":
    unittest.main()
