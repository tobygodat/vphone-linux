import Foundation

/// vDSP's Swift functions.
public enum vDSP {
    public enum Radix: Sendable { case radix2 }
    public enum WindowSequence: Sendable { case hanningNormalized, hanningDenormalized, hamming, blackman }

    /// Transforms real numbers, packed two by two.
    public final class FFT<T> {
        private let setup: OpaquePointer, log2n: vDSP_Length
        public init?(log2n: vDSP_Length, radix: Radix, ofType: T.Type) {
            guard T.self == DSPSplitComplex.self || T.self == DSPDoubleSplitComplex.self, let setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else { return nil }
            (self.setup, self.log2n) = (setup, log2n)
        }
        deinit { vDSP_destroy_fftsetup(setup) }
        public func forward(input: T, output: inout T) { run(input, output, FFT_FORWARD) }
        public func inverse(input: T, output: inout T) { run(input, output, FFT_INVERSE) }
        private func run(_ input: T, _ output: T, _ direction: Int) {
            if var input = input as? DSPSplitComplex, var output = output as? DSPSplitComplex { vDSP_fft_zrop(setup, &input, 1, &output, 1, log2n, FFTDirection(direction)) }
            if var input = input as? DSPDoubleSplitComplex, var output = output as? DSPDoubleSplitComplex { vDSP_fft_zropD(setup, &input, 1, &output, 1, log2n, FFTDirection(direction)) }
        }
    }

    private static func write<T>(_ values: [T], _ result: inout some MutableCollection<T>) {
        precondition(result.count == values.count, "The result must have as many elements as the input.")
        for (index, value) in zip(result.indices, values) { result[index] = value }
    }
    private static func join<T>(_ a: some Collection<T>, _ b: some Collection<T>, _ change: (T, T) -> T) -> [T] {
        precondition(a.count == b.count, "Both vectors must have as many elements.")
        return zip(a, b).map(change)
    }

    // MARK: Float

    public static func add(_ a: some Collection<Float>, _ b: some Collection<Float>) -> [Float] { join(a, b, +) }
    public static func add(_ a: some Collection<Float>, _ b: some Collection<Float>, result: inout some MutableCollection<Float>) { write(join(a, b, +), &result) }
    public static func subtract(_ a: some Collection<Float>, _ b: some Collection<Float>) -> [Float] { join(a, b, -) }
    public static func subtract(_ a: some Collection<Float>, _ b: some Collection<Float>, result: inout some MutableCollection<Float>) { write(join(a, b, -), &result) }
    public static func multiply(_ a: some Collection<Float>, _ b: some Collection<Float>) -> [Float] { join(a, b, *) }
    public static func multiply(_ a: some Collection<Float>, _ b: some Collection<Float>, result: inout some MutableCollection<Float>) { write(join(a, b, *), &result) }
    public static func divide(_ a: some Collection<Float>, _ b: some Collection<Float>) -> [Float] { join(a, b, /) }
    public static func divide(_ a: some Collection<Float>, _ b: some Collection<Float>, result: inout some MutableCollection<Float>) { write(join(a, b, /), &result) }
    public static func add(_ scalar: Float, _ vector: some Collection<Float>) -> [Float] { vector.map { $0 + scalar } }
    public static func add(_ scalar: Float, _ vector: some Collection<Float>, result: inout some MutableCollection<Float>) { write(vector.map { $0 + scalar }, &result) }
    public static func multiply(_ scalar: Float, _ vector: some Collection<Float>) -> [Float] { vector.map { $0 * scalar } }
    public static func multiply(_ scalar: Float, _ vector: some Collection<Float>, result: inout some MutableCollection<Float>) { write(vector.map { $0 * scalar }, &result) }
    public static func divide(_ vector: some Collection<Float>, _ scalar: Float) -> [Float] { vector.map { $0 / scalar } }
    public static func divide(_ vector: some Collection<Float>, _ scalar: Float, result: inout some MutableCollection<Float>) { write(vector.map { $0 / scalar }, &result) }
    public static func absolute(_ vector: some Collection<Float>) -> [Float] { vector.map { abs($0) } }
    public static func negative(_ vector: some Collection<Float>) -> [Float] { vector.map { -$0 } }
    public static func square(_ vector: some Collection<Float>) -> [Float] { vector.map { $0 * $0 } }
    public static func clip(_ vector: some Collection<Float>, to bounds: ClosedRange<Float>) -> [Float] { vector.map { min(max($0, bounds.lowerBound), bounds.upperBound) } }
    public static func sum(_ vector: some Collection<Float>) -> Float { vector.reduce(0, +) }
    public static func sumOfSquares(_ vector: some Collection<Float>) -> Float { vector.reduce(0) { $0 + $1 * $1 } }
    public static func sumOfMagnitudes(_ vector: some Collection<Float>) -> Float { vector.reduce(0) { $0 + abs($1) } }
    public static func mean(_ vector: some Collection<Float>) -> Float { sum(vector) / Float(vector.count) }
    public static func meanSquare(_ vector: some Collection<Float>) -> Float { sumOfSquares(vector) / Float(vector.count) }
    public static func meanMagnitude(_ vector: some Collection<Float>) -> Float { sumOfMagnitudes(vector) / Float(vector.count) }
    public static func rootMeanSquare(_ vector: some Collection<Float>) -> Float { meanSquare(vector).squareRoot() }
    public static func maximum(_ vector: some Collection<Float>) -> Float { vector.max() ?? -.infinity }
    public static func minimum(_ vector: some Collection<Float>) -> Float { vector.min() ?? .infinity }
    public static func maximumMagnitude(_ vector: some Collection<Float>) -> Float { vector.reduce(0) { max($0, abs($1)) } }
    public static func dot(_ a: some Collection<Float>, _ b: some Collection<Float>) -> Float { join(a, b, *).reduce(0, +) }
    /// Goes `share` of the way from one vector to the other.
    public static func linearInterpolate(_ a: some Collection<Float>, _ b: some Collection<Float>, using share: Float) -> [Float] { join(a, b) { $0 + share * ($1 - $0) } }
    public static func slidingWindowSum(_ vector: some Collection<Float>, usingWindowLength length: Int) -> [Float] {
        let vector = Array(vector)
        guard length > 0, length <= vector.count else { return [] }
        var sums = [vector[..<length].reduce(0, +)]
        for end in length..<vector.count { sums.append(sums[end - length] + vector[end] - vector[end - length]) }
        return sums
    }
    public static func squareMagnitudes(_ numbers: DSPSplitComplex, result: inout some MutableCollection<Float>) {
        write((0..<result.count).map { numbers.realp[$0] * numbers.realp[$0] + numbers.imagp[$0] * numbers.imagp[$0] }, &result)
    }
    public static func window(ofType: Float.Type, usingSequence sequence: WindowSequence, count: Int, isHalfWindow: Bool) -> [Float] {
        var result = [Float](repeating: 0, count: isHalfWindow ? (count + 1) / 2 : count)
        let half = isHalfWindow ? vDSP_HALF_WINDOW : 0, length = vDSP_Length(count)
        switch sequence {
        case .hanningNormalized: vDSP_hann_window(&result, length, Int32(half | vDSP_HANN_NORM))
        case .hanningDenormalized: vDSP_hann_window(&result, length, Int32(half | vDSP_HANN_DENORM))
        case .hamming: vDSP_hamm_window(&result, length, Int32(half))
        case .blackman: vDSP_blkman_window(&result, length, Int32(half))
        }
        return result
    }

    // MARK: Double

    public static func add(_ a: some Collection<Double>, _ b: some Collection<Double>) -> [Double] { join(a, b, +) }
    public static func add(_ a: some Collection<Double>, _ b: some Collection<Double>, result: inout some MutableCollection<Double>) { write(join(a, b, +), &result) }
    public static func subtract(_ a: some Collection<Double>, _ b: some Collection<Double>) -> [Double] { join(a, b, -) }
    public static func subtract(_ a: some Collection<Double>, _ b: some Collection<Double>, result: inout some MutableCollection<Double>) { write(join(a, b, -), &result) }
    public static func multiply(_ a: some Collection<Double>, _ b: some Collection<Double>) -> [Double] { join(a, b, *) }
    public static func multiply(_ a: some Collection<Double>, _ b: some Collection<Double>, result: inout some MutableCollection<Double>) { write(join(a, b, *), &result) }
    public static func divide(_ a: some Collection<Double>, _ b: some Collection<Double>) -> [Double] { join(a, b, /) }
    public static func divide(_ a: some Collection<Double>, _ b: some Collection<Double>, result: inout some MutableCollection<Double>) { write(join(a, b, /), &result) }
    public static func add(_ scalar: Double, _ vector: some Collection<Double>) -> [Double] { vector.map { $0 + scalar } }
    public static func add(_ scalar: Double, _ vector: some Collection<Double>, result: inout some MutableCollection<Double>) { write(vector.map { $0 + scalar }, &result) }
    public static func multiply(_ scalar: Double, _ vector: some Collection<Double>) -> [Double] { vector.map { $0 * scalar } }
    public static func multiply(_ scalar: Double, _ vector: some Collection<Double>, result: inout some MutableCollection<Double>) { write(vector.map { $0 * scalar }, &result) }
    public static func divide(_ vector: some Collection<Double>, _ scalar: Double) -> [Double] { vector.map { $0 / scalar } }
    public static func divide(_ vector: some Collection<Double>, _ scalar: Double, result: inout some MutableCollection<Double>) { write(vector.map { $0 / scalar }, &result) }
    public static func absolute(_ vector: some Collection<Double>) -> [Double] { vector.map { abs($0) } }
    public static func negative(_ vector: some Collection<Double>) -> [Double] { vector.map { -$0 } }
    public static func square(_ vector: some Collection<Double>) -> [Double] { vector.map { $0 * $0 } }
    public static func clip(_ vector: some Collection<Double>, to bounds: ClosedRange<Double>) -> [Double] { vector.map { min(max($0, bounds.lowerBound), bounds.upperBound) } }
    public static func sum(_ vector: some Collection<Double>) -> Double { vector.reduce(0, +) }
    public static func sumOfSquares(_ vector: some Collection<Double>) -> Double { vector.reduce(0) { $0 + $1 * $1 } }
    public static func sumOfMagnitudes(_ vector: some Collection<Double>) -> Double { vector.reduce(0) { $0 + abs($1) } }
    public static func mean(_ vector: some Collection<Double>) -> Double { sum(vector) / Double(vector.count) }
    public static func meanSquare(_ vector: some Collection<Double>) -> Double { sumOfSquares(vector) / Double(vector.count) }
    public static func meanMagnitude(_ vector: some Collection<Double>) -> Double { sumOfMagnitudes(vector) / Double(vector.count) }
    public static func rootMeanSquare(_ vector: some Collection<Double>) -> Double { meanSquare(vector).squareRoot() }
    public static func maximum(_ vector: some Collection<Double>) -> Double { vector.max() ?? -.infinity }
    public static func minimum(_ vector: some Collection<Double>) -> Double { vector.min() ?? .infinity }
    public static func maximumMagnitude(_ vector: some Collection<Double>) -> Double { vector.reduce(0) { max($0, abs($1)) } }
    public static func dot(_ a: some Collection<Double>, _ b: some Collection<Double>) -> Double { join(a, b, *).reduce(0, +) }
    /// Goes `share` of the way from one vector to the other.
    public static func linearInterpolate(_ a: some Collection<Double>, _ b: some Collection<Double>, using share: Double) -> [Double] { join(a, b) { $0 + share * ($1 - $0) } }
    public static func slidingWindowSum(_ vector: some Collection<Double>, usingWindowLength length: Int) -> [Double] {
        let vector = Array(vector)
        guard length > 0, length <= vector.count else { return [] }
        var sums = [vector[..<length].reduce(0, +)]
        for end in length..<vector.count { sums.append(sums[end - length] + vector[end] - vector[end - length]) }
        return sums
    }
    public static func squareMagnitudes(_ numbers: DSPDoubleSplitComplex, result: inout some MutableCollection<Double>) {
        write((0..<result.count).map { numbers.realp[$0] * numbers.realp[$0] + numbers.imagp[$0] * numbers.imagp[$0] }, &result)
    }
    public static func window(ofType: Double.Type, usingSequence sequence: WindowSequence, count: Int, isHalfWindow: Bool) -> [Double] {
        var result = [Double](repeating: 0, count: isHalfWindow ? (count + 1) / 2 : count)
        let half = isHalfWindow ? vDSP_HALF_WINDOW : 0, length = vDSP_Length(count)
        switch sequence {
        case .hanningNormalized: vDSP_hann_windowD(&result, length, Int32(half | vDSP_HANN_NORM))
        case .hanningDenormalized: vDSP_hann_windowD(&result, length, Int32(half | vDSP_HANN_DENORM))
        case .hamming: vDSP_hamm_windowD(&result, length, Int32(half))
        case .blackman: vDSP_blkman_windowD(&result, length, Int32(half))
        }
        return result
    }

}
