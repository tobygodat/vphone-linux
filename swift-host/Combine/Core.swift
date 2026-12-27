import Glibc

// The part of Combine every app gets: the protocols, cancellation, ObservableObject and @Published.
// Apps that name Combine also get the other files in this directory.

public protocol Publisher<Output, Failure> {
    associatedtype Output
    associatedtype Failure: Error
    func receive<S: Subscriber>(subscriber: S) where Failure == S.Failure, Output == S.Input
}

public protocol Subscriber<Input, Failure>: CustomCombineIdentifierConvertible {
    associatedtype Input
    associatedtype Failure: Error
    func receive(subscription: any Subscription)
    func receive(_ input: Input) -> Subscribers.Demand
    func receive(completion: Subscribers.Completion<Failure>)
}

extension Subscriber where Input == Void {
    public func receive() -> Subscribers.Demand { receive(()) }
}

public protocol Cancellable {
    func cancel()
}

public protocol Subscription: Cancellable, CustomCombineIdentifierConvertible {
    func request(_ demand: Subscribers.Demand)
}

public protocol Subject<Output, Failure>: AnyObject, Publisher {
    func send(_ value: Output)
    func send(completion: Subscribers.Completion<Failure>)
    func send(subscription: any Subscription)
}

extension Subject where Output == Void {
    public func send() { send(()) }
}

extension Publisher {
    public func subscribe<S: Subscriber>(_ subscriber: S) where Failure == S.Failure, Output == S.Input {
        receive(subscriber: subscriber)
    }
}

public enum Publishers {}

public struct CombineIdentifier: Hashable, CustomStringConvertible, Sendable {
    private static let lock = Lock()
    nonisolated(unsafe) private static var last: UInt = 0
    private let value: UInt

    public init() {
        value = Self.lock {
            Self.last += 1
            return Self.last
        }
    }
    public init(_ object: AnyObject) { value = UInt(bitPattern: ObjectIdentifier(object)) }
    public var description: String { "0x" + String(value, radix: 16) }
}

public protocol CustomCombineIdentifierConvertible {
    var combineIdentifier: CombineIdentifier { get }
}

extension CustomCombineIdentifierConvertible where Self: AnyObject {
    public var combineIdentifier: CombineIdentifier { CombineIdentifier(self) }
}

/// A recursive lock. Hold it while calling a subscriber only to serialize several upstreams, and never
/// while calling a subscription, so that a cancel on one thread cannot deadlock with a value on another.
final class Lock: @unchecked Sendable {
    private let mutex = UnsafeMutablePointer<pthread_mutex_t>.allocate(capacity: 1)

    init() {
        var attributes = pthread_mutexattr_t()
        pthread_mutexattr_init(&attributes)
        pthread_mutexattr_settype(&attributes, CInt(PTHREAD_MUTEX_RECURSIVE))
        pthread_mutex_init(mutex, &attributes)
    }

    deinit {
        pthread_mutex_destroy(mutex)
        mutex.deallocate()
    }

    func callAsFunction<T>(_ body: () throws -> T) rethrows -> T {
        pthread_mutex_lock(mutex)
        defer { pthread_mutex_unlock(mutex) }
        return try body()
    }
}

public enum Subscribers {
    @frozen public enum Completion<Failure: Error> {
        case finished
        case failure(Failure)
    }

    public struct Demand: Equatable, Comparable, Hashable, Codable, CustomStringConvertible, Sendable {
        private let count: UInt
        private init(count: UInt) { self.count = min(count, Self.limit) }
        private static let limit = UInt(Int.max) + 1

        public static let unlimited = Demand(count: limit)
        public static let none = Demand(count: 0)
        public static func max(_ value: Int) -> Demand {
            precondition(value >= 0, "demand must not be negative")
            return Demand(count: UInt(value))
        }

        public init(from decoder: any Decoder) throws {
            self.init(count: try decoder.singleValueContainer().decode(UInt.self))
        }
        public func encode(to encoder: any Encoder) throws {
            var container = encoder.singleValueContainer()
            try container.encode(count)
        }

        public var max: Int? { count == Self.limit ? nil : Int(count) }
        public var description: String { max.map { "max(\($0))" } ?? "unlimited" }

        public static func + (a: Demand, b: Demand) -> Demand { Demand(count: a.count.addingReportingOverflow(b.count).overflow ? limit : a.count + b.count) }
        public static func + (a: Demand, b: Int) -> Demand {
            guard let value = a.max else { return .unlimited }
            let (sum, overflow) = value.addingReportingOverflow(b)
            return overflow ? .unlimited : .max(sum)
        }
        public static func - (a: Demand, b: Demand) -> Demand {
            if a == .unlimited { return .unlimited }
            return Demand(count: a.count > b.count ? a.count - b.count : 0)
        }
        public static func - (a: Demand, b: Int) -> Demand {
            guard let value = a.max else { return .unlimited }
            return .max(Swift.max(0, value.subtractingReportingOverflow(b).overflow ? 0 : value - b))
        }
        public static func * (a: Demand, b: Int) -> Demand {
            guard let value = a.max else { return .unlimited }
            let (product, overflow) = value.multipliedReportingOverflow(by: b)
            return overflow ? .unlimited : .max(product)
        }
        public static func += (a: inout Demand, b: Demand) { a = a + b }
        public static func += (a: inout Demand, b: Int) { a = a + b }
        public static func -= (a: inout Demand, b: Demand) { a = a - b }
        public static func -= (a: inout Demand, b: Int) { a = a - b }
        public static func *= (a: inout Demand, b: Int) { a = a * b }

        public static func < (a: Demand, b: Demand) -> Bool { a.count < b.count }
        public static func == (a: Demand, b: Int) -> Bool { a.max == b }
        public static func != (a: Demand, b: Int) -> Bool { a.max != b }
        public static func < (a: Demand, b: Int) -> Bool { a.max.map { $0 < b } ?? false }
        public static func <= (a: Demand, b: Int) -> Bool { a.max.map { $0 <= b } ?? false }
        public static func > (a: Demand, b: Int) -> Bool { a.max.map { $0 > b } ?? true }
        public static func >= (a: Demand, b: Int) -> Bool { a.max.map { $0 >= b } ?? true }
        public static func == (a: Int, b: Demand) -> Bool { b == a }
        public static func != (a: Int, b: Demand) -> Bool { b != a }
        public static func < (a: Int, b: Demand) -> Bool { b > a }
        public static func <= (a: Int, b: Demand) -> Bool { b >= a }
        public static func > (a: Int, b: Demand) -> Bool { b < a }
        public static func >= (a: Int, b: Demand) -> Bool { b <= a }
    }
}

extension Subscribers.Completion: Equatable where Failure: Equatable {}
extension Subscribers.Completion: Hashable where Failure: Hashable {}
extension Subscribers.Completion: Sendable {}

extension Subscribers.Completion {
    private enum Key: String, CodingKey { case success, error }
}
extension Subscribers.Completion: Encodable where Failure: Encodable {
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: Key.self)
        switch self {
        case .finished: try container.encode(true, forKey: .success)
        case .failure(let error):
            try container.encode(false, forKey: .success)
            try container.encode(error, forKey: .error)
        }
    }
}
extension Subscribers.Completion: Decodable where Failure: Decodable {
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: Key.self)
        let success = try container.decode(Bool.self, forKey: .success)
        self = success ? .finished : .failure(try container.decode(Failure.self, forKey: .error))
    }
}

public enum Subscriptions {
    private struct Empty: Subscription, CustomStringConvertible {
        let combineIdentifier = CombineIdentifier()
        let description = "Empty"
        func request(_ demand: Subscribers.Demand) {}
        func cancel() {}
    }
    nonisolated(unsafe) public static let empty: any Subscription = Empty()
}

extension Cancellable {
    public func store<C: RangeReplaceableCollection>(in collection: inout C) where C.Element == AnyCancellable {
        AnyCancellable(self).store(in: &collection)
    }
    public func store(in set: inout Set<AnyCancellable>) { AnyCancellable(self).store(in: &set) }
}

public final class AnyCancellable: Cancellable, Hashable {
    private let lock = Lock()
    private var action: (() -> Void)?

    public init(_ cancel: @escaping () -> Void) { action = cancel }
    public init<C: Cancellable>(_ canceller: C) { action = canceller.cancel }
    deinit { action?() }

    public func cancel() {
        let action = lock {
            defer { self.action = nil }
            return self.action
        }
        action?()
    }

    public func store<C: RangeReplaceableCollection>(in collection: inout C) where C.Element == AnyCancellable {
        collection.append(self)
    }
    public func store(in set: inout Set<AnyCancellable>) { set.insert(self) }

    public static func == (a: AnyCancellable, b: AnyCancellable) -> Bool { a === b }
    public func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
}

// MARK: - Broadcasting

/// One subscriber of a hub. It counts demand, and catches up on the current value once it has some.
class Outlet<Output, Failure: Error>: @unchecked Sendable {
    func offer(_ value: Output) {}
    func finish(_ completion: Subscribers.Completion<Failure>) {}
}

/// Sends each value to its subscribers in the order they subscribed. Backs the subjects,
/// @Published and objectWillChange.
final class Hub<Output, Failure: Error>: @unchecked Sendable {
    let lock = Lock()
    private let name: String
    /// Whether any request at all counts as unlimited, as it does for objectWillChange.
    fileprivate let endless: Bool
    private var current: Output?
    private var completion: Subscribers.Completion<Failure>?
    private var outlets: [Outlet<Output, Failure>] = []
    private var upstreams: [any Subscription] = []
    private var wanted = false

    init(_ name: String, current: Output? = nil, endless: Bool = false) {
        self.name = name
        self.endless = endless
        self.current = current
    }

    deinit { upstreams.forEach { $0.cancel() } }

    /// The value for new subscribers, or nil for a hub that only passes values on.
    var value: Output? {
        get { lock { current } }
        set { lock { current = newValue } }
    }

    func attach<S: Subscriber>(_ subscriber: S, keeping owner: AnyObject)
        where S.Input == Output, S.Failure == Failure {
        let outlet = HubOutlet(self, owner, subscriber, name)
        let completion = lock {
            if self.completion == nil { outlets.append(outlet) }
            return self.completion
        }
        if let completion {
            subscriber.receive(subscription: Subscriptions.empty)
            subscriber.receive(completion: completion)
        } else {
            subscriber.receive(subscription: outlet)
        }
    }

    /// Sends a value, after storing it when `storing`. Does neither once completed.
    func send(_ value: Output, storing: Bool = false) {
        let outlets = lock {
            guard completion == nil else { return [Outlet<Output, Failure>]() }
            if storing { current = value }
            return self.outlets
        }
        for outlet in outlets { outlet.offer(value) }
    }

    func send(completion: Subscribers.Completion<Failure>) {
        let outlets = lock {
            guard self.completion == nil else { return [Outlet<Output, Failure>]() }
            self.completion = completion
            defer { self.outlets = [] }
            return self.outlets
        }
        for outlet in outlets { outlet.finish(completion) }
    }

    /// Keeps an upstream, asking it for values now or at the first downstream request.
    func keep(_ subscription: any Subscription, eager: Bool) {
        let ready = lock {
            upstreams.append(subscription)
            wanted = wanted || eager
            return wanted
        }
        if ready { subscription.request(.unlimited) }
    }

    fileprivate func noteDemand() {
        let waiting = lock {
            defer { wanted = true }
            return wanted ? [] : upstreams
        }
        for subscription in waiting { subscription.request(.unlimited) }
    }

    fileprivate func remove(_ outlet: Outlet<Output, Failure>) {
        lock { outlets.removeAll { $0 === outlet } }
    }
}

private final class HubOutlet<S: Subscriber>: Outlet<S.Input, S.Failure>, Subscription, CustomStringConvertible,
                                              @unchecked Sendable {
    let description: String
    private let lock = Lock()
    private let delivery = Lock()
    private let hub: Hub<S.Input, S.Failure>
    private var owner: AnyObject?
    private var subscriber: S?
    private var demand = Subscribers.Demand.none
    private var caughtUp = false

    init(_ hub: Hub<S.Input, S.Failure>, _ owner: AnyObject, _ subscriber: S, _ name: String) {
        self.hub = hub
        self.owner = owner
        self.subscriber = subscriber
        description = name
    }

    override func offer(_ value: S.Input) {
        let subscriber: S? = lock {
            guard demand > 0 else {
                caughtUp = false
                return nil
            }
            demand -= 1
            caughtUp = true
            return self.subscriber
        }
        guard let subscriber else { return }
        let more = delivery { subscriber.receive(value) }
        if more > 0 { lock { demand += more } }
    }

    override func finish(_ completion: Subscribers.Completion<S.Failure>) {
        let subscriber = close()
        delivery { subscriber?.receive(completion: completion) }
    }

    func request(_ demand: Subscribers.Demand) {
        guard demand > 0 else { return }
        let current: S.Input? = lock {
            guard subscriber != nil else { return nil }
            self.demand += hub.endless ? .unlimited : demand
            guard !caughtUp, let value = hub.value else { return nil }
            caughtUp = true
            return value
        }
        hub.noteDemand()
        if let current { offer(current) }
    }

    func cancel() {
        if close() != nil { hub.remove(self) }
    }

    private func close() -> S? {
        lock {
            defer {
                subscriber = nil
                owner = nil
            }
            return subscriber
        }
    }
}

// MARK: - Observable objects

public final class ObservableObjectPublisher: Publisher {
    public typealias Output = Void
    public typealias Failure = Never
    private let hub = Hub<Void, Never>("ObservableObjectPublisher", endless: true)

    public init() {}
    public func send() { hub.send(()) }
    public func receive<S: Subscriber>(subscriber: S) where S.Failure == Never, S.Input == Void {
        hub.attach(subscriber, keeping: self)
    }
}

public protocol ObservableObject: AnyObject {
    associatedtype ObjectWillChangePublisher: Publisher = ObservableObjectPublisher
        where ObjectWillChangePublisher.Failure == Never
    var objectWillChange: ObjectWillChangePublisher { get }
}

private protocol PublishedProperty {
    var willChange: ObservableObjectPublisher? { get nonmutating set }
}

/// Publishers of objects without a @Published property, which have nowhere to keep one.
private enum Bare {
    struct Entry {
        weak var object: AnyObject?
        let publisher: ObservableObjectPublisher
    }
    static let lock = Lock()
    nonisolated(unsafe) static var entries: [ObjectIdentifier: Entry] = [:]
    nonisolated(unsafe) static var sweep = 64

    static func publisher(for object: AnyObject) -> ObservableObjectPublisher {
        lock {
            let key = ObjectIdentifier(object)
            if let entry = entries[key], entry.object === object { return entry.publisher }
            if entries.count >= sweep {
                entries = entries.filter { $0.value.object != nil }
                sweep = max(64, entries.count * 2)
            }
            let publisher = ObservableObjectPublisher()
            entries[key] = Entry(object: object, publisher: publisher)
            return publisher
        }
    }
}

extension ObservableObject where ObjectWillChangePublisher == ObservableObjectPublisher {
    public var objectWillChange: ObservableObjectPublisher {
        Bare.lock {
            var found: ObservableObjectPublisher?
            var mirror: Mirror? = Mirror(reflecting: self)
            while let level = mirror {
                for case let property as any PublishedProperty in level.children.lazy.map(\.value) {
                    if let installed = property.willChange { return installed }
                    let publisher = found ?? ObservableObjectPublisher()
                    property.willChange = publisher
                    found = publisher
                }
                mirror = level.superclassMirror
            }
            return found ?? Bare.publisher(for: self)
        }
    }
}

@propertyWrapper public struct Published<Value>: PublishedProperty {
    fileprivate final class Storage: @unchecked Sendable {
        let hub: Hub<Value, Never>
        var willChange: ObservableObjectPublisher?
        init(_ value: Value) { hub = Hub("PublishedSubject", current: value) }

        var value: Value { hub.value! }

        /// Tells the object, then the property's subscribers, and only then stores the value.
        func set(_ value: Value) {
            hub.lock { willChange }?.send()
            hub.send(value)
            hub.value = value
        }
    }

    public struct Publisher: Combine.Publisher {
        public typealias Output = Value
        public typealias Failure = Never
        fileprivate let storage: Storage
        public func receive<S: Subscriber>(subscriber: S) where S.Input == Value, S.Failure == Never {
            storage.hub.attach(subscriber, keeping: storage)
        }
    }

    private let storage: Storage

    public init(wrappedValue: Value) { storage = Storage(wrappedValue) }
    public init(initialValue: Value) { storage = Storage(initialValue) }

    var willChange: ObservableObjectPublisher? {
        get { storage.hub.lock { storage.willChange } }
        nonmutating set { storage.hub.lock { storage.willChange = newValue } }
    }

    public var projectedValue: Publisher {
        get { Publisher(storage: storage) }
        set {}
    }

    @available(*, unavailable, message: "@Published is only available on properties of classes")
    public var wrappedValue: Value {
        get { fatalError() }
        set { fatalError() }
    }

    public static subscript<Object: AnyObject>(
        _enclosingInstance object: Object,
        wrapped wrapped: ReferenceWritableKeyPath<Object, Value>,
        storage storage: ReferenceWritableKeyPath<Object, Published<Value>>
    ) -> Value {
        get { object[keyPath: storage].storage.value }
        set { object[keyPath: storage].storage.set(newValue) }
    }
}

extension Publisher where Failure == Never {
    /// The property owns the subscription, so it ends when the property goes away.
    public func assign(to published: inout Published<Output>.Publisher) {
        subscribe(PublishedInput(published.storage))
    }
}

private final class PublishedInput<Value>: Subscriber {
    private weak var storage: Published<Value>.Storage?
    init(_ storage: Published<Value>.Storage) { self.storage = storage }
    func receive(subscription: any Subscription) {
        if let storage { storage.hub.keep(subscription, eager: true) } else { subscription.cancel() }
    }
    func receive(_ input: Value) -> Subscribers.Demand {
        storage?.set(input)
        return .none
    }
    func receive(completion: Subscribers.Completion<Never>) {}
}
