import Foundation
@_spi(Resources) import SwiftUI

private func reached(_ call: String, _ note: String) {
    if Thread.isMainThread { MainActor.assumeIsolated { SideEffects.reached(call, note) } }
    else { Task { @MainActor in SideEffects.reached(call, note) } }
}
private let signedOut = "nobody is signed in to iCloud"

/// A phone where nobody is signed in to iCloud.
extension FileManager {
    public var ubiquityIdentityToken: (any NSCoding & NSCopying & NSObjectProtocol)? { nil }
    public func url(forUbiquityContainerIdentifier identifier: String?) -> URL? {
        reached("FileManager.url(forUbiquityContainerIdentifier:)", signedOut)
        return nil
    }
    public func isUbiquitousItem(at url: URL) -> Bool { false }
    public func startDownloadingUbiquitousItem(at url: URL) throws { throw missing(url) }
    public func evictUbiquitousItem(at url: URL) throws { throw missing(url) }
    public func setUbiquitous(_ flag: Bool, itemAt url: URL, destinationURL: URL) throws { throw missing(url) }

    private func missing(_ url: URL) -> CocoaError { CocoaError(.ubiquitousFileUnavailable, userInfo: [NSURLErrorKey: url]) }
}

public struct URLUbiquitousItemDownloadingStatus: Hashable, RawRepresentable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let current = Self(rawValue: "NSURLUbiquitousItemDownloadingStatusCurrent")
    public static let downloaded = Self(rawValue: "NSURLUbiquitousItemDownloadingStatusDownloaded")
    public static let notDownloaded = Self(rawValue: "NSURLUbiquitousItemDownloadingStatusNotDownloaded")
}
extension URLResourceValues {
    public var ubiquitousItemDownloadingStatus: URLUbiquitousItemDownloadingStatus? { nil }
}

public let NSUbiquitousKeyValueStoreChangeReasonKey = "NSUbiquitousKeyValueStoreChangeReasonKey"
public let NSUbiquitousKeyValueStoreChangedKeysKey = "NSUbiquitousKeyValueStoreChangedKeysKey"
public let NSUbiquitousKeyValueStoreServerChange = 0, NSUbiquitousKeyValueStoreInitialSyncChange = 1
public let NSUbiquitousKeyValueStoreQuotaViolationChange = 2, NSUbiquitousKeyValueStoreAccountChange = 3

/// Values that an app shares between a person's devices. Here they last for one run and reach no other device.
open class NSUbiquitousKeyValueStore: NSObject, @unchecked Sendable {
    public static let didChangeExternallyNotification = Notification.Name("NSUbiquitousKeyValueStoreDidChangeExternallyNotification")
    public static let `default` = NSUbiquitousKeyValueStore()
    private let lock = NSLock()
    private var values: [String: Any] = [:]

    open func object(forKey key: String) -> Any? { lock.withLock { values[key] } }
    open func set(_ value: Any?, forKey key: String) {
        reached("NSUbiquitousKeyValueStore", "\(signedOut), so its values last for this run only")
        lock.withLock { values[key] = value }
    }
    open func removeObject(forKey key: String) { lock.withLock { values[key] = nil } }
    open func string(forKey key: String) -> String? { object(forKey: key) as? String }
    open func array(forKey key: String) -> [Any]? { object(forKey: key) as? [Any] }
    open func dictionary(forKey key: String) -> [String: Any]? { object(forKey: key) as? [String: Any] }
    open func data(forKey key: String) -> Data? { object(forKey: key) as? Data }
    open func longLong(forKey key: String) -> Int64 { number(key)?.int64Value ?? 0 }
    open func double(forKey key: String) -> Double { number(key)?.doubleValue ?? 0 }
    open func bool(forKey key: String) -> Bool { number(key)?.boolValue ?? false }
    open func set(_ value: String?, forKey key: String) { set(value as Any?, forKey: key) }
    open func set(_ value: Data?, forKey key: String) { set(value as Any?, forKey: key) }
    open func set(_ value: [Any]?, forKey key: String) { set(value as Any?, forKey: key) }
    open func set(_ value: [String: Any]?, forKey key: String) { set(value as Any?, forKey: key) }
    open func set(_ value: Int64, forKey key: String) { set(NSNumber(value: value) as Any?, forKey: key) }
    open func set(_ value: Double, forKey key: String) { set(NSNumber(value: value) as Any?, forKey: key) }
    open func set(_ value: Bool, forKey key: String) { set(NSNumber(value: value) as Any?, forKey: key) }
    open var dictionaryRepresentation: [String: Any] { lock.withLock { values } }
    @discardableResult open func synchronize() -> Bool { true }

    private func number(_ key: String) -> NSNumber? {
        switch object(forKey: key) {
        case let value as NSNumber: value
        case let value as Bool: NSNumber(value: value)
        case let value as Int: NSNumber(value: value)
        case let value as Double: NSNumber(value: value)
        default: nil
        }
    }
}
