import Foundation
import Glibc

public typealias CFTimeInterval = Double
public func autoreleasepool<Result>(invoking body: () throws -> Result) rethrows -> Result { try body() }

extension sockaddr {
    /// Linux keeps no length in the address itself.
    public var sa_len: UInt8 { get { UInt8(MemoryLayout<sockaddr>.size) } set {} }
}
extension sockaddr_in {
    public var sin_len: UInt8 { get { UInt8(MemoryLayout<sockaddr_in>.size) } set {} }
}

public enum objc_AssociationPolicy: UInt, Sendable {
    case OBJC_ASSOCIATION_ASSIGN = 0, OBJC_ASSOCIATION_RETAIN_NONATOMIC = 1, OBJC_ASSOCIATION_COPY_NONATOMIC = 3
    case OBJC_ASSOCIATION_RETAIN = 769, OBJC_ASSOCIATION_COPY = 771
}

private final class Associations: @unchecked Sendable {
    struct Entry { weak var owner: AnyObject?; var values: [UnsafeRawPointer: Any] }
    static let shared = Associations()
    private let lock = NSLock()
    private var entries: [ObjectIdentifier: Entry] = [:]
    private var sweep = 256
    func get(_ object: AnyObject, _ key: UnsafeRawPointer) -> Any? {
        lock.withLock { entries[ObjectIdentifier(object)].flatMap { $0.owner === object ? $0.values[key] : nil } }
    }
    func set(_ object: AnyObject, _ key: UnsafeRawPointer, _ value: Any?) {
        var gone: [Entry] = []
        lock.withLock {
            let id = ObjectIdentifier(object)
            var entry = entries[id].flatMap { $0.owner === object ? $0 : nil } ?? Entry(owner: object, values: [:])
            entry.values[key] = value
            entries[id] = entry
            if entries.count > sweep {
                gone = entries.values.filter { $0.owner == nil }
                entries = entries.filter { $0.value.owner != nil }
                sweep = max(256, entries.count * 2)
            }
        }
        _ = gone
    }
}
public func objc_getAssociatedObject(_ object: Any, _ key: UnsafeRawPointer) -> Any? { Associations.shared.get(object as AnyObject, key) }
public func objc_setAssociatedObject(_ object: Any, _ key: UnsafeRawPointer, _ value: Any?, _ policy: objc_AssociationPolicy) {
    Associations.shared.set(object as AnyObject, key, value)
}

extension Decimal {
    public var doubleValue: Double { NSDecimalNumber(decimal: self).doubleValue }
}
extension Data.WritingOptions {
    public static var atomicWrite: Data.WritingOptions { .atomic }
}
public typealias CFMutableData = NSMutableData
