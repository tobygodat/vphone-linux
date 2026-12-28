import Glibc

/// The compiler looks for this in every module named `os`.
public let osLogStringSectionName = "__TEXT,__oslogstring,cstring_literals"

public struct OSLogType: RawRepresentable, Hashable, Sendable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }
    public init(_ rawValue: UInt8) { self.rawValue = rawValue }
    public static let `default` = Self(0), info = Self(1), debug = Self(2), error = Self(16), fault = Self(17)

    var name: String {
        switch self {
        case .info: "info"
        case .debug: "debug"
        case .error: "error"
        case .fault: "fault"
        default: "notice"
        }
    }
}

public final class OSLog: Sendable {
    public struct Category: RawRepresentable, Hashable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public static let pointsOfInterest = Self(rawValue: "PointsOfInterest"), dynamicTracing = Self(rawValue: "DynamicTracing")
        public static let dynamicStackTracing = Self(rawValue: "DynamicStackTracing")
    }

    private let category: String
    private let writes: Bool

    public init(subsystem: String, category: String) { (self.category, writes) = (category, true) }
    public convenience init(subsystem: String, category: Category) { self.init(subsystem: subsystem, category: category.rawValue) }
    private init() { (category, writes) = ("", false) }

    public static let `default` = OSLog(subsystem: "", category: "")
    public static let disabled = OSLog()
    public var signpostsEnabled: Bool { false }
    public func isEnabled(type: OSLogType) -> Bool { writes }

    /// Standard error, so that a check of what the app prints doesn't see it.
    func write(_ text: String, _ type: OSLogType) {
        guard writes else { return }
        let line = "[\(category.isEmpty ? "" : category + " ")\(type.name)] \(text)\n"
        _ = Array(line.utf8).withUnsafeBytes { Glibc.write(2, $0.baseAddress, $0.count) }
    }
}

public struct Logger: Sendable {
    private let to: OSLog
    public init() { to = .default }
    public init(subsystem: String, category: String) { to = OSLog(subsystem: subsystem, category: category) }
    public init(_ logObj: OSLog) { to = logObj }

    public func log(_ message: OSLogMessage) { to.write(message.text, .default) }
    public func log(level: OSLogType, _ message: OSLogMessage) { to.write(message.text, level) }
    public func trace(_ message: OSLogMessage) { to.write(message.text, .debug) }
    public func debug(_ message: OSLogMessage) { to.write(message.text, .debug) }
    public func info(_ message: OSLogMessage) { to.write(message.text, .info) }
    public func notice(_ message: OSLogMessage) { to.write(message.text, .default) }
    public func warning(_ message: OSLogMessage) { to.write(message.text, .error) }
    public func error(_ message: OSLogMessage) { to.write(message.text, .error) }
    public func critical(_ message: OSLogMessage) { to.write(message.text, .fault) }
    public func fault(_ message: OSLogMessage) { to.write(message.text, .fault) }
}

public func os_log(_ message: StaticString, dso: UnsafeRawPointer? = nil, log: OSLog = .default, type: OSLogType = .default, _ args: Any...) {
    log.write(filled("\(message)", args), type)
}
@_disfavoredOverload public func os_log(
    _ type: OSLogType, dso: UnsafeRawPointer? = nil, log: OSLog = .default, _ message: StaticString, _ args: Any...
) {
    log.write(filled("\(message)", args), type)
}
public func os_log(_ type: OSLogType, dso: UnsafeRawPointer? = nil, log: OSLog = .default, _ message: OSLogMessage) { log.write(message.text, type) }

/// Puts the arguments where the format has `%@`, `%{public}s`, `%.2f` and the like.
private func filled(_ format: String, _ args: [Any]) -> String {
    var result = "", rest = Substring(format), args = args[...]
    while let start = rest.firstIndex(of: "%") {
        result += rest[..<start]
        rest = rest[start...].dropFirst()
        if rest.first == "%" {
            result += "%"
            rest = rest.dropFirst()
            continue
        }
        if rest.first == "{", let end = rest.firstIndex(of: "}") { rest = rest[end...].dropFirst() }
        let digits = rest.prefix { "0123456789.+- #".contains($0) }
        rest = rest.dropFirst(digits.count).drop { "hlqzjt".contains($0) }
        let kind = rest.popFirst()
        guard let value = args.popFirst() else { continue }
        if "fFeEgG".contains(kind ?? "@"), let number = (value as? Double) ?? (value as? Float).map(Double.init) {
            result += printed("%\(digits)\(kind!)", number)
        } else {
            result += "\(value)"
        }
    }
    return result + rest
}

func printed(_ format: String, _ value: any CVarArg) -> String {
    withUnsafeTemporaryAllocation(of: CChar.self, capacity: 400) { text in
        _ = withVaList([value]) { vsnprintf(text.baseAddress!, text.count, format, $0) }
        return String(cString: text.baseAddress!)
    }
}
