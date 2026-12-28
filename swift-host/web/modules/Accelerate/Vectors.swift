@_silgen_name("vphone_report") private func report(_ call: String, _ note: String)

private func localVectors() {
    report("vDSP", "local Float operations, no Accelerate runtime")
}

public enum vDSP {
    private static func combine(_ a: some Collection<Float>, _ b: some Collection<Float>,
                                _ operation: (Float, Float) -> Float) -> [Float] {
        localVectors()
        precondition(a.count == b.count)
        return zip(a, b).map(operation)
    }

    public static func add(_ a: some Collection<Float>, _ b: some Collection<Float>) -> [Float] {
        combine(a, b, +)
    }

    public static func subtract(_ a: some Collection<Float>, _ b: some Collection<Float>) -> [Float] {
        combine(a, b, -)
    }

    public static func multiply(_ a: some Collection<Float>, _ b: some Collection<Float>) -> [Float] {
        combine(a, b, *)
    }

    private static func write(_ values: [Float], into result: inout some MutableCollection<Float>) {
        precondition(result.count == values.count)
        for (index, value) in zip(result.indices, values) { result[index] = value }
    }

    public static func add(_ a: some Collection<Float>, _ b: some Collection<Float>,
                           result: inout some MutableCollection<Float>) {
        write(add(a, b), into: &result)
    }

    public static func subtract(_ a: some Collection<Float>, _ b: some Collection<Float>,
                                result: inout some MutableCollection<Float>) {
        write(subtract(a, b), into: &result)
    }

    public static func multiply(_ scalar: Float, _ values: some Collection<Float>,
                                result: inout some MutableCollection<Float>) {
        localVectors()
        write(values.map { $0 * scalar }, into: &result)
    }

    public static func sum(_ values: some Collection<Float>) -> Float {
        localVectors()
        return values.reduce(0, +)
    }

    public static func slidingWindowSum(_ values: [Float], usingWindowLength length: Int) -> [Float] {
        localVectors()
        guard length > 0, length <= values.count else { return [] }
        var sum = values.prefix(length).reduce(0, +)
        var output = [sum]
        for end in length..<values.count {
            sum += values[end] - values[end - length]
            output.append(sum)
        }
        return output
    }
}

public typealias vDSP_Stride = Int
public typealias vDSP_Length = UInt

public func vDSP_vqint(_ table: UnsafePointer<Float>, _ offsets: UnsafePointer<Float>, _ inputStride: vDSP_Stride,
                       _ result: UnsafeMutablePointer<Float>, _ outputStride: vDSP_Stride,
                       _ count: vDSP_Length, _ tableCount: vDSP_Length) {
    localVectors()
    precondition(tableCount >= 3)
    for i in 0..<Int(count) {
        let x = offsets[i * inputStride]
        let center = max(1, Int(x))
        precondition(center < Int(tableCount) - 1)
        let offset = x - Float(center)
        let left = table[center - 1], middle = table[center], right = table[center + 1]
        let slope = (right - left) / 2
        let curvature = (right + left) / 2 - middle
        result[i * outputStride] = middle + offset * (slope + offset * curvature)
    }
}
