@_exported import Foundation

public typealias CMTimeValue = Int64
public typealias CMTimeScale = Int32

/// A whole number of parts of a second.
public struct CMTime: Hashable, Comparable, Sendable {
    private enum Kind: Int { case negativeInfinity, number, positiveInfinity, indefinite, invalid }
    public var value: CMTimeValue
    public var timescale: CMTimeScale
    private var kind = Kind.number

    public init() { (value, timescale, kind) = (0, 0, .invalid) }
    public init(value: CMTimeValue, timescale: CMTimeScale) {
        (self.value, self.timescale) = (value, timescale)
        if timescale <= 0 { kind = .invalid }
    }
    public init(seconds: Double, preferredTimescale: CMTimeScale) {
        guard seconds.isFinite, preferredTimescale > 0 else {
            self.init(seconds.isNaN || preferredTimescale <= 0 ? .invalid : seconds > 0 ? .positiveInfinity : .negativeInfinity)
            return
        }
        let parts = (seconds * Double(preferredTimescale)).rounded()
        self.init(value: abs(parts) < 9e18 ? CMTimeValue(parts) : 0, timescale: preferredTimescale)
    }
    private init(_ kind: Kind) { (value, timescale, self.kind) = (0, 0, kind) }

    public static let zero = CMTime(value: 0, timescale: 1), invalid = CMTime(.invalid), indefinite = CMTime(.indefinite)
    public static let positiveInfinity = CMTime(.positiveInfinity), negativeInfinity = CMTime(.negativeInfinity)

    public var seconds: Double {
        switch kind {
        case .number: Double(value) / Double(timescale)
        case .positiveInfinity: .infinity
        case .negativeInfinity: -.infinity
        case .indefinite, .invalid: .nan
        }
    }
    public var isValid: Bool { kind != .invalid }
    public var isNumeric: Bool { kind == .number }
    public var isIndefinite: Bool { kind == .indefinite }
    public var isPositiveInfinity: Bool { kind == .positiveInfinity }
    public var isNegativeInfinity: Bool { kind == .negativeInfinity }

    /// Both values in parts that fit the two times.
    private func shared(_ other: CMTime) -> (Int64, Int64, CMTimeScale) {
        var (a, b) = (Int64(timescale), Int64(other.timescale))
        while b != 0 { (a, b) = (b, a % b) }
        let both = Int64(timescale) / a * Int64(other.timescale)
        let scale = both <= Int64(CMTimeScale.max) ? CMTimeScale(both) : max(timescale, other.timescale)
        return (converted(to: scale).value, other.converted(to: scale).value, scale)
    }
    private func converted(to scale: CMTimeScale) -> CMTime {
        scale % timescale == 0 ? CMTime(value: value &* Int64(scale / timescale), timescale: scale) : CMTime(seconds: seconds, preferredTimescale: scale)
    }
    public func convertScale(_ newTimescale: CMTimeScale, method: CMTimeRoundingMethod) -> CMTime { isNumeric ? converted(to: newTimescale) : self }

    public static func == (a: CMTime, b: CMTime) -> Bool { a.kind == b.kind && (a.kind != .number || a.seconds == b.seconds) }
    public static func < (a: CMTime, b: CMTime) -> Bool {
        a.kind == .number && b.kind == .number ? a.seconds < b.seconds : a.kind.rawValue < b.kind.rawValue
    }
    public func hash(into hasher: inout Hasher) {
        hasher.combine(kind)
        if kind == .number { hasher.combine(seconds) }
    }
    public static func + (a: CMTime, b: CMTime) -> CMTime {
        guard a.isNumeric, b.isNumeric else { return a.isNumeric ? b : b.isNumeric || a == b ? a : .invalid }
        let (left, right, scale) = a.shared(b)
        return CMTime(value: left &+ right, timescale: scale)
    }
    public static func - (a: CMTime, b: CMTime) -> CMTime {
        switch b.kind {
        case .number: a + CMTime(value: -b.value, timescale: b.timescale)
        case .positiveInfinity: a + .negativeInfinity
        case .negativeInfinity: a + .positiveInfinity
        case .indefinite, .invalid: a + b
        }
    }
}
public enum CMTimeRoundingMethod: UInt32, Sendable { case roundHalfAwayFromZero = 1, roundTowardZero, roundAwayFromZero, quickTime, roundTowardPositiveInfinity, roundTowardNegativeInfinity }

public func CMTimeMake(value: Int64, timescale: Int32) -> CMTime { CMTime(value: value, timescale: timescale) }
public func CMTimeMakeWithSeconds(_ seconds: Double, preferredTimescale: Int32) -> CMTime { CMTime(seconds: seconds, preferredTimescale: preferredTimescale) }
public func CMTimeGetSeconds(_ time: CMTime) -> Double { time.seconds }
public func CMTimeAdd(_ lhs: CMTime, _ rhs: CMTime) -> CMTime { lhs + rhs }
public func CMTimeMultiply(_ time: CMTime, multiplier: Int32) -> CMTime {
    time.isNumeric ? CMTime(value: time.value * Int64(multiplier), timescale: time.timescale) : time
}
public func CMTimeMinimum(_ time1: CMTime, _ time2: CMTime) -> CMTime { min(time1, time2) }
public func CMTimeMaximum(_ time1: CMTime, _ time2: CMTime) -> CMTime { max(time1, time2) }
public func CMTimeSubtract(_ lhs: CMTime, _ rhs: CMTime) -> CMTime { lhs - rhs }
public func CMTimeCompare(_ time1: CMTime, _ time2: CMTime) -> Int32 { time1 < time2 ? -1 : time1 == time2 ? 0 : 1 }

public struct CMTimeRange: Hashable, Sendable {
    public var start: CMTime
    public var duration: CMTime
    public init(start: CMTime, duration: CMTime) { (self.start, self.duration) = (start, duration) }
    public init(start: CMTime, end: CMTime) { (self.start, duration) = (start, end - start) }
    public static let zero = Self(start: .zero, duration: .zero), invalid = Self(start: .invalid, duration: .invalid)
    public var end: CMTime { start + duration }
    public var isValid: Bool { start.isValid && duration.isValid }
    public var isEmpty: Bool { duration == .zero }
    public func containsTime(_ time: CMTime) -> Bool { time >= start && time < end }
}
public func CMTimeRangeMake(start: CMTime, duration: CMTime) -> CMTimeRange { CMTimeRange(start: start, duration: duration) }
