import Foundation
@_spi(Resources) import SwiftUI

// The parts of BLAS and LAPACK that Swift packages call.

public struct CBLAS_ORDER: RawRepresentable, Hashable, Sendable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }
    public init(_ rawValue: UInt32) { self.rawValue = rawValue }
}
public struct CBLAS_TRANSPOSE: RawRepresentable, Hashable, Sendable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }
    public init(_ rawValue: UInt32) { self.rawValue = rawValue }
}
public let CblasRowMajor = CBLAS_ORDER(101), CblasColMajor = CBLAS_ORDER(102)
public let CblasNoTrans = CBLAS_TRANSPOSE(111), CblasTrans = CBLAS_TRANSPOSE(112), CblasConjTrans = CBLAS_TRANSPOSE(113)

/// Where a vector starts. One with a negative stride is read from its end.
@inline(__always) private func start(_ count: Int32, _ stride: Int32) -> Int { stride < 0 ? Int(1 - count) * Int(stride) : 0 }


// MARK: Float

public func cblas_sscal(_ count: Int32, _ scale: Float, _ x: UnsafeMutablePointer<Float>, _ xStride: Int32) { for i in 0..<Int(max(0, count)) { x[i * Int(xStride)] *= scale } }
public func cblas_sasum(_ count: Int32, _ x: UnsafePointer<Float>, _ xStride: Int32) -> Float { (0..<Int(max(0, count))).reduce(0) { $0 + abs(x[$1 * Int(xStride)]) } }
public func cblas_snrm2(_ count: Int32, _ x: UnsafePointer<Float>, _ xStride: Int32) -> Float { (0..<Int(max(0, count))).reduce(0) { hypot($0, x[$1 * Int(xStride)]) } }
public func cblas_saxpy(_ count: Int32, _ scale: Float, _ x: UnsafePointer<Float>, _ xStride: Int32, _ y: UnsafeMutablePointer<Float>, _ yStride: Int32) {
    let (first, second) = (start(count, xStride), start(count, yStride))
    for i in 0..<Int(max(0, count)) { y[second + i * Int(yStride)] += scale * x[first + i * Int(xStride)] }
}
public func cblas_sdot(_ count: Int32, _ x: UnsafePointer<Float>, _ xStride: Int32, _ y: UnsafePointer<Float>, _ yStride: Int32) -> Float {
    let (first, second) = (start(count, xStride), start(count, yStride))
    return (0..<Int(max(0, count))).reduce(0) { $0 + x[first + $1 * Int(xStride)] * y[second + $1 * Int(yStride)] }
}
/// y = scale * a * x + keep * y
public func cblas_sgemv(_ order: CBLAS_ORDER, _ transpose: CBLAS_TRANSPOSE, _ rows: Int32, _ columns: Int32, _ scale: Float, _ a: UnsafePointer<Float>, _ aWidth: Int32,
                        _ x: UnsafePointer<Float>, _ xStride: Int32, _ keep: Float, _ y: UnsafeMutablePointer<Float>, _ yStride: Int32) {
    let turned = transpose != CblasNoTrans, (high, wide) = turned ? (columns, rows) : (rows, columns)
    let (across, down) = (order == CblasRowMajor) != turned ? (1, Int(aWidth)) : (Int(aWidth), 1)
    let (first, second) = (start(wide, xStride), start(high, yStride))
    for row in 0..<Int(high) {
        var sum = Float.zero
        for column in 0..<Int(wide) { sum += a[row * down + column * across] * x[first + column * Int(xStride)] }
        let place = second + row * Int(yStride)
        y[place] = scale * sum + (keep == 0 ? 0 : keep * y[place])
    }
}
/// c = scale * a * b + keep * c
public func cblas_sgemm(_ order: CBLAS_ORDER, _ aTranspose: CBLAS_TRANSPOSE, _ bTranspose: CBLAS_TRANSPOSE, _ rows: Int32, _ columns: Int32, _ inner: Int32, _ scale: Float,
                        _ a: UnsafePointer<Float>, _ aWidth: Int32, _ b: UnsafePointer<Float>, _ bWidth: Int32, _ keep: Float, _ c: UnsafeMutablePointer<Float>, _ cWidth: Int32) {
    func steps(_ width: Int32, _ transpose: CBLAS_TRANSPOSE) -> (down: Int, across: Int) {
        (order == CblasRowMajor) == (transpose == CblasNoTrans) ? (Int(width), 1) : (1, Int(width))
    }
    let (a1, b1, c1) = (steps(aWidth, aTranspose), steps(bWidth, bTranspose), steps(cWidth, CblasNoTrans))
    for row in 0..<Int(rows) { for column in 0..<Int(columns) {
        var sum = Float.zero
        for i in 0..<Int(inner) { sum += a[row * a1.down + i * a1.across] * b[i * b1.down + column * b1.across] }
        let place = row * c1.down + column * c1.across
        c[place] = scale * sum + (keep == 0 ? 0 : keep * c[place])
    } }
}

// MARK: Double

public func cblas_dscal(_ count: Int32, _ scale: Double, _ x: UnsafeMutablePointer<Double>, _ xStride: Int32) { for i in 0..<Int(max(0, count)) { x[i * Int(xStride)] *= scale } }
public func cblas_dasum(_ count: Int32, _ x: UnsafePointer<Double>, _ xStride: Int32) -> Double { (0..<Int(max(0, count))).reduce(0) { $0 + abs(x[$1 * Int(xStride)]) } }
public func cblas_dnrm2(_ count: Int32, _ x: UnsafePointer<Double>, _ xStride: Int32) -> Double { (0..<Int(max(0, count))).reduce(0) { hypot($0, x[$1 * Int(xStride)]) } }
public func cblas_daxpy(_ count: Int32, _ scale: Double, _ x: UnsafePointer<Double>, _ xStride: Int32, _ y: UnsafeMutablePointer<Double>, _ yStride: Int32) {
    let (first, second) = (start(count, xStride), start(count, yStride))
    for i in 0..<Int(max(0, count)) { y[second + i * Int(yStride)] += scale * x[first + i * Int(xStride)] }
}
public func cblas_ddot(_ count: Int32, _ x: UnsafePointer<Double>, _ xStride: Int32, _ y: UnsafePointer<Double>, _ yStride: Int32) -> Double {
    let (first, second) = (start(count, xStride), start(count, yStride))
    return (0..<Int(max(0, count))).reduce(0) { $0 + x[first + $1 * Int(xStride)] * y[second + $1 * Int(yStride)] }
}
/// y = scale * a * x + keep * y
public func cblas_dgemv(_ order: CBLAS_ORDER, _ transpose: CBLAS_TRANSPOSE, _ rows: Int32, _ columns: Int32, _ scale: Double, _ a: UnsafePointer<Double>, _ aWidth: Int32,
                        _ x: UnsafePointer<Double>, _ xStride: Int32, _ keep: Double, _ y: UnsafeMutablePointer<Double>, _ yStride: Int32) {
    let turned = transpose != CblasNoTrans, (high, wide) = turned ? (columns, rows) : (rows, columns)
    let (across, down) = (order == CblasRowMajor) != turned ? (1, Int(aWidth)) : (Int(aWidth), 1)
    let (first, second) = (start(wide, xStride), start(high, yStride))
    for row in 0..<Int(high) {
        var sum = Double.zero
        for column in 0..<Int(wide) { sum += a[row * down + column * across] * x[first + column * Int(xStride)] }
        let place = second + row * Int(yStride)
        y[place] = scale * sum + (keep == 0 ? 0 : keep * y[place])
    }
}
/// c = scale * a * b + keep * c
public func cblas_dgemm(_ order: CBLAS_ORDER, _ aTranspose: CBLAS_TRANSPOSE, _ bTranspose: CBLAS_TRANSPOSE, _ rows: Int32, _ columns: Int32, _ inner: Int32, _ scale: Double,
                        _ a: UnsafePointer<Double>, _ aWidth: Int32, _ b: UnsafePointer<Double>, _ bWidth: Int32, _ keep: Double, _ c: UnsafeMutablePointer<Double>, _ cWidth: Int32) {
    func steps(_ width: Int32, _ transpose: CBLAS_TRANSPOSE) -> (down: Int, across: Int) {
        (order == CblasRowMajor) == (transpose == CblasNoTrans) ? (Int(width), 1) : (1, Int(width))
    }
    let (a1, b1, c1) = (steps(aWidth, aTranspose), steps(bWidth, bTranspose), steps(cWidth, CblasNoTrans))
    for row in 0..<Int(rows) { for column in 0..<Int(columns) {
        var sum = Double.zero
        for i in 0..<Int(inner) { sum += a[row * a1.down + i * a1.across] * b[i * b1.down + column * b1.across] }
        let place = row * c1.down + column * c1.across
        c[place] = scale * sum + (keep == 0 ? 0 : keep * c[place])
    } }
}

// MARK: LAPACK

public typealias __CLPK_integer = Int32
public typealias __CLPK_real = Float
public typealias __CLPK_doublereal = Double

/// Splits a matrix, stored by columns, into a lower and an upper triangle, and notes which rows it swapped. Returns the first
/// column without a pivot, counted from 1, or 0.
private func split<T: FloatingPoint>(_ a: UnsafeMutablePointer<T>, _ rows: Int, _ columns: Int, _ high: Int, _ swaps: UnsafeMutablePointer<Int32>) -> Int32 {
    var failure: Int32 = 0
    for k in 0..<min(rows, columns) {
        let pivot = (k..<rows).max { abs(a[$0 + k * high]) < abs(a[$1 + k * high]) }!
        swaps[k] = Int32(pivot + 1)
        guard a[pivot + k * high] != 0 else {
            if failure == 0 { failure = Int32(k + 1) }
            continue
        }
        if pivot != k { for column in 0..<columns { (a[k + column * high], a[pivot + column * high]) = (a[pivot + column * high], a[k + column * high]) } }
        for row in k + 1..<max(rows, k + 1) {
            a[row + k * high] /= a[k + k * high]
            for column in k + 1..<max(columns, k + 1) { a[row + column * high] -= a[row + k * high] * a[k + column * high] }
        }
    }
    return failure
}

/// Turns the triangles from `split` into the inverse of the matrix.
private func invert<T: FloatingPoint>(_ a: UnsafeMutablePointer<T>, _ size: Int, _ high: Int, _ swaps: UnsafePointer<Int32>) -> Int32 {
    if let zero = (0..<size).first(where: { a[$0 + $0 * high] == 0 }) { return Int32(zero + 1) }
    var order = Array(0..<size)
    for k in 0..<size { order.swapAt(k, Int(swaps[k]) - 1) }
    var inverse = [T](repeating: 0, count: size * size)
    for column in 0..<size {
        var x = order.map { $0 == column ? T(1) : 0 }
        for row in 0..<size { for k in 0..<row { x[row] -= a[row + k * high] * x[k] } }
        for row in (0..<size).reversed() {
            for k in row + 1..<max(size, row + 1) { x[row] -= a[row + k * high] * x[k] }
            x[row] /= a[row + row * high]
        }
        for row in 0..<size { inverse[row + column * size] = x[row] }
    }
    for column in 0..<size { for row in 0..<size { a[row + column * high] = inverse[row + column * size] } }
    return 0
}

@discardableResult public func sgetrf_(_ rows: UnsafeMutablePointer<Int32>, _ columns: UnsafeMutablePointer<Int32>, _ a: UnsafeMutablePointer<Float>, _ high: UnsafeMutablePointer<Int32>,
                                       _ swaps: UnsafeMutablePointer<Int32>, _ info: UnsafeMutablePointer<Int32>) -> Int32 {
    info.pointee = split(a, Int(rows.pointee), Int(columns.pointee), Int(high.pointee), swaps)
    return 0
}
@discardableResult public func sgetri_(_ size: UnsafeMutablePointer<Int32>, _ a: UnsafeMutablePointer<Float>, _ high: UnsafeMutablePointer<Int32>, _ swaps: UnsafeMutablePointer<Int32>,
                                       _ work: UnsafeMutablePointer<Float>, _ workCount: UnsafeMutablePointer<Int32>, _ info: UnsafeMutablePointer<Int32>) -> Int32 {
    if workCount.pointee == -1 { (work.pointee, info.pointee) = (Float(max(1, size.pointee)), 0) }
    else { info.pointee = invert(a, Int(size.pointee), Int(high.pointee), swaps) }
    return 0
}
@discardableResult public func dgetrf_(_ rows: UnsafeMutablePointer<Int32>, _ columns: UnsafeMutablePointer<Int32>, _ a: UnsafeMutablePointer<Double>, _ high: UnsafeMutablePointer<Int32>,
                                       _ swaps: UnsafeMutablePointer<Int32>, _ info: UnsafeMutablePointer<Int32>) -> Int32 {
    info.pointee = split(a, Int(rows.pointee), Int(columns.pointee), Int(high.pointee), swaps)
    return 0
}
@discardableResult public func dgetri_(_ size: UnsafeMutablePointer<Int32>, _ a: UnsafeMutablePointer<Double>, _ high: UnsafeMutablePointer<Int32>, _ swaps: UnsafeMutablePointer<Int32>,
                                       _ work: UnsafeMutablePointer<Double>, _ workCount: UnsafeMutablePointer<Int32>, _ info: UnsafeMutablePointer<Int32>) -> Int32 {
    if workCount.pointee == -1 { (work.pointee, info.pointee) = (Double(max(1, size.pointee)), 0) }
    else { info.pointee = invert(a, Int(size.pointee), Int(high.pointee), swaps) }
    return 0
}

/// Eigenvalues of any matrix are not computed here. The call reports that its search found none.
@discardableResult public func dgeev_(
    _ left: UnsafeMutablePointer<CChar>, _ right: UnsafeMutablePointer<CChar>, _ size: UnsafeMutablePointer<Int32>, _ a: UnsafeMutablePointer<Double>, _ high: UnsafeMutablePointer<Int32>,
    _ real: UnsafeMutablePointer<Double>, _ imaginary: UnsafeMutablePointer<Double>, _ leftVectors: UnsafeMutablePointer<Double>, _ leftHigh: UnsafeMutablePointer<Int32>,
    _ rightVectors: UnsafeMutablePointer<Double>, _ rightHigh: UnsafeMutablePointer<Int32>, _ work: UnsafeMutablePointer<Double>, _ workCount: UnsafeMutablePointer<Int32>,
    _ info: UnsafeMutablePointer<Int32>
) -> Int32 {
    if workCount.pointee == -1 { (work.pointee, info.pointee) = (Double(max(1, 4 * size.pointee)), 0); return 0 }
    info.pointee = size.pointee
    let say: @MainActor @Sendable () -> Void = { SideEffects.reached("dgeev_", "eigenvalues are not computed, and the call fails") }
    if Thread.isMainThread { MainActor.assumeIsolated(say) } else { DispatchQueue.main.async(execute: say) }
    return 0
}
