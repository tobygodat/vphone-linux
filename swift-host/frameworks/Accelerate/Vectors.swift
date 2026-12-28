@_exported import Foundation

// vDSP's functions on vectors, computed one element at a time. A result may overwrite its input.

public typealias vDSP_Stride = Int
public typealias vDSP_Length = UInt

@inline(__always) private func map<T>(_ a: UnsafePointer<T>, _ aStride: Int, _ result: UnsafeMutablePointer<T>, _ resultStride: Int, _ count: vDSP_Length, _ change: (T) -> T) {
    for i in 0..<Int(count) { result[i * resultStride] = change(a[i * aStride]) }
}
@inline(__always) private func join<T>(_ a: UnsafePointer<T>, _ aStride: Int, _ b: UnsafePointer<T>, _ bStride: Int,
                                       _ result: UnsafeMutablePointer<T>, _ resultStride: Int, _ count: vDSP_Length, _ join: (T, T) -> T) {
    for i in 0..<Int(count) { result[i * resultStride] = join(a[i * aStride], b[i * bStride]) }
}
@inline(__always) private func total<T: FloatingPoint>(_ a: UnsafePointer<T>, _ stride: Int, _ count: vDSP_Length, _ part: (T) -> T) -> T {
    var sum = T.zero
    for i in 0..<Int(count) { sum += part(a[i * stride]) }
    return sum
}
/// The first element that beats all before it, and its distance from the start in elements of the array.
@inline(__always) private func best<T: FloatingPoint>(_ a: UnsafePointer<T>, _ stride: Int, _ count: vDSP_Length, _ start: T, _ beats: (T, T) -> Bool) -> (T, vDSP_Length) {
    var (found, place) = (start, 0)
    for i in 0..<Int(count) where beats(a[i * stride], found) { (found, place) = (a[i * stride], i * stride) }
    return (found, vDSP_Length(bitPattern: place))
}


// MARK: One vector

public func vDSP_vabs(_ a: UnsafePointer<Float>, _ aStride: vDSP_Stride, _ result: UnsafeMutablePointer<Float>, _ resultStride: vDSP_Stride, _ count: vDSP_Length) { map(a, aStride, result, resultStride, count) { abs($0) } }
public func vDSP_vabsD(_ a: UnsafePointer<Double>, _ aStride: vDSP_Stride, _ result: UnsafeMutablePointer<Double>, _ resultStride: vDSP_Stride, _ count: vDSP_Length) { map(a, aStride, result, resultStride, count) { abs($0) } }
public func vDSP_vneg(_ a: UnsafePointer<Float>, _ aStride: vDSP_Stride, _ result: UnsafeMutablePointer<Float>, _ resultStride: vDSP_Stride, _ count: vDSP_Length) { map(a, aStride, result, resultStride, count) { -$0 } }
public func vDSP_vnegD(_ a: UnsafePointer<Double>, _ aStride: vDSP_Stride, _ result: UnsafeMutablePointer<Double>, _ resultStride: vDSP_Stride, _ count: vDSP_Length) { map(a, aStride, result, resultStride, count) { -$0 } }
public func vDSP_vsq(_ a: UnsafePointer<Float>, _ aStride: vDSP_Stride, _ result: UnsafeMutablePointer<Float>, _ resultStride: vDSP_Stride, _ count: vDSP_Length) { map(a, aStride, result, resultStride, count) { $0 * $0 } }
public func vDSP_vsqD(_ a: UnsafePointer<Double>, _ aStride: vDSP_Stride, _ result: UnsafeMutablePointer<Double>, _ resultStride: vDSP_Stride, _ count: vDSP_Length) { map(a, aStride, result, resultStride, count) { $0 * $0 } }

// MARK: A vector and a number

public func vDSP_vsadd(_ a: UnsafePointer<Float>, _ aStride: vDSP_Stride, _ b: UnsafePointer<Float>, _ result: UnsafeMutablePointer<Float>, _ resultStride: vDSP_Stride, _ count: vDSP_Length) {
    let b = b.pointee
    map(a, aStride, result, resultStride, count) { $0 + b }
}
public func vDSP_vsaddD(_ a: UnsafePointer<Double>, _ aStride: vDSP_Stride, _ b: UnsafePointer<Double>, _ result: UnsafeMutablePointer<Double>, _ resultStride: vDSP_Stride, _ count: vDSP_Length) {
    let b = b.pointee
    map(a, aStride, result, resultStride, count) { $0 + b }
}
public func vDSP_vsmul(_ a: UnsafePointer<Float>, _ aStride: vDSP_Stride, _ b: UnsafePointer<Float>, _ result: UnsafeMutablePointer<Float>, _ resultStride: vDSP_Stride, _ count: vDSP_Length) {
    let b = b.pointee
    map(a, aStride, result, resultStride, count) { $0 * b }
}
public func vDSP_vsmulD(_ a: UnsafePointer<Double>, _ aStride: vDSP_Stride, _ b: UnsafePointer<Double>, _ result: UnsafeMutablePointer<Double>, _ resultStride: vDSP_Stride, _ count: vDSP_Length) {
    let b = b.pointee
    map(a, aStride, result, resultStride, count) { $0 * b }
}
public func vDSP_vsdiv(_ a: UnsafePointer<Float>, _ aStride: vDSP_Stride, _ b: UnsafePointer<Float>, _ result: UnsafeMutablePointer<Float>, _ resultStride: vDSP_Stride, _ count: vDSP_Length) {
    let b = b.pointee
    map(a, aStride, result, resultStride, count) { $0 / b }
}
public func vDSP_vsdivD(_ a: UnsafePointer<Double>, _ aStride: vDSP_Stride, _ b: UnsafePointer<Double>, _ result: UnsafeMutablePointer<Double>, _ resultStride: vDSP_Stride, _ count: vDSP_Length) {
    let b = b.pointee
    map(a, aStride, result, resultStride, count) { $0 / b }
}
public func vDSP_vthr(_ a: UnsafePointer<Float>, _ aStride: vDSP_Stride, _ b: UnsafePointer<Float>, _ result: UnsafeMutablePointer<Float>, _ resultStride: vDSP_Stride, _ count: vDSP_Length) {
    let b = b.pointee
    map(a, aStride, result, resultStride, count) { max($0, b) }
}
public func vDSP_vthrD(_ a: UnsafePointer<Double>, _ aStride: vDSP_Stride, _ b: UnsafePointer<Double>, _ result: UnsafeMutablePointer<Double>, _ resultStride: vDSP_Stride, _ count: vDSP_Length) {
    let b = b.pointee
    map(a, aStride, result, resultStride, count) { max($0, b) }
}
public func vDSP_vclip(_ a: UnsafePointer<Float>, _ aStride: vDSP_Stride, _ low: UnsafePointer<Float>, _ high: UnsafePointer<Float>, _ result: UnsafeMutablePointer<Float>, _ resultStride: vDSP_Stride, _ count: vDSP_Length) {
    let (low, high) = (low.pointee, high.pointee)
    map(a, aStride, result, resultStride, count) { min(max($0, low), high) }
}
public func vDSP_vclipD(_ a: UnsafePointer<Double>, _ aStride: vDSP_Stride, _ low: UnsafePointer<Double>, _ high: UnsafePointer<Double>, _ result: UnsafeMutablePointer<Double>, _ resultStride: vDSP_Stride, _ count: vDSP_Length) {
    let (low, high) = (low.pointee, high.pointee)
    map(a, aStride, result, resultStride, count) { min(max($0, low), high) }
}
/// The first value is only the start, and doesn't count.
public func vDSP_vrsum(_ a: UnsafePointer<Float>, _ aStride: vDSP_Stride, _ scale: UnsafePointer<Float>, _ result: UnsafeMutablePointer<Float>, _ resultStride: vDSP_Stride, _ count: vDSP_Length) {
    var sum = Float.zero
    let scale = scale.pointee
    for i in 0..<Int(count) {
        if i > 0 { sum += a[i * aStride] }
        result[i * resultStride] = sum * scale
    }
}
/// The first value is only the start, and doesn't count.
public func vDSP_vrsumD(_ a: UnsafePointer<Double>, _ aStride: vDSP_Stride, _ scale: UnsafePointer<Double>, _ result: UnsafeMutablePointer<Double>, _ resultStride: vDSP_Stride, _ count: vDSP_Length) {
    var sum = Double.zero
    let scale = scale.pointee
    for i in 0..<Int(count) {
        if i > 0 { sum += a[i * aStride] }
        result[i * resultStride] = sum * scale
    }
}

// MARK: Two vectors

public func vDSP_vadd(_ a: UnsafePointer<Float>, _ aStride: vDSP_Stride, _ b: UnsafePointer<Float>, _ bStride: vDSP_Stride, _ result: UnsafeMutablePointer<Float>, _ resultStride: vDSP_Stride, _ count: vDSP_Length) { join(a, aStride, b, bStride, result, resultStride, count) { $0 + $1 } }
public func vDSP_vaddD(_ a: UnsafePointer<Double>, _ aStride: vDSP_Stride, _ b: UnsafePointer<Double>, _ bStride: vDSP_Stride, _ result: UnsafeMutablePointer<Double>, _ resultStride: vDSP_Stride, _ count: vDSP_Length) { join(a, aStride, b, bStride, result, resultStride, count) { $0 + $1 } }
public func vDSP_vmul(_ a: UnsafePointer<Float>, _ aStride: vDSP_Stride, _ b: UnsafePointer<Float>, _ bStride: vDSP_Stride, _ result: UnsafeMutablePointer<Float>, _ resultStride: vDSP_Stride, _ count: vDSP_Length) { join(a, aStride, b, bStride, result, resultStride, count) { $0 * $1 } }
public func vDSP_vmulD(_ a: UnsafePointer<Double>, _ aStride: vDSP_Stride, _ b: UnsafePointer<Double>, _ bStride: vDSP_Stride, _ result: UnsafeMutablePointer<Double>, _ resultStride: vDSP_Stride, _ count: vDSP_Length) { join(a, aStride, b, bStride, result, resultStride, count) { $0 * $1 } }
public func vDSP_vmax(_ a: UnsafePointer<Float>, _ aStride: vDSP_Stride, _ b: UnsafePointer<Float>, _ bStride: vDSP_Stride, _ result: UnsafeMutablePointer<Float>, _ resultStride: vDSP_Stride, _ count: vDSP_Length) { join(a, aStride, b, bStride, result, resultStride, count) { max($0, $1) } }
public func vDSP_vmaxD(_ a: UnsafePointer<Double>, _ aStride: vDSP_Stride, _ b: UnsafePointer<Double>, _ bStride: vDSP_Stride, _ result: UnsafeMutablePointer<Double>, _ resultStride: vDSP_Stride, _ count: vDSP_Length) { join(a, aStride, b, bStride, result, resultStride, count) { max($0, $1) } }
public func vDSP_vmin(_ a: UnsafePointer<Float>, _ aStride: vDSP_Stride, _ b: UnsafePointer<Float>, _ bStride: vDSP_Stride, _ result: UnsafeMutablePointer<Float>, _ resultStride: vDSP_Stride, _ count: vDSP_Length) { join(a, aStride, b, bStride, result, resultStride, count) { min($0, $1) } }
public func vDSP_vminD(_ a: UnsafePointer<Double>, _ aStride: vDSP_Stride, _ b: UnsafePointer<Double>, _ bStride: vDSP_Stride, _ result: UnsafeMutablePointer<Double>, _ resultStride: vDSP_Stride, _ count: vDSP_Length) { join(a, aStride, b, bStride, result, resultStride, count) { min($0, $1) } }
/// Takes `b` first.
public func vDSP_vsub(_ b: UnsafePointer<Float>, _ bStride: vDSP_Stride, _ a: UnsafePointer<Float>, _ aStride: vDSP_Stride, _ result: UnsafeMutablePointer<Float>, _ resultStride: vDSP_Stride, _ count: vDSP_Length) { join(b, bStride, a, aStride, result, resultStride, count) { $1 - $0 } }
/// Takes `b` first.
public func vDSP_vsubD(_ b: UnsafePointer<Double>, _ bStride: vDSP_Stride, _ a: UnsafePointer<Double>, _ aStride: vDSP_Stride, _ result: UnsafeMutablePointer<Double>, _ resultStride: vDSP_Stride, _ count: vDSP_Length) { join(b, bStride, a, aStride, result, resultStride, count) { $1 - $0 } }
/// Takes `b` first.
public func vDSP_vdiv(_ b: UnsafePointer<Float>, _ bStride: vDSP_Stride, _ a: UnsafePointer<Float>, _ aStride: vDSP_Stride, _ result: UnsafeMutablePointer<Float>, _ resultStride: vDSP_Stride, _ count: vDSP_Length) { join(b, bStride, a, aStride, result, resultStride, count) { $1 / $0 } }
/// Takes `b` first.
public func vDSP_vdivD(_ b: UnsafePointer<Double>, _ bStride: vDSP_Stride, _ a: UnsafePointer<Double>, _ aStride: vDSP_Stride, _ result: UnsafeMutablePointer<Double>, _ resultStride: vDSP_Stride, _ count: vDSP_Length) { join(b, bStride, a, aStride, result, resultStride, count) { $1 / $0 } }

// MARK: Sums and extremes

public func vDSP_sve(_ a: UnsafePointer<Float>, _ stride: vDSP_Stride, _ result: UnsafeMutablePointer<Float>, _ count: vDSP_Length) { result.pointee = total(a, stride, count) { $0 } }
public func vDSP_sveD(_ a: UnsafePointer<Double>, _ stride: vDSP_Stride, _ result: UnsafeMutablePointer<Double>, _ count: vDSP_Length) { result.pointee = total(a, stride, count) { $0 } }
public func vDSP_svesq(_ a: UnsafePointer<Float>, _ stride: vDSP_Stride, _ result: UnsafeMutablePointer<Float>, _ count: vDSP_Length) { result.pointee = total(a, stride, count) { $0 * $0 } }
public func vDSP_svesqD(_ a: UnsafePointer<Double>, _ stride: vDSP_Stride, _ result: UnsafeMutablePointer<Double>, _ count: vDSP_Length) { result.pointee = total(a, stride, count) { $0 * $0 } }
public func vDSP_svemg(_ a: UnsafePointer<Float>, _ stride: vDSP_Stride, _ result: UnsafeMutablePointer<Float>, _ count: vDSP_Length) { result.pointee = total(a, stride, count) { abs($0) } }
public func vDSP_svemgD(_ a: UnsafePointer<Double>, _ stride: vDSP_Stride, _ result: UnsafeMutablePointer<Double>, _ count: vDSP_Length) { result.pointee = total(a, stride, count) { abs($0) } }
public func vDSP_meanv(_ a: UnsafePointer<Float>, _ stride: vDSP_Stride, _ result: UnsafeMutablePointer<Float>, _ count: vDSP_Length) { result.pointee = total(a, stride, count) { $0 } / Float(count) }
public func vDSP_meanvD(_ a: UnsafePointer<Double>, _ stride: vDSP_Stride, _ result: UnsafeMutablePointer<Double>, _ count: vDSP_Length) { result.pointee = total(a, stride, count) { $0 } / Double(count) }
public func vDSP_meamgv(_ a: UnsafePointer<Float>, _ stride: vDSP_Stride, _ result: UnsafeMutablePointer<Float>, _ count: vDSP_Length) { result.pointee = total(a, stride, count) { abs($0) } / Float(count) }
public func vDSP_meamgvD(_ a: UnsafePointer<Double>, _ stride: vDSP_Stride, _ result: UnsafeMutablePointer<Double>, _ count: vDSP_Length) { result.pointee = total(a, stride, count) { abs($0) } / Double(count) }
public func vDSP_measqv(_ a: UnsafePointer<Float>, _ stride: vDSP_Stride, _ result: UnsafeMutablePointer<Float>, _ count: vDSP_Length) { result.pointee = total(a, stride, count) { $0 * $0 } / Float(count) }
public func vDSP_measqvD(_ a: UnsafePointer<Double>, _ stride: vDSP_Stride, _ result: UnsafeMutablePointer<Double>, _ count: vDSP_Length) { result.pointee = total(a, stride, count) { $0 * $0 } / Double(count) }
public func vDSP_rmsqv(_ a: UnsafePointer<Float>, _ stride: vDSP_Stride, _ result: UnsafeMutablePointer<Float>, _ count: vDSP_Length) { result.pointee = (total(a, stride, count) { $0 * $0 } / Float(count)).squareRoot() }
public func vDSP_rmsqvD(_ a: UnsafePointer<Double>, _ stride: vDSP_Stride, _ result: UnsafeMutablePointer<Double>, _ count: vDSP_Length) { result.pointee = (total(a, stride, count) { $0 * $0 } / Double(count)).squareRoot() }
public func vDSP_maxv(_ a: UnsafePointer<Float>, _ stride: vDSP_Stride, _ result: UnsafeMutablePointer<Float>, _ count: vDSP_Length) { result.pointee = best(a, stride, count, -.infinity, >).0 }
public func vDSP_maxvD(_ a: UnsafePointer<Double>, _ stride: vDSP_Stride, _ result: UnsafeMutablePointer<Double>, _ count: vDSP_Length) { result.pointee = best(a, stride, count, -.infinity, >).0 }
public func vDSP_minv(_ a: UnsafePointer<Float>, _ stride: vDSP_Stride, _ result: UnsafeMutablePointer<Float>, _ count: vDSP_Length) { result.pointee = best(a, stride, count, .infinity, <).0 }
public func vDSP_minvD(_ a: UnsafePointer<Double>, _ stride: vDSP_Stride, _ result: UnsafeMutablePointer<Double>, _ count: vDSP_Length) { result.pointee = best(a, stride, count, .infinity, <).0 }
public func vDSP_maxmgv(_ a: UnsafePointer<Float>, _ stride: vDSP_Stride, _ result: UnsafeMutablePointer<Float>, _ count: vDSP_Length) { result.pointee = best(a, stride, count, 0) { abs($0) > abs($1) }.0.magnitude }
public func vDSP_maxmgvD(_ a: UnsafePointer<Double>, _ stride: vDSP_Stride, _ result: UnsafeMutablePointer<Double>, _ count: vDSP_Length) { result.pointee = best(a, stride, count, 0) { abs($0) > abs($1) }.0.magnitude }
public func vDSP_maxvi(_ a: UnsafePointer<Float>, _ stride: vDSP_Stride, _ result: UnsafeMutablePointer<Float>, _ index: UnsafeMutablePointer<vDSP_Length>, _ count: vDSP_Length) {
    (result.pointee, index.pointee) = best(a, stride, count, -.infinity, >)
}
public func vDSP_maxviD(_ a: UnsafePointer<Double>, _ stride: vDSP_Stride, _ result: UnsafeMutablePointer<Double>, _ index: UnsafeMutablePointer<vDSP_Length>, _ count: vDSP_Length) {
    (result.pointee, index.pointee) = best(a, stride, count, -.infinity, >)
}
public func vDSP_minvi(_ a: UnsafePointer<Float>, _ stride: vDSP_Stride, _ result: UnsafeMutablePointer<Float>, _ index: UnsafeMutablePointer<vDSP_Length>, _ count: vDSP_Length) {
    (result.pointee, index.pointee) = best(a, stride, count, .infinity, <)
}
public func vDSP_minviD(_ a: UnsafePointer<Double>, _ stride: vDSP_Stride, _ result: UnsafeMutablePointer<Double>, _ index: UnsafeMutablePointer<vDSP_Length>, _ count: vDSP_Length) {
    (result.pointee, index.pointee) = best(a, stride, count, .infinity, <)
}
public func vDSP_dotpr(_ a: UnsafePointer<Float>, _ aStride: vDSP_Stride, _ b: UnsafePointer<Float>, _ bStride: vDSP_Stride, _ result: UnsafeMutablePointer<Float>, _ count: vDSP_Length) {
    var sum = Float.zero
    for i in 0..<Int(count) { sum += a[i * aStride] * b[i * bStride] }
    result.pointee = sum
}
public func vDSP_dotprD(_ a: UnsafePointer<Double>, _ aStride: vDSP_Stride, _ b: UnsafePointer<Double>, _ bStride: vDSP_Stride, _ result: UnsafeMutablePointer<Double>, _ count: vDSP_Length) {
    var sum = Double.zero
    for i in 0..<Int(count) { sum += a[i * aStride] * b[i * bStride] }
    result.pointee = sum
}

// MARK: Filters, tables and matrices

/// A filter with a negative stride makes this a convolution, and otherwise a correlation.
public func vDSP_conv(_ a: UnsafePointer<Float>, _ aStride: vDSP_Stride, _ filter: UnsafePointer<Float>, _ filterStride: vDSP_Stride, _ result: UnsafeMutablePointer<Float>, _ resultStride: vDSP_Stride, _ count: vDSP_Length, _ filterCount: vDSP_Length) {
    for i in 0..<Int(count) {
        var sum = Float.zero
        for p in 0..<Int(filterCount) { sum += a[(i + p) * aStride] * filter[p * filterStride] }
        result[i * resultStride] = sum
    }
}
/// A filter with a negative stride makes this a convolution, and otherwise a correlation.
public func vDSP_convD(_ a: UnsafePointer<Double>, _ aStride: vDSP_Stride, _ filter: UnsafePointer<Double>, _ filterStride: vDSP_Stride, _ result: UnsafeMutablePointer<Double>, _ resultStride: vDSP_Stride, _ count: vDSP_Length, _ filterCount: vDSP_Length) {
    for i in 0..<Int(count) {
        var sum = Double.zero
        for p in 0..<Int(filterCount) { sum += a[(i + p) * aStride] * filter[p * filterStride] }
        result[i * resultStride] = sum
    }
}
/// Filters, and keeps one of every `factor` values.
public func vDSP_desamp(_ a: UnsafePointer<Float>, _ factor: vDSP_Stride, _ filter: UnsafePointer<Float>, _ result: UnsafeMutablePointer<Float>, _ count: vDSP_Length, _ filterCount: vDSP_Length) {
    for i in 0..<Int(count) {
        var sum = Float.zero
        for p in 0..<Int(filterCount) { sum += a[i * factor + p] * filter[p] }
        result[i] = sum
    }
}
/// Filters, and keeps one of every `factor` values.
public func vDSP_desampD(_ a: UnsafePointer<Double>, _ factor: vDSP_Stride, _ filter: UnsafePointer<Double>, _ result: UnsafeMutablePointer<Double>, _ count: vDSP_Length, _ filterCount: vDSP_Length) {
    for i in 0..<Int(count) {
        var sum = Double.zero
        for p in 0..<Int(filterCount) { sum += a[i * factor + p] * filter[p] }
        result[i] = sum
    }
}
/// Reads places between the values of a table from the parabola through three neighbors.
public func vDSP_vqint(_ table: UnsafePointer<Float>, _ place: UnsafePointer<Float>, _ placeStride: vDSP_Stride, _ result: UnsafeMutablePointer<Float>, _ resultStride: vDSP_Stride, _ count: vDSP_Length, _ tableCount: vDSP_Length) {
    for i in 0..<Int(count) {
        let place = place[i * placeStride], center = max(1, Int(place)), offset = place - Float(center)
        let (left, middle, right) = (table[center - 1], table[center], table[center + 1])
        result[i * resultStride] = middle + offset * ((right - left) / 2 + offset * ((right + left) / 2 - middle))
    }
}
/// Reads places between the values of a table from the parabola through three neighbors.
public func vDSP_vqintD(_ table: UnsafePointer<Double>, _ place: UnsafePointer<Double>, _ placeStride: vDSP_Stride, _ result: UnsafeMutablePointer<Double>, _ resultStride: vDSP_Stride, _ count: vDSP_Length, _ tableCount: vDSP_Length) {
    for i in 0..<Int(count) {
        let place = place[i * placeStride], center = max(1, Int(place)), offset = place - Double(center)
        let (left, middle, right) = (table[center - 1], table[center], table[center + 1])
        result[i * resultStride] = middle + offset * ((right - left) / 2 + offset * ((right + left) / 2 - middle))
    }
}
/// `rows` and `columns` are those of the result.
public func vDSP_mtrans(_ a: UnsafePointer<Float>, _ aStride: vDSP_Stride, _ result: UnsafeMutablePointer<Float>, _ resultStride: vDSP_Stride, _ rows: vDSP_Length, _ columns: vDSP_Length) {
    let (rows, columns) = (Int(rows), Int(columns))
    let from = (0..<rows * columns).map { a[$0 * aStride] }
    for row in 0..<rows { for column in 0..<columns { result[(row * columns + column) * resultStride] = from[column * rows + row] } }
}
/// `rows` and `columns` are those of the result.
public func vDSP_mtransD(_ a: UnsafePointer<Double>, _ aStride: vDSP_Stride, _ result: UnsafeMutablePointer<Double>, _ resultStride: vDSP_Stride, _ rows: vDSP_Length, _ columns: vDSP_Length) {
    let (rows, columns) = (Int(rows), Int(columns))
    let from = (0..<rows * columns).map { a[$0 * aStride] }
    for row in 0..<rows { for column in 0..<columns { result[(row * columns + column) * resultStride] = from[column * rows + row] } }
}

// MARK: Windows

public var vDSP_HALF_WINDOW: Int { 1 }
public var vDSP_HANN_DENORM: Int { 0 }
public var vDSP_HANN_NORM: Int { 2 }

@inline(__always) private func window<T: BinaryFloatingPoint>(_ result: UnsafeMutablePointer<T>, _ count: vDSP_Length, _ flags: Int32, _ value: (Double) -> Double) {
    let shown = Int(flags) & vDSP_HALF_WINDOW != 0 ? (count + 1) / 2 : count
    for i in 0..<Int(shown) { result[i] = T(value(2 * .pi * Double(i) / Double(count))) }
}
public func vDSP_hann_window(_ result: UnsafeMutablePointer<Float>, _ count: vDSP_Length, _ flags: Int32) {
    let scale = Int(flags) & vDSP_HANN_NORM != 0 ? (2.0 / 3).squareRoot() : 0.5
    window(result, count, flags) { scale * (1 - cos($0)) }
}
public func vDSP_hann_windowD(_ result: UnsafeMutablePointer<Double>, _ count: vDSP_Length, _ flags: Int32) {
    let scale = Int(flags) & vDSP_HANN_NORM != 0 ? (2.0 / 3).squareRoot() : 0.5
    window(result, count, flags) { scale * (1 - cos($0)) }
}
public func vDSP_hamm_window(_ result: UnsafeMutablePointer<Float>, _ count: vDSP_Length, _ flags: Int32) {
    window(result, count, flags) { 0.54 - 0.46 * cos($0) }
}
public func vDSP_hamm_windowD(_ result: UnsafeMutablePointer<Double>, _ count: vDSP_Length, _ flags: Int32) {
    window(result, count, flags) { 0.54 - 0.46 * cos($0) }
}
public func vDSP_blkman_window(_ result: UnsafeMutablePointer<Float>, _ count: vDSP_Length, _ flags: Int32) {
    window(result, count, flags) { 0.42 - 0.5 * cos($0) + 0.08 * cos(2 * $0) }
}
public func vDSP_blkman_windowD(_ result: UnsafeMutablePointer<Double>, _ count: vDSP_Length, _ flags: Int32) {
    window(result, count, flags) { 0.42 - 0.5 * cos($0) + 0.08 * cos(2 * $0) }
}
