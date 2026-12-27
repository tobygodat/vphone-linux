import Dispatch
import Foundation

// DispatchQueue, RunLoop and OperationQueue as schedulers. Immediate work goes to the real queue, so it keeps
// its place among the app's own blocks. Later work waits on CombineClock.

extension DispatchQueue: Scheduler {
    public struct SchedulerTimeType: Strideable, Codable, Hashable, Sendable {
        public var dispatchTime: DispatchTime
        public init(_ time: DispatchTime) { dispatchTime = time }
        public init(from decoder: any Decoder) throws {
            dispatchTime = DispatchTime(uptimeNanoseconds: try decoder.singleValueContainer().decode(UInt64.self))
        }
        public func encode(to encoder: any Encoder) throws {
            var container = encoder.singleValueContainer()
            try container.encode(dispatchTime.uptimeNanoseconds)
        }
        public static func == (a: Self, b: Self) -> Bool { a.dispatchTime == b.dispatchTime }
        public static func < (a: Self, b: Self) -> Bool { a.dispatchTime < b.dispatchTime }
        public func hash(into hasher: inout Hasher) { hasher.combine(dispatchTime.uptimeNanoseconds) }
        public func distance(to other: Self) -> Stride {
            let (from, to) = (dispatchTime.uptimeNanoseconds, other.dispatchTime.uptimeNanoseconds)
            guard let gap = Int(exactly: from < to ? to - from : from - to) else { return Stride(nanoseconds: .max) }
            return Stride(nanoseconds: from < to ? gap : -gap)
        }
        public func advanced(by n: Stride) -> Self { Self(dispatchTime + n.timeInterval) }

        public struct Stride: SchedulerTimeIntervalConvertible, Comparable, SignedNumeric, ExpressibleByFloatLiteral,
                              Hashable, Codable, Sendable {
            private enum CodingKeys: String, CodingKey { case magnitude = "_nanoseconds" }
            /// Nanoseconds.
            public var magnitude: Int
            public var timeInterval: DispatchTimeInterval { .nanoseconds(magnitude) }
            init(nanoseconds: Int) { magnitude = nanoseconds }
            private init(seconds: Double) { magnitude = seconds >= 9.2e9 ? .max : seconds <= -9.2e9 ? .min : Int((seconds * 1e9).rounded()) }
            public init(_ timeInterval: DispatchTimeInterval) {
                switch timeInterval {
                case .seconds(let value): self = .seconds(value)
                case .milliseconds(let value): self = .milliseconds(value)
                case .microseconds(let value): self = .microseconds(value)
                case .nanoseconds(let value): self = .nanoseconds(value)
                default: magnitude = .max
                }
            }
            public init(integerLiteral value: Int) { self = .seconds(value) }
            public init(floatLiteral value: Double) { self = .seconds(value) }
            public init?<T: BinaryInteger>(exactly source: T) {
                guard let value = Int(exactly: source) else { return nil }
                self = .seconds(value)
            }
            public static func < (a: Self, b: Self) -> Bool { a.magnitude < b.magnitude }
            public static func + (a: Self, b: Self) -> Self { Self(nanoseconds: a.magnitude + b.magnitude) }
            public static func - (a: Self, b: Self) -> Self { Self(nanoseconds: a.magnitude - b.magnitude) }
            /// In seconds, so that `.milliseconds(500) * 3` is a second and a half.
            public static func * (a: Self, b: Self) -> Self {
                Self(seconds: Double(a.magnitude) * Double(b.magnitude) / 1e18)
            }
            public static func += (a: inout Self, b: Self) { a = a + b }
            public static func -= (a: inout Self, b: Self) { a = a - b }
            public static func *= (a: inout Self, b: Self) { a = a * b }
            public static func seconds(_ s: Int) -> Self { Self(nanoseconds: scaled(s, 1_000_000_000)) }
            public static func seconds(_ s: Double) -> Self { Self(seconds: s) }
            public static func milliseconds(_ ms: Int) -> Self { Self(nanoseconds: scaled(ms, 1_000_000)) }
            public static func microseconds(_ us: Int) -> Self { Self(nanoseconds: scaled(us, 1000)) }
            public static func nanoseconds(_ ns: Int) -> Self { Self(nanoseconds: ns) }
            private static func scaled(_ value: Int, _ factor: Int) -> Int {
                let (result, overflow) = value.multipliedReportingOverflow(by: factor)
                return overflow ? (value > 0 ? .max : .min) : result
            }
        }
    }

    public struct SchedulerOptions {
        public var qos: DispatchQoS
        public var flags: DispatchWorkItemFlags
        public var group: DispatchGroup?
        public init(qos: DispatchQoS = .unspecified, flags: DispatchWorkItemFlags = [], group: DispatchGroup? = nil) {
            (self.qos, self.flags, self.group) = (qos, flags, group)
        }
    }

    public var now: SchedulerTimeType { SchedulerTimeType(CombineClock.shared.dispatchNow) }
    public var minimumTolerance: SchedulerTimeType.Stride { .nanoseconds(0) }

    public func schedule(options: SchedulerOptions?, _ action: @escaping () -> Void) {
        let work = Work(action)
        async(group: options?.group, qos: options?.qos ?? .unspecified, flags: options?.flags ?? []) { work.run() }
    }
    public func schedule(after date: SchedulerTimeType, tolerance: SchedulerTimeType.Stride, options: SchedulerOptions?,
                         _ action: @escaping () -> Void) {
        _ = CombineClock.shared.schedule(at: date.dispatchTime) { self.deliver(options, action) }
    }
    public func schedule(after date: SchedulerTimeType, interval: SchedulerTimeType.Stride,
                         tolerance: SchedulerTimeType.Stride, options: SchedulerOptions?,
                         _ action: @escaping () -> Void) -> any Cancellable {
        CombineClock.shared.schedule(at: date.dispatchTime, every: interval.magnitude) { self.deliver(options, action) }
    }
    /// The clock already runs on the main thread, so main-queue work needs no second hop.
    /// Each use of DispatchQueue.main makes a new object on Linux, so this compares labels.
    private func deliver(_ options: SchedulerOptions?, _ action: @escaping () -> Void) {
        if label == DispatchQueue.main.label { action() } else { schedule(options: options, action) }
    }
}

/// An interval in seconds for one kind of scheduler.
public struct CombineSeconds<Context>: SchedulerTimeIntervalConvertible, Comparable, SignedNumeric, ExpressibleByFloatLiteral,
                              Hashable, Codable, Sendable {
    public var magnitude: TimeInterval
    public var timeInterval: TimeInterval { magnitude }
    public init(_ timeInterval: TimeInterval) { magnitude = timeInterval }
    public init(integerLiteral value: TimeInterval) { magnitude = value }
    public init(floatLiteral value: TimeInterval) { magnitude = value }
    public init?<T: BinaryInteger>(exactly source: T) {
        guard let value = TimeInterval(exactly: source) else { return nil }
        magnitude = value
    }
    public static func < (a: Self, b: Self) -> Bool { a.magnitude < b.magnitude }
    public static func + (a: Self, b: Self) -> Self { Self(a.magnitude + b.magnitude) }
    public static func - (a: Self, b: Self) -> Self { Self(a.magnitude - b.magnitude) }
    public static func * (a: Self, b: Self) -> Self { Self(a.magnitude * b.magnitude) }
    public static func += (a: inout Self, b: Self) { a = a + b }
    public static func -= (a: inout Self, b: Self) { a = a - b }
    public static func *= (a: inout Self, b: Self) { a = a * b }
    public static func seconds(_ s: Int) -> Self { Self(Double(s)) }
    public static func seconds(_ s: Double) -> Self { Self(s) }
    public static func milliseconds(_ ms: Int) -> Self { Self(Double(ms) / 1e3) }
    public static func microseconds(_ us: Int) -> Self { Self(Double(us) / 1e6) }
    public static func nanoseconds(_ ns: Int) -> Self { Self(Double(ns) / 1e9) }
}

extension RunLoop: Scheduler {
    public struct SchedulerTimeType: Strideable, Codable, Hashable, Sendable {
        public typealias Stride = CombineSeconds<RunLoop>
        public var date: Date
        public init(_ date: Date) { self.date = date }
        public func distance(to other: Self) -> Stride { Stride(other.date.timeIntervalSince(date)) }
        public func advanced(by n: Stride) -> Self { Self(date.addingTimeInterval(n.timeInterval)) }
    }
    public struct SchedulerOptions {}

    public var now: SchedulerTimeType { SchedulerTimeType(CombineClock.shared.dateNow) }
    public var minimumTolerance: SchedulerTimeType.Stride { 0 }

    public func schedule(options: SchedulerOptions?, _ action: @escaping () -> Void) {
        let work = Work(action)
        perform { work.run() }
    }
    public func schedule(after date: SchedulerTimeType, tolerance: SchedulerTimeType.Stride, options: SchedulerOptions?,
                         _ action: @escaping () -> Void) {
        _ = CombineClock.shared.schedule(at: date.date) { self.deliver(action) }
    }
    public func schedule(after date: SchedulerTimeType, interval: SchedulerTimeType.Stride,
                         tolerance: SchedulerTimeType.Stride, options: SchedulerOptions?,
                         _ action: @escaping () -> Void) -> any Cancellable {
        CombineClock.shared.schedule(at: date.date, every: interval.timeInterval) { self.deliver(action) }
    }
    private func deliver(_ action: @escaping () -> Void) {
        if self === RunLoop.main { action() } else { schedule(options: nil, action) }
    }
}

extension OperationQueue: Scheduler {
    public struct SchedulerTimeType: Strideable, Codable, Hashable, Sendable {
        public typealias Stride = CombineSeconds<OperationQueue>
        public var date: Date
        public init(_ date: Date) { self.date = date }
        public func distance(to other: Self) -> Stride { Stride(other.date.timeIntervalSince(date)) }
        public func advanced(by n: Stride) -> Self { Self(date.addingTimeInterval(n.timeInterval)) }
    }
    public struct SchedulerOptions {}

    public var now: SchedulerTimeType { SchedulerTimeType(CombineClock.shared.dateNow) }
    public var minimumTolerance: SchedulerTimeType.Stride { 0 }

    public func schedule(options: SchedulerOptions?, _ action: @escaping () -> Void) {
        let work = Work(action)
        addOperation { work.run() }
    }
    public func schedule(after date: SchedulerTimeType, tolerance: SchedulerTimeType.Stride, options: SchedulerOptions?,
                         _ action: @escaping () -> Void) {
        _ = CombineClock.shared.schedule(at: date.date) { self.schedule(options: options, action) }
    }
    public func schedule(after date: SchedulerTimeType, interval: SchedulerTimeType.Stride,
                         tolerance: SchedulerTimeType.Stride, options: SchedulerOptions?,
                         _ action: @escaping () -> Void) -> any Cancellable {
        CombineClock.shared.schedule(at: date.date, every: interval.timeInterval) { self.schedule(options: options, action) }
    }
}
