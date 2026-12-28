import Foundation

// iOS sends these messages to the system's log, never to the app or its output. Nothing here keeps them.

/// The compiler looks for this name in a module called os.
let osLogStringSectionName = "__TEXT,__oslogstring,cstring_literals"

public struct OSLogType: RawRepresentable, Hashable, Sendable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }
    public init(_ rawValue: UInt8) { self.rawValue = rawValue }
    public static let `default` = Self(0), info = Self(1), debug = Self(2), error = Self(16), fault = Self(17)
}

public final class OSLog: NSObject, Sendable {
    public struct Category: Sendable {
        let name: String
        public static let pointsOfInterest = Category(name: "PointsOfInterest"), dynamicTracing = Category(name: "DynamicTracing")
        public static let dynamicStackTracing = Category(name: "DynamicStackTracing")
    }
    public static let `default` = OSLog(subsystem: "", category: ""), disabled = OSLog(subsystem: "", category: "")
    public init(subsystem: String, category: String) {}
    public convenience init(subsystem: String, category: Category) { self.init(subsystem: subsystem, category: category.name) }
    public func isEnabled(type: OSLogType) -> Bool { false }
}

public func os_log(_ message: StaticString, dso: UnsafeRawPointer? = nil, log: OSLog = .default, type: OSLogType = .default, _ arguments: any CVarArg...) {}
public func os_log(_ type: OSLogType, dso: UnsafeRawPointer? = nil, log: OSLog = .default, _ message: StaticString, _ arguments: any CVarArg...) {}
@_disfavoredOverload public func os_log(_ message: OSLogMessage) {}
@_disfavoredOverload public func os_log(_ type: OSLogType, log: OSLog = .default, _ message: OSLogMessage) {}

public struct OSLogPrivacy: Sendable {
    public enum Mask: Sendable { case hash, none }
    public static let `public` = Self(), `private` = Self(), sensitive = Self(), auto = Self()
    public static func `private`(mask: Mask) -> Self { Self() }
    public static func sensitive(mask: Mask) -> Self { Self() }
    public static func auto(mask: Mask) -> Self { Self() }
}
public struct OSLogStringAlignment: Sendable {
    public static let none = Self()
    public static func left(columns: @autoclosure () -> Int) -> Self { Self() }
    public static func right(columns: @autoclosure () -> Int) -> Self { Self() }
}
public struct OSLogFloatFormatting: Sendable {
    public static let fixed = Self(), hex = Self(), exponential = Self(), hybrid = Self()
    public static func fixed(precision: @autoclosure () -> Int, explicitPositiveSign: Bool = false, uppercase: Bool = false) -> Self { Self() }
}
public struct OSLogIntegerFormatting: Sendable {
    public static let decimal = Self(), hex = Self(), octal = Self()
    public static func decimal(explicitPositiveSign: Bool = false, minDigits: @autoclosure () -> Int) -> Self { Self() }
}

public struct OSLogInterpolation: StringInterpolationProtocol {
    public init(literalCapacity: Int, interpolationCount: Int) {}
    public mutating func appendLiteral(_ literal: String) {}
    public mutating func appendInterpolation(_ value: @autoclosure () -> some CustomStringConvertible, align: OSLogStringAlignment = .none, privacy: OSLogPrivacy = .auto) {}
    public mutating func appendInterpolation(_ value: @autoclosure () -> any Error, privacy: OSLogPrivacy = .auto) {}
    public mutating func appendInterpolation(_ value: @autoclosure () -> any Any.Type, privacy: OSLogPrivacy = .auto) {}
    public mutating func appendInterpolation(_ value: @autoclosure () -> some BinaryInteger, format: OSLogIntegerFormatting, align: OSLogStringAlignment = .none, privacy: OSLogPrivacy = .auto) {}
    public mutating func appendInterpolation(_ value: @autoclosure () -> some BinaryFloatingPoint, format: OSLogFloatFormatting, align: OSLogStringAlignment = .none, privacy: OSLogPrivacy = .auto) {}
}
public struct OSLogMessage: ExpressibleByStringInterpolation, Sendable {
    public init(stringInterpolation: OSLogInterpolation) {}
    public init(stringLiteral value: String) {}
}

public struct Logger: Sendable {
    public init() {}
    public init(_ log: OSLog) {}
    public init(subsystem: String, category: String) {}
    public func log(_ message: OSLogMessage) {}
    public func log(level: OSLogType, _ message: OSLogMessage) {}
    public func trace(_ message: OSLogMessage) {}
    public func debug(_ message: OSLogMessage) {}
    public func info(_ message: OSLogMessage) {}
    public func notice(_ message: OSLogMessage) {}
    public func warning(_ message: OSLogMessage) {}
    public func error(_ message: OSLogMessage) {}
    public func critical(_ message: OSLogMessage) {}
    public func fault(_ message: OSLogMessage) {}
}
