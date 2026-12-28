import Foundation
@_spi(Resources) import SwiftUI

/// A value as the scales of a chart know it.
public enum _Plotted: Hashable, Sendable {
    case number(Double)
    /// Seconds since 1970.
    case date(Double)
    case name(String)

    var amount: Double? {
        switch self {
        case .number(let value), .date(let value): value
        case .name: nil
        }
    }
    func with(_ amount: Double) -> _Plotted { if case .date = self { .date(amount) } else { .number(amount) } }
}

public protocol Plottable {
    associatedtype PrimitivePlottable: PrimitivePlottableProtocol
    var primitivePlottable: PrimitivePlottable { get }
    init?(primitivePlottable: PrimitivePlottable)
}
public protocol PrimitivePlottableProtocol: Plottable where Self == PrimitivePlottable {
    var _plotted: _Plotted { get }
    static func _value(_ plotted: _Plotted) -> Self?
}

extension PrimitivePlottableProtocol {
    public var primitivePlottable: Self { self }
    public init?(primitivePlottable: Self) { self = primitivePlottable }
}
extension Plottable where Self: RawRepresentable, RawValue == String {
    public var primitivePlottable: String { rawValue }
    public init?(primitivePlottable: String) { self.init(rawValue: primitivePlottable) }
}
extension Plottable {
    var plotted: _Plotted { primitivePlottable._plotted }
    static func from(_ plotted: _Plotted) -> Self? { PrimitivePlottable._value(plotted).flatMap { Self(primitivePlottable: $0) } }
}

extension PrimitivePlottableProtocol where Self: BinaryInteger {
    public var _plotted: _Plotted { .number(Double(self)) }
    public static func _value(_ plotted: _Plotted) -> Self? { plotted.amount.flatMap { $0.isFinite ? Self(exactly: $0.rounded()) : nil } }
}
extension PrimitivePlottableProtocol where Self: BinaryFloatingPoint {
    public var _plotted: _Plotted { .number(Double(self)) }
    public static func _value(_ plotted: _Plotted) -> Self? { plotted.amount.map { Self($0) } }
}
extension Int: PrimitivePlottableProtocol { public typealias PrimitivePlottable = Int }
extension Int8: PrimitivePlottableProtocol { public typealias PrimitivePlottable = Int8 }
extension Int16: PrimitivePlottableProtocol { public typealias PrimitivePlottable = Int16 }
extension Int32: PrimitivePlottableProtocol { public typealias PrimitivePlottable = Int32 }
extension Int64: PrimitivePlottableProtocol { public typealias PrimitivePlottable = Int64 }
extension UInt: PrimitivePlottableProtocol { public typealias PrimitivePlottable = UInt }
extension UInt8: PrimitivePlottableProtocol { public typealias PrimitivePlottable = UInt8 }
extension UInt16: PrimitivePlottableProtocol { public typealias PrimitivePlottable = UInt16 }
extension UInt32: PrimitivePlottableProtocol { public typealias PrimitivePlottable = UInt32 }
extension UInt64: PrimitivePlottableProtocol { public typealias PrimitivePlottable = UInt64 }
extension Double: PrimitivePlottableProtocol { public typealias PrimitivePlottable = Double }
extension Float: PrimitivePlottableProtocol { public typealias PrimitivePlottable = Float }
extension CGFloat: Plottable {
    public var primitivePlottable: Double { Double(self) }
    public init?(primitivePlottable: Double) { self.init(primitivePlottable) }
}
extension Decimal: Plottable {
    public var primitivePlottable: Double { NSDecimalNumber(decimal: self).doubleValue }
    public init?(primitivePlottable: Double) { self.init(primitivePlottable) }
}
extension String: PrimitivePlottableProtocol {
    public typealias PrimitivePlottable = String
    public var _plotted: _Plotted { .name(self) }
    public static func _value(_ plotted: _Plotted) -> String? { if case .name(let name) = plotted { name } else { nil } }
}
extension Date: PrimitivePlottableProtocol {
    public typealias PrimitivePlottable = Date
    public var _plotted: _Plotted { .date(timeIntervalSince1970) }
    public static func _value(_ plotted: _Plotted) -> Date? { plotted.amount.map { Date(timeIntervalSince1970: $0) } }
}

/// A value with its name. `end` is set for a range, such as the day around a date.
public struct PlottableValue<Value: Plottable> {
    let label: String
    let start: _Plotted
    var end: _Plotted?

    @_disfavoredOverload public static func value(_ label: some StringProtocol, _ value: Value) -> Self { Self(label: String(label), start: value.plotted) }
    public static func value(_ label: Text, _ value: Value) -> Self { Self(label: "", start: value.plotted) }

}
extension PlottableValue where Value: Comparable {
    @_disfavoredOverload public static func value(_ label: some StringProtocol, _ range: Range<Value>) -> Self {
        Self(label: String(label), start: range.lowerBound.plotted, end: range.upperBound.plotted)
    }
    public static func value(_ label: Text, _ range: Range<Value>) -> Self { value("", range) }
    @_disfavoredOverload public static func value(_ label: some StringProtocol, _ range: ChartBinRange<Value>) -> Self {
        Self(label: String(label), start: range.lowerBound.plotted, end: range.upperBound.plotted)
    }
    public static func value(_ label: Text, _ range: ChartBinRange<Value>) -> Self { value("", range) }
}
extension PlottableValue where Value == Date {
    @_disfavoredOverload public static func value(
        _ label: some StringProtocol, _ date: Date, unit: Calendar.Component, calendar: Calendar? = nil
    ) -> Self {
        guard let around = (calendar ?? .current).dateInterval(of: unit, for: date) else { return value(label, date) }
        return Self(label: String(label), start: around.start._plotted, end: around.end._plotted)
    }
    public static func value(_ label: Text, _ date: Date, unit: Calendar.Component, calendar: Calendar? = nil) -> Self {
        value("", date, unit: unit, calendar: calendar)
    }
}

public struct ChartBinRange<Bound: Comparable>: RangeExpression {
    public let lowerBound: Bound
    public let upperBound: Bound
    let isLast: Bool
    public func contains(_ element: Bound) -> Bool { element >= lowerBound && (element < upperBound || isLast && element == upperBound) }
    public func relative<C: Collection>(to collection: C) -> Range<Bound> where C.Index == Bound { lowerBound..<upperBound }
}
extension ChartBinRange: Sendable where Bound: Sendable {}

private func bin<Value: Comparable>(of value: Value, in thresholds: [Value]) -> Int {
    let count = max(thresholds.count - 1, 1)
    return min(max((thresholds.lastIndex { $0 <= value } ?? 0), 0), count - 1)
}

public struct DateBins: Collection, Equatable {
    public let thresholds: [Date]

    public init(thresholds: [Date]) { self.thresholds = thresholds }
    public init(timeInterval: TimeInterval, range: ClosedRange<Date>) {
        let first = (range.lowerBound.timeIntervalSinceReferenceDate / timeInterval).rounded(.down)
        let last = Swift.max((range.upperBound.timeIntervalSinceReferenceDate / timeInterval).rounded(.up), first + 1)
        thresholds = stride(from: first, through: last, by: 1).map { Date(timeIntervalSinceReferenceDate: $0 * timeInterval) }
    }
    public init(unit: Calendar.Component, by stride: Int = 1, range: ClosedRange<Date>, calendar: Calendar = .current) {
        thresholds = DateStep(unit, stride).marks(around: range.lowerBound, range.upperBound, calendar)
    }
    public init(range: ClosedRange<Date>, desiredCount: Int = 10, calendar: Calendar = .current) {
        thresholds = DateStep.best(range.lowerBound, range.upperBound, Double(desiredCount)).marks(around: range.lowerBound, range.upperBound, calendar)
    }
    public init(data: [Date], desiredCount: Int? = nil, calendar: Calendar = .current) {
        let low = data.min() ?? .distantPast, high = data.max() ?? .distantPast
        self.init(range: low...high, desiredCount: desiredCount ?? 10, calendar: calendar)
    }
    public var startIndex: Int { 0 }
    public var endIndex: Int { Swift.max(thresholds.count - 1, 0) }
    public func index(after i: Int) -> Int { i + 1 }
    public subscript(position: Int) -> ChartBinRange<Date> {
        ChartBinRange(lowerBound: thresholds[position], upperBound: thresholds[position + 1], isLast: position + 1 == endIndex)
    }
    public func index(for value: Date) -> Int { bin(of: value, in: thresholds) }
}

public struct NumberBins<Value: Comparable & Numeric>: Collection {
    public let thresholds: [Value]

    public init(thresholds: [Value]) { self.thresholds = thresholds }
    public var startIndex: Int { 0 }
    public var endIndex: Int { Swift.max(thresholds.count - 1, 0) }
    public func index(after i: Int) -> Int { i + 1 }
    public subscript(position: Int) -> ChartBinRange<Value> {
        ChartBinRange(lowerBound: thresholds[position], upperBound: thresholds[position + 1], isLast: position + 1 == endIndex)
    }
    public func index(for value: Value) -> Int { bin(of: value, in: thresholds) }
}
extension NumberBins: Equatable {}
extension NumberBins where Value: BinaryFloatingPoint {
    public init(size: Value, range: ClosedRange<Value>) {
        let first = (range.lowerBound / size).rounded(.down), last = Swift.max((range.upperBound / size).rounded(.up), first + 1)
        thresholds = (0...Int(last - first)).map { (first + Value($0)) * size }
    }
    public init(range: ClosedRange<Value>, count: Int) {
        let size = (range.upperBound - range.lowerBound) / Value(Swift.max(count, 1))
        thresholds = (0...Swift.max(count, 1)).map { range.lowerBound + Value($0) * size }
    }
    public init(range: ClosedRange<Value>, desiredCount: Int = 10, minimumStride: Value = 0) {
        self.init(size: Value(niceStep(Double(range.lowerBound), Double(range.upperBound), desiredCount, least: Double(minimumStride))), range: range)
    }
    public init(data: [Value], desiredCount: Int? = nil, minimumStride: Value = 0) {
        self.init(range: (data.min() ?? 0)...(data.max() ?? 0), desiredCount: desiredCount ?? 10, minimumStride: minimumStride)
    }
}
extension NumberBins where Value: BinaryInteger {
    public init(size: Value, range: ClosedRange<Value>) {
        let bins = NumberBins<Double>(size: Double(size), range: Double(range.lowerBound)...Double(range.upperBound))
        thresholds = bins.thresholds.map { Value($0) }
    }
    public init(range: ClosedRange<Value>, count: Int) {
        let size = (Double(range.upperBound - range.lowerBound) / Double(Swift.max(count, 1))).rounded(.up)
        self.init(size: Value(Swift.max(size, 1)), range: range)
    }
    public init(range: ClosedRange<Value>, desiredCount: Int = 10, minimumStride: Value = 0) {
        let least = Swift.max(Double(minimumStride), 1)
        self.init(size: Value(niceStep(Double(range.lowerBound), Double(range.upperBound), desiredCount, least: least)), range: range)
    }
    public init(data: [Value], desiredCount: Int? = nil, minimumStride: Value = 0) {
        self.init(range: (data.min() ?? 0)...(data.max() ?? 0), desiredCount: desiredCount ?? 10, minimumStride: minimumStride)
    }
}
