import FoundationEssentials

public enum TimelineScheduleMode: Sendable { case normal, lowFrequency }

/// The dates at which a `TimelineView` builds its content again.
public protocol TimelineSchedule {
    associatedtype Entries: Sequence where Entries.Element == Date
    typealias Mode = TimelineScheduleMode
    /// The entry in force at the start date, then the later ones.
    func entries(from startDate: Date, mode: Mode) -> Entries
}

public struct PeriodicTimelineSchedule: TimelineSchedule, Sendable {
    let start: Date
    let interval: TimeInterval

    public init(from startDate: Date, by interval: TimeInterval) {
        start = startDate
        self.interval = interval
    }

    public func entries(from startDate: Date, mode: Mode) -> UnfoldFirstSequence<Date> {
        let interval = max(interval, 0.001)
        let passed = (startDate.timeIntervalSince(start) / interval).rounded(.down)
        return sequence(first: start.addingTimeInterval(max(0, passed) * interval)) { $0.addingTimeInterval(interval) }
    }
}

public struct EveryMinuteTimelineSchedule: TimelineSchedule, Sendable {
    public init() {}

    public func entries(from startDate: Date, mode: Mode) -> UnfoldFirstSequence<Date> {
        PeriodicTimelineSchedule(from: Date(timeIntervalSinceReferenceDate: 0), by: 60).entries(from: startDate, mode: mode)
    }
}

public struct ExplicitTimelineSchedule<Entries: Sequence>: TimelineSchedule where Entries.Element == Date {
    let dates: Entries
    public init(_ dates: Entries) { self.dates = dates }
    public func entries(from startDate: Date, mode: Mode) -> Entries { dates }
}

public struct AnimationTimelineSchedule: TimelineSchedule, Sendable {
    let interval: Double
    let isPaused: Bool

    public init(minimumInterval: Double? = nil, paused: Bool = false) {
        interval = max(minimumInterval ?? 0, 1.0 / 60)
        isPaused = paused
    }

    public func entries(from startDate: Date, mode: Mode) -> UnfoldFirstSequence<Date> {
        let step = isPaused ? nil : interval
        return sequence(first: startDate) { date in step.map { date.addingTimeInterval($0) } }
    }
}

extension TimelineSchedule where Self == PeriodicTimelineSchedule {
    public static func periodic(from startDate: Date, by interval: TimeInterval) -> Self { Self(from: startDate, by: interval) }
}

extension TimelineSchedule where Self == EveryMinuteTimelineSchedule {
    public static var everyMinute: Self { Self() }
}

extension TimelineSchedule where Self == AnimationTimelineSchedule {
    public static var animation: Self { Self() }
    public static func animation(minimumInterval: Double? = nil, paused: Bool = false) -> Self {
        Self(minimumInterval: minimumInterval, paused: paused)
    }
}

extension TimelineSchedule {
    public static func explicit<S: Sequence>(_ dates: S) -> Self where Self == ExplicitTimelineSchedule<S>, S.Element == Date { Self(dates) }
}

/// Builds its content for the entry that is in force. The later entries come up during `eventually`.
public struct TimelineView<Schedule: TimelineSchedule>: View {
    public struct Context {
        public enum Cadence: Comparable, Sendable { case live, seconds, minutes }

        public let date: Date
        public let cadence: Cadence
        public func invalidateTimelineContent() {}
    }

    let schedule: Schedule
    let content: (Context) -> Group
    @State private var shown: Date?

    public init(_ schedule: Schedule, @ViewBuilder content: @escaping (Context) -> Group) {
        self.schedule = schedule
        self.content = content
    }

    private var cadence: Context.Cadence {
        switch schedule {
        case is EveryMinuteTimelineSchedule: .minutes
        case let schedule as PeriodicTimelineSchedule: schedule.interval >= 60 ? .minutes : schedule.interval >= 1 ? .seconds : .live
        default: .live
        }
    }

    private func current(at now: Date) -> Date {
        var latest: Date?
        for date in schedule.entries(from: now, mode: .normal) {
            guard date <= now else { return latest ?? date }
            latest = date
        }
        return latest ?? now
    }

    public var body: some View {
        content(Context(date: shown ?? current(at: Date()), cadence: cadence)).task {
            for date in schedule.entries(from: Date(), mode: .normal) {
                let wait = date.timeIntervalSinceNow
                guard wait > 0 else { continue }
                do { try await Task.sleep(for: .seconds(wait)) } catch { return }
                shown = date
            }
        }
    }
}
