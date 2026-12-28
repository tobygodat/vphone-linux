import Foundation

extension Text {
    public struct DateStyle: Sendable, Equatable {
        fileprivate enum Kind { case date, time, relative, offset, timer }
        fileprivate let kind: Kind

        public static let date = Self(kind: .date), time = Self(kind: .time)
        public static let relative = Self(kind: .relative), offset = Self(kind: .offset), timer = Self(kind: .timer)
    }

    /// The relative styles count from the moment the view is built. They follow the examples in Apple's documentation, not a recording.
    public init(_ date: Date, style: DateStyle) {
        let locale = Locale.autoupdatingCurrent.resolved(for: "LC_TIME")
        let title = switch style.kind {
        case .date: Date.FormatStyle(date: .long, time: .omitted, locale: locale).format(date)
        case .time: Date.FormatStyle(date: .omitted, time: .shortened, locale: locale).format(date)
        case .relative: distance(to: date, parts: 2)
        case .offset: (date < Date() ? "-" : "+") + distance(to: date, parts: 1)
        case .timer: clock(to: date)
        }
        self.init(verbatim: title)
    }
}

/// Up to `parts` units that follow each other, such as "2 hours, 23 minutes".
private func distance(to date: Date, parts: Int) -> String {
    let now = Date()
    let (first, last) = (min(date, now), max(date, now))
    let found = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: first, to: last)
    let units = [(found.year, "year"), (found.month, "month"), (found.day, "day"), (found.hour, "hour"), (found.minute, "minute"), (found.second, "second")]
    let start = units.firstIndex { ($0.0 ?? 0) > 0 } ?? units.count - 1
    return units[start...].prefix(parts).filter { ($0.0 ?? 0) > 0 || $0.1 == units[start].1 }
        .map { "\($0.0 ?? 0) \($0.1)\($0.0 == 1 ? "" : "s")" }.joined(separator: ", ")
}

private func clock(to date: Date) -> String {
    let seconds = Int(abs(date.timeIntervalSinceNow))
    let two = { (value: Int) in value < 10 ? "0\(value)" : "\(value)" }
    let (hours, minutes) = (seconds / 3600, seconds / 60 % 60)
    return (hours > 0 ? "\(hours):\(two(minutes))" : "\(minutes)") + ":" + two(seconds % 60)
}
