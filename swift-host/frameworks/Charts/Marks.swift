import Foundation
@_spi(Resources) import SwiftUI

public struct MarkDimension: ExpressibleByFloatLiteral, ExpressibleByIntegerLiteral, Sendable {
    enum Kind { case automatic, fixed(Double), ratio(Double), inset(Double) }
    let kind: Kind
    public static var automatic: Self { Self(kind: .automatic) }
    public static func ratio(_ value: CGFloat) -> Self { Self(kind: .ratio(value)) }
    public static func inset(_ value: CGFloat) -> Self { Self(kind: .inset(value)) }
    public static func fixed(_ value: CGFloat) -> Self { Self(kind: .fixed(value)) }
    init(kind: Kind) { self.kind = kind }
    public init(floatLiteral value: Double) { kind = .fixed(value) }
    public init(integerLiteral value: Int) { kind = .fixed(Double(value)) }

    /// The part of the room that this takes.
    func length(in room: Double, usual: Double) -> Double {
        switch kind {
        case .automatic: usual
        case .fixed(let value): value
        case .ratio(let part): room * part
        case .inset(let inset): max(0, room - 2 * inset)
        }
    }
}

public struct MarkStackingMethod: Equatable, Sendable {
    enum Kind { case standard, normalized, center, unstacked }
    let kind: Kind
    public static let standard = Self(kind: .standard), normalized = Self(kind: .normalized), center = Self(kind: .center), unstacked = Self(kind: .unstacked)
}

public struct InterpolationMethod: Sendable {
    enum Kind { case linear, cardinal(Double), catmullRom(Double), step(Double), monotone }
    let kind: Kind
    public static let linear = Self(kind: .linear), cardinal = Self(kind: .cardinal(0)), catmullRom = Self(kind: .catmullRom(0.5)), monotone = Self(kind: .monotone)
    public static let stepStart = Self(kind: .step(0)), stepCenter = Self(kind: .step(0.5)), stepEnd = Self(kind: .step(1))
    public static func cardinal(tension: CGFloat) -> Self { Self(kind: .cardinal(tension)) }
    public static func catmullRom(alpha: CGFloat) -> Self { Self(kind: .catmullRom(alpha)) }
}

extension _ChartItem {
    fileprivate func x(_ value: PlottableValue<some Plottable>) -> Self { with { ($0.x, $0.xLabel) = (.value(value.start, value.end), value.label) } }
    fileprivate func y(_ value: PlottableValue<some Plottable>) -> Self { with { ($0.y, $0.yLabel) = (.value(value.start, value.end), value.label) } }
    fileprivate func x<V>(_ start: PlottableValue<V>, _ end: PlottableValue<V>) -> Self {
        with { ($0.x, $0.xLabel) = (.range(start.start, end.end ?? end.start), start.label) }
    }
    fileprivate func y<V>(_ start: PlottableValue<V>, _ end: PlottableValue<V>) -> Self {
        with { ($0.y, $0.yLabel) = (.range(start.start, end.end ?? end.start), start.label) }
    }
    fileprivate func x(from start: CGFloat?, to end: CGFloat?) -> Self {
        with { if start != nil || end != nil { $0.x = .fixed(start.map { Double($0) }, end.map { Double($0) }) } }
    }
    fileprivate func y(from start: CGFloat?, to end: CGFloat?) -> Self {
        with { if start != nil || end != nil { $0.y = .fixed(start.map { Double($0) }, end.map { Double($0) }) } }
    }
    fileprivate func with(_ change: (inout Self) -> Void) -> Self {
        var item = self
        change(&item)
        return item
    }
}

/// Bars that share a place stand on each other.
public struct BarMark: ChartContent {
    public typealias Body = Never
    let item: _ChartItem
    public var _items: [_ChartItem] { [item] }

    public init(
        x: PlottableValue<some Plottable>, y: PlottableValue<some Plottable>, width: MarkDimension = .automatic, height: MarkDimension = .automatic,
        stacking: MarkStackingMethod = .standard
    ) {
        item = _ChartItem(.bar).x(x).y(y).with { ($0.width, $0.height, $0.stacking) = (width, height, stacking) }
    }
    public init(
        x: PlottableValue<some Plottable>, yStart: CGFloat? = nil, yEnd: CGFloat? = nil, width: MarkDimension = .automatic,
        stacking: MarkStackingMethod = .standard
    ) {
        item = _ChartItem(.bar).x(x).y(from: yStart, to: yEnd).with { ($0.width, $0.stacking) = (width, stacking) }
    }
    public init(
        xStart: CGFloat? = nil, xEnd: CGFloat? = nil, y: PlottableValue<some Plottable>, height: MarkDimension = .automatic,
        stacking: MarkStackingMethod = .standard
    ) {
        item = _ChartItem(.bar).x(from: xStart, to: xEnd).y(y).with { ($0.height, $0.stacking) = (height, stacking) }
    }
    public init<X: Plottable>(xStart: PlottableValue<X>, xEnd: PlottableValue<X>, y: PlottableValue<some Plottable>, height: MarkDimension = .automatic) {
        item = _ChartItem(.bar).x(xStart, xEnd).y(y).with { $0.height = height }
    }
    public init<X: Plottable>(xStart: PlottableValue<X>, xEnd: PlottableValue<X>, yStart: CGFloat? = nil, yEnd: CGFloat? = nil) {
        item = _ChartItem(.bar).x(xStart, xEnd).y(from: yStart, to: yEnd)
    }
    public init<Y: Plottable>(x: PlottableValue<some Plottable>, yStart: PlottableValue<Y>, yEnd: PlottableValue<Y>, width: MarkDimension = .automatic) {
        item = _ChartItem(.bar).x(x).y(yStart, yEnd).with { $0.width = width }
    }
    public init<Y: Plottable>(xStart: CGFloat? = nil, xEnd: CGFloat? = nil, yStart: PlottableValue<Y>, yEnd: PlottableValue<Y>) {
        item = _ChartItem(.bar).x(from: xStart, to: xEnd).y(yStart, yEnd)
    }
}

public struct LineMark: ChartContent {
    public typealias Body = Never
    let item: _ChartItem
    public var _items: [_ChartItem] { [item] }

    public init(x: PlottableValue<some Plottable>, y: PlottableValue<some Plottable>) { item = _ChartItem(.line).x(x).y(y) }
    public init(x: PlottableValue<some Plottable>, y: PlottableValue<some Plottable>, series: PlottableValue<some Plottable>) {
        item = _ChartItem(.line).x(x).y(y).with { $0.series = series.start }
    }
}

public struct AreaMark: ChartContent {
    public typealias Body = Never
    let item: _ChartItem
    public var _items: [_ChartItem] { [item] }

    public init(x: PlottableValue<some Plottable>, y: PlottableValue<some Plottable>, stacking: MarkStackingMethod = .standard) {
        item = _ChartItem(.area).x(x).y(y).with { $0.stacking = stacking }
    }
    public init(
        x: PlottableValue<some Plottable>, y: PlottableValue<some Plottable>, series: PlottableValue<some Plottable>,
        stacking: MarkStackingMethod = .standard
    ) {
        item = _ChartItem(.area).x(x).y(y).with { ($0.series, $0.stacking) = (series.start, stacking) }
    }
    public init<X: Plottable>(xStart: PlottableValue<X>, xEnd: PlottableValue<X>, y: PlottableValue<some Plottable>) {
        item = _ChartItem(.area).x(xStart, xEnd).y(y)
    }
    public init<Y: Plottable>(x: PlottableValue<some Plottable>, yStart: PlottableValue<Y>, yEnd: PlottableValue<Y>) {
        item = _ChartItem(.area).x(x).y(yStart, yEnd)
    }
    public init<X: Plottable>(
        xStart: PlottableValue<X>, xEnd: PlottableValue<X>, y: PlottableValue<some Plottable>, series: PlottableValue<some Plottable>
    ) {
        item = _ChartItem(.area).x(xStart, xEnd).y(y).with { $0.series = series.start }
    }
    public init<Y: Plottable>(
        x: PlottableValue<some Plottable>, yStart: PlottableValue<Y>, yEnd: PlottableValue<Y>, series: PlottableValue<some Plottable>
    ) {
        item = _ChartItem(.area).x(x).y(yStart, yEnd).with { $0.series = series.start }
    }
}

public struct PointMark: ChartContent {
    public typealias Body = Never
    let item: _ChartItem
    public var _items: [_ChartItem] { [item] }

    public init(x: PlottableValue<some Plottable>, y: PlottableValue<some Plottable>) { item = _ChartItem(.point).x(x).y(y) }
    public init(x: PlottableValue<some Plottable>, y: CGFloat? = nil) { item = _ChartItem(.point).x(x).y(from: y, to: y) }
    public init(x: CGFloat? = nil, y: PlottableValue<some Plottable>) { item = _ChartItem(.point).x(from: x, to: x).y(y) }
}

public struct RuleMark: ChartContent {
    public typealias Body = Never
    let item: _ChartItem
    public var _items: [_ChartItem] { [item] }

    public init(xStart: CGFloat? = nil, xEnd: CGFloat? = nil, y: PlottableValue<some Plottable>) {
        item = _ChartItem(.rule).x(from: xStart, to: xEnd).y(y)
    }
    public init<X: Plottable>(xStart: PlottableValue<X>, xEnd: PlottableValue<X>, y: PlottableValue<some Plottable>) {
        item = _ChartItem(.rule).x(xStart, xEnd).y(y)
    }
    public init<X: Plottable>(xStart: PlottableValue<X>, xEnd: PlottableValue<X>, y: CGFloat? = nil) {
        item = _ChartItem(.rule).x(xStart, xEnd).y(from: y, to: y)
    }
    public init(x: PlottableValue<some Plottable>, yStart: CGFloat? = nil, yEnd: CGFloat? = nil) {
        item = _ChartItem(.rule).x(x).y(from: yStart, to: yEnd)
    }
    public init<Y: Plottable>(x: PlottableValue<some Plottable>, yStart: PlottableValue<Y>, yEnd: PlottableValue<Y>) {
        item = _ChartItem(.rule).x(x).y(yStart, yEnd)
    }
    public init<Y: Plottable>(x: CGFloat? = nil, yStart: PlottableValue<Y>, yEnd: PlottableValue<Y>) {
        item = _ChartItem(.rule).x(from: x, to: x).y(yStart, yEnd)
    }
}

public struct RectangleMark: ChartContent {
    public typealias Body = Never
    let item: _ChartItem
    public var _items: [_ChartItem] { [item] }

    public init(
        x: PlottableValue<some Plottable>, y: PlottableValue<some Plottable>, width: MarkDimension = .automatic, height: MarkDimension = .automatic
    ) {
        item = _ChartItem(.rectangle).x(x).y(y).with { ($0.width, $0.height) = (width, height) }
    }
    public init(x: PlottableValue<some Plottable>, yStart: CGFloat? = nil, yEnd: CGFloat? = nil, width: MarkDimension = .automatic) {
        item = _ChartItem(.rectangle).x(x).y(from: yStart, to: yEnd).with { $0.width = width }
    }
    public init(xStart: CGFloat? = nil, xEnd: CGFloat? = nil, y: PlottableValue<some Plottable>, height: MarkDimension = .automatic) {
        item = _ChartItem(.rectangle).x(from: xStart, to: xEnd).y(y).with { $0.height = height }
    }
    public init<X: Plottable>(xStart: PlottableValue<X>, xEnd: PlottableValue<X>, y: PlottableValue<some Plottable>, height: MarkDimension = .automatic) {
        item = _ChartItem(.rectangle).x(xStart, xEnd).y(y).with { $0.height = height }
    }
    public init<X: Plottable>(xStart: PlottableValue<X>, xEnd: PlottableValue<X>, yStart: CGFloat? = nil, yEnd: CGFloat? = nil) {
        item = _ChartItem(.rectangle).x(xStart, xEnd).y(from: yStart, to: yEnd)
    }
    public init<Y: Plottable>(x: PlottableValue<some Plottable>, yStart: PlottableValue<Y>, yEnd: PlottableValue<Y>, width: MarkDimension = .automatic) {
        item = _ChartItem(.rectangle).x(x).y(yStart, yEnd).with { $0.width = width }
    }
    public init<Y: Plottable>(xStart: CGFloat? = nil, xEnd: CGFloat? = nil, yStart: PlottableValue<Y>, yEnd: PlottableValue<Y>) {
        item = _ChartItem(.rectangle).x(from: xStart, to: xEnd).y(yStart, yEnd)
    }
    public init<X: Plottable, Y: Plottable>(
        xStart: PlottableValue<X>, xEnd: PlottableValue<X>, yStart: PlottableValue<Y>, yEnd: PlottableValue<Y>
    ) {
        item = _ChartItem(.rectangle).x(xStart, xEnd).y(yStart, yEnd)
    }
    public init(xStart: CGFloat? = nil, xEnd: CGFloat? = nil, yStart: CGFloat? = nil, yEnd: CGFloat? = nil) {
        item = _ChartItem(.rectangle).x(from: xStart, to: xEnd).y(from: yStart, to: yEnd)
    }
}

/// Part of a pie, or of a ring with an inner radius.
public struct SectorMark: ChartContent {
    public typealias Body = Never
    let item: _ChartItem
    public var _items: [_ChartItem] { [item] }

    public init(
        angle: PlottableValue<some Plottable>, innerRadius: MarkDimension = .automatic, outerRadius: MarkDimension = .automatic,
        angularInset: CGFloat? = nil
    ) {
        item = _ChartItem(.sector).x(angle).with { ($0.inner, $0.outer, $0.inset) = (innerRadius, outerRadius, angularInset.map { Double($0) }) }
    }
}
