import Foundation
@_spi(Resources) import SwiftUI

/// What a chart draws, such as bars and lines.
@preconcurrency @MainActor public protocol ChartContent {
    associatedtype Body: ChartContent
    @ChartContentBuilder var body: Body { get }
    var _items: [_ChartItem] { get }
}

extension ChartContent { public var _items: [_ChartItem] { body._items } }
extension ChartContent where Body == Never { public var body: Never { fatalError() } }
extension Never: ChartContent { public typealias Body = Never; public var _items: [_ChartItem] { [] } }

/// One mark. A line or an area is one mark for each point.
public struct _ChartItem {
    enum Kind { case bar, line, area, point, rule, rectangle, sector }
    /// Where a mark is along one axis.
    enum Span {
        case whole
        case fixed(Double?, Double?)
        /// A value, or the start and end of the unit around it.
        case value(_Plotted, _Plotted?)
        case range(_Plotted, _Plotted)
    }
    enum Size { case area(Double), exact(CGSize) }
    struct Note {
        let position: AnnotationPosition
        let alignment: Alignment
        let spacing: Double?
        let overflow: AnnotationOverflowResolution
        let content: @MainActor (AnnotationContext) -> Group
    }

    let kind: Kind
    var x = Span.whole, y = Span.whole
    var width = MarkDimension.automatic, height = MarkDimension.automatic
    var stacking = MarkStackingMethod.unstacked
    var series: _Plotted?
    var inner = MarkDimension.automatic, outer = MarkDimension.automatic, inset: Double?
    var xLabel = "", yLabel = ""

    var style: AnyShapeStyle?
    var styleBy: _Plotted?, symbolBy: _Plotted?, sizeBy: _Plotted?, lineBy: _Plotted?
    var beside: (value: _Plotted, axis: Axis?, span: MarkDimension)?
    var symbol: AnyChartSymbolShape?, symbolView: Group?
    var size: Size?
    var line: StrokeStyle?
    var curve: InterpolationMethod?
    var corner: Double?
    var opacity = 1.0, blur = 0.0, z = 0.0
    var shadow: (color: Color, radius: Double, x: Double, y: Double)?
    var moved = (left: 0.0, right: 0.0, top: 0.0, bottom: 0.0)
    var usesPlotArea = false
    var notes: [Note] = []
    /// Whether no other bar stands on this one, or on the start of it.
    var isTip = true, isFoot = false
    var mask: [_ChartItem]?
    var clip: (@MainActor (Group) -> Group)?
    var identifier: String?, label: String?, value: String?
    var isUnlisted = false

    init(_ kind: Kind) { self.kind = kind }

    /// What tells one line or area of a chart from another.
    var group: [_Plotted?] { [series, styleBy, symbolBy, lineBy, sizeBy] }
}

public struct _ChartItems: ChartContent {
    public typealias Body = Never
    public let _items: [_ChartItem]
}
public struct AnyChartContent: ChartContent {
    public typealias Body = Never
    public let _items: [_ChartItem]
    public init(_ content: any ChartContent) { _items = content._items }
    public init(erasing content: some ChartContent) { _items = content._items }
}
public struct Plot: ChartContent {
    public typealias Body = Never
    public let _items: [_ChartItem]
    public init(@ChartContentBuilder content: () -> _ChartItems) { _items = content()._items }
}

@preconcurrency @MainActor @resultBuilder public enum ChartContentBuilder {
    public static func buildExpression(_ content: some ChartContent) -> _ChartItems { _ChartItems(_items: content._items) }
    public static func buildExpression(_ rows: ForEach) -> _ChartItems {
        _ChartItems(_items: rows.rows.flatMap { id, _ in (id.base as? ChartRow)?.items ?? [] })
    }
    public static func buildBlock(_ parts: _ChartItems...) -> _ChartItems { buildArray(parts) }
    public static func buildArray(_ parts: [_ChartItems]) -> _ChartItems { _ChartItems(_items: parts.flatMap(\._items)) }
    public static func buildOptional(_ part: _ChartItems?) -> _ChartItems { part ?? _ChartItems(_items: []) }
    public static func buildEither(first: _ChartItems) -> _ChartItems { first }
    public static func buildEither(second: _ChartItems) -> _ChartItems { second }
    public static func buildLimitedAvailability(_ part: _ChartItems) -> _ChartItems { part }
}

/// Carries the marks of one row of a `ForEach`.
private struct ChartRow: Hashable {
    let id: AnyHashable
    let items: [_ChartItem]
    static func == (a: Self, b: Self) -> Bool { a.id == b.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

extension ForEach: ChartContent {
    public typealias Body = Group
    public var _items: [_ChartItem] { ChartContentBuilder.buildExpression(self)._items }

    // Views come first, because a group is chart content too, so that `ForEach` can be.
    @_disfavoredOverload public init<Data: RandomAccessCollection, ID: Hashable>(
        _ data: Data, id: KeyPath<Data.Element, ID>, @ChartContentBuilder content: (Data.Element) -> _ChartItems
    ) {
        self.init(data.map { ChartRow(id: AnyHashable($0[keyPath: id]), items: content($0)._items) }, id: \.self) { _ in EmptyView() }
    }
    @_disfavoredOverload public init<Data: RandomAccessCollection>(_ data: Data, @ChartContentBuilder content: (Data.Element) -> _ChartItems) where Data.Element: Identifiable {
        self.init(data, id: \.id, content: content)
    }
    @_disfavoredOverload public init(_ data: Range<Int>, @ChartContentBuilder content: (Int) -> _ChartItems) { self.init(data, id: \.self, content: content) }
}
extension Group: ChartContent { public var _items: [_ChartItem] { [] } }

public struct AnnotationPosition: Equatable, Sendable {
    enum Kind { case automatic, overlay, top, bottom, leading, trailing, topLeading, topTrailing, bottomLeading, bottomTrailing }
    let kind: Kind
    public static let automatic = Self(kind: .automatic), overlay = Self(kind: .overlay), top = Self(kind: .top), bottom = Self(kind: .bottom)
    public static let leading = Self(kind: .leading), trailing = Self(kind: .trailing), topLeading = Self(kind: .topLeading)
    public static let topTrailing = Self(kind: .topTrailing), bottomLeading = Self(kind: .bottomLeading), bottomTrailing = Self(kind: .bottomTrailing)
}
public struct AnnotationContext: Sendable { public let targetSize: CGSize }
public struct AnnotationOverflowResolution: Sendable {
    public struct Strategy: Sendable {
        enum Kind { case automatic, fit, padScale, disabled }
        let kind: Kind
        var boundary = Boundary.automatic
        public static let fit = Self(kind: .fit), padScale = Self(kind: .padScale), disabled = Self(kind: .disabled), automatic = Self(kind: .automatic)
        public static func fit(to boundary: Boundary) -> Self { Self(kind: .fit, boundary: boundary) }
    }
    public struct Boundary: Sendable {
        enum Kind { case automatic, plot, chart }
        let kind: Kind
        public static let plot = Self(kind: .plot), chart = Self(kind: .chart), automatic = Self(kind: .automatic)
    }
    let x, y: Strategy
    public init(x: Strategy = .automatic, y: Strategy = .automatic) { (self.x, self.y) = (x, y) }
    public static let automatic = Self()
}

extension ChartContent {
    private func changed(_ change: (inout _ChartItem) -> Void) -> _ChartItems {
        _ChartItems(_items: _items.map { item in
            var item = item
            change(&item)
            return item
        })
    }

    // As with views, the innermost style counts.
    public func foregroundStyle(_ style: some ShapeStyle) -> some ChartContent {
        changed { if $0.style == nil, $0.styleBy == nil { $0.style = AnyShapeStyle(style) } }
    }
    public func foregroundStyle(by value: PlottableValue<some Plottable>) -> some ChartContent {
        changed { if $0.style == nil, $0.styleBy == nil { $0.styleBy = value.start } }
    }
    public func symbol(_ symbol: some ChartSymbolShape) -> some ChartContent { changed { $0.symbol = $0.symbol ?? AnyChartSymbolShape(symbol) } }
    public func symbol(by value: PlottableValue<some Plottable>) -> some ChartContent { changed { $0.symbolBy = $0.symbolBy ?? value.start } }
    public func symbol(@ViewBuilder symbol: () -> Group) -> some ChartContent {
        let view = symbol()
        return changed { $0.symbolView = $0.symbolView ?? view }
    }
    public func symbolSize(_ area: CGFloat) -> some ChartContent { changed { $0.size = $0.size ?? .area(area) } }
    public func symbolSize(_ size: CGSize) -> some ChartContent { changed { $0.size = $0.size ?? .exact(size) } }
    public func symbolSize(by value: PlottableValue<some Plottable>) -> some ChartContent { changed { $0.sizeBy = $0.sizeBy ?? value.start } }
    public func lineStyle(_ style: StrokeStyle) -> some ChartContent { changed { $0.line = $0.line ?? style } }
    public func lineStyle(by value: PlottableValue<some Plottable>) -> some ChartContent { changed { $0.lineBy = $0.lineBy ?? value.start } }
    public func interpolationMethod(_ method: InterpolationMethod) -> some ChartContent { changed { $0.curve = $0.curve ?? method } }
    public func cornerRadius(_ radius: CGFloat, style: RoundedCornerStyle = .continuous) -> some ChartContent {
        changed { $0.corner = $0.corner ?? radius }
    }
    public func opacity(_ value: Double) -> some ChartContent { changed { $0.opacity *= min(max(value, 0), 1) } }
    public func blur(radius: CGFloat) -> some ChartContent { changed { $0.blur += radius } }
    public func shadow(color: Color = Color(white: 0, opacity: 0.33), radius: CGFloat, x: CGFloat = 0, y: CGFloat = 0) -> some ChartContent {
        changed { $0.shadow = $0.shadow ?? (color, radius, x, y) }
    }
    public func zIndex(_ value: Double) -> some ChartContent { changed { $0.z += value } }
    public func alignsMarkStylesWithPlotArea(_ aligns: Bool = true) -> some ChartContent { changed { $0.usesPlotArea = aligns } }
    public func compositingLayer() -> some ChartContent { self }
    public func clipShape(_ shape: some Shape, style: FillStyle = FillStyle()) -> some ChartContent {
        changed { $0.clip = { Group(any: $0.clipShape(shape, style: style)) } }
    }
    public func mask(@ChartContentBuilder content: () -> _ChartItems) -> some ChartContent {
        let items = content()._items
        return changed { $0.mask = items }
    }
    public func position(by value: PlottableValue<some Plottable>, axis: Axis? = nil, span: MarkDimension = .automatic) -> some ChartContent {
        changed { $0.beside = $0.beside ?? (value.start, axis, span) }
    }

    public func offset(x: CGFloat = 0, y: CGFloat = 0) -> some ChartContent { offset(xStart: x, xEnd: x, yStart: y, yEnd: y) }
    public func offset(_ value: CGSize) -> some ChartContent { offset(x: value.width, y: value.height) }
    @_disfavoredOverload public func offset(x: CGFloat = 0, yStart: CGFloat = 0, yEnd: CGFloat = 0) -> some ChartContent {
        offset(xStart: x, xEnd: x, yStart: yStart, yEnd: yEnd)
    }
    @_disfavoredOverload public func offset(xStart: CGFloat = 0, xEnd: CGFloat = 0, y: CGFloat = 0) -> some ChartContent {
        offset(xStart: xStart, xEnd: xEnd, yStart: y, yEnd: y)
    }
    @_disfavoredOverload public func offset(xStart: CGFloat = 0, xEnd: CGFloat = 0, yStart: CGFloat = 0, yEnd: CGFloat = 0) -> some ChartContent {
        changed {
            $0.moved.left += xStart
            $0.moved.right += xEnd
            $0.moved.top += yStart
            $0.moved.bottom += yEnd
        }
    }

    public func annotation(
        position: AnnotationPosition = .automatic, alignment: Alignment = .center, spacing: CGFloat? = nil,
        overflowResolution: AnnotationOverflowResolution = .automatic, @ViewBuilder content: () -> Group
    ) -> some ChartContent {
        let view = content()
        return changed { $0.notes.append(.init(position: position, alignment: alignment, spacing: spacing.map { Double($0) }, overflow: overflowResolution) { _ in view }) }
    }
    public func annotation(
        position: AnnotationPosition = .automatic, alignment: Alignment = .center, spacing: CGFloat? = nil,
        overflowResolution: AnnotationOverflowResolution = .automatic, @ViewBuilder content: @escaping @MainActor (AnnotationContext) -> Group
    ) -> some ChartContent {
        changed { $0.notes.append(.init(position: position, alignment: alignment, spacing: spacing.map { Double($0) }, overflow: overflowResolution, content: content)) }
    }

    public func accessibilityLabel(_ label: Text) -> some ChartContent { changed { $0.label = label.plain } }
    @_disfavoredOverload public func accessibilityLabel(_ label: some StringProtocol) -> some ChartContent { changed { $0.label = String(label) } }
    public func accessibilityValue(_ value: Text) -> some ChartContent { changed { $0.value = value.plain } }
    @_disfavoredOverload public func accessibilityValue(_ value: some StringProtocol) -> some ChartContent { changed { $0.value = String(value) } }
    public func accessibilityIdentifier(_ identifier: String) -> some ChartContent { changed { $0.identifier = identifier } }
    public func accessibilityHidden(_ hidden: Bool) -> some ChartContent { changed { $0.isUnlisted = hidden } }
}
