import FoundationEssentials

public struct DatePickerComponents: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let hourAndMinute = Self(rawValue: 1)
    public static let date = Self(rawValue: 2)
}

/// The styles of the system. A style with its own `makeBody` does not compile.
@preconcurrency @MainActor public protocol DatePickerStyle { var _look: _DatePickerLook { get } }
public enum _DatePickerLook: Sendable { case compact, graphical, wheel }
public struct DefaultDatePickerStyle: DatePickerStyle { public init() {}; public var _look: _DatePickerLook { .compact } }
public struct CompactDatePickerStyle: DatePickerStyle { public init() {}; public var _look: _DatePickerLook { .compact } }
public struct GraphicalDatePickerStyle: DatePickerStyle { public init() {}; public var _look: _DatePickerLook { .graphical } }
public struct WheelDatePickerStyle: DatePickerStyle { public init() {}; public var _look: _DatePickerLook { .wheel } }
extension DatePickerStyle where Self == DefaultDatePickerStyle { public static var automatic: Self { Self() } }
extension DatePickerStyle where Self == CompactDatePickerStyle { public static var compact: Self { Self() } }
extension DatePickerStyle where Self == GraphicalDatePickerStyle { public static var graphical: Self { Self() } }
extension DatePickerStyle where Self == WheelDatePickerStyle { public static var wheel: Self { Self() } }

private struct LookKey: EnvironmentKey { static let defaultValue = _DatePickerLook.compact }

extension View {
    public func datePickerStyle(_ style: some DatePickerStyle) -> some View { group.environment { $0[LookKey.self] = style._look } }
}

private let gray = Color(hex: "#76768029|#76768052")

/// Dates as an iPhone set to English writes them.
@MainActor private struct Clock {
    static let months = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
    static let days = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
    var calendar: Calendar

    init(_ values: EnvironmentValues) {
        calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = values.timeZone
        // Weeks start on Sunday unless the app or the machine names a country.
        let region = values.locale.region?.identifier ?? "001"
        calendar.firstWeekday = region == "001" ? 1 : values.calendar.firstWeekday
    }
    func parts(_ date: Date) -> DateComponents { calendar.dateComponents([.year, .month, .day, .hour, .minute, .second, .weekday], from: date) }
    func day(_ date: Date) -> String {
        let parts = parts(date)
        return "\(Self.months[parts.month! - 1].prefix(3)) \(parts.day!), \(parts.year!)"
    }
    func time(_ date: Date) -> String {
        let parts = parts(date), hour = parts.hour!
        return "\((hour + 11) % 12 + 1):\(parts.minute! < 10 ? "0" : "")\(parts.minute!)\u{202F}\(hour < 12 ? "AM" : "PM")"
    }

    /// Seconds since 1970, a day, a time, or both, such as 2026-09-25 14:30. What is left out stays as it is.
    func date(_ text: String, from old: Date) -> Date? {
        if let seconds = Double(text), seconds.isFinite { return Date(timeIntervalSince1970: seconds) }
        var new = parts(old)
        new.weekday = nil
        let words = text.split(whereSeparator: { $0 == " " || $0 == "T" })
        guard (1...2).contains(words.count) else { return nil }
        for word in words {
            let isDay = word.contains("-"), numbers = word.split(separator: isDay ? "-" : ":", omittingEmptySubsequences: false).map { Int($0) }
            guard !numbers.contains(nil) else { return nil }
            if isDay, numbers.count == 3 { (new.year, new.month, new.day) = (numbers[0], numbers[1], numbers[2]) }
            else if !isDay, (2...3).contains(numbers.count) { (new.hour, new.minute, new.second) = (numbers[0], numbers[1], numbers.count == 3 ? numbers[2] : 0) }
            else { return nil }
        }
        guard let date = calendar.date(from: new) else { return nil }
        let made = parts(date)
        return made.month == new.month && made.day == new.day && made.hour == new.hour && made.minute == new.minute ? date : nil
    }
}

/// The month that a calendar shows, once someone turned the page.
private final class Page: Source {
    var month: Date?
}

/// Sizes are Apple's. A compact picker does not open its calendar: a check sets the date with `pick`.
public struct DatePicker: View, Primitive {
    public typealias Components = DatePickerComponents
    public let body: Group

    private init(_ selection: Binding<Date>, _ least: Date?, _ most: Date?, _ components: Components, _ label: Group) {
        body = Group { tree in
            let label = tree.render(label, at: .position(0)), name = Node.title(of: [label])
            let clock = Clock(tree.environment), look = tree.environment[LookKey.self], isHidden = tree.environment.hidesLabels
            @MainActor func limited(_ date: Date) -> Date { min(max(date, least ?? date), most ?? .distantFuture) }
            @MainActor func set(_ date: Date) { selection.wrappedValue = limited(date) }
            let shown = limited(selection.wrappedValue)
            let (day, time) = (components.contains(.date) ? clock.day(shown) : nil, components.contains(.hourAndMinute) ? clock.time(shown) : nil)
            let control = tree.adjustable(.date, name, value: [day, time].compactMap { $0 }.joined(separator: " ")) { step, text in
                guard step == "pick" else { return "Use pick on a date picker." }
                guard let date = clock.date(text, from: selection.wrappedValue) else {
                    return "pick takes a date such as 2026-09-25, 14:30, 2026-09-25 14:30 or seconds since 1970, not \(text.debugDescription)"
                }
                set(date)
                return nil
            }
            let view: Group
            switch look {
            case .compact: view = Labeled.body(label, Self.pills(day, time), isHidden: isHidden)
            case .wheel: view = Labeled.wheel(label, Self.wheel(clock, shown, components), isHidden: isHidden)
            case .graphical:
                view = Group { tree in
                    tree.keep({ $0 ?? Page() }) { (page: Page) in
                        tree.render(VStack(spacing: 8) {
                            if day != nil { Self.month(clock, shown, page, { limited($0) == $0 }, set) }
                            if time != nil { Labeled.body(Text("Time").body(in: tree), Self.pills(nil, time), isHidden: false) }
                        }.group)
                    }
                }
            }
            return tree.render(view.modify { $0.adjust = control }.group, at: .position(1))
        }
    }

    private static func pills(_ day: String?, _ time: String?) -> Group {
        @MainActor func pill(_ text: String, _ name: String, _ high: Double, _ pad: Double) -> some View {
            Text(text).foregroundColor(.primary).lineLimit(1).padding(.horizontal, pad).frame(height: high).background(gray, in: Capsule())
                .modify {
                    ($0.kind, $0.labelSteps, $0.fades) = ("button", $0.steps.count, true)
                    if day == nil || time == nil { $0.label = name }
                }
        }
        return HStack(spacing: 4) {
            if let day { pill(day, "Date Picker", time == nil ? 34.33 : 36, 11.67) }
            if let time { pill(time, "Time Picker", 36, 13.33) }
        }.fixedSize().group
    }

    private static func month(
        _ clock: Clock, _ shown: Date, _ page: Page, _ allows: @escaping (Date) -> Bool, _ set: @escaping (Date) -> Void
    ) -> Group {
        page.read()
        let calendar = clock.calendar, chosen = clock.parts(shown), month = clock.parts(page.month ?? shown)
        @MainActor func first(_ offset: Int) -> Date {
            let total = month.year! * 12 + month.month! - 1 + offset
            return calendar.date(from: DateComponents(year: total / 12, month: total % 12 + 1, day: 1))!
        }
        @MainActor func turn(_ offset: Int) {
            page.month = first(offset)
            page.changed()
        }
        let start = first(0), count = calendar.dateComponents([.day], from: start, to: first(1)).day!
        let firstDay = clock.parts(start).weekday!
        let before = (firstDay - calendar.firstWeekday + 7) % 7
        let monthName = Clock.months[month.month! - 1]
        let title = "\(monthName) \(month.year!)"
        @MainActor func cell(_ day: Int) -> some View {
            let weekday = Clock.days[(firstDay - 1 + day - 1) % 7]
            let name = "\(weekday), \(monthName) \(day)"
            let date = calendar.date(from: DateComponents(
                year: month.year, month: month.month, day: day, hour: chosen.hour, minute: chosen.minute, second: chosen.second)) ?? start
            let isChosen = (month.year, month.month, day) == (chosen.year, chosen.month, chosen.day)
            // A day counts if any of its time is allowed.
            let next = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: date))!
            let isAllowed = allows(date) || allows(calendar.startOfDay(for: date)) || allows(next.addingTimeInterval(-1))
            return Button { set(date) } label: {
                Text("\(day)").font(.title3).fontWeight(isChosen ? .semibold : .regular).foregroundColor(isChosen ? nil : isAllowed ? .primary : .secondary)
                    .frame(maxWidth: .infinity).frame(height: 45.67)
                    .background { if isChosen { Circle().fill(.tint).opacity(0.15).frame(width: 44, height: 44) } }
            }
            .modify { ($0.label, $0.isSelected, $0.fades) = (name, isChosen, true) }.disabled(!isAllowed)
        }
        return VStack(spacing: 0) {
            HStack(spacing: 28) {
                Text(title).font(.headline).modify { $0.kind = "text" }
                Spacer()
                Button { turn(-1) } label: { Image(systemName: "chevron.left") }.modify { $0.label = "Previous Month" }
                Button { turn(1) } label: { Image(systemName: "chevron.right") }.modify { $0.label = "Next Month" }
            }.padding(.horizontal, 8).frame(height: 37.67)
            HStack(spacing: 0) {
                ForEach(0..<7) { index in
                    Text(Clock.days[(calendar.firstWeekday - 1 + index) % 7].prefix(3).uppercased()).font(.caption).fontWeight(.semibold)
                        .foregroundColor(.secondary).frame(maxWidth: .infinity)
                }
            }.frame(height: 32.67)
            ForEach(0..<(before + count + 6) / 7) { week in
                HStack(spacing: 0) {
                    ForEach(0..<7) { place in
                        let day = week * 7 + place - before + 1
                        if (1...count).contains(day) { cell(day) } else { Color.clear.frame(height: 45.67) }
                    }
                }
            }
        }
        .padding(.top, 16).padding(.leading, 8).padding(.bottom, 9.33).group
    }

    private static func wheel(_ clock: Clock, _ shown: Date, _ components: Components) -> Group {
        let calendar = clock.calendar, now = clock.parts(shown)
        let days = calendar.range(of: .day, in: .month, for: shown)?.count ?? 31
        var columns: [(width: Double, words: [String])] = []
        func around(_ make: (Int) -> String) -> [String] { (-4...4).map(make) }
        if components.contains(.date) {
            columns.append((133, around { Clock.months[(now.month! - 1 + $0 + 12) % 12] }))
            columns.append((49, around { "\((now.day! - 1 + $0 + days) % days + 1)" }))
            columns.append((75, around { "\(now.year! + $0)" }))
        }
        if components.contains(.hourAndMinute) {
            columns.append((49, around { "\((now.hour! + 11 + $0 + 12) % 12 + 1)" }))
            columns.append((49, around { offset in
                let minute = (now.minute! + offset + 60) % 60
                return minute < 10 ? "0\(minute)" : "\(minute)"
            }))
            let half = now.hour! < 12 ? 0 : 1
            columns.append((55, around { ["AM", "PM"].indices.contains(half + $0) ? ["AM", "PM"][half + $0] : "" }))
        }
        // Rows turn away from the eye, so they are lower and fainter the further they are from the middle.
        let look: [(high: Double, size: Double, fade: Double)] = [(32, 23, 1), (30, 21.5, 0.5), (23, 17, 0.3), (14, 11, 0.15), (4.5, 4, 0.08)]
        return HStack(spacing: 5) {
            ForEach(columns.indices, id: \.self) { index in
                VStack(spacing: 0) {
                    ForEach(0..<9) { row in
                        let (high, size, fade) = look[abs(row - 4)]
                        Text(columns[index].words[row]).font(.system(size: size)).lineLimit(1).opacity(fade).frame(height: high)
                            .modify { if row != 4 { $0.isHidden = true } }
                    }
                }.frame(width: columns[index].width)
            }
        }
        .frame(maxWidth: .infinity).frame(height: 216)
        .background { gray.frame(height: 34).cornerRadius(8) }.group
    }

    public init(selection: Binding<Date>, displayedComponents: Components = [.hourAndMinute, .date], @ViewBuilder label: () -> Group) {
        self.init(selection, nil, nil, displayedComponents, label())
    }
    public init(
        selection: Binding<Date>, in range: ClosedRange<Date>, displayedComponents: Components = [.hourAndMinute, .date], @ViewBuilder label: () -> Group
    ) { self.init(selection, range.lowerBound, range.upperBound, displayedComponents, label()) }
    public init(
        selection: Binding<Date>, in range: PartialRangeFrom<Date>, displayedComponents: Components = [.hourAndMinute, .date], @ViewBuilder label: () -> Group
    ) { self.init(selection, range.lowerBound, nil, displayedComponents, label()) }
    public init(
        selection: Binding<Date>, in range: PartialRangeThrough<Date>, displayedComponents: Components = [.hourAndMinute, .date], @ViewBuilder label: () -> Group
    ) { self.init(selection, nil, range.upperBound, displayedComponents, label()) }

    @_disfavoredOverload public init(_ title: some StringProtocol, selection: Binding<Date>, displayedComponents: Components = [.hourAndMinute, .date]) {
        self.init(selection, nil, nil, displayedComponents, Text(String(title)).group)
    }
    @_disfavoredOverload public init(
        _ title: some StringProtocol, selection: Binding<Date>, in range: ClosedRange<Date>, displayedComponents: Components = [.hourAndMinute, .date]
    ) { self.init(selection, range.lowerBound, range.upperBound, displayedComponents, Text(String(title)).group) }
    @_disfavoredOverload public init(
        _ title: some StringProtocol, selection: Binding<Date>, in range: PartialRangeFrom<Date>, displayedComponents: Components = [.hourAndMinute, .date]
    ) { self.init(selection, range.lowerBound, nil, displayedComponents, Text(String(title)).group) }
    @_disfavoredOverload public init(
        _ title: some StringProtocol, selection: Binding<Date>, in range: PartialRangeThrough<Date>, displayedComponents: Components = [.hourAndMinute, .date]
    ) { self.init(selection, nil, range.upperBound, displayedComponents, Text(String(title)).group) }
}

private extension Labeled {
    static func wheel(_ label: [Node], _ control: Group, isHidden: Bool) -> Group {
        if isHidden || label.isEmpty { return control }
        return HStack(spacing: 8) {
            Group(label)
            control
        }.body
    }
}
private extension Text {
    func body(in tree: ViewTree) -> [Node] { tree.render(group) }
}
