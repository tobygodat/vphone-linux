import Foundation

public typealias CFAbsoluteTime = Double
public typealias CFTimeInterval = Double
/// Seconds since the start of 2001.
public func CFAbsoluteTimeGetCurrent() -> CFAbsoluteTime { Date.timeIntervalSinceReferenceDate }

/// Seconds since the computer started.
public func CACurrentMediaTime() -> CFTimeInterval { ProcessInfo.processInfo.systemUptime }

/// Linux has no pool: an object goes when nothing holds it any more.
public func autoreleasepool<Result, Failure: Error>(invoking body: () throws(Failure) -> Result) throws(Failure) -> Result { try body() }

extension URL {
    /// Every file that the app can name is its own, so access is always given.
    public func startAccessingSecurityScopedResource() -> Bool { isFileURL }
    public func stopAccessingSecurityScopedResource() {}
}

extension Data.WritingOptions {
    public static var atomicWrite: Self { .atomic }
}

extension ProcessInfo {
    /// The app always runs as on an iPhone.
    public var isiOSAppOnMac: Bool { false }
    public var isMacCatalystApp: Bool { false }
}

extension FileManager {
    /// A folder for the group among the app's own files. iOS gives nil without the entitlement, which the host doesn't read.
    public func containerURL(forSecurityApplicationGroupIdentifier identifier: String) -> URL? {
        let folder = homeDirectoryForCurrentUser.appendingPathComponent("AppGroup/\(identifier)", isDirectory: true)
        try? createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }
}

open class ListFormatter: Formatter, @unchecked Sendable {
    open var locale: Locale! = .autoupdatingCurrent
    /// Writes items that are not text.
    open var itemFormatter: Formatter?

    public override init() { super.init() }
    public required init?(coder: NSCoder) { nil }

    open class func localizedString(byJoining strings: [String]) -> String { strings.formatted(.list(type: .and)) }
    open func string(from items: [Any]) -> String? {
        items.map { item in itemFormatter?.string(for: item) ?? "\(item)" }.formatted(.list(type: .and).locale(locale ?? .autoupdatingCurrent))
    }
    open override func string(for object: Any?) -> String? { (object as? [Any]).flatMap { string(from: $0) } }
}

extension NSMutableString {
    public func appendFormat(_ format: NSString, _ arguments: CVarArg...) { append(String(format: String(describing: format), arguments: arguments)) }
}
