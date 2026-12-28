public protocol VectorArithmetic: AdditiveArithmetic {
    mutating func scale(by rhs: Double)
    var magnitudeSquared: Double { get }
}
extension VectorArithmetic {
    public func scaled(by rhs: Double) -> Self {
        var result = self
        result.scale(by: rhs)
        return result
    }
    public mutating func interpolate(towards other: Self, amount: Double) { self += (other - self).scaled(by: amount) }
    public func interpolated(towards other: Self, amount: Double) -> Self { self + (other - self).scaled(by: amount) }
}
extension Double: VectorArithmetic, Animatable {
    public mutating func scale(by rhs: Double) { self *= rhs }
    public var magnitudeSquared: Double { self * self }
}
extension Float: VectorArithmetic, Animatable {
    public mutating func scale(by rhs: Double) { self *= Float(rhs) }
    public var magnitudeSquared: Double { Double(self * self) }
}

public struct EmptyAnimatableData: VectorArithmetic, Sendable {
    public init() {}
    public static var zero: Self { Self() }
    public static func + (a: Self, b: Self) -> Self { a }
    public static func - (a: Self, b: Self) -> Self { a }
    public mutating func scale(by rhs: Double) {}
    public var magnitudeSquared: Double { 0 }
}

public struct AnimatablePair<First: VectorArithmetic, Second: VectorArithmetic>: VectorArithmetic, Animatable {
    public var first: First
    public var second: Second
    @_alwaysEmitIntoClient public init(_ first: First, _ second: Second) {
        _needs(First.self)
        _needs(Second.self)
        self.init(first: first, second: second)
    }
    @usableFromInline init(first: First, second: Second) { (self.first, self.second) = (first, second) }
    public static var zero: Self { Self(first: .zero, second: .zero) }
    public static func + (a: Self, b: Self) -> Self { Self(first: a.first + b.first, second: a.second + b.second) }
    public static func - (a: Self, b: Self) -> Self { Self(first: a.first - b.first, second: a.second - b.second) }
    public mutating func scale(by rhs: Double) {
        first.scale(by: rhs)
        second.scale(by: rhs)
    }
    public var magnitudeSquared: Double { first.magnitudeSquared + second.magnitudeSquared }
}
extension AnimatablePair: Sendable where First: Sendable, Second: Sendable {}

/// A view, modifier or shape with numbers that move by themselves. Its body runs again for each moment that a check asks for.
public protocol Animatable {
    associatedtype AnimatableData: VectorArithmetic = EmptyAnimatableData
    var animatableData: AnimatableData { get set }
}
extension Animatable where Self: VectorArithmetic {
    public var animatableData: Self { get { self } set { self = newValue } }
}
extension Animatable where AnimatableData == EmptyAnimatableData {
    public var animatableData: EmptyAnimatableData { get { EmptyAnimatableData() } set {} }
}
public protocol AnimatableModifier: Animatable, ViewModifier {}

/// A call from the app's own code makes the linker take the file in which this type gets its conformance, such as
/// AnimatableCGFloat.swift. An app that only names a generic type would look for it at run time and crash.
@_optimize(none) @inline(never) public func _needs<Value: VectorArithmetic>(_ type: Value.Type) {}
