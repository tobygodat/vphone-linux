import FoundationEssentials

public enum TimelineScheduleMode: Hashable, Sendable { case normal, lowFrequency }

public protocol TimelineSchedule {
    typealias Mode = TimelineScheduleMode
    associatedtype Entries: Sequence where Entries.Element == Date
    func entries(from startDate: Date, mode: Mode) -> Entries
}

/// Dates that are a fixed time apart.
public struct EvenlySpacedDates: Sequence, IteratorProtocol, Sendable {
    var upcoming: Date?
    let interval: Double
    public mutating func next() -> Date? {
        defer { upcoming = interval > 0 ? upcoming?.addingTimeInterval(interval) : nil }
        return upcoming
    }
}

public struct PeriodicTimelineSchedule: TimelineSchedule, Sendable {
    let start: Date, interval: Double
    public init(from startDate: Date, by interval: TimeInterval) { (start, self.interval) = (startDate, interval) }
    public func entries(from startDate: Date, mode: Mode) -> EvenlySpacedDates {
        let rounds = interval > 0 ? (startDate.timeIntervalSince(start) / interval).rounded(.down) : 0
        return EvenlySpacedDates(upcoming: start.addingTimeInterval(max(0, rounds) * interval), interval: interval)
    }
}

public struct EveryMinuteTimelineSchedule: TimelineSchedule, Sendable {
    public init() {}
    public func entries(from startDate: Date, mode: Mode) -> EvenlySpacedDates {
        let minute = (startDate.timeIntervalSinceReferenceDate / 60).rounded(.down) * 60
        return EvenlySpacedDates(upcoming: Date(timeIntervalSinceReferenceDate: minute), interval: 60)
    }
}

public struct ExplicitTimelineSchedule<Entries: Sequence>: TimelineSchedule where Entries.Element == Date {
    let dates: Entries
    public init(_ dates: Entries) { self.dates = dates }
    public func entries(from startDate: Date, mode: Mode) -> Entries { dates }
}

public struct AnimationTimelineSchedule: TimelineSchedule, Sendable {
    let interval: Double, paused: Bool
    public init(minimumInterval: Double? = nil, paused: Bool = false) { (interval, self.paused) = (max(minimumInterval ?? 0, 1.0 / 60), paused) }
    public func entries(from start: Date, mode: Mode) -> EvenlySpacedDates { EvenlySpacedDates(upcoming: start, interval: paused ? 0 : interval) }
}

extension TimelineSchedule where Self == PeriodicTimelineSchedule {
    public static func periodic(from startDate: Date, by interval: TimeInterval) -> Self { Self(from: startDate, by: interval) }
}
extension TimelineSchedule where Self == EveryMinuteTimelineSchedule {
    public static var everyMinute: Self { Self() }
}
extension TimelineSchedule where Self == AnimationTimelineSchedule {
    public static var animation: Self { Self() }
    public static func animation(minimumInterval: Double? = nil, paused: Bool = false) -> Self { Self(minimumInterval: minimumInterval, paused: paused) }
}
extension TimelineSchedule {
    public static func explicit<S: Sequence>(_ dates: S) -> Self where Self == ExplicitTimelineSchedule<S>, S.Element == Date { Self(dates) }
}

public typealias TimelineViewDefaultContext = TimelineView<EveryMinuteTimelineSchedule, Never>.Context

/// Builds its content again at each date of a schedule. Its time is the virtual clock of Motion.swift.
@preconcurrency @MainActor public struct TimelineView<Schedule: TimelineSchedule, Content> {
    public struct Context {
        public enum Cadence: Int, Comparable, Sendable {
            case live, seconds, minutes
            public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
        }
        public let date: Date
        public let cadence: Cadence
        public func invalidateTimelineContent() {}
    }
    let schedule: Schedule
    let content: (TimelineViewDefaultContext) -> Content
    @State private var alarm = Alarm()
}

/// Wakes a view at a date of the virtual clock.
@MainActor final class Alarm: Outside {
    private static let start = Date()
    #if VPHONE_EVENTUALLY
    var now: Date { Self.start.addingTimeInterval(Motion.clock) }

    func set(_ date: Date?) {
        watch()
        Motion.alarms[ObjectIdentifier(self)] = date?.timeIntervalSince(Self.start)
    }
    override func look() -> Bool {
        guard let due = Motion.alarms[ObjectIdentifier(self)], due <= Motion.clock else { return false }
        Motion.alarms[ObjectIdentifier(self)] = nil
        return true
    }
    isolated deinit { Motion.alarms[ObjectIdentifier(self)] = nil }
    #else
    var now: Date { Self.start }
    func set(_ date: Date?) {}
    #endif
}

extension TimelineView: View where Content: View {
    public init(_ schedule: Schedule, @ViewBuilder content: @escaping (TimelineViewDefaultContext) -> Content) {
        (self.schedule, self.content) = (schedule, content)
    }

    public var body: some View {
        let now = alarm.now
        var dates = schedule.entries(from: now, mode: .normal).makeIterator()
        var (date, next) = (dates.next() ?? now, dates.next())
        while let due = next, due <= now { (date, next) = (due, dates.next()) }
        alarm.set(date > now ? date : next)
        return content(.init(date: date, cadence: cadence))
    }

    private var cadence: TimelineViewDefaultContext.Cadence {
        switch schedule {
        case is AnimationTimelineSchedule: .live
        case let periodic as PeriodicTimelineSchedule: periodic.interval < 1 ? .live : periodic.interval < 60 ? .seconds : .minutes
        default: .minutes
        }
    }
}
