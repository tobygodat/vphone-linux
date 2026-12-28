import Foundation

/// The smallest round step that splits a range into no more than so many parts.
func niceStep(_ low: Double, _ high: Double, _ count: Int, least: Double = 0) -> Double {
    let raw = max((high - low) / Double(max(count, 1)), least)
    guard raw > 0, raw.isFinite else { return 1 }
    let power = pow(10, log10(raw).rounded(.down))
    return ([1, 2, 2.5, 5].first { $0 * power >= raw * (1 - 1e-9) } ?? 10) * power
}

/// The multiples of a step that lie in a range, which may be rounded to one at either end.
func multiples(of step: Double, _ low: Double, _ high: Double, roundLow: Bool = false, roundHigh: Bool = false) -> [Double] {
    let slack = 1e-9 * max(abs(low), abs(high), step) / step
    let first = roundLow ? (low / step + slack).rounded(.down) : (low / step - slack).rounded(.up)
    let last = roundHigh ? (high / step - slack).rounded(.up) : (high / step + slack).rounded(.down)
    guard first <= last, last - first < 10_000 else { return [] }
    // Dividing by a whole number keeps 0.3 from becoming 0.30000000000000004.
    let part = (1 / step).rounded()
    return stride(from: first, through: last, by: 1).map { step < 1 && abs(part * step - 1) < 1e-9 ? $0 / part : $0 * step }.map { $0 == 0 ? 0 : $0 }
}

/// Every so many hours, days or the like.
struct DateStep {
    let unit: Calendar.Component, count: Int
    init(_ unit: Calendar.Component, _ count: Int) { (self.unit, self.count) = (unit, max(count, 1)) }

    static let steps: [(Calendar.Component, Int)] = [
        (.second, 1), (.second, 5), (.second, 15), (.second, 30), (.minute, 1), (.minute, 5), (.minute, 15), (.minute, 30),
        (.hour, 1), (.hour, 3), (.hour, 6), (.hour, 12), (.day, 1), (.day, 2), (.weekOfYear, 1), (.weekOfYear, 2), (.month, 1), (.month, 3), (.month, 6),
        (.year, 1), (.year, 2), (.year, 5), (.year, 10), (.year, 20), (.year, 50), (.year, 100),
    ]
    var seconds: Double {
        let one: Double = switch unit {
        case .second: 1
        case .minute: 60
        case .hour: 3600
        case .weekOfYear, .weekOfMonth: 7 * 86_400
        case .month: 30.44 * 86_400
        case .quarter: 91.31 * 86_400
        case .year, .yearForWeekOfYear: 365.25 * 86_400
        default: 86_400
        }
        return one * Double(count)
    }

    /// The step that comes closest to the wanted number of steps.
    static func best(_ low: Date, _ high: Date, _ count: Int) -> DateStep {
        let range = max(high.timeIntervalSince(low), 1), all = steps.map { DateStep($0.0, $0.1) }
        func miss(_ step: DateStep) -> Double { abs(log(range / step.seconds / Double(max(count, 1)))) }
        return all.min { miss($0) < miss($1) }!
    }

    /// The last mark at or before a date. Marks count from the start of the next larger unit.
    private func mark(before date: Date, _ calendar: Calendar) -> Date {
        guard let start = calendar.dateInterval(of: unit, for: date)?.start else { return date }
        let larger: Calendar.Component? = switch unit {
        case .second: .minute
        case .minute: .hour
        case .hour: .day
        case .month, .quarter: .year
        default: nil
        }
        if unit == .year {
            let year = calendar.component(.year, from: start)
            return calendar.date(byAdding: .year, value: -(year % count), to: start) ?? start
        }
        guard count > 1, let larger, let base = calendar.dateInterval(of: larger, for: date)?.start,
              let past = calendar.dateComponents([unit], from: base, to: start).value(for: unit) else { return start }
        return calendar.date(byAdding: unit, value: past / count * count, to: base) ?? start
    }

    /// From the mark at or before the first date to the one at or after the last.
    func marks(around low: Date, _ high: Date, _ calendar: Calendar) -> [Date] {
        let first = mark(before: low, calendar)
        var marks = [first]
        while marks.last! < high, marks.count < 5000, let next = calendar.date(byAdding: unit, value: count * marks.count, to: first), next > marks.last! {
            marks.append(next)
        }
        return marks
    }

    func marks(from low: Double, to high: Double, _ calendar: Calendar) -> [Double] {
        marks(around: Date(timeIntervalSince1970: low), Date(timeIntervalSince1970: high), calendar).map(\.timeIntervalSince1970)
            .filter { $0 >= low - 0.001 && $0 <= high + 0.001 }
    }
}
