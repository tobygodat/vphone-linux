import Foundation

/// Foundation on Linux has no such class. The words are those of Foundation's own relative format style.
open class RelativeDateTimeFormatter: Formatter, @unchecked Sendable {
    public enum DateTimeStyle: Int, Sendable { case numeric, named }
    public enum UnitsStyle: Int, Sendable { case full, spellOut, short, abbreviated }

    open var dateTimeStyle = DateTimeStyle.numeric
    open var unitsStyle = UnitsStyle.full
    open var locale: Locale! = .autoupdatingCurrent
    open var calendar: Calendar! = .autoupdatingCurrent
    open var formattingContext = Formatter.Context.unknown

    public override init() { super.init() }
    public required init?(coder: NSCoder) { super.init(coder: coder) }

    open func localizedString(for date: Date, relativeTo referenceDate: Date) -> String {
        localizedString(from: calendar.dateComponents(Set(Self.units), from: referenceDate, to: date), at: referenceDate)
    }

    open func localizedString(fromTimeInterval timeInterval: TimeInterval) -> String {
        let now = Date()
        return localizedString(for: now.addingTimeInterval(timeInterval), relativeTo: now)
    }

    open func localizedString(from dateComponents: DateComponents) -> String { localizedString(from: dateComponents, at: Date()) }

    open override func string(for obj: Any?) -> String? {
        (obj as? Date).map { localizedString(for: $0, relativeTo: Date()) }
    }

    private static let units: [Calendar.Component] = [.year, .month, .weekOfMonth, .day, .hour, .minute, .second]

    /// Only the largest unit counts, and it is cut off: 1 hour and 50 minutes is 1 hour.
    private func localizedString(from parts: DateComponents, at reference: Date) -> String {
        let unit = Self.units.first { (parts.value(for: $0) ?? 0) != 0 } ?? .second
        let count = parts.value(for: unit) ?? 0
        let field: Date.RelativeFormatStyle.Field = switch unit {
        case .year: .year
        case .month: .month
        case .weekOfMonth: .week
        case .day: .day
        case .hour: .hour
        case .minute: .minute
        default: .second
        }
        let style = Date.AnchoredRelativeFormatStyle(
            anchor: calendar.date(byAdding: unit, value: count, to: reference) ?? reference, allowedFields: [field],
            presentation: dateTimeStyle == .named ? .named : .numeric, unitsStyle: words, locale: locale, calendar: calendar)
        return style.format(reference)
    }

    private var words: Date.RelativeFormatStyle.UnitsStyle {
        switch unitsStyle {
        case .full: .wide
        case .spellOut: .spellOut
        case .short: .abbreviated
        case .abbreviated: .narrow
        }
    }
}
