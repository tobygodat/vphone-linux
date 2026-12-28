import Foundation

// vForce: a function of every element. `count` points to the number of elements.

public func vvsqrtf(_ result: UnsafeMutablePointer<Float>, _ x: UnsafePointer<Float>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = x[i].squareRoot() } }
public func vvsqrt(_ result: UnsafeMutablePointer<Double>, _ x: UnsafePointer<Double>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = x[i].squareRoot() } }
public func vvrsqrtf(_ result: UnsafeMutablePointer<Float>, _ x: UnsafePointer<Float>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = 1 / x[i].squareRoot() } }
public func vvrsqrt(_ result: UnsafeMutablePointer<Double>, _ x: UnsafePointer<Double>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = 1 / x[i].squareRoot() } }
public func vvrecf(_ result: UnsafeMutablePointer<Float>, _ x: UnsafePointer<Float>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = 1 / x[i] } }
public func vvrec(_ result: UnsafeMutablePointer<Double>, _ x: UnsafePointer<Double>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = 1 / x[i] } }
public func vvcbrtf(_ result: UnsafeMutablePointer<Float>, _ x: UnsafePointer<Float>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = cbrt(x[i]) } }
public func vvcbrt(_ result: UnsafeMutablePointer<Double>, _ x: UnsafePointer<Double>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = cbrt(x[i]) } }
public func vvexpf(_ result: UnsafeMutablePointer<Float>, _ x: UnsafePointer<Float>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = exp(x[i]) } }
public func vvexp(_ result: UnsafeMutablePointer<Double>, _ x: UnsafePointer<Double>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = exp(x[i]) } }
public func vvexp2f(_ result: UnsafeMutablePointer<Float>, _ x: UnsafePointer<Float>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = exp2(x[i]) } }
public func vvexp2(_ result: UnsafeMutablePointer<Double>, _ x: UnsafePointer<Double>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = exp2(x[i]) } }
public func vvexpm1f(_ result: UnsafeMutablePointer<Float>, _ x: UnsafePointer<Float>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = expm1(x[i]) } }
public func vvexpm1(_ result: UnsafeMutablePointer<Double>, _ x: UnsafePointer<Double>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = expm1(x[i]) } }
public func vvlogf(_ result: UnsafeMutablePointer<Float>, _ x: UnsafePointer<Float>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = log(x[i]) } }
public func vvlog(_ result: UnsafeMutablePointer<Double>, _ x: UnsafePointer<Double>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = log(x[i]) } }
public func vvlog2f(_ result: UnsafeMutablePointer<Float>, _ x: UnsafePointer<Float>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = log2(x[i]) } }
public func vvlog2(_ result: UnsafeMutablePointer<Double>, _ x: UnsafePointer<Double>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = log2(x[i]) } }
public func vvlog10f(_ result: UnsafeMutablePointer<Float>, _ x: UnsafePointer<Float>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = log10(x[i]) } }
public func vvlog10(_ result: UnsafeMutablePointer<Double>, _ x: UnsafePointer<Double>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = log10(x[i]) } }
public func vvlog1pf(_ result: UnsafeMutablePointer<Float>, _ x: UnsafePointer<Float>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = log1p(x[i]) } }
public func vvlog1p(_ result: UnsafeMutablePointer<Double>, _ x: UnsafePointer<Double>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = log1p(x[i]) } }
public func vvlogbf(_ result: UnsafeMutablePointer<Float>, _ x: UnsafePointer<Float>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = logb(x[i]) } }
public func vvlogb(_ result: UnsafeMutablePointer<Double>, _ x: UnsafePointer<Double>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = logb(x[i]) } }
public func vvfabsf(_ result: UnsafeMutablePointer<Float>, _ x: UnsafePointer<Float>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = abs(x[i]) } }
public func vvfabs(_ result: UnsafeMutablePointer<Double>, _ x: UnsafePointer<Double>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = abs(x[i]) } }
public func vvfloorf(_ result: UnsafeMutablePointer<Float>, _ x: UnsafePointer<Float>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = x[i].rounded(.down) } }
public func vvfloor(_ result: UnsafeMutablePointer<Double>, _ x: UnsafePointer<Double>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = x[i].rounded(.down) } }
public func vvceilf(_ result: UnsafeMutablePointer<Float>, _ x: UnsafePointer<Float>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = x[i].rounded(.up) } }
public func vvceil(_ result: UnsafeMutablePointer<Double>, _ x: UnsafePointer<Double>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = x[i].rounded(.up) } }
public func vvintf(_ result: UnsafeMutablePointer<Float>, _ x: UnsafePointer<Float>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = x[i].rounded(.towardZero) } }
public func vvint(_ result: UnsafeMutablePointer<Double>, _ x: UnsafePointer<Double>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = x[i].rounded(.towardZero) } }
public func vvnintf(_ result: UnsafeMutablePointer<Float>, _ x: UnsafePointer<Float>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = x[i].rounded(.toNearestOrEven) } }
public func vvnint(_ result: UnsafeMutablePointer<Double>, _ x: UnsafePointer<Double>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = x[i].rounded(.toNearestOrEven) } }
public func vvsinf(_ result: UnsafeMutablePointer<Float>, _ x: UnsafePointer<Float>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = sin(x[i]) } }
public func vvsin(_ result: UnsafeMutablePointer<Double>, _ x: UnsafePointer<Double>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = sin(x[i]) } }
public func vvcosf(_ result: UnsafeMutablePointer<Float>, _ x: UnsafePointer<Float>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = cos(x[i]) } }
public func vvcos(_ result: UnsafeMutablePointer<Double>, _ x: UnsafePointer<Double>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = cos(x[i]) } }
public func vvtanf(_ result: UnsafeMutablePointer<Float>, _ x: UnsafePointer<Float>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = tan(x[i]) } }
public func vvtan(_ result: UnsafeMutablePointer<Double>, _ x: UnsafePointer<Double>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = tan(x[i]) } }
public func vvasinf(_ result: UnsafeMutablePointer<Float>, _ x: UnsafePointer<Float>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = asin(x[i]) } }
public func vvasin(_ result: UnsafeMutablePointer<Double>, _ x: UnsafePointer<Double>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = asin(x[i]) } }
public func vvacosf(_ result: UnsafeMutablePointer<Float>, _ x: UnsafePointer<Float>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = acos(x[i]) } }
public func vvacos(_ result: UnsafeMutablePointer<Double>, _ x: UnsafePointer<Double>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = acos(x[i]) } }
public func vvatanf(_ result: UnsafeMutablePointer<Float>, _ x: UnsafePointer<Float>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = atan(x[i]) } }
public func vvatan(_ result: UnsafeMutablePointer<Double>, _ x: UnsafePointer<Double>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = atan(x[i]) } }
public func vvsinhf(_ result: UnsafeMutablePointer<Float>, _ x: UnsafePointer<Float>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = sinh(x[i]) } }
public func vvsinh(_ result: UnsafeMutablePointer<Double>, _ x: UnsafePointer<Double>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = sinh(x[i]) } }
public func vvcoshf(_ result: UnsafeMutablePointer<Float>, _ x: UnsafePointer<Float>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = cosh(x[i]) } }
public func vvcosh(_ result: UnsafeMutablePointer<Double>, _ x: UnsafePointer<Double>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = cosh(x[i]) } }
public func vvtanhf(_ result: UnsafeMutablePointer<Float>, _ x: UnsafePointer<Float>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = tanh(x[i]) } }
public func vvtanh(_ result: UnsafeMutablePointer<Double>, _ x: UnsafePointer<Double>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = tanh(x[i]) } }
public func vvasinhf(_ result: UnsafeMutablePointer<Float>, _ x: UnsafePointer<Float>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = asinh(x[i]) } }
public func vvasinh(_ result: UnsafeMutablePointer<Double>, _ x: UnsafePointer<Double>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = asinh(x[i]) } }
public func vvacoshf(_ result: UnsafeMutablePointer<Float>, _ x: UnsafePointer<Float>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = acosh(x[i]) } }
public func vvacosh(_ result: UnsafeMutablePointer<Double>, _ x: UnsafePointer<Double>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = acosh(x[i]) } }
public func vvatanhf(_ result: UnsafeMutablePointer<Float>, _ x: UnsafePointer<Float>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = atanh(x[i]) } }
public func vvatanh(_ result: UnsafeMutablePointer<Double>, _ x: UnsafePointer<Double>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = atanh(x[i]) } }

// The second vector comes last, except in `vvpow`, which takes the exponents first.
public func vvdivf(_ result: UnsafeMutablePointer<Float>, _ y: UnsafePointer<Float>, _ x: UnsafePointer<Float>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = y[i] / x[i] } }
public func vvdiv(_ result: UnsafeMutablePointer<Double>, _ y: UnsafePointer<Double>, _ x: UnsafePointer<Double>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = y[i] / x[i] } }
public func vvfmodf(_ result: UnsafeMutablePointer<Float>, _ y: UnsafePointer<Float>, _ x: UnsafePointer<Float>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = fmod(y[i], x[i]) } }
public func vvfmod(_ result: UnsafeMutablePointer<Double>, _ y: UnsafePointer<Double>, _ x: UnsafePointer<Double>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = fmod(y[i], x[i]) } }
public func vvremainderf(_ result: UnsafeMutablePointer<Float>, _ y: UnsafePointer<Float>, _ x: UnsafePointer<Float>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = remainder(y[i], x[i]) } }
public func vvremainder(_ result: UnsafeMutablePointer<Double>, _ y: UnsafePointer<Double>, _ x: UnsafePointer<Double>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = remainder(y[i], x[i]) } }
public func vvcopysignf(_ result: UnsafeMutablePointer<Float>, _ y: UnsafePointer<Float>, _ x: UnsafePointer<Float>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = copysign(y[i], x[i]) } }
public func vvcopysign(_ result: UnsafeMutablePointer<Double>, _ y: UnsafePointer<Double>, _ x: UnsafePointer<Double>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = copysign(y[i], x[i]) } }
public func vvatan2f(_ result: UnsafeMutablePointer<Float>, _ y: UnsafePointer<Float>, _ x: UnsafePointer<Float>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = atan2(y[i], x[i]) } }
public func vvatan2(_ result: UnsafeMutablePointer<Double>, _ y: UnsafePointer<Double>, _ x: UnsafePointer<Double>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = atan2(y[i], x[i]) } }
public func vvpowf(_ result: UnsafeMutablePointer<Float>, _ y: UnsafePointer<Float>, _ x: UnsafePointer<Float>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = pow(x[i], y[i]) } }
public func vvpow(_ result: UnsafeMutablePointer<Double>, _ y: UnsafePointer<Double>, _ x: UnsafePointer<Double>, _ count: UnsafePointer<Int32>) { for i in 0..<Int(count.pointee) { result[i] = pow(x[i], y[i]) } }
public func vvsincosf(_ sines: UnsafeMutablePointer<Float>, _ cosines: UnsafeMutablePointer<Float>, _ x: UnsafePointer<Float>, _ count: UnsafePointer<Int32>) {
    for i in 0..<Int(count.pointee) { (sines[i], cosines[i]) = (sin(x[i]), cos(x[i])) }
}
public func vvsincos(_ sines: UnsafeMutablePointer<Double>, _ cosines: UnsafeMutablePointer<Double>, _ x: UnsafePointer<Double>, _ count: UnsafePointer<Int32>) {
    for i in 0..<Int(count.pointee) { (sines[i], cosines[i]) = (sin(x[i]), cos(x[i])) }
}

public enum vForce {
    public static func sqrt(_ vector: some Collection<Float>) -> [Float] { vector.map { $0.squareRoot() } }
    public static func sqrt(_ vector: some Collection<Double>) -> [Double] { vector.map { $0.squareRoot() } }
    public static func rsqrt(_ vector: some Collection<Float>) -> [Float] { vector.map { 1 / $0.squareRoot() } }
    public static func rsqrt(_ vector: some Collection<Double>) -> [Double] { vector.map { 1 / $0.squareRoot() } }
    public static func reciprocal(_ vector: some Collection<Float>) -> [Float] { vector.map { 1 / $0 } }
    public static func reciprocal(_ vector: some Collection<Double>) -> [Double] { vector.map { 1 / $0 } }
    public static func floor(_ vector: some Collection<Float>) -> [Float] { vector.map { $0.rounded(.down) } }
    public static func floor(_ vector: some Collection<Double>) -> [Double] { vector.map { $0.rounded(.down) } }
    public static func ceil(_ vector: some Collection<Float>) -> [Float] { vector.map { $0.rounded(.up) } }
    public static func ceil(_ vector: some Collection<Double>) -> [Double] { vector.map { $0.rounded(.up) } }
    public static func trunc(_ vector: some Collection<Float>) -> [Float] { vector.map { $0.rounded(.towardZero) } }
    public static func trunc(_ vector: some Collection<Double>) -> [Double] { vector.map { $0.rounded(.towardZero) } }
    public static func nearestInteger(_ vector: some Collection<Float>) -> [Float] { vector.map { $0.rounded(.toNearestOrEven) } }
    public static func nearestInteger(_ vector: some Collection<Double>) -> [Double] { vector.map { $0.rounded(.toNearestOrEven) } }
    public static func exp(_ vector: some Collection<Float>) -> [Float] { vector.map { Foundation.exp($0) } }
    public static func exp(_ vector: some Collection<Double>) -> [Double] { vector.map { Foundation.exp($0) } }
    public static func exp2(_ vector: some Collection<Float>) -> [Float] { vector.map { Foundation.exp2($0) } }
    public static func exp2(_ vector: some Collection<Double>) -> [Double] { vector.map { Foundation.exp2($0) } }
    public static func expm1(_ vector: some Collection<Float>) -> [Float] { vector.map { Foundation.expm1($0) } }
    public static func expm1(_ vector: some Collection<Double>) -> [Double] { vector.map { Foundation.expm1($0) } }
    public static func log(_ vector: some Collection<Float>) -> [Float] { vector.map { Foundation.log($0) } }
    public static func log(_ vector: some Collection<Double>) -> [Double] { vector.map { Foundation.log($0) } }
    public static func log2(_ vector: some Collection<Float>) -> [Float] { vector.map { Foundation.log2($0) } }
    public static func log2(_ vector: some Collection<Double>) -> [Double] { vector.map { Foundation.log2($0) } }
    public static func log10(_ vector: some Collection<Float>) -> [Float] { vector.map { Foundation.log10($0) } }
    public static func log10(_ vector: some Collection<Double>) -> [Double] { vector.map { Foundation.log10($0) } }
    public static func log1p(_ vector: some Collection<Float>) -> [Float] { vector.map { Foundation.log1p($0) } }
    public static func log1p(_ vector: some Collection<Double>) -> [Double] { vector.map { Foundation.log1p($0) } }
    public static func sin(_ vector: some Collection<Float>) -> [Float] { vector.map { Foundation.sin($0) } }
    public static func sin(_ vector: some Collection<Double>) -> [Double] { vector.map { Foundation.sin($0) } }
    public static func cos(_ vector: some Collection<Float>) -> [Float] { vector.map { Foundation.cos($0) } }
    public static func cos(_ vector: some Collection<Double>) -> [Double] { vector.map { Foundation.cos($0) } }
    public static func tan(_ vector: some Collection<Float>) -> [Float] { vector.map { Foundation.tan($0) } }
    public static func tan(_ vector: some Collection<Double>) -> [Double] { vector.map { Foundation.tan($0) } }
    public static func asin(_ vector: some Collection<Float>) -> [Float] { vector.map { Foundation.asin($0) } }
    public static func asin(_ vector: some Collection<Double>) -> [Double] { vector.map { Foundation.asin($0) } }
    public static func acos(_ vector: some Collection<Float>) -> [Float] { vector.map { Foundation.acos($0) } }
    public static func acos(_ vector: some Collection<Double>) -> [Double] { vector.map { Foundation.acos($0) } }
    public static func atan(_ vector: some Collection<Float>) -> [Float] { vector.map { Foundation.atan($0) } }
    public static func atan(_ vector: some Collection<Double>) -> [Double] { vector.map { Foundation.atan($0) } }
    public static func sinh(_ vector: some Collection<Float>) -> [Float] { vector.map { Foundation.sinh($0) } }
    public static func sinh(_ vector: some Collection<Double>) -> [Double] { vector.map { Foundation.sinh($0) } }
    public static func cosh(_ vector: some Collection<Float>) -> [Float] { vector.map { Foundation.cosh($0) } }
    public static func cosh(_ vector: some Collection<Double>) -> [Double] { vector.map { Foundation.cosh($0) } }
    public static func tanh(_ vector: some Collection<Float>) -> [Float] { vector.map { Foundation.tanh($0) } }
    public static func tanh(_ vector: some Collection<Double>) -> [Double] { vector.map { Foundation.tanh($0) } }
    public static func asinh(_ vector: some Collection<Float>) -> [Float] { vector.map { Foundation.asinh($0) } }
    public static func asinh(_ vector: some Collection<Double>) -> [Double] { vector.map { Foundation.asinh($0) } }
    public static func acosh(_ vector: some Collection<Float>) -> [Float] { vector.map { Foundation.acosh($0) } }
    public static func acosh(_ vector: some Collection<Double>) -> [Double] { vector.map { Foundation.acosh($0) } }
    public static func atanh(_ vector: some Collection<Float>) -> [Float] { vector.map { Foundation.atanh($0) } }
    public static func atanh(_ vector: some Collection<Double>) -> [Double] { vector.map { Foundation.atanh($0) } }
    public static func pow(bases: some Collection<Float>, exponents: some Collection<Float>) -> [Float] { zip(bases, exponents).map { Foundation.pow($0, $1) } }
    public static func pow(bases: some Collection<Double>, exponents: some Collection<Double>) -> [Double] { zip(bases, exponents).map { Foundation.pow($0, $1) } }
}
