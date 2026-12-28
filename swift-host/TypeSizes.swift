extension View {
    /// The size of the texts inside, whatever the views further out chose.
    public func dynamicTypeSize(_ size: DynamicTypeSize) -> some View { typeSize { _ in size } }
    /// Moves a size outside of the range to its nearest end.
    public func dynamicTypeSize<Range: RangeExpression>(_ range: Range) -> some View where Range.Bound == DynamicTypeSize {
        typeSize { size in
            let allowed = DynamicTypeSize.allCases.filter(range.contains)
            guard let first = allowed.first, let last = allowed.last else { return size }
            return min(max(size, first), last)
        }
    }
}

/// A number that grows with the text size, as much as the lines of a text style do.
@preconcurrency @MainActor @propertyWrapper public final class ScaledMetric<Value: BinaryFloatingPoint>: StateProperty, Comparing {
    private let base: Value
    private let style: Font.TextStyle
    private let size = Environment(\.dynamicTypeSize)

    public init(wrappedValue: Value, relativeTo style: Font.TextStyle) { (base, self.style) = (wrappedValue, style) }
    public convenience init(wrappedValue: Value) { self.init(wrappedValue: wrappedValue, relativeTo: .body) }

    func fresh() -> ScaledMetric { ScaledMetric(wrappedValue: base, relativeTo: style) }
    func isSame(as other: ScaledMetric) -> Bool { base == other.base && style == other.style }
    func attach(to previous: AnyObject?, in tree: ViewTree) -> AnyObject { size.attach(to: previous, in: tree) }

    /// Rounded to a pixel, as on Apple.
    public var wrappedValue: Value {
        let lines = style.lines, now = DynamicTypeSize.allCases.firstIndex(of: size.wrappedValue)!
        return Value((Double(base) * lines[now] / lines[3] * 3).rounded() * (1 / 3))
    }
}

extension Font.TextStyle {
    /// From one line to the next at each text size, from `xSmall`. The fourth is the usual size. `SCALES` in text.py has the same numbers.
    fileprivate var lines: [Double] {
        switch self {
        case .largeTitle: [38, 39, 40, 41, 43, 46, 48, 52, 57, 61, 66, 70]
        case .title: [31, 32, 33, 34, 37, 39, 41, 46, 51, 57, 62, 68]
        case .title2: [24, 25, 26, 28, 30, 32, 34, 41, 47, 52, 59, 66]
        case .title3: [22, 23, 24, 25, 28, 30, 32, 38, 44, 51, 58, 65]
        case .headline, .body: [19, 20, 21, 22, 24, 26, 29, 34, 40, 48, 56, 62]
        case .callout: [18, 19, 20, 21, 23, 25, 28, 32, 39, 46, 52, 60]
        case .subheadline: [16, 18, 19, 20, 22, 24, 28, 31, 37, 43, 50, 58]
        case .footnote: [16, 16, 16, 18, 20, 22, 24, 29, 33, 40, 46, 52]
        case .caption: [13, 13, 13, 16, 19, 21, 23, 28, 32, 39, 44, 51]
        case .caption2: [13, 13, 13, 13, 18, 20, 22, 25, 29, 35, 41, 48]
        }
    }
}
