@_spi(Resources) import SwiftUI

// Selectors without the Objective-C runtime, for packages. The build lists the methods that a package's #selector
// expressions name, as swift-host/web/source.py does for the web engine.

public typealias _VphoneMethod = @MainActor (AnyObject, [Any]) -> Bool
nonisolated(unsafe) private var methods: [String: [_VphoneMethod]] = [:]
private let lock = NSLock()

public func _vphoneAddMethod(_ name: String, _ method: @escaping _VphoneMethod) {
    lock.withLock { methods[name, default: []].append(method) }
}

/// A selector, once the module that names it has listed its methods.
public func _vphoneSelector(_ name: String, _ module: Void = ()) -> Selector { Selector(name) }

public func _vphoneArgument<Value>(_ arguments: [Any], _ index: Int, _ type: Value.Type = Value.self) -> Value {
    guard index < arguments.count, let value = arguments[index] as? Value else {
        fatalError("vphone: a selector's method takes \(type), which was not sent")
    }
    return value
}

private struct Message: @unchecked Sendable { let name: String, target: AnyObject, arguments: [Any] }

/// Views live on the main thread, so a message from another thread waits for it.
private func deliver(_ message: Message) {
    guard Thread.isMainThread else { return DispatchQueue.main.async { deliver(message) } }
    MainActor.assumeIsolated {
        let known = lock.withLock { methods[message.name] ?? [] }
        guard known.contains(where: { $0(message.target, message.arguments) }) else {
            fatalError("vphone: \(type(of: message.target)) has no method this build can call for the selector \(message.name)")
        }
    }
}

private final class Weak: @unchecked Sendable {
    weak var object: AnyObject?
    init(_ object: AnyObject) { self.object = object }
}

private final class Observations: @unchecked Sendable {
    static let shared = Observations()
    private let lock = NSLock()
    private var tokens: [ObjectIdentifier: [(name: Notification.Name?, token: any NSObjectProtocol)]] = [:]
    func add(_ object: AnyObject, _ name: Notification.Name?, _ token: any NSObjectProtocol) {
        lock.withLock { tokens[ObjectIdentifier(object), default: []].append((name, token)) }
    }
    func take(_ object: AnyObject, _ name: Notification.Name?) -> [any NSObjectProtocol] {
        lock.withLock {
            let all = tokens[ObjectIdentifier(object)] ?? []
            tokens[ObjectIdentifier(object)] = name == nil ? nil : all.filter { $0.name != name }
            return all.filter { name == nil || $0.name == name }.map(\.token)
        }
    }
}

extension NotificationCenter {
    public func addObserver(_ observer: Any, selector: Selector, name: Notification.Name?, object: Any?) {
        let target = Weak(observer as AnyObject)
        let token = addObserver(forName: name, object: object, queue: nil) { note in
            if let object = target.object { deliver(Message(name: selector.name, target: object, arguments: [note])) }
        }
        Observations.shared.add(observer as AnyObject, name, token)
    }
    public func _vphoneRemoveObserver(_ observer: Any) {
        for token in Observations.shared.take(observer as AnyObject, nil) { removeObserver(token) }
        removeObserver(observer)
    }
    public func _vphoneRemoveObserver(_ observer: Any, name: Notification.Name?, object: Any?) {
        for token in Observations.shared.take(observer as AnyObject, name) { removeObserver(token) }
        removeObserver(observer, name: name, object: object)
    }
}
