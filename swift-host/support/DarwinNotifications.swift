import Foundation
@_spi(Resources) import SwiftUI

public struct CFNotificationName: Hashable, RawRepresentable, Sendable {
    public let rawValue: CFString
    public init(rawValue: CFString) { self.rawValue = rawValue }
    public init(_ rawValue: CFString) { self.rawValue = rawValue }
}
public enum CFNotificationSuspensionBehavior: Int, Sendable { case drop = 1, coalesce, hold, deliverImmediately }
public typealias CFNotificationCallback = (CFNotificationCenter?, UnsafeMutableRawPointer?, CFNotificationName?, UnsafeRawPointer?, CFDictionary?) -> Void

/// What other processes of the phone hear. No other process runs here, so only the app itself gets what it posts.
public final class CFNotificationCenter: @unchecked Sendable {
    fileprivate static let darwin = CFNotificationCenter()
    fileprivate let lock = NSLock()
    fileprivate var observers: [(observer: UnsafeRawPointer?, name: CFString?, callback: CFNotificationCallback)] = []
}
public func CFNotificationCenterGetDarwinNotifyCenter() -> CFNotificationCenter! { .darwin }
public func CFNotificationCenterAddObserver(
    _ center: CFNotificationCenter!, _ observer: UnsafeRawPointer!, _ callback: @escaping CFNotificationCallback, _ name: CFString!,
    _ object: UnsafeRawPointer!, _ behavior: CFNotificationSuspensionBehavior
) {
    center.lock.withLock { center.observers.append((observer, name, callback)) }
}
public func CFNotificationCenterRemoveObserver(_ center: CFNotificationCenter!, _ observer: UnsafeRawPointer!, _ name: CFNotificationName!, _ object: UnsafeRawPointer!) {
    center.lock.withLock { center.observers.removeAll { $0.observer == observer && (name == nil || $0.name == name.rawValue) } }
}
public func CFNotificationCenterRemoveEveryObserver(_ center: CFNotificationCenter!, _ observer: UnsafeRawPointer!) {
    CFNotificationCenterRemoveObserver(center, observer, nil, nil)
}
/// As on Apple, the callbacks run on the main thread, later, and get neither an object nor any values.
public func CFNotificationCenterPostNotification(
    _ center: CFNotificationCenter!, _ name: CFNotificationName!, _ object: UnsafeRawPointer!, _ userInfo: CFDictionary!, _ deliverImmediately: Bool
) {
    nonisolated(unsafe) let center = center!, name = name!
    DispatchQueue.main.async {
        SideEffects.reached("CFNotificationCenterPostNotification", "no other app or extension runs that could hear it")
        for observer in center.lock.withLock({ center.observers }) where observer.name == name.rawValue {
            observer.callback(center, UnsafeMutableRawPointer(mutating: observer.observer), name, nil, nil)
        }
    }
}
