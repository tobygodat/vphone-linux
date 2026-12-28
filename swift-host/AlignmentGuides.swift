import Foundation

/// A line of the app's own on which views meet.
public protocol AlignmentID {
    static func defaultValue(in context: ViewDimensions) -> CGFloat
}
extension HorizontalAlignment {
    /// Where the line under a row starts and ends. Without a guide, that is up to the list.
    public static let listRowSeparatorLeading = Self(line: Line(number: 7)), listRowSeparatorTrailing = Self(line: Line(number: 8))
    public init(_ id: any AlignmentID.Type) { line = AppLine.line(id) }
}
extension VerticalAlignment {
    public init(_ id: any AlignmentID.Type) { line = AppLine.line(id) }
}
extension Alignment {
    public static let leadingFirstTextBaseline = Self(horizontal: .leading, vertical: .firstTextBaseline)
    public static let centerFirstTextBaseline = Self(horizontal: .center, vertical: .firstTextBaseline)
    public static let trailingFirstTextBaseline = Self(horizontal: .trailing, vertical: .firstTextBaseline)
    public static let leadingLastTextBaseline = Self(horizontal: .leading, vertical: .lastTextBaseline)
    public static let centerLastTextBaseline = Self(horizontal: .center, vertical: .lastTextBaseline)
    public static let trailingLastTextBaseline = Self(horizontal: .trailing, vertical: .lastTextBaseline)
}

extension View {
    /// Says where the view has a line on which others meet it. The closure runs when Measure.swift places the screen, and `layout.py`
    /// gets its answers.
    public func alignmentGuide(_ guide: HorizontalAlignment, computeValue: @escaping (ViewDimensions) -> CGFloat) -> some View {
        self.guide(guide.line, true, computeValue)
    }
    public func alignmentGuide(_ guide: VerticalAlignment, computeValue: @escaping (ViewDimensions) -> CGFloat) -> some View {
        self.guide(guide.line, false, computeValue)
    }
    private func guide(_ line: Line, _ isAcross: Bool, _ value: @escaping (ViewDimensions) -> CGFloat) -> Group {
        let group = modify { $0.order(.place(Guide(line, isAcross, value))) }
        return Group { tree in
            tree.settles()
            return tree.render(group)
        }
    }
}

/// What a closure answered for each size of a view.
private struct Answers {
    private var all: [(size: Size, place: Double)] = []
    mutating func add(_ size: Size, _ place: Double) {
        all.removeAll { $0.size.width == size.width && $0.size.height == size.height }
        // Old screens had other sizes.
        if all.count == 64 { all.removeFirst() }
        all.append((size, place))
    }
    var told: String { all.map { "|\($0.size.width) \($0.size.height) \($0.place)" }.joined() }
}

private final class AppLine: OwnLine {
    private nonisolated static let lock = NSLock()
    private nonisolated(unsafe) static var known: [ObjectIdentifier: Line] = [:]
    private nonisolated(unsafe) let id: any AlignmentID.Type
    private let name: String
    private var answers = Answers()
    private nonisolated init(_ id: any AlignmentID.Type, _ name: String) { (self.id, self.name) = (id, name) }

    nonisolated static func line(_ id: any AlignmentID.Type) -> Line {
        lock.withLock {
            if let line = known[ObjectIdentifier(id)] { return line }
            let line = Line(number: UInt16(Line.usual + known.count))
            Line.owners.append(AppLine(id, line.name))
            known[ObjectIdentifier(id)] = line
            return line
        }
    }

    func place(in view: AnyObject, _ width: Double?, _ height: Double?) -> Double {
        let view = view as! Sized, value = Double(id.defaultValue(in: ViewDimensions(view, width, height)))
        let place = value.isFinite ? value : 0
        answers.add(view.size(width, height), place)
        return place
    }
    var told: String { name + answers.told }
}

private final class Guide: Placing {
    let line: Line, isAcross: Bool, value: (ViewDimensions) -> CGFloat
    var answers = Answers()
    init(_ line: Line, _ isAcross: Bool, _ value: @escaping (ViewDimensions) -> CGFloat) { (self.line, self.isAcross, self.value) = (line, isAcross, value) }
    override func box(_ child: Sized) -> Sized { GuideBox(child, self) }
    override var told: String? { "[\"guide\",\"\(line.name)\",\(isAcross ? 0 : 1),\"\(answers.told)\"]" }
}

private final class GuideBox: Around {
    let mark: Guide
    /// The closure runs once for each offer, because some count the views they were asked about.
    private var known: [[Double?]: Double] = [:]
    init(_ child: Sized, _ mark: Guide) {
        self.mark = mark
        super.init(child)
    }
    override var isGuided: Bool { true }
    override func guide(_ line: Line, _ isAcross: Bool, _ width: Double?, _ height: Double?) -> Double? {
        guard line == mark.line, isAcross == mark.isAcross else { return child.guide(line, isAcross, width, height) }
        if let place = known[[width, height]] { return place }
        let value = Double(mark.value(ViewDimensions(child, width, height))), place = value.isFinite ? value : 0
        known[[width, height]] = place
        mark.answers.add(child.size(width, height), place)
        return place
    }
}
