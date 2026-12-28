import Foundation
@_spi(Resources) import SwiftUI

/// Where a chart is on screen and how it is laid out.
final class ChartFrame {
    let x: Scale, y: Scale
    let plot: CGRect
    let geometry: GeometryProxy
    let options: ChartOptions
    /// The amounts of all sectors together.
    let total: Double

    init(x: Scale, y: Scale, plot: CGRect, geometry: GeometryProxy, options: ChartOptions, total: Double) {
        (self.x, self.y, self.plot, self.geometry, self.options, self.total) = (x, y, plot, geometry, options, total)
    }
}

/// A frame in one view that another one can read with its `GeometryProxy`.
public struct Anchor<Value> {
    let value: Value
    let geometry: GeometryProxy
}
extension GeometryProxy {
    public subscript(anchor: Anchor<CGRect>) -> CGRect {
        let from = anchor.geometry.frame(in: .global), own = frame(in: .global)
        return anchor.value.offsetBy(dx: from.minX - own.minX, dy: from.minY - own.minY)
    }
}

/// Turns values into places in the plot and back. Places count from the corner of the plot.
public struct ChartProxy {
    let frame: ChartFrame

    public var plotFrame: Anchor<CGRect>? { plotAreaFrame }
    public var plotContainerFrame: Anchor<CGRect>? { plotAreaFrame }
    public var plotAreaFrame: Anchor<CGRect> { Anchor(value: frame.plot, geometry: frame.geometry) }
    public var plotSize: CGSize { frame.plot.size }
    public var plotAreaSize: CGSize { frame.plot.size }

    public func position(forX value: some Plottable) -> CGFloat? { frame.x.place(value.plotted).map { CGFloat($0) } }
    public func position(forY value: some Plottable) -> CGFloat? { frame.y.place(value.plotted).map { CGFloat($0) } }
    public func position(for point: (x: some Plottable, y: some Plottable)) -> CGPoint? {
        guard let x = position(forX: point.x), let y = position(forY: point.y) else { return nil }
        return CGPoint(x: x, y: y)
    }
    private func range(_ range: ClosedRange<Double>?) -> ClosedRange<CGFloat>? { range.map { CGFloat($0.lowerBound)...CGFloat($0.upperBound) } }
    public func positionRange(forX value: some Plottable) -> ClosedRange<CGFloat>? { range(frame.x.room(value.plotted)) }
    public func positionRange(forY value: some Plottable) -> ClosedRange<CGFloat>? { range(frame.y.room(value.plotted)) }

    public func value<P: Plottable>(atX position: CGFloat, as: P.Type = P.self) -> P? { frame.x.value(at: position).flatMap { P.from($0) } }
    public func value<P: Plottable>(atY position: CGFloat, as: P.Type = P.self) -> P? { frame.y.value(at: position).flatMap { P.from($0) } }
    public func value<X: Plottable, Y: Plottable>(at position: CGPoint, as: (X, Y).Type = (X, Y).self) -> (X, Y)? {
        guard let x = value(atX: position.x, as: X.self), let y = value(atY: position.y, as: Y.self) else { return nil }
        return (x, y)
    }
    public func xDomain<P: Plottable>(dataType: P.Type) -> [P] { frame.x.domain.compactMap { P.from($0) } }
    public func yDomain<P: Plottable>(dataType: P.Type) -> [P] { frame.y.domain.compactMap { P.from($0) } }

    // MARK: Selection

    public func selectXValue(at position: CGFloat) { frame.options.x.select?(frame.x.value(at: position)) }
    public func selectYValue(at position: CGFloat) { frame.options.y.select?(frame.y.value(at: position)) }
    public func selectXRange(from: CGFloat, to: CGFloat) { select(frame.options.x, frame.x, from, to) }
    public func selectYRange(from: CGFloat, to: CGFloat) { select(frame.options.y, frame.y, from, to) }
    private func select(_ options: AxisOptions, _ scale: Scale, _ from: Double, _ to: Double) {
        guard let a = scale.value(at: from), let b = scale.value(at: to) else { return options.selectRange(nil) }
        options.selectRange((a.amount ?? 0) <= (b.amount ?? 0) ? (a, b) : (b, a))
    }

    /// Clockwise from the top of the pie. The position counts from the corner of the chart, like that of a `chartGesture`.
    public func angle(at position: CGPoint) -> Angle {
        let turn = atan2(position.x - frame.plot.midX, frame.plot.midY - position.y)
        return .radians(turn < 0 ? turn + 2 * .pi : turn)
    }
    public func value<P: Plottable>(atAngle angle: Angle, as: P.Type = P.self) -> P? { P.from(amount(angle)) }
    public func selectAngleValue(at angle: Angle) { frame.options.selectAngle?(amount(angle)) }
    private func amount(_ angle: Angle) -> _Plotted { .number(angle.radians / (2 * .pi) * frame.total) }
}

extension View {
    public func chartXSelection<P: Plottable>(value: Binding<P?>) -> some View {
        chart { $0.x.select = { value.wrappedValue = $0.flatMap { P.from($0) } } }
    }
    public func chartYSelection<P: Plottable>(value: Binding<P?>) -> some View {
        chart { $0.y.select = { value.wrappedValue = $0.flatMap { P.from($0) } } }
    }
    public func chartAngleSelection<P: Plottable>(value: Binding<P?>) -> some View {
        chart { $0.selectAngle = { value.wrappedValue = $0.flatMap { P.from($0) } } }
    }
    private func range<P: Plottable & Comparable>(_ axis: WritableKeyPath<ChartOptions, AxisOptions>, _ range: Binding<ClosedRange<P>?>) -> some View {
        chart {
            $0[keyPath: axis].selectsRange = true
            $0[keyPath: axis].selectRange = { ends in
                guard let ends, let a = P.from(ends.0), let b = P.from(ends.1) else { return range.wrappedValue = nil }
                range.wrappedValue = min(a, b)...max(a, b)
            }
        }
    }
    public func chartXSelection<P: Plottable & Comparable>(range: Binding<ClosedRange<P>?>) -> some View { self.range(\.x, range) }
    public func chartYSelection<P: Plottable & Comparable>(range: Binding<ClosedRange<P>?>) -> some View { self.range(\.y, range) }

    public func chartGesture(_ gesture: @escaping @MainActor (ChartProxy) -> some Gesture) -> some View {
        chart { $0.gesture = { proxy, view in Group(any: view.gesture(gesture(proxy))) } }
    }
    public func chartOverlay(alignment: Alignment = .center, @ViewBuilder content: @escaping @MainActor (ChartProxy) -> Group) -> some View {
        chart { $0.above.insert(.init(alignment: alignment, content: content), at: 0) }
    }
    public func chartBackground(alignment: Alignment = .center, @ViewBuilder content: @escaping @MainActor (ChartProxy) -> Group) -> some View {
        chart { $0.below.append(.init(alignment: alignment, content: content)) }
    }
    public func chartPlotStyle(@ViewBuilder content: @escaping @MainActor (ChartPlotContent) -> Group) -> some View { chart { $0.plotStyle = content } }
}
