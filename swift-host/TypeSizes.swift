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
