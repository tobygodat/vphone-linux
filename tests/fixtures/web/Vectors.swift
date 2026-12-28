import Accelerate
import enum Accelerate.vDSP
import SwiftUI

@main struct Vectors: App {
    var body: some Scene {
        WindowGroup { Text(check() ? "Vectors match" : "Mismatch") }
    }

    func check() -> Bool {
        let x: [Float] = [99, 2, 4, 6]
        let y: [Float] = [3, 5, 7]
        var output: [Float] = [0, 0, 0, -1]
        vDSP.add(x[1...], y, result: &output[0..<3])
        guard output == [5, 9, 13, -1], vDSP.subtract(x[1...], y) == [-1, -1, -1] else { return false }
        vDSP.subtract(output[0..<3], y, result: &output[0..<3])
        vDSP.multiply(2, output, result: &output)
        guard output == [4, 8, 12, -2], vDSP.add(x[1...], y) == [5, 9, 13] else { return false }
        guard vDSP.sum(vDSP.multiply(y, y)) == 83 else { return false }
        guard vDSP.slidingWindowSum(y, usingWindowLength: 2) == [8, 12] else { return false }
        vDSP_vqint([0, 1, 4, 9], [0.5, 0, 1.5], 2, &output, 2, 2, 4)
        return output == [0.25, 8, 2.25, -2]
    }
}
