import struct Foundation.CGFloat

/// In a file of its own, so that only apps that animate a CGFloat load full Foundation.
extension CGFloat: VectorArithmetic, Animatable {
    public mutating func scale(by rhs: Double) { self *= CGFloat(rhs) }
    public var magnitudeSquared: Double { Double(self * self) }
}
