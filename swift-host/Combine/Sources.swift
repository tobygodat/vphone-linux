// Sinks, subjects and the publishers that start a chain.

extension Subscribers {
    public final class Sink<Input, Failure: Error>: Subscriber, Cancellable, CustomStringConvertible, @unchecked Sendable {
        private let lock = Lock()
        private var link = Link.idle
        private var value: ((Input) -> Void)?
        private var completion: ((Subscribers.Completion<Failure>) -> Void)?
        public var description: String { "Sink" }

        public init(receiveCompletion: @escaping (Subscribers.Completion<Failure>) -> Void,
                    receiveValue: @escaping (Input) -> Void) {
            value = receiveValue
            completion = receiveCompletion
        }

        public func receive(subscription: any Subscription) {
            if link.accept(subscription, lock) { subscription.request(.unlimited) }
        }
        public func receive(_ input: Input) -> Subscribers.Demand {
            lock { value }?(input)
            return .none
        }
        public func receive(completion: Subscribers.Completion<Failure>) {
            let (_, handler) = close()
            handler?(completion)
        }
        public func cancel() { close().0?.cancel() }

        private func close() -> ((any Subscription)?, ((Subscribers.Completion<Failure>) -> Void)?) {
            let (subscription, handler, _) = lock {
                defer {
                    value = nil
                    completion = nil
                }
                return (link.take(), completion, value)
            }
            return (subscription, handler)
        }
    }

    public final class Assign<Root, Input>: Subscriber, Cancellable, CustomStringConvertible, @unchecked Sendable {
        public typealias Failure = Never
        private let lock = Lock()
        private var link = Link.idle
        public private(set) var object: Root?
        public let keyPath: ReferenceWritableKeyPath<Root, Input>
        public var description: String { "Assign \(Root.self)." }

        public init(object: Root, keyPath: ReferenceWritableKeyPath<Root, Input>) {
            self.object = object
            self.keyPath = keyPath
        }
        public func receive(subscription: any Subscription) {
            if link.accept(subscription, lock) { subscription.request(.unlimited) }
        }
        public func receive(_ input: Input) -> Subscribers.Demand {
            lock { object }?[keyPath: keyPath] = input
            return .none
        }
        public func receive(completion: Subscribers.Completion<Never>) { _ = close() }
        public func cancel() { close().1?.cancel() }

        private func close() -> (Root?, (any Subscription)?) {
            lock {
                defer { object = nil }
                return (object, link.take())
            }
        }
    }
}

/// An upstream subscription: not there yet, live, or over.
enum Link {
    case idle, live(any Subscription), done

    var isLive: Bool { if case .live = self { true } else { false } }
    var isOver: Bool { if case .done = self { true } else { false } }
    var subscription: (any Subscription)? { if case .live(let value) = self { value } else { nil } }

    /// Takes the first subscription. Cancels any other, or one that arrives after the end.
    mutating func accept(_ subscription: any Subscription, _ lock: Lock) -> Bool {
        let accepted = lock {
            guard case .idle = self else { return false }
            self = .live(subscription)
            return true
        }
        if !accepted { subscription.cancel() }
        return accepted
    }

    /// Ends the link and returns the subscription it had.
    mutating func take() -> (any Subscription)? {
        defer { self = .done }
        return subscription
    }
}

extension Publisher {
    public func sink(receiveCompletion: @escaping (Subscribers.Completion<Failure>) -> Void,
                     receiveValue: @escaping (Output) -> Void) -> AnyCancellable {
        let sink = Subscribers.Sink<Output, Failure>(receiveCompletion: receiveCompletion, receiveValue: receiveValue)
        subscribe(sink)
        return AnyCancellable(sink)
    }

    public func subscribe<S: Subject>(_ subject: S) -> AnyCancellable where Failure == S.Failure, Output == S.Output {
        let input = SubjectInput(subject)
        subscribe(input)
        return AnyCancellable(input)
    }
}

extension Publisher where Failure == Never {
    public func sink(receiveValue: @escaping (Output) -> Void) -> AnyCancellable {
        sink(receiveCompletion: { _ in }, receiveValue: receiveValue)
    }

    public func assign<Root>(to keyPath: ReferenceWritableKeyPath<Root, Output>, on object: Root) -> AnyCancellable {
        let assign = Subscribers.Assign(object: object, keyPath: keyPath)
        subscribe(assign)
        return AnyCancellable(assign)
    }
}

/// Feeds a subject from a publisher.
final class SubjectInput<S: Subject>: Subscriber, Subscription, CustomStringConvertible, @unchecked Sendable {
    let description = "Subject"
    private let lock = Lock()
    private var link = Link.idle
    private var subject: S?
    init(_ subject: S) { self.subject = subject }

    func receive(subscription: any Subscription) {
        if link.accept(subscription, lock) { lock { subject }?.send(subscription: self) }
    }
    func receive(_ input: S.Output) -> Subscribers.Demand {
        lock { subject }?.send(input)
        return .none
    }
    func receive(completion: Subscribers.Completion<S.Failure>) {
        let subject = lock {
            defer { self.subject = nil }
            return link.take() == nil ? nil : self.subject
        }
        subject?.send(completion: completion)
    }
    func request(_ demand: Subscribers.Demand) { lock { link.subscription }?.request(demand) }
    func cancel() {
        let subscription = lock {
            subject = nil
            return link.take()
        }
        subscription?.cancel()
    }
}

public final class PassthroughSubject<Output, Failure: Error>: Subject {
    private let hub = Hub<Output, Failure>("PassthroughSubject")
    public init() {}
    public func send(_ value: Output) { hub.send(value) }
    public func send(completion: Subscribers.Completion<Failure>) { hub.send(completion: completion) }
    public func send(subscription: any Subscription) { hub.keep(subscription, eager: false) }
    public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
        hub.attach(subscriber, keeping: self)
    }
}

public final class CurrentValueSubject<Output, Failure: Error>: Subject {
    private let hub: Hub<Output, Failure>
    public init(_ value: Output) { hub = Hub("CurrentValueSubject", current: value) }
    public var value: Output {
        get { hub.value! }
        set {
            hub.value = newValue
            hub.send(newValue)
        }
    }
    public func send(_ value: Output) {
        hub.send(value, storing: true)
    }
    public func send(completion: Subscribers.Completion<Failure>) { hub.send(completion: completion) }
    public func send(subscription: any Subscription) { hub.keep(subscription, eager: true) }
    public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
        hub.attach(subscriber, keeping: self)
    }
}

/// Hands out values from a closure as they are asked for, then the completion.
final class Supply<S: Subscriber>: Subscription, CustomStringConvertible, @unchecked Sendable {
    let description: String
    private let lock = Lock()
    private var next: (() -> S.Input?)?
    private let completion: Subscribers.Completion<S.Failure>
    private var ahead: S.Input?
    private var subscriber: S?
    private var demand = Subscribers.Demand.none
    private var running = false

    /// Subscribes, or completes at once when there is nothing to hand out.
    static func start(_ name: String, _ subscriber: S, then completion: Subscribers.Completion<S.Failure> = .finished,
                      _ next: @escaping () -> S.Input?) {
        guard let first = next() else {
            subscriber.receive(subscription: Subscriptions.empty)
            subscriber.receive(completion: completion)
            return
        }
        subscriber.receive(subscription: Supply(name, subscriber, first, completion, next))
    }

    private init(_ name: String, _ subscriber: S, _ first: S.Input, _ completion: Subscribers.Completion<S.Failure>,
                 _ next: @escaping () -> S.Input?) {
        description = name
        self.subscriber = subscriber
        self.completion = completion
        self.next = next
        ahead = first
    }

    func request(_ demand: Subscribers.Demand) {
        guard demand > 0 else { return }
        let start = lock {
            self.demand += demand
            defer { running = true }
            return !running
        }
        while start {
            let step: (S, S.Input, Bool)? = lock {
                guard let subscriber, let value = ahead, self.demand > 0 else {
                    running = false
                    return nil
                }
                self.demand -= 1
                ahead = next?()
                if ahead == nil { self.subscriber = nil }
                return (subscriber, value, ahead == nil)
            }
            guard let (subscriber, value, last) = step else { return }
            let more = subscriber.receive(value)
            if last {
                lock { next = nil }
                return subscriber.receive(completion: completion)
            }
            lock { self.demand += more }
        }
    }

    func cancel() {
        lock {
            subscriber = nil
            next = nil
            ahead = nil
        }
    }
}

private func once<T>(_ value: T) -> () -> T? {
    var value: T? = value
    return {
        defer { value = nil }
        return value
    }
}

public struct Just<Output>: Publisher {
    public typealias Failure = Never
    public let output: Output
    public init(_ output: Output) { self.output = output }
    public func receive<S: Subscriber>(subscriber: S) where S.Input == Output, S.Failure == Never {
        Supply.start("Just", subscriber, once(output))
    }

    public func map<T>(_ transform: (Output) -> T) -> Just<T> { Just<T>(transform(output)) }
    public func tryMap<T>(_ transform: (Output) throws -> T) -> Result<T, any Error>.Publisher {
        .init(Result { try transform(output) })
    }
    public func setFailureType<E: Error>(to: E.Type) -> Result<Output, E>.Publisher { .init(.success(output)) }
}
extension Just: Equatable where Output: Equatable {}

public struct Empty<Output, Failure: Error>: Publisher, Equatable {
    public let completeImmediately: Bool
    public init(completeImmediately: Bool = true) { self.completeImmediately = completeImmediately }
    public init(completeImmediately: Bool = true, outputType: Output.Type, failureType: Failure.Type) {
        self.init(completeImmediately: completeImmediately)
    }
    public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
        subscriber.receive(subscription: Subscriptions.empty)
        if completeImmediately { subscriber.receive(completion: .finished) }
    }
}

public struct Fail<Output, Failure: Error>: Publisher {
    public let error: Failure
    public init(error: Failure) { self.error = error }
    public init(outputType: Output.Type, failure: Failure) { error = failure }
    public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
        subscriber.receive(subscription: Subscriptions.empty)
        subscriber.receive(completion: .failure(error))
    }
}
extension Fail: Equatable where Failure: Equatable {}

extension Result {
    public var publisher: Result<Success, Failure>.Publisher { Publisher(self) }

    public struct Publisher: Combine.Publisher {
        public typealias Output = Success
        public let result: Result<Success, Failure>
        public init(_ result: Result<Success, Failure>) { self.result = result }
        public init(_ output: Success) { result = .success(output) }
        public init(_ failure: Failure) { result = .failure(failure) }
        public func receive<S: Subscriber>(subscriber: S) where Success == S.Input, Failure == S.Failure {
            switch result {
            case .success(let value): Supply.start("Once", subscriber, once(value))
            case .failure(let error): Fail(error: error).receive(subscriber: subscriber)
            }
        }
    }
}

extension Optional {
    public var publisher: Optional<Wrapped>.Publisher { Publisher(self) }

    public struct Publisher: Combine.Publisher {
        public typealias Output = Wrapped
        public typealias Failure = Never
        public let output: Wrapped?
        public init(_ output: Wrapped?) { self.output = output }
        public func receive<S: Subscriber>(subscriber: S) where Wrapped == S.Input, S.Failure == Never {
            Supply.start("Optional", subscriber, output.map(once) ?? { nil })
        }
    }
}

extension Publishers {
    public struct Sequence<Elements: Swift.Sequence, Failure: Error>: Publisher {
        public typealias Output = Elements.Element
        public let sequence: Elements
        public init(sequence: Elements) { self.sequence = sequence }
        public func receive<S: Subscriber>(subscriber: S) where Failure == S.Failure, Output == S.Input {
            var iterator = sequence.makeIterator()
            Supply.start("\(sequence)", subscriber) { iterator.next() }
        }
    }
}
extension Publishers.Sequence: Equatable where Elements: Equatable {}

extension Sequence {
    public var publisher: Publishers.Sequence<Self, Never> { .init(sequence: self) }
}

public final class Future<Output, Failure: Error>: Publisher {
    public typealias Promise = (Result<Output, Failure>) -> Void
    private let lock = Lock()
    private var result: Result<Output, Failure>?
    private var waiting: [Outlet<Output, Failure>] = []

    public init(_ attemptToFulfill: @escaping (@escaping Promise) -> Void) {
        attemptToFulfill { result in
            let waiting = self.lock {
                guard self.result == nil else { return [Outlet<Output, Failure>]() }
                self.result = result
                defer { self.waiting = [] }
                return self.waiting
            }
            for outlet in waiting { outlet.settle(result) }
        }
    }

    public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
        let outlet = FutureOutlet(self, subscriber)
        subscriber.receive(subscription: outlet)
        let result = lock {
            if self.result == nil { waiting.append(outlet) }
            return self.result
        }
        if let result { outlet.settle(result) }
    }

    fileprivate func remove(_ outlet: Outlet<Output, Failure>) { lock { waiting.removeAll { $0 === outlet } } }
}

extension Outlet {
    fileprivate func settle(_ result: Result<Output, Failure>) {
        switch result {
        case .success(let value): offer(value)
        case .failure(let error): finish(.failure(error))
        }
    }
}

private final class FutureOutlet<S: Subscriber>: Outlet<S.Input, S.Failure>, Subscription, CustomStringConvertible,
                                                 @unchecked Sendable {
    let description = "Future"
    private let lock = Lock()
    private var future: Future<S.Input, S.Failure>?
    private var subscriber: S?
    private var value: S.Input?
    private var wanted = false

    init(_ future: Future<S.Input, S.Failure>, _ subscriber: S) {
        self.future = future
        self.subscriber = subscriber
    }
    override func offer(_ value: S.Input) {
        lock { self.value = value }
        deliver()
    }
    override func finish(_ completion: Subscribers.Completion<S.Failure>) { close()?.receive(completion: completion) }
    func request(_ demand: Subscribers.Demand) {
        guard demand > 0 else { return }
        lock { wanted = true }
        deliver()
    }
    func cancel() {
        let future = lock { self.future }
        if close() != nil { future?.remove(self) }
    }
    private func deliver() {
        let ready: (S, S.Input)? = lock {
            guard wanted, let value, let subscriber = close() else { return nil }
            return (subscriber, value)
        }
        guard let (subscriber, value) = ready else { return }
        _ = subscriber.receive(value)
        subscriber.receive(completion: .finished)
    }
    private func close() -> S? {
        lock {
            defer {
                subscriber = nil
                future = nil
            }
            return subscriber
        }
    }
}

public struct Deferred<DeferredPublisher: Publisher>: Publisher {
    public typealias Output = DeferredPublisher.Output
    public typealias Failure = DeferredPublisher.Failure
    public let createPublisher: () -> DeferredPublisher
    public init(createPublisher: @escaping () -> DeferredPublisher) { self.createPublisher = createPublisher }
    public func receive<S: Subscriber>(subscriber: S) where Failure == S.Failure, Output == S.Input {
        createPublisher().subscribe(subscriber)
    }
}

public struct Record<Output, Failure: Error>: Publisher {
    public struct Recording {
        public typealias Input = Output
        public private(set) var output: [Output]
        public private(set) var completion: Subscribers.Completion<Failure>
        public init() { self.init(output: []) }
        public init(output: [Output], completion: Subscribers.Completion<Failure> = .finished) {
            self.output = output
            self.completion = completion
        }
        public mutating func receive(_ input: Output) { output.append(input) }
        public mutating func receive(completion: Subscribers.Completion<Failure>) { self.completion = completion }
    }
    public let recording: Recording
    public init(record: (inout Recording) -> Void) {
        var recording = Recording()
        record(&recording)
        self.recording = recording
    }
    public init(recording: Recording) { self.recording = recording }
    public init(output: [Output], completion: Subscribers.Completion<Failure>) {
        recording = Recording(output: output, completion: completion)
    }
    public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
        var iterator = recording.output.makeIterator()
        Supply.start("\(recording.output)", subscriber, then: recording.completion) { iterator.next() }
    }
}

// MARK: - Type erasure

public struct AnyPublisher<Output, Failure: Error>: Publisher, CustomStringConvertible {
    private class Box {
        func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {}
    }
    private final class Holder<P: Publisher>: Box where P.Output == Output, P.Failure == Failure {
        let base: P
        init(_ base: P) { self.base = base }
        override func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            base.receive(subscriber: subscriber)
        }
    }
    private let box: Box
    public var description: String { "AnyPublisher" }

    public init<P: Publisher>(_ publisher: P) where Output == P.Output, Failure == P.Failure {
        box = (publisher as? AnyPublisher)?.box ?? Holder(publisher)
    }
    public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
        box.receive(subscriber: subscriber)
    }
}

extension Publisher {
    public func eraseToAnyPublisher() -> AnyPublisher<Output, Failure> { AnyPublisher(self) }
}

public struct AnySubscriber<Input, Failure: Error>: Subscriber, CustomStringConvertible {
    public let combineIdentifier: CombineIdentifier
    public let description: String
    private let onSubscription: (any Subscription) -> Void
    private let onValue: (Input) -> Subscribers.Demand
    private let onCompletion: (Subscribers.Completion<Failure>) -> Void

    public init<S: Subscriber>(_ s: S) where Input == S.Input, Failure == S.Failure {
        if let erased = s as? AnySubscriber {
            self = erased
            return
        }
        combineIdentifier = s.combineIdentifier
        description = (s as? any CustomStringConvertible)?.description ?? "AnySubscriber"
        onSubscription = s.receive(subscription:)
        onValue = s.receive(_:)
        onCompletion = s.receive(completion:)
    }
    public init<S: Subject>(_ s: S) where Input == S.Output, Failure == S.Failure { self.init(SubjectInput(s)) }
    public init(receiveSubscription: ((any Subscription) -> Void)? = nil,
                receiveValue: ((Input) -> Subscribers.Demand)? = nil,
                receiveCompletion: ((Subscribers.Completion<Failure>) -> Void)? = nil) {
        combineIdentifier = CombineIdentifier()
        description = "Anonymous AnySubscriber"
        onSubscription = receiveSubscription ?? { _ in }
        onValue = receiveValue ?? { _ in .none }
        onCompletion = receiveCompletion ?? { _ in }
    }
    public func receive(subscription: any Subscription) { onSubscription(subscription) }
    public func receive(_ value: Input) -> Subscribers.Demand { onValue(value) }
    public func receive(completion: Subscribers.Completion<Failure>) { onCompletion(completion) }
}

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
