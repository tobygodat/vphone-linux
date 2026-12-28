import Foundation
@_spi(Resources) import SwiftUI

extension _ChartItem.Span {
    var values: [_Plotted] {
        switch self {
        case .whole, .fixed: []
        case .value(let value, let end): [value] + (end.map { [$0] } ?? [])
        case .range(let start, let end): [start, end]
        }
    }
    /// The number, if this is a single one.
    var number: Double? { if case .value(.number(let value), nil) = self { value } else { nil } }
}

extension _ChartItem {
    var amount: Double { if case .value(let value, _) = x { value.amount ?? 0 } else { 0 } }
    /// Whether bars grow to the side: their numbers are on the x axis and something else is on the y axis.
    var isSideways: Bool { x.number != nil && y.number == nil && !y.values.isEmpty }
}

/// Puts bars and areas of the same place on each other. Their numbers become ranges.
enum Stacks {
    private struct Place: Hashable { let kind: Int, across: _Plotted?, beside: _Plotted?, isBelow: Bool }

    static func resolved(_ items: [_ChartItem]) -> [_ChartItem] {
        var ends: [Place: Double] = [:], totals: [Place: Double] = [:]
        func place(_ item: _ChartItem, _ value: Double) -> Place {
            Place(kind: item.kind == .bar ? 0 : 1, across: (item.isSideways ? item.y : item.x).values.first, beside: item.beside?.value, isBelow: value < 0)
        }
        func stacks(_ item: _ChartItem) -> Double? { item.kind == .bar || item.kind == .area ? (item.isSideways ? item.x : item.y).number : nil }
        var last: [Place: Int] = [:], first: [Place: Int] = [:]
        for (index, item) in items.enumerated() {
            guard let value = stacks(item), item.stacking != .unstacked else { continue }
            let key = place(item, value)
            totals[key, default: 0] += abs(value)
            last[key] = index
            if first[key] == nil { first[key] = index }
        }
        return items.enumerated().map { index, item in
            guard let value = stacks(item) else { return item }
            var item = item, start = 0.0, end = value
            if item.stacking != .unstacked {
                let key = place(item, value)
                item.isTip = last[key] == index
                item.isFoot = item.stacking == .center && first[key] == index
                let total = max(totals[key] ?? 1, .leastNormalMagnitude)
                start = ends[key] ?? 0
                end = start + value
                ends[key] = end
                switch item.stacking.kind {
                case .normalized: (start, end) = (start / total * 100, end / total * 100)
                case .center: (start, end) = (start - total / 2, end - total / 2)
                default: break
                }
            }
            let span = _ChartItem.Span.range(.number(start), .number(end))
            if item.isSideways { item.x = span } else { item.y = span }
            return item
        }
    }
}

/// Finds the place of each mark in the plot.
@MainActor struct Placing {
    let x: Scale, y: Scale
    let size: CGSize
    let total: Double
    let looks: Looks

    func placed(_ items: [_ChartItem]) -> [PlacedMark] {
        var turned = 0.0
        let besides = LookScale<Int>(items.compactMap { $0.beside?.value }, LookOptions(), usual: []).domain
        let gaps = (x: gap(items, x, \.x), y: gap(items, y, \.y))
        return items.compactMap { item in
            let moved = item.moved
            func finish(_ left: Double, _ right: Double, _ top: Double, _ bottom: Double) -> CGRect {
                let (left, right, top, bottom) = (left + moved.left, right + moved.right, top + moved.top, bottom + moved.bottom)
                return CGRect(x: min(left, right), y: min(top, bottom), width: abs(right - left), height: abs(bottom - top))
            }
            switch item.kind {
            case .sector:
                guard total > 0 else { return nil }
                let whole = min(size.width, size.height) / 2, outer = item.outer.length(in: whole, usual: whole)
                let inner = item.inner.length(in: whole, usual: 0), start = turned / total * 2 * .pi - .pi / 2
                turned += max(0, item.amount)
                let end = turned / total * 2 * .pi - .pi / 2
                let box = sectorPath(CGPoint(x: size.width / 2, y: size.height / 2), inner: inner, outer: outer, from: start, to: end, inset: 0, corner: 0).boundingRect
                return PlacedMark(item: item, frame: box, sector: (start, end, inner, outer))
            case .line, .point:
                guard let a = middle(item.x, x, size.width), let b = middle(item.y, y, size.height) else { return nil }
                return PlacedMark(item: item, frame: CGRect(x: a + moved.left, y: b + moved.top, width: 0, height: 0))
            case .area:
                if case .range(let low, let high) = item.y, let a = middle(item.x, x, size.width), let from = y.place(low), let to = y.place(high) {
                    return PlacedMark(item: item, frame: CGRect(x: a + moved.left, y: to + moved.top, width: 0, height: 0), base: CGPoint(x: a + moved.left, y: from + moved.bottom))
                }
                guard case .range(let low, let high) = item.x, let b = middle(item.y, y, size.height), let from = x.place(low), let to = x.place(high) else { return nil }
                return PlacedMark(item: item, frame: CGRect(x: to + moved.right, y: b + moved.top, width: 0, height: 0), base: CGPoint(x: from + moved.left, y: b + moved.top))
            case .rule:
                guard let a = ends(item.x, x, size.width), let b = ends(item.y, y, size.height) else { return nil }
                return PlacedMark(item: item, frame: finish(a.0, a.1, b.0, b.1))
            case .bar, .rectangle:
                let slot = item.beside.flatMap { beside in besides.firstIndex(of: beside.value).map { ($0, besides.count) } }
                let sideways = item.beside?.axis.map { $0 == .vertical } ?? item.isAcross(.vertical)
                guard let a = thick(item, item.x, x, size.width, item.width, sideways ? nil : slot, gaps.x),
                      let b = thick(item, item.y, y, size.height, item.height, sideways ? slot : nil, gaps.y) else { return nil }
                var tip: Edge?
                if case .value = item.x, case .range = item.y { tip = b.1 <= b.0 ? .top : .bottom }
                if case .value = item.y, case .range = item.x { tip = a.1 >= a.0 ? .trailing : .leading }
                return PlacedMark(item: item, frame: finish(a.0, a.1, b.0, b.1), tip: tip)
            }
        }
    }

    /// The least distance between two values of the marks along an axis without names.
    private func gap(_ items: [_ChartItem], _ scale: Scale, _ span: KeyPath<_ChartItem, _ChartItem.Span>) -> Double? {
        guard !scale.isNames else { return nil }
        let places = Set(items.compactMap { item -> Double? in
            guard item.kind == .bar || item.kind == .rectangle, case .value(let value, nil) = item[keyPath: span] else { return nil }
            return scale.place(value)
        }).sorted()
        return zip(places.dropFirst(), places).map { $0 - $1 }.min()
    }

    private func middle(_ span: _ChartItem.Span, _ scale: Scale, _ length: Double) -> Double? {
        switch span {
        case .whole: length / 2
        case .fixed(let start, let end): start ?? end
        case .value(let value, let end?): scale.place(value).flatMap { a in scale.place(end).map { (a + $0) / 2 } }
        case .value(let value, nil): scale.place(value)
        case .range(let a, let b): scale.place(a).flatMap { a in scale.place(b).map { (a + $0) / 2 } }
        }
    }

    /// From one end to the other, for rules and the long side of bars.
    private func ends(_ span: _ChartItem.Span, _ scale: Scale, _ length: Double) -> (Double, Double)? {
        switch span {
        case .whole: (0, length)
        case .fixed(let start, let end): (start ?? 0, end ?? length)
        case .value: middle(span, scale, length).map { ($0, $0) }
        case .range(let a, let b):
            if let first = scale.room(a), let last = scale.room(b) {
                scale.isNames ? (min(first.lowerBound, last.lowerBound), max(first.upperBound, last.upperBound)) : (first.lowerBound, last.lowerBound)
            } else { nil }
        }
    }

    private func thick(
        _ item: _ChartItem, _ span: _ChartItem.Span, _ scale: Scale, _ length: Double, _ dimension: MarkDimension, _ slot: (Int, Int)?, _ gap: Double?
    ) -> (Double, Double)? {
        guard case .value(let value, let end) = span, let middle = middle(span, scale, length) else { return ends(span, scale, length) }
        var room = scale.isNames ? scale.band : min(gap ?? 12, length)
        if let end, let a = scale.place(value), let b = scale.place(end) { room = abs(b - a) }
        let part = item.kind == .rectangle ? 1 : Usual.barPart
        guard let slot else {
            let wide = dimension.length(in: room, usual: room * part)
            return (middle - wide / 2, middle + wide / 2)
        }
        let whole = (item.beside?.span ?? .automatic).length(in: room, usual: room * part), one = whole / Double(slot.1)
        let center = middle - whole / 2 + (Double(slot.0) + 0.5) * one, wide = dimension.length(in: one, usual: one)
        return (center - wide / 2, center + wide / 2)
    }
}

extension _ChartItem {
    /// Whether the values that bars stand beside each other for are along this axis.
    func isAcross(_ axis: Axis) -> Bool {
        if case .range = x, case .value = y { return axis == .vertical }
        return axis == .horizontal
    }
}
