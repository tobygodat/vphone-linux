import Foundation

// Fourier transforms and the complex numbers they work on.

public struct DSPComplex: Sendable {
    public var real: Float, imag: Float
    public init() { (real, imag) = (0, 0) }
    public init(real: Float, imag: Float) { (self.real, self.imag) = (real, imag) }
}
public struct DSPDoubleComplex: Sendable {
    public var real: Double, imag: Double
    public init() { (real, imag) = (0, 0) }
    public init(real: Double, imag: Double) { (self.real, self.imag) = (real, imag) }
}
public struct DSPSplitComplex {
    public var realp: UnsafeMutablePointer<Float>, imagp: UnsafeMutablePointer<Float>
    public init(realp: UnsafeMutablePointer<Float>, imagp: UnsafeMutablePointer<Float>) { (self.realp, self.imagp) = (realp, imagp) }
}
public struct DSPDoubleSplitComplex {
    public var realp: UnsafeMutablePointer<Double>, imagp: UnsafeMutablePointer<Double>
    public init(realp: UnsafeMutablePointer<Double>, imagp: UnsafeMutablePointer<Double>) { (self.realp, self.imagp) = (realp, imagp) }
}

public typealias FFTSetup = OpaquePointer
public typealias FFTSetupD = OpaquePointer
public typealias FFTDirection = Int32
public typealias FFTRadix = Int32
public var kFFTRadix2: Int { 0 }
public var kFFTDirection_Forward: Int { 1 }
public var kFFTDirection_Inverse: Int { -1 }
public var FFT_FORWARD: Int { 1 }
public var FFT_INVERSE: Int { -1 }

/// The points of a circle, for transforms of up to 2^log2n values.
private final class Circle {
    let log2n: Int, cosines: [Double], sines: [Double]
    init(_ log2n: Int) {
        self.log2n = log2n
        let count = 1 << log2n
        cosines = (0..<count).map { cos(2 * .pi * Double($0) / Double(count)) }
        sines = (0..<count).map { sin(2 * .pi * Double($0) / Double(count)) }
    }
    /// The point at `index` of 2^log2 on the way of a direction.
    @inline(__always) func point(_ index: Int, of log2: Int, _ direction: FFTDirection) -> (Double, Double) {
        let place = index << (log2n - log2)
        return (cosines[place], direction > 0 ? -sines[place] : sines[place])
    }
}
private func circle(_ setup: OpaquePointer) -> Circle { Unmanaged<Circle>.fromOpaque(UnsafeRawPointer(setup)).takeUnretainedValue() }
private func made(_ log2n: vDSP_Length, _ radix: FFTRadix) -> OpaquePointer? {
    guard radix == kFFTRadix2, log2n < 31 else { return nil }
    return OpaquePointer(Unmanaged.passRetained(Circle(Int(log2n))).toOpaque())
}
private func freed(_ setup: OpaquePointer?) { if let setup { Unmanaged<Circle>.fromOpaque(UnsafeRawPointer(setup)).release() } }

public func vDSP_create_fftsetup(_ log2n: vDSP_Length, _ radix: FFTRadix) -> FFTSetup? { made(log2n, radix) }
public func vDSP_create_fftsetupD(_ log2n: vDSP_Length, _ radix: FFTRadix) -> FFTSetupD? { made(log2n, radix) }
public func vDSP_destroy_fftsetup(_ setup: FFTSetup?) { freed(setup) }
public func vDSP_destroy_fftsetupD(_ setup: FFTSetupD?) { freed(setup) }

/// Transforms 2^log2 complex numbers in place, without scaling.
private func transform(_ real: inout [Double], _ imag: inout [Double], _ log2: Int, _ circle: Circle, _ direction: FFTDirection) {
    let count = 1 << log2
    var other = 0
    for i in 1..<max(count, 1) {
        var bit = count >> 1
        while other & bit != 0 { other ^= bit; bit >>= 1 }
        other |= bit
        if i < other { real.swapAt(i, other); imag.swapAt(i, other) }
    }
    for level in 1..<max(log2 + 1, 1) {
        let half = 1 << (level - 1)
        for first in stride(from: 0, to: count, by: 2 * half) {
            for k in 0..<half {
                let (c, s) = circle.point(k, of: level, direction), (i, j) = (first + k, first + k + half)
                let (x, y) = (real[j] * c - imag[j] * s, real[j] * s + imag[j] * c)
                (real[i], imag[i], real[j], imag[j]) = (real[i] + x, imag[i] + y, real[i] - x, imag[i] - y)
            }
        }
    }
}

/// Transforms real numbers, packed two by two. The forward result is twice the mathematical one, as on Apple, and the last
/// frequency stands in the first imaginary part.
private func transformReal(_ real: inout [Double], _ imag: inout [Double], _ log2n: Int, _ circle: Circle, _ direction: FFTDirection) {
    let half = 1 << (log2n - 1), isForward = direction > 0
    if isForward { transform(&real, &imag, log2n - 1, circle, direction) }
    let (first, last) = (real[0], imag[0])
    var (newReal, newImag) = (real, imag)
    // Forward this gives both ends of the spectrum; backward it packs them again.
    (newReal[0], newImag[0]) = isForward ? (2 * (first + last), 2 * (first - last)) : (first + last, first - last)
    for k in 1..<max(half, 1) {
        let (c, s) = circle.point(k, of: log2n, direction)
        let (evenReal, evenImag) = (real[k] + real[half - k], imag[k] - imag[half - k])
        let (oddReal, oddImag) = (real[k] - real[half - k], imag[k] + imag[half - k])
        let (turnedReal, turnedImag) = (oddReal * c - oddImag * s, oddReal * s + oddImag * c)
        (newReal[k], newImag[k]) = isForward ? (evenReal + turnedImag, evenImag - turnedReal) : (evenReal - turnedImag, evenImag + turnedReal)
    }
    (real, imag) = (newReal, newImag)
    if !isForward { transform(&real, &imag, log2n - 1, circle, direction) }
}


// MARK: Float

private func run(_ setup: OpaquePointer, _ a: DSPSplitComplex, _ aStride: Int, _ result: DSPSplitComplex, _ resultStride: Int, _ log2n: vDSP_Length, _ direction: FFTDirection, isReal: Bool) {
    let circle = circle(setup), count = 1 << (Int(log2n) - (isReal ? 1 : 0))
    precondition(Int(log2n) <= circle.log2n && log2n > 0, "The setup is for shorter transforms.")
    var real = (0..<count).map { Double(a.realp[$0 * aStride]) }, imag = (0..<count).map { Double(a.imagp[$0 * aStride]) }
    if isReal { transformReal(&real, &imag, Int(log2n), circle, direction) } else { transform(&real, &imag, Int(log2n), circle, direction) }
    for i in 0..<count { (result.realp[i * resultStride], result.imagp[i * resultStride]) = (Float(real[i]), Float(imag[i])) }
}
public func vDSP_fft_zip(_ setup: OpaquePointer, _ a: UnsafePointer<DSPSplitComplex>, _ stride: vDSP_Stride, _ log2n: vDSP_Length, _ direction: FFTDirection) {
    run(setup, a.pointee, stride, a.pointee, stride, log2n, direction, isReal: false)
}
public func vDSP_fft_zrip(_ setup: OpaquePointer, _ a: UnsafePointer<DSPSplitComplex>, _ stride: vDSP_Stride, _ log2n: vDSP_Length, _ direction: FFTDirection) {
    run(setup, a.pointee, stride, a.pointee, stride, log2n, direction, isReal: true)
}
public func vDSP_fft_zop(_ setup: OpaquePointer, _ a: UnsafePointer<DSPSplitComplex>, _ aStride: vDSP_Stride, _ result: UnsafePointer<DSPSplitComplex>, _ resultStride: vDSP_Stride, _ log2n: vDSP_Length, _ direction: FFTDirection) {
    run(setup, a.pointee, aStride, result.pointee, resultStride, log2n, direction, isReal: false)
}
public func vDSP_fft_zrop(_ setup: OpaquePointer, _ a: UnsafePointer<DSPSplitComplex>, _ aStride: vDSP_Stride, _ result: UnsafePointer<DSPSplitComplex>, _ resultStride: vDSP_Stride, _ log2n: vDSP_Length, _ direction: FFTDirection) {
    run(setup, a.pointee, aStride, result.pointee, resultStride, log2n, direction, isReal: true)
}
/// The stride of the pairs counts single numbers, so neighbors have 2.
public func vDSP_ctoz(_ pairs: UnsafePointer<DSPComplex>, _ pairStride: vDSP_Stride, _ result: UnsafePointer<DSPSplitComplex>, _ resultStride: vDSP_Stride, _ count: vDSP_Length) {
    for i in 0..<Int(count) { (result.pointee.realp[i * resultStride], result.pointee.imagp[i * resultStride]) = (pairs[i * pairStride / 2].real, pairs[i * pairStride / 2].imag) }
}
public func vDSP_ztoc(_ a: UnsafePointer<DSPSplitComplex>, _ aStride: vDSP_Stride, _ pairs: UnsafeMutablePointer<DSPComplex>, _ pairStride: vDSP_Stride, _ count: vDSP_Length) {
    for i in 0..<Int(count) { pairs[i * pairStride / 2] = DSPComplex(real: a.pointee.realp[i * aStride], imag: a.pointee.imagp[i * aStride]) }
}
public func vDSP_zvmags(_ a: UnsafePointer<DSPSplitComplex>, _ aStride: vDSP_Stride, _ result: UnsafeMutablePointer<Float>, _ resultStride: vDSP_Stride, _ count: vDSP_Length) {
    let a = a.pointee
    for i in 0..<Int(count) { result[i * resultStride] = a.realp[i * aStride] * a.realp[i * aStride] + a.imagp[i * aStride] * a.imagp[i * aStride] }
}
public func vDSP_zvabs(_ a: UnsafePointer<DSPSplitComplex>, _ aStride: vDSP_Stride, _ result: UnsafeMutablePointer<Float>, _ resultStride: vDSP_Stride, _ count: vDSP_Length) {
    let a = a.pointee
    for i in 0..<Int(count) { result[i * resultStride] = hypot(a.realp[i * aStride], a.imagp[i * aStride]) }
}
/// Multiplies every number by the first of `b`.
public func vDSP_zvzsml(_ a: UnsafePointer<DSPSplitComplex>, _ aStride: vDSP_Stride, _ b: UnsafePointer<DSPSplitComplex>, _ result: UnsafePointer<DSPSplitComplex>, _ resultStride: vDSP_Stride, _ count: vDSP_Length) {
    let (a, result, x, y) = (a.pointee, result.pointee, b.pointee.realp[0], b.pointee.imagp[0])
    for i in 0..<Int(count) {
        let (real, imag) = (a.realp[i * aStride], a.imagp[i * aStride])
        (result.realp[i * resultStride], result.imagp[i * resultStride]) = (real * x - imag * y, real * y + imag * x)
    }
}

// MARK: Double

private func run(_ setup: OpaquePointer, _ a: DSPDoubleSplitComplex, _ aStride: Int, _ result: DSPDoubleSplitComplex, _ resultStride: Int, _ log2n: vDSP_Length, _ direction: FFTDirection, isReal: Bool) {
    let circle = circle(setup), count = 1 << (Int(log2n) - (isReal ? 1 : 0))
    precondition(Int(log2n) <= circle.log2n && log2n > 0, "The setup is for shorter transforms.")
    var real = (0..<count).map { Double(a.realp[$0 * aStride]) }, imag = (0..<count).map { Double(a.imagp[$0 * aStride]) }
    if isReal { transformReal(&real, &imag, Int(log2n), circle, direction) } else { transform(&real, &imag, Int(log2n), circle, direction) }
    for i in 0..<count { (result.realp[i * resultStride], result.imagp[i * resultStride]) = (Double(real[i]), Double(imag[i])) }
}
public func vDSP_fft_zipD(_ setup: OpaquePointer, _ a: UnsafePointer<DSPDoubleSplitComplex>, _ stride: vDSP_Stride, _ log2n: vDSP_Length, _ direction: FFTDirection) {
    run(setup, a.pointee, stride, a.pointee, stride, log2n, direction, isReal: false)
}
public func vDSP_fft_zripD(_ setup: OpaquePointer, _ a: UnsafePointer<DSPDoubleSplitComplex>, _ stride: vDSP_Stride, _ log2n: vDSP_Length, _ direction: FFTDirection) {
    run(setup, a.pointee, stride, a.pointee, stride, log2n, direction, isReal: true)
}
public func vDSP_fft_zopD(_ setup: OpaquePointer, _ a: UnsafePointer<DSPDoubleSplitComplex>, _ aStride: vDSP_Stride, _ result: UnsafePointer<DSPDoubleSplitComplex>, _ resultStride: vDSP_Stride, _ log2n: vDSP_Length, _ direction: FFTDirection) {
    run(setup, a.pointee, aStride, result.pointee, resultStride, log2n, direction, isReal: false)
}
public func vDSP_fft_zropD(_ setup: OpaquePointer, _ a: UnsafePointer<DSPDoubleSplitComplex>, _ aStride: vDSP_Stride, _ result: UnsafePointer<DSPDoubleSplitComplex>, _ resultStride: vDSP_Stride, _ log2n: vDSP_Length, _ direction: FFTDirection) {
    run(setup, a.pointee, aStride, result.pointee, resultStride, log2n, direction, isReal: true)
}
/// The stride of the pairs counts single numbers, so neighbors have 2.
public func vDSP_ctozD(_ pairs: UnsafePointer<DSPDoubleComplex>, _ pairStride: vDSP_Stride, _ result: UnsafePointer<DSPDoubleSplitComplex>, _ resultStride: vDSP_Stride, _ count: vDSP_Length) {
    for i in 0..<Int(count) { (result.pointee.realp[i * resultStride], result.pointee.imagp[i * resultStride]) = (pairs[i * pairStride / 2].real, pairs[i * pairStride / 2].imag) }
}
public func vDSP_ztocD(_ a: UnsafePointer<DSPDoubleSplitComplex>, _ aStride: vDSP_Stride, _ pairs: UnsafeMutablePointer<DSPDoubleComplex>, _ pairStride: vDSP_Stride, _ count: vDSP_Length) {
    for i in 0..<Int(count) { pairs[i * pairStride / 2] = DSPDoubleComplex(real: a.pointee.realp[i * aStride], imag: a.pointee.imagp[i * aStride]) }
}
public func vDSP_zvmagsD(_ a: UnsafePointer<DSPDoubleSplitComplex>, _ aStride: vDSP_Stride, _ result: UnsafeMutablePointer<Double>, _ resultStride: vDSP_Stride, _ count: vDSP_Length) {
    let a = a.pointee
    for i in 0..<Int(count) { result[i * resultStride] = a.realp[i * aStride] * a.realp[i * aStride] + a.imagp[i * aStride] * a.imagp[i * aStride] }
}
public func vDSP_zvabsD(_ a: UnsafePointer<DSPDoubleSplitComplex>, _ aStride: vDSP_Stride, _ result: UnsafeMutablePointer<Double>, _ resultStride: vDSP_Stride, _ count: vDSP_Length) {
    let a = a.pointee
    for i in 0..<Int(count) { result[i * resultStride] = hypot(a.realp[i * aStride], a.imagp[i * aStride]) }
}
/// Multiplies every number by the first of `b`.
public func vDSP_zvzsmlD(_ a: UnsafePointer<DSPDoubleSplitComplex>, _ aStride: vDSP_Stride, _ b: UnsafePointer<DSPDoubleSplitComplex>, _ result: UnsafePointer<DSPDoubleSplitComplex>, _ resultStride: vDSP_Stride, _ count: vDSP_Length) {
    let (a, result, x, y) = (a.pointee, result.pointee, b.pointee.realp[0], b.pointee.imagp[0])
    for i in 0..<Int(count) {
        let (real, imag) = (a.realp[i * aStride], a.imagp[i * aStride])
        (result.realp[i * resultStride], result.imagp[i * resultStride]) = (real * x - imag * y, real * y + imag * x)
    }
}
