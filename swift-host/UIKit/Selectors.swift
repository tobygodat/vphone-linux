import Foundation
@_spi(Resources) import SwiftUI

/// A method, called on an object that is known later. `#selector` in an app becomes `_S`, because Linux has no Objective-C
/// runtime that could find a method by its name.
public struct Selector: Hashable, Sendable, ExpressibleByStringLiteral {
    let name: String
    /// Calls the method. Returns whether the object has it.
    nonisolated(unsafe) let call: ((AnyObject, Any?) -> Bool)?

    public init(_ name: String) { (self.name, call) = (name, nil) }
    public init(stringLiteral name: String) { self.init(name) }
    fileprivate init(_ place: String, _ call: @escaping (AnyObject, Any?) -> Bool) { (name, self.call) = (place, call) }

    public static func == (a: Self, b: Self) -> Bool { a.name == b.name }
    public func hash(into hasher: inout Hasher) { hasher.combine(name) }

    func perform(on target: AnyObject, with argument: Any?) {
        guard call?(target, argument) != true else { return }
        let type = "\(type(of: target))"
        onMain { Launch.fail("\(type) can't run the selector \(name): the host calls only methods named with #selector, on an object that has them.") }
    }
}

public func _S<Target: AnyObject, Argument, Result>(
    _ method: @escaping (Target) -> @MainActor (Argument) -> Result, _ file: String = #fileID, _ line: Int = #line, _ column: Int = #column
) -> Selector {
    // Like Objective-C, it runs where it is called.
    _S(unsafeBitCast(method, to: ((Target) -> (Argument) -> Result).self), file, line, column, ())
}
public func _S<Target: AnyObject, Result>(
    _ method: @escaping (Target) -> @MainActor () -> Result, _ file: String = #fileID, _ line: Int = #line, _ column: Int = #column
) -> Selector {
    _S(unsafeBitCast(method, to: ((Target) -> () -> Result).self), file, line, column, ())
}
@_disfavoredOverload public func _S<Target: AnyObject, Argument, Result>(
    _ method: @escaping (Target) -> (Argument) -> Result, _ file: String = #fileID, _ line: Int = #line, _ column: Int = #column, _: Void = ()
) -> Selector {
    Selector("\(file):\(line):\(column)") { target, argument in
        guard let target = target as? Target else { return false }
        if let argument = argument as? Argument {
            _ = method(target)(argument)
        } else if let argument = (argument as? Notification)?._bridgeToObjectiveC() as? Argument {
            _ = method(target)(argument)
        } else { return false }
        return true
    }
}
@_disfavoredOverload public func _S<Target: AnyObject, Result>(
    _ method: @escaping (Target) -> () -> Result, _ file: String = #fileID, _ line: Int = #line, _ column: Int = #column, _: Void = ()
) -> Selector {
    Selector("\(file):\(line):\(column)") { target, _ in
        guard let target = target as? Target else { return false }
        _ = method(target)()
        return true
    }
}

// Packages keep the names of their methods. The build lists what a package's #selector expressions name, as
// swift-host/web/source.py does for the web engine.

public typealias _VphoneMethod = @MainActor (AnyObject, [Any]) -> Bool
nonisolated(unsafe) private var methods: [String: [_VphoneMethod]] = [:]
private let methodLock = NSLock()

public func _vphoneAddMethod(_ name: String, _ method: @escaping _VphoneMethod) {
    methodLock.withLock { methods[name, default: []].append(method) }
}

/// A selector, once the module that names it has listed its methods.
public func _vphoneSelector(_ name: String, _ module: Void = ()) -> Selector {
    Selector(name) { target, argument in
        nonisolated(unsafe) let (target, arguments) = (target, argument.map { [$0] } ?? [])
        let known = methodLock.withLock { methods[name] ?? [] }
        guard Thread.isMainThread else {
            DispatchQueue.main.async { for method in known where method(target, arguments) { return } }
            return !known.isEmpty
        }
        return MainActor.assumeIsolated { known.contains { $0(target, arguments) } }
    }
}

public func _vphoneArgument<Value>(_ arguments: [Any], _ index: Int, _ type: Value.Type = Value.self) -> Value {
    guard index < arguments.count, let value = arguments[index] as? Value else {
        fatalError("vphone: a selector's method takes \(type), which was not sent")
    }
    return value
}

extension NotificationCenter {
    public func _vphoneRemoveObserver(_ observer: Any) { removeObserver(observer as AnyObject) }
    public func _vphoneRemoveObserver(_ observer: Any, name: Notification.Name?, object: Any?) {
        removeObserver(observer as AnyObject, name: name, object: object)
    }
}

/// What objects observe with a selector.
private final class Observations: @unchecked Sendable {
    final class Observer: @unchecked Sendable {
        weak var object: AnyObject?
        init(_ object: AnyObject) { self.object = object }
    }
    struct Entry {
        let observer: Observer
        let center: NotificationCenter, name: Notification.Name?, object: ObjectIdentifier?, token: any NSObjectProtocol
    }
    static let all = Observations()
    private let lock = NSLock()
    private var entries: [ObjectIdentifier: [Entry]] = [:]

    func add(_ entry: Entry, for id: ObjectIdentifier) {
        lock.withLock { entries[id, default: []].append(entry) }
    }
    /// Removes the entries that fit, and those of an object that is gone and whose address this one has now.
    func remove(_ id: ObjectIdentifier, where fits: (Entry) -> Bool) {
        let gone = lock.withLock {
            let gone = entries[id]?.filter { $0.observer.object == nil || fits($0) } ?? []
            entries[id]?.removeAll { entry in gone.contains { $0.token === entry.token } }
            if entries[id]?.isEmpty == true { entries[id] = nil }
            return gone
        }
        for entry in gone { entry.center.removeObserver(entry.token) }
    }
}

extension NotificationCenter {
    /// Ends by itself when the observer is gone, as on Apple.
    public func addObserver(_ observer: Any, selector: Selector, name: Notification.Name?, object: Any?) {
        let id = ObjectIdentifier(observer as AnyObject), observer = Observations.Observer(observer as AnyObject)
        Observations.all.remove(id) { _ in false }
        let token = addObserver(forName: name, object: object, queue: nil) { notification in
            guard let object = observer.object else { return Observations.all.remove(id) { _ in false } }
            selector.perform(on: object, with: notification)
        }
        Observations.all.add(.init(observer: observer, center: self, name: name, object: object.map { ObjectIdentifier($0 as AnyObject) }, token: token), for: id)
    }
    public func removeObserver(_ observer: AnyObject) {
        removeObserver(observer as Any)
        Observations.all.remove(ObjectIdentifier(observer)) { $0.center === self }
    }
    public func removeObserver(_ observer: AnyObject, name: Notification.Name?, object: Any?) {
        removeObserver(observer as Any, name: name, object: object)
        let object = object.map { ObjectIdentifier($0 as AnyObject) }
        Observations.all.remove(ObjectIdentifier(observer)) {
            $0.center === self && (name == nil || $0.name == name) && (object == nil || $0.object == object)
        }
    }
}

extension Timer {
    /// Keeps its target until it is invalid, as on Apple.
    public convenience init(timeInterval: TimeInterval, target: Any, selector: Selector, userInfo: Any?, repeats: Bool) {
        nonisolated(unsafe) let target = target as AnyObject
        self.init(timeInterval: timeInterval, repeats: repeats) { selector.perform(on: target, with: $0) }
    }
    @discardableResult
    public static func scheduledTimer(timeInterval: TimeInterval, target: Any, selector: Selector, userInfo: Any?, repeats: Bool) -> Timer {
        let timer = Timer(timeInterval: timeInterval, target: target, selector: selector, userInfo: userInfo, repeats: repeats)
        RunLoop.current.add(timer, forMode: .default)
        return timer
    }
}

extension NSValue {
    /// Linux keeps a rectangle in an `NSValue` of its own kind.
    public var cgRectValue: CGRect { rectValue }
    public var cgPointValue: CGPoint { pointValue }
    public var cgSizeValue: CGSize { sizeValue }
    public convenience init(cgRect: CGRect) { self.init(rect: cgRect) }
    public convenience init(cgPoint: CGPoint) { self.init(point: cgPoint) }
    public convenience init(cgSize: CGSize) { self.init(size: cgSize) }
}
