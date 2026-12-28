import Foundation
import _FoundationICU

/// Foundation on Linux has no such class. The words come from the same part of ICU that Apple's class uses.
open class DateComponentsFormatter: Formatter, @unchecked Sendable {
    public enum UnitsStyle: Int, Sendable { case positional, abbreviated, short, full, spellOut, brief }

    public struct ZeroFormattingBehavior: OptionSet, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let `default` = Self(rawValue: 1)
        public static let dropLeading = Self(rawValue: 2)
        public static let dropMiddle = Self(rawValue: 4)
        public static let dropTrailing = Self(rawValue: 8)
        public static let dropAll: Self = [.dropLeading, .dropMiddle, .dropTrailing]
        public static let pad = Self(rawValue: 1 << 16)
    }

    open var unitsStyle = UnitsStyle.positional
    open var allowedUnits: NSCalendar.Unit = []
    open var zeroFormattingBehavior = ZeroFormattingBehavior.default
    open var maximumUnitCount = 0
    open var calendar: Calendar? = .autoupdatingCurrent
    open var referenceDate: Date?

    public override init() { super.init() }
    public required init?(coder: NSCoder) { super.init(coder: coder) }

    open func string(from ti: TimeInterval) -> String? {
        guard ti.isFinite else { return nil }
        let start = referenceDate ?? Date(timeIntervalSinceReferenceDate: 0)
        return string(from: start, to: start.addingTimeInterval(ti))
    }

    /// A component larger than its unit carries over: 90 minutes are 1 hour and 30 minutes.
    open func string(from components: DateComponents) -> String? {
        let start = referenceDate ?? Date(timeIntervalSinceReferenceDate: 0)
        return days.date(byAdding: components, to: start).flatMap { string(from: start, to: $0) }
    }

    open func string(from startDate: Date, to endDate: Date) -> String? {
        let units = Self.units.filter { allowedUnits.isEmpty || allowedUnits.contains($0.allowed) }
        guard !units.isEmpty, allowedUnits.isSubset(of: Self.known) else {
            fatalError("DateComponentsFormatter.allowedUnits takes year, month, weekOfMonth, day, hour, minute and second.")
        }
        let back = endDate < startDate
        let (from, to) = back ? (endDate, startDate) : (startDate, endDate)
        let parts = days.dateComponents(Set(units.map(\.component)), from: from, to: to)
        let all = units.map { ($0, parts.value(for: $0.component) ?? 0) }
        var shown = limited(kept(all))
        // Units that `maximumUnitCount` leaves out round the last one that stays. Parts of a second are cut off.
        if maximumUnitCount > 0, let last = units.firstIndex(where: { $0.component == shown.last?.0.component }), all[(last + 1)...].contains(where: { $0.1 != 0 }),
           let next = days.date(byAdding: units[last].component, value: 1, to: to) {
            let rounded = to.addingTimeInterval(next.timeIntervalSince(to) / 2)
            let parts = days.dateComponents(Set(units[...last].map(\.component)), from: from, to: rounded)
            shown = limited(kept(units[...last].map { ($0, parts.value(for: $0.component) ?? 0) }))
        }
        return unitsStyle == .positional ? digits(shown, back) : words(shown, back)
    }

    open override func string(for obj: Any?) -> String? {
        switch obj {
        case let components as DateComponents: string(from: components)
        case let seconds as TimeInterval: string(from: seconds)
        default: nil
        }
    }

    open class func localizedString(from components: DateComponents, unitsStyle: UnitsStyle) -> String? {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = unitsStyle
        return formatter.string(from: components)
    }

    private struct Unit {
        let component: Calendar.Component, allowed: NSCalendar.Unit, measure: UAMeasureUnit
    }
    private static let units = [
        Unit(component: .year, allowed: .year, measure: UAMEASUNIT_DURATION_YEAR),
        Unit(component: .month, allowed: .month, measure: UAMEASUNIT_DURATION_MONTH),
        Unit(component: .weekOfMonth, allowed: .weekOfMonth, measure: UAMEASUNIT_DURATION_WEEK),
        Unit(component: .day, allowed: .day, measure: UAMEASUNIT_DURATION_DAY),
        Unit(component: .hour, allowed: .hour, measure: UAMEASUNIT_DURATION_HOUR),
        Unit(component: .minute, allowed: .minute, measure: UAMEASUNIT_DURATION_MINUTE),
        Unit(component: .second, allowed: .second, measure: UAMEASUNIT_DURATION_SECOND),
    ]
    private static let known: NSCalendar.Unit = [.year, .month, .weekOfMonth, .day, .hour, .minute, .second]

    private var days: Calendar { calendar ?? .autoupdatingCurrent }
    private var language: String { (days.locale ?? .autoupdatingCurrent).identifier }

    private func kept(_ all: [(Unit, Int)]) -> [(Unit, Int)] {
        let rule = !zeroFormattingBehavior.contains(.default) ? zeroFormattingBehavior
            : unitsStyle == .positional ? .dropLeading : .dropAll
        guard let first = all.firstIndex(where: { $0.1 != 0 }), let last = all.lastIndex(where: { $0.1 != 0 }) else {
            return rule.isDisjoint(with: .dropAll) ? all : [all[all.count - 1]]
        }
        return all.enumerated().filter { index, part in
            // As recorded, `dropMiddle` alone also drops zeros at the start, and those at the end but the very last.
            part.1 != 0 || !(rule.contains(index < first ? .dropLeading : index > last ? .dropTrailing : .dropMiddle)
                || rule.contains(.dropMiddle) && index < all.count - 1)
        }.map(\.element)
    }

    /// Zeros don't count: with one unit, ten minutes are "10:00".
    private func limited(_ parts: [(Unit, Int)]) -> [(Unit, Int)] {
        guard maximumUnitCount > 0 else { return parts }
        var room = maximumUnitCount
        return Array(parts.prefix { part in
            if part.1 != 0 { room -= 1 }
            return room >= 0
        })
    }

    /// Hours, minutes and seconds with colons, after any larger units in their shortest form.
    private func digits(_ parts: [(Unit, Int)], _ back: Bool) -> String {
        let clock: Set<Calendar.Component> = [.hour, .minute, .second]
        let large = parts.filter { !clock.contains($0.0.component) }
        let small = parts.filter { clock.contains($0.0.component) }
        // Colons can't show that the minutes are missing.
        if small.count == 2, small[0].0.component == .hour, small[1].0.component == .second { return icu(parts, UAMEASFMT_WIDTH_NARROW, back) }
        let time = small.enumerated().map { index, part in
            let text = index == 0 ? part.1.formatted(.number.locale(days.locale ?? .autoupdatingCurrent)) : String(part.1)
            return text.count < 2 && (index > 0 || zeroFormattingBehavior.contains(.pad)) ? "0" + text : text
        }.joined(separator: ":")
        let sign = back && large.isEmpty && small.first?.1 != 0 ? "-" : ""
        return [large.isEmpty ? "" : icu(large, UAMEASFMT_WIDTH_NARROW, back), sign + time].filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func words(_ parts: [(Unit, Int)], _ back: Bool) -> String {
        switch unitsStyle {
        case .abbreviated: icu(parts, UAMEASFMT_WIDTH_NARROW, back)
        case .short: icu(parts, UAMEASFMT_WIDTH_SHORT, back)
        case .brief: icu(parts, UAMEASFMT_WIDTH_SHORTER, back)
        case .spellOut: spelled(parts, back)
        default: icu(parts, UAMEASFMT_WIDTH_WIDE, back)
        }
    }

    private func icu(_ parts: [(Unit, Int)], _ width: UAMeasureFormatWidth, _ back: Bool, numbers: UnsafeMutablePointer<UNumberFormat?>? = nil) -> String {
        let measures = parts.enumerated().map { index, part in
            UAMeasure(value: Double(back && index == 0 ? -part.1 : part.1), unit: part.0.measure)
        }
        var status = U_ZERO_ERROR
        let format = uameasfmt_open(language, width, numbers, &status)
        defer { uameasfmt_close(format) }
        return text { uameasfmt_formatMultiple(format, measures, Int32(measures.count), $0, $1, &status) }
    }

    /// ICU only spells the last number of a list, so each part is made on its own.
    private func spelled(_ parts: [(Unit, Int)], _ back: Bool) -> String {
        var status = U_ZERO_ERROR
        let texts = parts.enumerated().map { index, part in
            icu([part], UAMEASFMT_WIDTH_WIDE, back && index == 0, numbers: swift_unum_open(UNUM_SPELLOUT, nil, 0, language, nil, &status))
        }
        let format = swift_ulistfmt_openForType(language, ULISTFMT_TYPE_UNITS, ULISTFMT_WIDTH_WIDE, &status)
        defer { swift_ulistfmt_close(format) }
        let copies = texts.map { text in
            let units = Array(text.utf16)
            let copy = UnsafeMutableBufferPointer<UInt16>.allocate(capacity: units.count)
            _ = copy.initialize(from: units)
            return copy
        }
        defer { copies.forEach { $0.deallocate() } }
        let starts = copies.map { UnsafePointer($0.baseAddress) }, lengths = copies.map { Int32($0.count) }
        return text { swift_ulistfmt_format(format, starts, lengths, Int32(copies.count), $0, $1, &status) }
    }

    private func text(_ write: (UnsafeMutablePointer<UInt16>, Int32) -> Int32) -> String {
        withUnsafeTemporaryAllocation(of: UInt16.self, capacity: 1000) { room in
            room.initialize(repeating: 0)
            let count = write(room.baseAddress!, 1000)
            return String(decoding: room[..<min(1000, max(0, Int(count)))], as: UTF16.self)
        }
    }
}
