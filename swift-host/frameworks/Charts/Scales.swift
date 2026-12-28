import Foundation
@_spi(Resources) import SwiftUI

public struct ScaleType: Sendable {
    enum Kind { case linear, log, power(Double), symmetricLog(Double), date, category }
    let kind: Kind
    public static let linear = Self(kind: .linear), log = Self(kind: .log), date = Self(kind: .date), category = Self(kind: .category)
    public static let squareRoot = Self(kind: .power(0.5)), symmetricLog = Self(kind: .symmetricLog(1))
    public static func power(exponent: Double) -> Self { Self(kind: .power(exponent)) }
    public static func symmetricLog(slopeAtZero: Double) -> Self { Self(kind: .symmetricLog(slopeAtZero)) }

    func forward(_ value: Double) -> Double {
        switch kind {
        case .linear, .date, .category: value
        case .log: Foundation.log(max(value, .leastNormalMagnitude))
        case .power(let exponent): value < 0 ? -pow(-value, exponent) : pow(value, exponent)
        case .symmetricLog(let slope): (value < 0 ? -1 : 1) * Foundation.log1p(abs(value) * slope)
        }
    }
    func back(_ value: Double) -> Double {
        switch kind {
        case .linear, .date, .category: value
        case .log: exp(value)
        case .power(let exponent): value < 0 ? -pow(-value, 1 / exponent) : pow(value, 1 / exponent)
        case .symmetricLog(let slope): (value < 0 ? -1 : 1) * expm1(abs(value)) / slope
        }
    }
}

public enum _Domain {
    /// The names in their order, or numbers whose least and largest count.
    case values([_Plotted])
    case automatic(includesZero: Bool?, isReversed: Bool, change: ((inout [_Plotted]) -> Void)?)
}
public protocol ScaleDomain { func _makeScaleDomain() -> _Domain }
extension ClosedRange: ScaleDomain where Bound: Plottable {
    public func _makeScaleDomain() -> _Domain { .values([lowerBound.plotted, upperBound.plotted]) }
}
extension Array: ScaleDomain where Element: Plottable { public func _makeScaleDomain() -> _Domain { .values(map(\.plotted)) } }
extension ArraySlice: ScaleDomain where Element: Plottable { public func _makeScaleDomain() -> _Domain { .values(map(\.plotted)) } }

public struct AutomaticScaleDomain: ScaleDomain {
    let domain: _Domain
    public func _makeScaleDomain() -> _Domain { domain }
}
extension ScaleDomain where Self == AutomaticScaleDomain {
    public static var automatic: Self { automatic() }
    public static func automatic(includesZero: Bool? = nil, reversed: Bool? = nil) -> Self {
        Self(domain: .automatic(includesZero: includesZero, isReversed: reversed ?? false, change: nil))
    }
    public static func automatic<DataValue: Plottable>(
        includesZero: Bool? = nil, reversed: Bool? = nil, dataType: DataValue.Type, modifyInferredDomain: @escaping (inout [DataValue]) -> Void
    ) -> Self {
        Self(domain: .automatic(includesZero: includesZero, isReversed: reversed ?? false) { domain in
            var values = domain.compactMap { DataValue.from($0) }
            modifyInferredDomain(&values)
            domain = values.map(\.plotted)
        })
    }
}

public protocol ScaleRange<VisualValue> {
    associatedtype VisualValue
    func _makeScaleRange() -> [VisualValue]
}
extension Array: ScaleRange { public func _makeScaleRange() -> [Element] { self } }
extension ArraySlice: ScaleRange { public func _makeScaleRange() -> [Element] { Array(self) } }
extension ClosedRange: ScaleRange where Bound: BinaryFloatingPoint { public func _makeScaleRange() -> [Bound] { [lowerBound, upperBound] } }
extension Gradient: ScaleRange { public func _makeScaleRange() -> [Color] { stops.map(\.color) } }

/// Where the ends of a scale go in the plot.
public enum _Extent { case padded(Double, Double), exact(Double, Double) }
public protocol PositionScaleRange: ScaleRange where VisualValue == CGFloat { var _extent: _Extent { get } }
extension PositionScaleRange { public var _extent: _Extent {
    let ends = _makeScaleRange()
    return .exact(ends.first ?? 0, ends.last ?? 0)
} }
extension Array: PositionScaleRange where Element == CGFloat {}
extension ArraySlice: PositionScaleRange where Element == CGFloat {}
extension ClosedRange: PositionScaleRange where Bound == CGFloat {}
public struct PlotDimensionScaleRange: PositionScaleRange {
    let start, end: Double
    public func _makeScaleRange() -> [CGFloat] { [] }
    public var _extent: _Extent { .padded(start, end) }
}
extension PositionScaleRange where Self == PlotDimensionScaleRange {
    public static var plotDimension: Self { Self(start: 0, end: 0) }
    public static func plotDimension(padding: CGFloat) -> Self { Self(start: padding, end: padding) }
    public static func plotDimension(startPadding: CGFloat = 0, endPadding: CGFloat = 0) -> Self { Self(start: startPadding, end: endPadding) }
}

/// Turns values into places along one side of the plot.
struct Scale {
    /// The names on a scale of categories, or nil.
    var names: [String]?
    var isDate = false
    var low = 0.0, high = 1.0
    var type = ScaleType.linear
    /// Where the scale starts and ends, in points from the leading or top edge.
    var start = 0.0, end = 1.0

    var isNames: Bool { names != nil }
    var length: Double { abs(end - start) }
    /// The room of one name.
    var band: Double { length / Double(max(names?.count ?? 1, 1)) }

    func place(_ value: Double) -> Double {
        let (a, b) = (type.forward(low), type.forward(high))
        return b == a ? (start + end) / 2 : start + (end - start) * (type.forward(value) - a) / (b - a)
    }
    /// The middle of a name's room, or the place of a number or date.
    func place(_ value: _Plotted) -> Double? {
        switch value {
        case .name(let name):
            guard let names, let index = names.firstIndex(of: name) else { return nil }
            return start + (end - start) * (Double(index) + 0.5) / Double(names.count)
        case .number(let amount), .date(let amount): return isNames || !amount.isFinite ? nil : place(amount)
        }
    }
    func room(_ value: _Plotted) -> ClosedRange<Double>? {
        guard let middle = place(value) else { return nil }
        return isNames ? middle - band / 2...middle + band / 2 : middle...middle
    }
    func value(at place: Double) -> _Plotted? {
        guard end != start else { return nil }
        let part = (place - start) / (end - start)
        if let names {
            let index = Int((part * Double(names.count)).rounded(.down))
            return names.indices.contains(index) ? .name(names[index]) : nil
        }
        let (a, b) = (type.forward(low), type.forward(high))
        let amount = type.back(a + (b - a) * part)
        return isDate ? .date(amount) : .number(amount)
    }
    func wrap(_ amount: Double) -> _Plotted { isDate ? .date(amount) : .number(amount) }

    var domain: [_Plotted] { names.map { $0.map { .name($0) } } ?? [wrap(low), wrap(high)] }
}

/// What the app set for one axis.
struct AxisOptions {
    var visibility = Visibility.automatic
    var marks: [AxisMarks]?
    var domain: _Domain?
    var extent: _Extent?
    var type: ScaleType?
    var titles: [AxisTitle] = []
    var select: ((_Plotted?) -> Void)?
    var selectRange: ((_Plotted, _Plotted)?) -> Void = { _ in }
    var selectsRange = false
}
struct AxisTitle {
    let view: Group, position: AnnotationPosition, alignment: Alignment?, spacing: Double?
}
/// What names or numbers look like: the values in their order, and what each becomes.
struct LookOptions<Look> {
    var domain: [_Plotted]?
    var range: [Look] = []
    var look: ((_Plotted) -> Look?)?
}
struct ChartOptions {
    var x = AxisOptions(), y = AxisOptions()
    var styles = LookOptions<AnyShapeStyle>(), symbols = LookOptions<AnyChartSymbolShape>()
    var lines = LookOptions<StrokeStyle>(), sizes = LookOptions<CGFloat>()
    var legend: (visibility: Visibility, position: AnnotationPosition, alignment: Alignment?, spacing: Double?, view: Group?) = (.automatic, .automatic, nil, nil, nil)
    var plotStyle: (@MainActor (ChartPlotContent) -> Group)?
    var above: [Layer] = [], below: [Layer] = []
    var gesture: (@MainActor (ChartProxy, Group) -> Group)?
    var selectAngle: ((_Plotted?) -> Void)?

    struct Layer {
        let alignment: Alignment
        let content: @MainActor (ChartProxy) -> Group
    }
}
private struct ChartKey: EnvironmentKey { static var defaultValue: ChartOptions { ChartOptions() } }
extension EnvironmentValues { var chart: ChartOptions { get { self[ChartKey.self] } set { self[ChartKey.self] = newValue } } }

extension View {
    func chart(_ change: @escaping (inout ChartOptions) -> Void) -> some View { transformEnvironment(\.chart, transform: change) }
}

extension View {
    private func scale(
        _ axis: WritableKeyPath<ChartOptions, AxisOptions>, _ domain: (any ScaleDomain)?, _ range: (any PositionScaleRange)?, _ type: ScaleType?
    ) -> some View {
        let (domain, extent) = (domain?._makeScaleDomain(), range?._extent)
        return chart {
            if let domain { $0[keyPath: axis].domain = domain }
            if let extent { $0[keyPath: axis].extent = extent }
            if let type { $0[keyPath: axis].type = type }
        }
    }
    public func chartXScale(domain: some ScaleDomain, range: some PositionScaleRange, type: ScaleType? = nil) -> some View { scale(\.x, domain, range, type) }
    public func chartXScale(domain: some ScaleDomain, type: ScaleType? = nil) -> some View { scale(\.x, domain, nil, type) }
    public func chartXScale(range: some PositionScaleRange, type: ScaleType? = nil) -> some View { scale(\.x, nil, range, type) }
    public func chartXScale(type: ScaleType? = nil) -> some View { scale(\.x, nil, nil, type) }
    public func chartYScale(domain: some ScaleDomain, range: some PositionScaleRange, type: ScaleType? = nil) -> some View { scale(\.y, domain, range, type) }
    public func chartYScale(domain: some ScaleDomain, type: ScaleType? = nil) -> some View { scale(\.y, domain, nil, type) }
    public func chartYScale(range: some PositionScaleRange, type: ScaleType? = nil) -> some View { scale(\.y, nil, range, type) }
    public func chartYScale(type: ScaleType? = nil) -> some View { scale(\.y, nil, nil, type) }

    private func look<Look>(
        _ options: WritableKeyPath<ChartOptions, LookOptions<Look>>, _ domain: (any ScaleDomain)?, _ range: [Look]?, _ look: ((_Plotted) -> Look?)? = nil
    ) -> some View {
        var names: [_Plotted]?
        if case .values(let values) = domain?._makeScaleDomain() { names = values }
        return chart {
            if let names { $0[keyPath: options].domain = names }
            if let range { $0[keyPath: options].range = range }
            if let look { $0[keyPath: options].look = look }
        }
    }
    private func pairs<Value: Plottable, In, Out>(_ pairs: KeyValuePairs<Value, In>, _ change: (In) -> Out) -> (domain: [Value], range: [Out]) {
        (pairs.map(\.key), pairs.map { change($0.value) })
    }

    public func chartForegroundStyleScale<Range: ScaleRange>(domain: some ScaleDomain, range: Range, type: ScaleType? = nil) -> some View where Range.VisualValue: ShapeStyle {
        look(\.styles, domain, range._makeScaleRange().map { AnyShapeStyle($0) })
    }
    public func chartForegroundStyleScale(domain: some ScaleDomain, type: ScaleType? = nil) -> some View { look(\.styles, domain, nil) }
    public func chartForegroundStyleScale<Range: ScaleRange>(range: Range, type: ScaleType? = nil) -> some View where Range.VisualValue: ShapeStyle {
        look(\.styles, nil, range._makeScaleRange().map { AnyShapeStyle($0) })
    }
    public func chartForegroundStyleScale(type: ScaleType? = nil) -> some View { self }
    public func chartForegroundStyleScale<Value: Plottable>(_ mapping: KeyValuePairs<Value, some ShapeStyle>) -> some View {
        let all = pairs(mapping) { AnyShapeStyle($0) }
        return look(\.styles, all.domain, all.range)
    }
    public func chartForegroundStyleScale<Domain: Collection>(domain: Domain, mapping: @escaping (Domain.Element) -> some ShapeStyle) -> some View where Domain.Element: Plottable {
        look(\.styles, Array(domain), domain.map { AnyShapeStyle(mapping($0)) })
    }
    public func chartForegroundStyleScale<Value: Plottable>(mapping: @escaping (Value) -> some ShapeStyle) -> some View {
        look(\.styles, nil, nil) { Value.from($0).map { AnyShapeStyle(mapping($0)) } }
    }

    public func chartSymbolScale<Range: ScaleRange>(domain: some ScaleDomain, range: Range) -> some View where Range.VisualValue: ChartSymbolShape {
        look(\.symbols, domain, range._makeScaleRange().map { AnyChartSymbolShape($0) })
    }
    public func chartSymbolScale(domain: some ScaleDomain) -> some View { look(\.symbols, domain, nil) }
    public func chartSymbolScale<Range: ScaleRange>(range: Range) -> some View where Range.VisualValue: ChartSymbolShape {
        look(\.symbols, nil, range._makeScaleRange().map { AnyChartSymbolShape($0) })
    }
    public func chartSymbolScale<Value: Plottable>(_ mapping: KeyValuePairs<Value, some ChartSymbolShape>) -> some View {
        let all = pairs(mapping) { AnyChartSymbolShape($0) }
        return look(\.symbols, all.domain, all.range)
    }
    public func chartSymbolScale<Value: Plottable>(mapping: @escaping (Value) -> some ChartSymbolShape) -> some View {
        look(\.symbols, nil, nil) { Value.from($0).map { AnyChartSymbolShape(mapping($0)) } }
    }

    public func chartLineStyleScale<Range: ScaleRange>(domain: some ScaleDomain, range: Range) -> some View where Range.VisualValue == StrokeStyle {
        look(\.lines, domain, range._makeScaleRange())
    }
    public func chartLineStyleScale<Range: ScaleRange>(range: Range) -> some View where Range.VisualValue == StrokeStyle { look(\.lines, nil, range._makeScaleRange()) }
    public func chartLineStyleScale<Value: Plottable>(_ mapping: KeyValuePairs<Value, StrokeStyle>) -> some View {
        let all = pairs(mapping) { $0 }
        return look(\.lines, all.domain, all.range)
    }
    public func chartLineStyleScale<Value: Plottable>(mapping: @escaping (Value) -> StrokeStyle) -> some View {
        look(\.lines, nil, nil) { Value.from($0).map(mapping) }
    }

    public func chartSymbolSizeScale<Range: ScaleRange>(domain: some ScaleDomain, range: Range, type: ScaleType? = nil) -> some View where Range.VisualValue == CGFloat {
        look(\.sizes, domain, range._makeScaleRange())
    }
    public func chartSymbolSizeScale<Range: ScaleRange>(range: Range, type: ScaleType? = nil) -> some View where Range.VisualValue == CGFloat {
        look(\.sizes, nil, range._makeScaleRange())
    }
    public func chartSymbolSizeScale<Value: Plottable>(_ mapping: KeyValuePairs<Value, CGFloat>) -> some View {
        let all = pairs(mapping) { $0 }
        return look(\.sizes, all.domain, all.range)
    }
    public func chartSymbolSizeScale<Value: Plottable>(mapping: @escaping (Value) -> CGFloat) -> some View {
        look(\.sizes, nil, nil) { Value.from($0).map(mapping) }
    }
}
