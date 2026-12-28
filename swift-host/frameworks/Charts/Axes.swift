import Foundation
@_spi(Resources) import SwiftUI

/// One value of an axis.
public struct AxisValue: Sendable {
    let value: _Plotted
    public let index: Int
    public let count: Int
    public func `as`<P: Plottable>(_ type: P.Type) -> P? { P.from(value) }
}

/// What an axis draws at one of its values.
public struct _AxisPart {
    enum Kind { case grid, tick(AxisTick.Length), label(LabelOptions) }
    struct LabelOptions {
        var anchor: UnitPoint?
        var collision = AxisValueLabelCollisionResolution.automatic
        var orientation = AxisValueLabelOrientation.automatic
        var gaps: (x: Double?, y: Double?) = (nil, nil)
        var content: (@MainActor () -> Group)?
        var text: ((_Plotted) -> String?)?
    }
    let kind: Kind
    var isCentered: Bool?
    var stroke: StrokeStyle?
    var style: AnyShapeStyle?
    var font: Font?
    var moved = CGSize.zero
}

public protocol AxisMark { var _parts: [_AxisPart] { get } }
public struct _AxisParts: AxisMark { public let _parts: [_AxisPart] }
public typealias AnyAxisMark = _AxisParts
extension _AxisParts { public init(_ mark: any AxisMark) { _parts = mark._parts } }

@resultBuilder public enum AxisMarkBuilder {
    public static func buildExpression(_ mark: some AxisMark) -> _AxisParts { _AxisParts(_parts: mark._parts) }
    public static func buildBlock(_ parts: _AxisParts...) -> _AxisParts { _AxisParts(_parts: parts.flatMap(\._parts)) }
    public static func buildOptional(_ part: _AxisParts?) -> _AxisParts { part ?? _AxisParts(_parts: []) }
    public static func buildEither(first: _AxisParts) -> _AxisParts { first }
    public static func buildEither(second: _AxisParts) -> _AxisParts { second }
    public static func buildLimitedAvailability(_ part: _AxisParts) -> _AxisParts { part }
}

extension AxisMark {
    private func changed(_ change: (inout _AxisPart) -> Void) -> _AxisParts {
        _AxisParts(_parts: _parts.map { part in
            var part = part
            change(&part)
            return part
        })
    }
    public func foregroundStyle(_ style: some ShapeStyle) -> some AxisMark { changed { $0.style = $0.style ?? AnyShapeStyle(style) } }
    public func font(_ font: Font?) -> some AxisMark { changed { $0.font = $0.font ?? font } }
    public func offset(x: CGFloat = 0, y: CGFloat = 0) -> some AxisMark {
        changed {
            $0.moved.width += x
            $0.moved.height += y
        }
    }
    public func offset(_ offset: CGSize) -> some AxisMark { self.offset(x: offset.width, y: offset.height) }
}

public struct AxisGridLine: AxisMark {
    public let _parts: [_AxisPart]
    public init(centered: Bool? = nil, stroke: StrokeStyle? = nil) { _parts = [_AxisPart(kind: .grid, isCentered: centered, stroke: stroke)] }
}
public struct AxisTick: AxisMark {
    public struct Length: Sendable {
        enum Kind { case automatic, fixed(Double), label(Double), longest(Double) }
        let kind: Kind
        public static let automatic = Self(kind: .automatic), label = Self(kind: .label(0)), longestLabel = Self(kind: .longest(0))
        public static func label(extendPastBy more: CGFloat = 0) -> Self { Self(kind: .label(more)) }
        public static func longestLabel(extendPastBy more: CGFloat = 0) -> Self { Self(kind: .longest(more)) }
    }
    public let _parts: [_AxisPart]
    public init(centered: Bool? = nil, length: Length = .automatic, stroke: StrokeStyle? = nil) {
        _parts = [_AxisPart(kind: .tick(length), isCentered: centered, stroke: stroke)]
    }
    @_disfavoredOverload public init(centered: Bool? = nil, length: CGFloat, stroke: StrokeStyle? = nil) {
        self.init(centered: centered, length: Length(kind: .fixed(length)), stroke: stroke)
    }
}

public struct AxisValueLabelOrientation: Sendable {
    enum Kind { case automatic, horizontal, vertical, verticalReversed }
    let kind: Kind
    public static let automatic = Self(kind: .automatic), horizontal = Self(kind: .horizontal)
    public static let vertical = Self(kind: .vertical), verticalReversed = Self(kind: .verticalReversed)
}
public struct AxisValueLabelCollisionResolution: Sendable {
    enum Kind { case automatic, greedy, truncate, disabled }
    let kind: Kind
    var spacing: Double?
    public static let automatic = Self(kind: .automatic), greedy = Self(kind: .greedy), truncate = Self(kind: .truncate), disabled = Self(kind: .disabled)
    public static func greedy(priority: Double = 0, minimumSpacing: CGFloat? = nil) -> Self { Self(kind: .greedy, spacing: minimumSpacing.map { Double($0) }) }
}

public struct AxisValueLabel: AxisMark {
    public let _parts: [_AxisPart]

    private init(_ centered: Bool?, _ options: _AxisPart.LabelOptions) { _parts = [_AxisPart(kind: .label(options), isCentered: centered)] }

    public init(
        centered: Bool? = nil, anchor: UnitPoint? = nil, multiLabelAlignment: Alignment? = nil,
        collisionResolution: AxisValueLabelCollisionResolution = .automatic, offsetsMarks: Bool? = nil,
        orientation: AxisValueLabelOrientation = .automatic, horizontalSpacing: CGFloat? = nil, verticalSpacing: CGFloat? = nil
    ) {
        self.init(centered, .init(anchor: anchor, collision: collisionResolution, orientation: orientation, gaps: (horizontalSpacing.map { Double($0) }, verticalSpacing.map { Double($0) })))
    }
    public init(
        centered: Bool? = nil, anchor: UnitPoint? = nil, multiLabelAlignment: Alignment? = nil,
        collisionResolution: AxisValueLabelCollisionResolution = .automatic, offsetsMarks: Bool? = nil,
        orientation: AxisValueLabelOrientation = .automatic, horizontalSpacing: CGFloat? = nil, verticalSpacing: CGFloat? = nil,
        @ViewBuilder content: @escaping @MainActor () -> Group
    ) {
        self.init(centered, .init(anchor: anchor, collision: collisionResolution, orientation: orientation, gaps: (horizontalSpacing.map { Double($0) }, verticalSpacing.map { Double($0) }), content: content))
    }
    @_disfavoredOverload public init(
        _ title: some StringProtocol, centered: Bool? = nil, anchor: UnitPoint? = nil, multiLabelAlignment: Alignment? = nil,
        collisionResolution: AxisValueLabelCollisionResolution = .automatic, offsetsMarks: Bool? = nil,
        orientation: AxisValueLabelOrientation = .automatic, horizontalSpacing: CGFloat? = nil, verticalSpacing: CGFloat? = nil
    ) {
        let title = String(title)
        self.init(centered, .init(anchor: anchor, collision: collisionResolution, orientation: orientation, gaps: (horizontalSpacing.map { Double($0) }, verticalSpacing.map { Double($0) }), text: { _ in title }))
    }
    public init<Format: FormatStyle>(
        format: Format, centered: Bool? = nil, anchor: UnitPoint? = nil, multiLabelAlignment: Alignment? = nil,
        collisionResolution: AxisValueLabelCollisionResolution = .automatic, offsetsMarks: Bool? = nil,
        orientation: AxisValueLabelOrientation = .automatic, horizontalSpacing: CGFloat? = nil, verticalSpacing: CGFloat? = nil
    ) where Format.FormatInput: Plottable, Format.FormatOutput == String {
        self.init(centered, .init(anchor: anchor, collision: collisionResolution, orientation: orientation, gaps: (horizontalSpacing.map { Double($0) }, verticalSpacing.map { Double($0) }), text: format.text))
    }
}
extension FormatStyle where FormatInput: Plottable, FormatOutput == String {
    var text: (_Plotted) -> String? { { FormatInput.from($0).map(format) } }
}

public struct AxisMarkPreset: Sendable {
    enum Kind { case automatic, extended, aligned, inset }
    let kind: Kind
    public static let automatic = Self(kind: .automatic), extended = Self(kind: .extended), aligned = Self(kind: .aligned), inset = Self(kind: .inset)
}
public struct AxisMarkPosition: Sendable {
    enum Kind { case automatic, leading, trailing, top, bottom }
    let kind: Kind
    public static let automatic = Self(kind: .automatic), leading = Self(kind: .leading), trailing = Self(kind: .trailing)
    public static let top = Self(kind: .top), bottom = Self(kind: .bottom)
}
public struct AxisMarkValues: Sendable {
    enum Kind {
        case automatic(least: Double, count: Int?)
        case dates(Calendar.Component, Int, Calendar?)
        case step(Double)
        case values([_Plotted])
    }
    let kind: Kind
    var roundsLow: Bool?, roundsHigh: Bool?
    public static var automatic: Self { automatic(desiredCount: nil) }
    public static func automatic(desiredCount: Int? = nil, roundLowerBound: Bool? = nil, roundUpperBound: Bool? = nil) -> Self {
        Self(kind: .automatic(least: 0, count: desiredCount), roundsLow: roundLowerBound, roundsHigh: roundUpperBound)
    }
    public static func automatic(
        minimumStride: some BinaryFloatingPoint, desiredCount: Int? = nil, roundLowerBound: Bool? = nil, roundUpperBound: Bool? = nil
    ) -> Self {
        Self(kind: .automatic(least: Double(minimumStride), count: desiredCount), roundsLow: roundLowerBound, roundsHigh: roundUpperBound)
    }
    public static func stride(
        by component: Calendar.Component, count: Int = 1, roundLowerBound: Bool? = nil, roundUpperBound: Bool? = nil, calendar: Calendar? = nil
    ) -> Self {
        Self(kind: .dates(component, count, calendar), roundsLow: roundLowerBound, roundsHigh: roundUpperBound)
    }
    public static func stride(by stepSize: some BinaryFloatingPoint, roundLowerBound: Bool? = nil, roundUpperBound: Bool? = nil) -> Self {
        Self(kind: .step(Double(stepSize)), roundsLow: roundLowerBound, roundsHigh: roundUpperBound)
    }
}

public protocol AxisContent { var _marks: [AxisMarks] { get } }
public struct _AxisContents: AxisContent { public let _marks: [AxisMarks] }
public typealias AnyAxisContent = _AxisContents
extension _AxisContents { public init(_ content: any AxisContent) { _marks = content._marks } }

@resultBuilder public enum AxisContentBuilder {
    public static func buildExpression(_ content: some AxisContent) -> _AxisContents { _AxisContents(_marks: content._marks) }
    public static func buildBlock(_ parts: _AxisContents...) -> _AxisContents { _AxisContents(_marks: parts.flatMap(\._marks)) }
    public static func buildOptional(_ part: _AxisContents?) -> _AxisContents { part ?? _AxisContents(_marks: []) }
    public static func buildEither(first: _AxisContents) -> _AxisContents { first }
    public static func buildEither(second: _AxisContents) -> _AxisContents { second }
    public static func buildLimitedAvailability(_ part: _AxisContents) -> _AxisContents { part }
}

public struct AxisMarks: AxisContent {
    let preset: AxisMarkPreset, position: AxisMarkPosition, values: AxisMarkValues
    /// nil for the usual lines and labels.
    var parts: (@MainActor (AxisValue) -> _AxisParts)?
    var text: ((_Plotted) -> String?)?
    var stroke: StrokeStyle?
    public var _marks: [AxisMarks] { [self] }

    private init(_ preset: AxisMarkPreset, _ position: AxisMarkPosition, _ values: AxisMarkValues) {
        (self.preset, self.position, self.values) = (preset, position, values)
    }
    private static func list(_ values: [some Plottable]) -> AxisMarkValues { AxisMarkValues(kind: .values(values.map(\.plotted))) }

    public init(
        preset: AxisMarkPreset = .automatic, position: AxisMarkPosition = .automatic, values: AxisMarkValues = .automatic,
        @AxisMarkBuilder content: @escaping @MainActor (AxisValue) -> _AxisParts
    ) {
        self.init(preset, position, values)
        parts = content
    }
    public init(
        preset: AxisMarkPreset = .automatic, position: AxisMarkPosition = .automatic, values: [some Plottable],
        @AxisMarkBuilder content: @escaping @MainActor (AxisValue) -> _AxisParts
    ) {
        self.init(preset, position, Self.list(values))
        parts = content
    }
    public init(
        preset: AxisMarkPreset = .automatic, position: AxisMarkPosition = .automatic, values: AxisMarkValues = .automatic,
        @AxisMarkBuilder content: @escaping @MainActor () -> _AxisParts
    ) {
        self.init(preset, position, values)
        parts = { _ in content() }
    }
    public init(
        preset: AxisMarkPreset = .automatic, position: AxisMarkPosition = .automatic, values: [some Plottable],
        @AxisMarkBuilder content: @escaping @MainActor () -> _AxisParts
    ) {
        self.init(preset, position, Self.list(values))
        parts = { _ in content() }
    }
    public init<Format: FormatStyle>(
        format: Format, preset: AxisMarkPreset = .automatic, position: AxisMarkPosition = .automatic, values: AxisMarkValues = .automatic, stroke: StrokeStyle? = nil
    ) where Format.FormatInput: Plottable, Format.FormatOutput == String {
        self.init(preset, position, values)
        (text, self.stroke) = (format.text, stroke)
    }
    public init<Value: Plottable, Format: FormatStyle>(
        format: Format, preset: AxisMarkPreset = .automatic, position: AxisMarkPosition = .automatic, values: [Value], stroke: StrokeStyle? = nil
    ) where Format.FormatInput == Value, Format.FormatOutput == String {
        self.init(preset, position, Self.list(values))
        (text, self.stroke) = (format.text, stroke)
    }
    public init(preset: AxisMarkPreset = .automatic, position: AxisMarkPosition = .automatic, values: AxisMarkValues = .automatic, stroke: StrokeStyle? = nil) {
        self.init(preset, position, values)
        self.stroke = stroke
    }
    public init(preset: AxisMarkPreset = .automatic, position: AxisMarkPosition = .automatic, values: [some Plottable], stroke: StrokeStyle? = nil) {
        self.init(preset, position, Self.list(values))
        self.stroke = stroke
    }
}

extension View {
    public func chartXAxis(_ visibility: Visibility) -> some View { chart { $0.x.visibility = visibility } }
    public func chartYAxis(_ visibility: Visibility) -> some View { chart { $0.y.visibility = visibility } }
    public func chartXAxis(@AxisContentBuilder content: () -> _AxisContents) -> some View {
        let marks = content()._marks
        return chart { $0.x.marks = marks }
    }
    public func chartYAxis(@AxisContentBuilder content: () -> _AxisContents) -> some View {
        let marks = content()._marks
        return chart { $0.y.marks = marks }
    }

    private func title(
        _ axis: WritableKeyPath<ChartOptions, AxisOptions>, _ position: AnnotationPosition, _ alignment: Alignment?, _ spacing: CGFloat?, _ view: Group
    ) -> some View {
        chart { $0[keyPath: axis].titles.append(AxisTitle(view: view, position: position, alignment: alignment, spacing: spacing.map { Double($0) })) }
    }
    public func chartXAxisLabel(
        position: AnnotationPosition = .automatic, alignment: Alignment? = nil, spacing: CGFloat? = nil, @ViewBuilder content: () -> Group
    ) -> some View { title(\.x, position, alignment, spacing, content()) }
    @_disfavoredOverload public func chartXAxisLabel(
        _ label: some StringProtocol, position: AnnotationPosition = .automatic, alignment: Alignment? = nil, spacing: CGFloat? = nil
    ) -> some View { title(\.x, position, alignment, spacing, Group(any: Text(verbatim: String(label)))) }
    public func chartYAxisLabel(
        position: AnnotationPosition = .automatic, alignment: Alignment? = nil, spacing: CGFloat? = nil, @ViewBuilder content: () -> Group
    ) -> some View { title(\.y, position, alignment, spacing, content()) }
    @_disfavoredOverload public func chartYAxisLabel(
        _ label: some StringProtocol, position: AnnotationPosition = .automatic, alignment: Alignment? = nil, spacing: CGFloat? = nil
    ) -> some View { title(\.y, position, alignment, spacing, Group(any: Text(verbatim: String(label)))) }

    public func chartLegend(_ visibility: Visibility) -> some View { chart { $0.legend.visibility = visibility } }
    public func chartLegend(position: AnnotationPosition = .automatic, alignment: Alignment? = nil, spacing: CGFloat? = nil) -> some View {
        chart { $0.legend = (.automatic, position, alignment, spacing.map { Double($0) }, nil) }
    }
    public func chartLegend(
        position: AnnotationPosition = .automatic, alignment: Alignment? = nil, spacing: CGFloat? = nil, @ViewBuilder content: () -> Group
    ) -> some View {
        let view = content()
        return chart { $0.legend = (.visible, position, alignment, spacing.map { Double($0) }, view) }
    }
}
