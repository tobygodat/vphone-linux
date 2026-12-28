import Dispatch
import Foundation
@_spi(Storage) import SwiftUI
@_spi(Resources) import UIKit

// Foundation on Linux can't tell an object of a change, and says nothing when UserDefaults change. So a package hears of a new value
// when the action that set it has ended, before the views are built again.

/// Stands in for NSObject in a package's class that watches a key path.
open class _KeyPathObserver: NSObject, @unchecked Sendable {
    fileprivate let lock = NSLock()
    fileprivate var watches: [String: Watch] = [:]
    open func observeValue(forKeyPath keyPath: String?, of object: Any?, change: [NSKeyValueChangeKey: Any]?, context: UnsafeMutableRawPointer?) {}
}

extension UserDefaults {
    /// `options` and `context` ask for nothing more yet.
    public func addObserver(
        _ observer: _KeyPathObserver, forKeyPath key: String, options: NSKeyValueObservingOptions = [], context: UnsafeMutableRawPointer?
    ) {
        let watch = Watch { [self] in object(forKey: key) as? NSObject } tell: { [self, weak observer] _, _ in
            observer?.observeValue(forKeyPath: key, of: self, change: [:], context: nil)
        }
        observer.lock.withLock { observer.watches[key] = watch }
    }
    public func removeObserver(_ observer: _KeyPathObserver, forKeyPath key: String) {
        observer.lock.withLock { observer.watches.removeValue(forKey: key) }?.stop()
    }

    public func observe<Value>(
        _ path: KeyPath<UserDefaults, Value>, options: NSKeyValueObservingOptions = [],
        changeHandler: @escaping @Sendable (UserDefaults, NSKeyValueObservedChange<Value>) -> Void
    ) -> NSKeyValueObservation {
        func change(_ old: Value?, _ new: Value?) -> NSKeyValueObservedChange<Value> {
            .init(kind: .setting, newValue: options.contains(.new) ? new : nil, oldValue: options.contains(.old) ? old : nil, isPrior: false)
        }
        if options.contains(.initial) { changeHandler(self, change(nil, self[keyPath: path])) }
        let watch = Watch { [self] in self[keyPath: path] } tell: { [self] in changeHandler(self, change($0, $1)) }
        return NSKeyValueObservation { watch.stop() }
    }
}

/// Looks at a value after each action until it is stopped or let go.
private final class Watch: @unchecked Sendable {
    @MainActor private var end: AnyObject?
    @MainActor private var isStopped = false

    init<Value>(_ value: @escaping () -> Value, tell: @escaping (_ old: Value, _ new: Value) -> Void) {
        nonisolated(unsafe) let (value, tell) = (value, tell)
        nonisolated(unsafe) var last = value()
        onMain { [weak self] in
            guard let self, !isStopped else { return }
            end = whenActionsEnd {
                let new = value(), old = last
                last = new
                if !_Observers.isSame(old, new) { tell(old, new) }
            }
        }
    }
    func stop() { onMain { (self.end, self.isStopped) = (nil, true) } }
}

extension DispatchQueue: @retroactive Hashable {
    public static func == (a: DispatchQueue, b: DispatchQueue) -> Bool { a === b }
    public func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
}

private func onMain(_ body: @escaping @MainActor @Sendable () -> Void) {
    if Thread.isMainThread { MainActor.assumeIsolated(body) } else { Task { @MainActor in body() } }
}
