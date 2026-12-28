import Foundation

/// The smallest round step that splits a range into no more than so many parts. Recorded: 0 to 100 goes by 25, but 0 to 1 goes by 0.5. 0 to 45 and 0 to 80 go by 20, 0 to 65 by 25.
func niceStep(_ low: Double, _ high: Double, _ count: Int, least: Double = 0) -> Double {
    let raw = max((high - low) / Double(max(count, 1)), least)
    guard raw > 0, raw.isFinite else { return 1 }
    let power = pow(10, log10(raw).rounded(.down))
    let step = ([1, 2, 5].first { $0 * power >= raw * (1 - 1e-9) } ?? 10) * power
    guard power >= 10, step == 2 * power || step == 5 * power, 2.5 * power >= raw * (1 - 1e-9) else { return step }
    /// How much the marks span, from the one at or before the range to the one at or after it.
    func span(_ step: Double) -> Double { ((high / step - 1e-9).rounded(.up) - (low / step + 1e-9).rounded(.down)) * step }
    let quarter = 2.5 * power
    return step > quarter || span(quarter) < span(step) && span(quarter) >= 3 * quarter ? quarter : step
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
        (.hour, 1), (.hour, 3), (.hour, 6), (.hour, 12), (.day, 1), (.day, 2), (.weekOfYear, 1), (.weekOfYear, 2),
        (.month, 1), (.month, 2), (.month, 3), (.month, 6), (.year, 1), (.year, 2), (.year, 5), (.year, 10), (.year, 20), (.year, 50), (.year, 100),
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
    static func best(_ low: Date, _ high: Date, _ count: Double) -> DateStep {
        let range = max(high.timeIntervalSince(low), 1), all = steps.map { DateStep($0.0, $0.1) }
        func miss(_ step: DateStep) -> Double { abs(log(range / step.seconds / max(count, 1))) }
        return all.min { miss($0) < miss($1) }!
    }

    /// The step of an axis that asks for none: the finest that splits the range into fewer than six parts.
    /// Recorded for 39 ranges, which also show that six hours give fewer, and two weeks and one month more.
    static func automatic(_ low: Date, _ high: Date) -> DateStep {
        let range = max(high.timeIntervalSince(low), 1), all = steps.map { DateStep($0.0, $0.1) }
        return all.first { step in
            let most = switch (step.unit, step.count) {
            case (.hour, 6): 4.5
            case (.weekOfYear, 2), (.month, 1): 6.5
            default: 5.9
            }
            return range / step.seconds < most
        } ?? all.last!
    }

    /// Marks count from the start of the unit that the first date is in.
    private func mark(before date: Date, _ calendar: Calendar) -> Date { calendar.dateInterval(of: unit, for: date)?.start ?? date }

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
