// Selectors and key-value observing without the Objective-C runtime. The app's build lists the
// methods its #selector expressions name; an observation is checked whenever the screen settles.
import WebFoundation

public typealias _VphoneMethod = @MainActor (AnyObject, [Any]) -> Bool
nonisolated(unsafe) private var methods: [String: [_VphoneMethod]] = [:]
private let methodsLock = NSLock()
public func _vphoneAddMethod(_ name: String, _ method: @escaping _VphoneMethod) {
    methodsLock.withLock { methods[name, default: []].append(method) }
}
nonisolated(unsafe) public var _vphoneRegister: (@MainActor () -> Void)?
@MainActor func _vphoneRegisterOnce() {
    let register = _vphoneRegister
    _vphoneRegister = nil
    register?()
}

/// A selector, once the module that names it has listed its methods.
public func _vphoneSelector(_ name: String, _ module: Void = ()) -> Selector { Selector(name) }

public func _vphoneArgument<Value>(_ arguments: [Any], _ index: Int, _ type: Value.Type = Value.self) -> Value {
    guard index < arguments.count else { fatalError("vphone: a selector's method takes more arguments than were sent") }
    if let value = arguments[index] as? Value { return value }
    if let value = (arguments[index] as AnyObject) as? Value { return value }
    fatalError("vphone: a selector's method takes \(type), but \(Swift.type(of: arguments[index])) was sent")
}

private struct Message: @unchecked Sendable { let name: String, target: AnyObject, arguments: [Any] }

/// Sends a selector to a target. Views live on the main thread, so a message from another thread waits for it.
public func _vphoneDeliver(_ selector: Selector, to target: AnyObject, _ arguments: Any...) {
    let message = Message(name: selector.name, target: target, arguments: arguments)
    guard Thread.isMainThread else { return DispatchQueue.main.async { deliver(message) } }
    MainActor.assumeIsolated { deliver(message) }
}

@MainActor private func deliver(_ message: Message) {
    guard attempt(message) else {
        fatalError("vphone: \(type(of: message.target)) has no method this build can call for the selector \(message.name)")
    }
}

@MainActor private func attempt(_ message: Message) -> Bool {
    if message.name == "resignFirstResponder", let responder = message.target as? UIResponder { return responder.resignFirstResponder() || true }
    return methodsLock.withLock { methods[message.name] ?? [] }.contains { $0(message.target, message.arguments) }
}

@MainActor public var _vphoneResign: (@MainActor () -> Void)?
@MainActor func _vphoneSend(_ action: Selector, _ target: Any?, _ sender: Any?, _ event: Any?) -> Bool {
    if let target {
        _vphoneDeliver(action, to: target as AnyObject, sender as Any, event as Any)
        return true
    }
    if action.name == "resignFirstResponder" {
        _ = UIKitScene.shared.firstResponder?.resignFirstResponder()
        _vphoneResign?()
        return true
    }
    var next = UIKitScene.shared.firstResponder
    while let responder = next {
        if attempt(Message(name: action.name, target: responder, arguments: [sender as Any, event as Any])) { return true }
        next = responder.next
    }
    guard let delegate = UIApplication.shared.delegate else { return false }
    return attempt(Message(name: action.name, target: delegate, arguments: [sender as Any, event as Any]))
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

private final class Weak: @unchecked Sendable {
    weak var object: AnyObject?
    init(_ object: AnyObject) { self.object = object }
}

extension NotificationCenter {
    public func addObserver(_ observer: Any, selector: Selector, name: Notification.Name?, object: Any?) {
        let target = Weak(observer as AnyObject)
        let token = addObserver(forName: name, object: object, queue: nil) { note in
            if let object = target.object { _vphoneDeliver(selector, to: object, note) }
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

extension Timer {
    public convenience init(timeInterval: TimeInterval, target: Any, selector: Selector, userInfo: Any?, repeats: Bool) {
        nonisolated(unsafe) let object = target as AnyObject
        self.init(timeInterval: timeInterval, repeats: repeats) { _vphoneDeliver(selector, to: object, $0) }
    }
    @discardableResult
    public class func scheduledTimer(timeInterval: TimeInterval, target: Any, selector: Selector, userInfo: Any?, repeats: Bool) -> Timer {
        let timer = Timer(timeInterval: timeInterval, target: target, selector: selector, userInfo: userInfo, repeats: repeats)
        RunLoop.current.add(timer, forMode: .default)
        return timer
    }
}

// MARK: - Key-value observing

public struct NSKeyValueObservingOptions: OptionSet, Sendable {
    public let rawValue: UInt
    public init(rawValue: UInt) { self.rawValue = rawValue }
    public static let new = Self(rawValue: 1), old = Self(rawValue: 2), initial = Self(rawValue: 4), prior = Self(rawValue: 8)
}

public struct NSKeyValueObservedChange<Value> {
    public let newValue: Value?
    public let oldValue: Value?
    public let isPrior = false
}

public final class NSKeyValueObservation: @unchecked Sendable {
    fileprivate var check: (@MainActor () -> Void)?
    fileprivate init(_ check: @escaping @MainActor () -> Void) { self.check = check }
    deinit { invalidate() }
    public func invalidate() { check = nil }
}

private final class WeakObservation { weak var value: NSKeyValueObservation?; init(_ value: NSKeyValueObservation) { self.value = value } }
@MainActor private var watched: [WeakObservation] = []
@MainActor public func _vphoneCheckObservations() {
    watched.removeAll { $0.value?.check == nil }
    for item in watched { item.value?.check?() }
}

private func same(_ a: Any, _ b: Any) -> Bool {
    if let a = a as? any Equatable {
        func compare<T: Equatable>(_ a: T) -> Bool { (b as? T) == a }
        return compare(a)
    }
    if type(of: a) is AnyClass, type(of: b) is AnyClass { return (a as AnyObject) === (b as AnyObject) }
    fatalError("vphone: cannot observe a value of type \(type(of: a))")
}

public protocol _VphoneObservable: AnyObject {}
extension NSObject: _VphoneObservable {}
extension UIResponderBase: _VphoneObservable {}

extension _VphoneObservable {
    public func observe<Value>(_ keyPath: KeyPath<Self, Value>, options: NSKeyValueObservingOptions = [],
                               changeHandler: @escaping (Self, NSKeyValueObservedChange<Value>) -> Void) -> NSKeyValueObservation {
        nonisolated(unsafe) var last = self[keyPath: keyPath]
        nonisolated(unsafe) let keyPath = keyPath
        nonisolated(unsafe) let changeHandler = changeHandler
        nonisolated(unsafe) weak let object = self
        func change(_ new: Value, _ old: Value?) -> NSKeyValueObservedChange<Value> {
            NSKeyValueObservedChange(newValue: options.contains(.new) ? new : nil, oldValue: options.contains(.old) ? old : nil)
        }
        if options.contains(.initial) { changeHandler(self, change(last, nil)) }
        let observation = NSKeyValueObservation {
            guard let object else { return }
            let now = object[keyPath: keyPath]
            guard !same(now, last) else { return }
            let old = last
            last = now
            changeHandler(object, NSKeyValueObservedChange(newValue: options.contains(.new) ? now : nil,
                                                           oldValue: options.contains(.old) ? old : nil))
        }
        MainActor.assumeIsolated { watched.append(WeakObservation(observation)) }
        return observation
    }
}

// MARK: - Key-value observing by name

public struct NSKeyValueChangeKey: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let kindKey = Self(rawValue: "kind"), newKey = Self(rawValue: "new"), oldKey = Self(rawValue: "old")
}

private func value(_ name: String, of object: AnyObject) -> Any {
    var mirror: Mirror? = Mirror(reflecting: object)
    while let now = mirror {
        // An observable class keeps a property under a name with an underscore.
        if let found = now.children.first(where: { $0.label == name || $0.label == "_" + name }) { return found.value }
        mirror = now.superclassMirror
    }
    fatalError("vphone: cannot observe \(name) of \(type(of: object))")
}

@MainActor private var named: [(object: Weak, observer: Weak, name: String, observation: NSKeyValueObservation)] = []

extension _VphoneObservable {
    @MainActor public func addObserver(_ observer: UIResponderBase, forKeyPath keyPath: String,
                                       options: NSKeyValueObservingOptions = [], context: UnsafeMutableRawPointer?) {
        var last = value(keyPath, of: self)
        let object = Weak(self), target = Weak(observer)
        func send(_ now: Any, _ old: Any?) {
            var change: [NSKeyValueChangeKey: Any] = [.kindKey: 1]
            if options.contains(.new) { change[.newKey] = now }
            if options.contains(.old), let old { change[.oldKey] = old }
            (target.object as? UIResponderBase)?.observeValue(forKeyPath: keyPath, of: object.object, change: change, context: context)
        }
        if options.contains(.initial) { send(last, nil) }
        let observation = NSKeyValueObservation {
            guard let object = object.object else { return }
            let now = value(keyPath, of: object)
            guard !same(now, last) else { return }
            let old = last
            last = now
            send(now, old)
        }
        watched.append(WeakObservation(observation))
        named.removeAll { $0.object.object == nil || $0.observer.object == nil }
        named.append((object, target, keyPath, observation))
    }

    @MainActor public func removeObserver(_ observer: UIResponderBase, forKeyPath keyPath: String, context: UnsafeMutableRawPointer? = nil) {
        named.removeAll { $0.object.object === self && $0.observer.object === observer && $0.name == keyPath }
    }
}

extension UIScreen {
    /// The names apps ask for are private to iOS.
    public func value(forKey key: String) -> Any? {
        _vphoneReport("UIScreen.value(forKey:)", "it is always nil")
        return nil
    }
}
