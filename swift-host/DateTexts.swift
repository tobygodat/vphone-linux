import Foundation

extension Text {
    public struct DateStyle: Sendable, Equatable {
        fileprivate enum Kind { case date, time, relative, offset, timer }
        fileprivate let kind: Kind

        public static let date = Self(kind: .date), time = Self(kind: .time)
        public static let relative = Self(kind: .relative), offset = Self(kind: .offset), timer = Self(kind: .timer)
    }

    /// The relative styles count on while the view is shown, as recorded from Apple.
    public init(_ date: Date, style: DateStyle) {
        let locale = Locale.autoupdatingCurrent.resolved(for: "LC_TIME")
        let title = switch style.kind {
        case .date: Date.FormatStyle(date: .long, time: .omitted, locale: locale).format(date)
        case .time: Date.FormatStyle(date: .omitted, time: .shortened, locale: locale).format(date)
        case .relative: distance(to: date, parts: 2)
        case .offset: distance(to: date, parts: 1)
        case .timer: clock(abs(date.timeIntervalSince(Ticker.now(until: date))))
        }
        self.init(verbatim: title)
    }

    /// Counts from the start of the interval to its end, or from its end to zero. As recorded, `pauseTime` only stops the
    /// count up, and the count down shows a second that has begun as a whole one.
    public init(timerInterval: ClosedRange<Date>, pauseTime: Date? = nil, countsDown: Bool = true, showsHours: Bool = true) {
        let last = countsDown ? timerInterval.upperBound : min(pauseTime ?? timerInterval.upperBound, timerInterval.upperBound)
        let now = max(timerInterval.lowerBound, min(Ticker.now(until: countsDown ? timerInterval.upperBound : timerInterval.lowerBound, last: last), last))
        let time = countsDown ? timerInterval.upperBound.timeIntervalSince(now).rounded(.up) : now.timeIntervalSince(timerInterval.lowerBound)
        self.init(verbatim: clock(time, showsHours: showsHours))
    }
}

/// Has the views that count build again each time a full second has passed.
@MainActor private enum Ticker {
    #if VPHONE_EVENTUALLY
    private static let alarm = Alarm()
    private static var due = Date.distantPast
    #endif

    /// The time now. The view that asks builds again when the distance to `date` is another number of seconds, but not after `last`.
    static func now(until date: Date, last: Date = .distantFuture) -> Date {
        #if VPHONE_EVENTUALLY
        let now = max(Date(), alarm.now)
        guard now < last else { return now }
        let past = now.timeIntervalSince(date), next = now + (past.rounded(.down) + 1 - past)
        if due <= now || next < due { due = next }
        alarm.set(due)
        return now
        #else
        return Date()
        #endif
    }
}

/// Up to `parts` units that follow each other, such as "2 hr, 23 min", or "+2 hours" for a single one.
@MainActor private func distance(to date: Date, parts: Int) -> String {
    let now = Ticker.now(until: date), (first, last) = (min(date, now), max(date, now))
    let found = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: first, to: last)
    let units = [(found.year, "year", "yr"), (found.month, "month", "mth"), (found.day, "day", "day"), (found.hour, "hour", "hr"),
                 (found.minute, "minute", "min"), (found.second, "second", "sec")]
    let start = units.firstIndex { ($0.0 ?? 0) > 0 } ?? units.count - 1
    if parts == 1 {
        let count = units[start].0 ?? 0
        return (date > now ? "\u{2212}" : "+") + "\(count) \(units[start].1)\(count == 1 ? "" : "s")"
    }
    return units[start...].prefix(parts).filter { ($0.0 ?? 0) > 0 || $0.1 == units[start].1 }.map { count, _, unit in
        "\(count ?? 0) \(unit)\(count == 1 || ["hr", "min", "sec"].contains(unit) ? "" : "s")"
    }.joined(separator: ", ")
}

private func clock(_ time: TimeInterval, showsHours: Bool = true) -> String {
    let seconds = Int(time), two = { (value: Int) in value < 10 ? "0\(value)" : "\(value)" }
    let hours = showsHours ? seconds / 3600 : 0, minutes = seconds / 60 - hours * 60
    return (hours > 0 ? "\(hours):\(two(minutes))" : "\(minutes)") + ":" + two(seconds % 60)
}
