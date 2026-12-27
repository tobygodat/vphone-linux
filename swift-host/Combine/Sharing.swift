// Shared subscriptions, buffers, signals from another publisher, and async sequences.

public protocol ConnectablePublisher<Output, Failure>: Publisher {
    func connect() -> any Cancellable
}

extension Publishers {
    public final class Multicast<Upstream: Publisher, SubjectType: Subject>: ConnectablePublisher
        where Upstream.Failure == SubjectType.Failure, Upstream.Output == SubjectType.Output {
        public typealias Output = Upstream.Output
        public typealias Failure = Upstream.Failure
        public let upstream: Upstream
        public let createSubject: () -> SubjectType
        private let lock = Lock()
        private var made: SubjectType?

        public init(upstream: Upstream, createSubject: @escaping () -> SubjectType) {
            self.upstream = upstream
            self.createSubject = createSubject
        }
        private var subject: SubjectType {
            lock {
                let subject = made ?? createSubject()
                made = subject
                return subject
            }
        }
        public func receive<S: Subscriber>(subscriber: S) where SubjectType.Failure == S.Failure, SubjectType.Output == S.Input {
            subject.receive(subscriber: AnySubscriber<Output, Failure>(
                receiveSubscription: { subscriber.receive(subscription: Connected($0, "Multicast")) },
                receiveValue: subscriber.receive, receiveCompletion: subscriber.receive))
        }
        public func connect() -> any Cancellable { upstream.subscribe(subject) }
    }

    public struct MakeConnectable<Upstream: Publisher>: ConnectablePublisher where Upstream.Failure == Never {
        public typealias Output = Upstream.Output
        public typealias Failure = Never
        private let inner: Multicast<Upstream, PassthroughSubject<Output, Never>>
        public init(upstream: Upstream) { inner = upstream.multicast(subject: PassthroughSubject()) }
        public func receive<S: Subscriber>(subscriber: S) where S.Failure == Never, S.Input == Output {
            inner.receive(subscriber: subscriber)
        }
        public func connect() -> any Cancellable { inner.connect() }
    }

    /// Connects for the first subscriber and disconnects after the last one cancels.
    public final class Autoconnect<Upstream: ConnectablePublisher>: Publisher {
        public typealias Output = Upstream.Output
        public typealias Failure = Upstream.Failure
        public let upstream: Upstream
        private let lock = Lock()
        private var subscribers = 0
        private var connection: (any Cancellable)?
        public init(upstream: Upstream) { self.upstream = upstream }

        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            let first = lock { self.connection == nil }
            if !first { lock { subscribers += 1 } }
            upstream.subscribe(AnySubscriber<Output, Failure>(
                receiveSubscription: { [self] in subscriber.receive(subscription: Connected($0, "\($0)", leave)) },
                receiveValue: subscriber.receive, receiveCompletion: subscriber.receive))
            guard first else { return }
            let connection = upstream.connect()
            lock {
                self.connection = connection
                subscribers = 1
            }
        }
        private func leave() {
            let last: (any Cancellable)? = lock {
                guard connection != nil else { return nil }
                subscribers -= 1
                guard subscribers == 0 else { return nil }
                defer { connection = nil }
                return connection
            }
            last?.cancel()
        }
    }

    private struct Connected: Subscription, CustomStringConvertible {
        private let subscription: any Subscription
        private let leave: () -> Void
        let description: String
        init(_ subscription: any Subscription, _ description: String, _ leave: @escaping () -> Void = {}) {
            self.subscription = subscription
            self.description = description
            self.leave = leave
        }
        var combineIdentifier: CombineIdentifier { subscription.combineIdentifier }
        func request(_ demand: Subscribers.Demand) { subscription.request(demand) }
        func cancel() {
            leave()
            subscription.cancel()
        }
    }

    public final class Share<Upstream: Publisher>: Publisher, Equatable {
        public typealias Output = Upstream.Output
        public typealias Failure = Upstream.Failure
        public let upstream: Upstream
        private let inner: Autoconnect<Multicast<Upstream, PassthroughSubject<Output, Failure>>>
        public init(upstream: Upstream) {
            self.upstream = upstream
            inner = upstream.multicast(subject: PassthroughSubject()).autoconnect()
        }
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            inner.receive(subscriber: subscriber)
        }
        public static func == (a: Share, b: Share) -> Bool { a === b }
    }

    public enum PrefetchStrategy: Hashable, Sendable { case keepFull, byRequest }
    public enum BufferingStrategy<Failure: Error> {
        case dropNewest, dropOldest
        case customError(() -> Failure)
    }

    public struct Buffer<Upstream: Publisher>: Publisher {
        public typealias Output = Upstream.Output
        public typealias Failure = Upstream.Failure
        public let upstream: Upstream
        public let size: Int
        public let prefetch: PrefetchStrategy
        public let whenFull: BufferingStrategy<Failure>
        public init(upstream: Upstream, size: Int, prefetch: PrefetchStrategy, whenFull: BufferingStrategy<Failure>) {
            self.upstream = upstream
            self.size = size
            self.prefetch = prefetch
            self.whenFull = whenFull
        }
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            upstream.subscribe(Backlog("Buffer", subscriber, size, prefetch, whenFull))
        }
    }

    public struct PrefixUntilOutput<Upstream: Publisher, Other: Publisher>: Publisher {
        public typealias Output = Upstream.Output
        public typealias Failure = Upstream.Failure
        public let upstream: Upstream
        public let other: Other
        public init(upstream: Upstream, other: Other) {
            self.upstream = upstream
            self.other = other
        }
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            let gate = Gate("PrefixUntilOutput", subscriber, open: true)
            other.subscribe(gate.signal())
            upstream.subscribe(gate)
        }
    }

    public struct DropUntilOutput<Upstream: Publisher, Other: Publisher>: Publisher
        where Upstream.Failure == Other.Failure {
        public typealias Output = Upstream.Output
        public typealias Failure = Upstream.Failure
        public let upstream: Upstream
        public let other: Other
        public init(upstream: Upstream, other: Other) {
            self.upstream = upstream
            self.other = other
        }
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            let gate = Gate("DropUntilOutput", subscriber, open: false)
            subscriber.receive(subscription: gate)
            other.subscribe(gate.signal { (completion: Subscribers.Completion<Failure>) in completion })
            upstream.subscribe(gate)
        }
    }
}

/// Holds values for a subscriber that has not asked for them yet.
private final class Backlog<S: Subscriber>: Subscriber, Subscription, CustomStringConvertible, @unchecked Sendable {
    let description: String
    private let lock = Lock()
    private var link = Link.idle
    private var subscriber: S?
    private var demand = Subscribers.Demand.none
    private var values: [S.Input] = []
    private var completion: Subscribers.Completion<S.Failure>?
    private var draining = false
    private let size: Int
    private let prefetch: Publishers.PrefetchStrategy
    private let whenFull: Publishers.BufferingStrategy<S.Failure>

    init(_ name: String, _ subscriber: S, _ size: Int, _ prefetch: Publishers.PrefetchStrategy,
         _ whenFull: Publishers.BufferingStrategy<S.Failure>) {
        description = name
        self.subscriber = subscriber
        self.size = size
        self.prefetch = prefetch
        self.whenFull = whenFull
    }

    func receive(subscription: any Subscription) {
        guard link.accept(subscription, lock) else { return }
        subscription.request(prefetch == .keepFull ? .max(size) : .unlimited)
        subscriber?.receive(subscription: self)
    }

    func receive(_ input: S.Input) -> Subscribers.Demand {
        let direct: S? = lock {
            guard completion == nil, demand > 0, values.isEmpty, let subscriber else { return nil }
            demand -= 1
            return subscriber
        }
        if let direct {
            let more = direct.receive(input)
            lock { demand += more }
            return prefetch == .keepFull ? .max(1) : .none
        }
        if lock({ completion != nil }) { return .none }
        let failed: (any Subscription)? = lock {
            if values.count >= size {
                switch whenFull {
                case .dropNewest: return nil
                case .dropOldest: values.removeFirst()
                case .customError(let error):
                    completion = .failure(error())
                    return link.take()
                }
            }
            values.append(input)
            return nil
        }
        if let failed {
            failed.cancel()
            return .none
        }
        return drain()
    }

    func receive(completion: Subscribers.Completion<S.Failure>) {
        let ended: S? = lock {
            guard self.completion == nil else { return nil }
            self.completion = completion
            guard case .failure = completion else { return nil }
            defer { subscriber = nil }
            return subscriber
        }
        if let ended { ended.receive(completion: completion) } else { _ = drain() }
    }

    func request(_ demand: Subscribers.Demand) {
        guard demand > 0 else { return }
        lock { self.demand += demand }
        let more = drain()
        if more > 0 { lock { link.subscription }?.request(more) }
    }

    func cancel() {
        lock {
            subscriber = nil
            values = []
            return link.take()
        }?.cancel()
    }

    /// Delivers what it can and returns how many values to ask the upstream for.
    private func drain() -> Subscribers.Demand {
        guard lock({
            defer { draining = true }
            return !draining
        }) else { return .none }
        var sent = 0
        var held: S?
        while true {
            let next: (S, S.Input?)? = lock {
                draining = false
                held = self.subscriber ?? held
                guard let subscriber = held else { return nil }
                if demand > 0, !values.isEmpty {
                    draining = true
                    demand -= 1
                    return (subscriber, values.removeFirst())
                }
                guard let completion, self.subscriber != nil else { return nil }
                if case .finished = completion, !values.isEmpty || demand == .none { return nil }
                self.subscriber = nil
                return (subscriber, nil)
            }
            guard let (subscriber, value) = next else { break }
            if let value {
                let more = subscriber.receive(value)
                lock { demand += more }
                sent += 1
            } else if let completion = lock({ completion }) {
                subscriber.receive(completion: completion)
            }
        }
        return prefetch == .keepFull ? .max(sent) : .none
    }
}

/// Lets values through until, or only after, another publisher sends one.
private final class Gate<S: Subscriber>: Subscriber, Subscription, CustomStringConvertible, @unchecked Sendable {
    let description: String
    private let lock = Lock()
    private var link = Link.idle
    private var other = Link.idle
    private var subscriber: S?
    private var open: Bool
    private let closes: Bool
    private var signalled = false
    private var demand = Subscribers.Demand.none

    init(_ name: String, _ subscriber: S, open: Bool) {
        description = name
        self.subscriber = subscriber
        self.open = open
        closes = open
    }

    func receive(subscription: any Subscription) {
        guard link.accept(subscription, lock) else { return }
        guard closes else {
            let demand = lock { self.demand }
            if demand > 0 { subscription.request(demand) }
            return
        }
        subscriber?.receive(subscription: self)
        if lock({ signalled }) { finish(.finished) }
    }
    func receive(_ input: S.Input) -> Subscribers.Demand {
        guard let subscriber = lock({ open ? subscriber : nil }) else { return .none }
        return subscriber.receive(input)
    }
    func receive(completion: Subscribers.Completion<S.Failure>) {
        guard lock({ link.take() }) != nil else { return }
        if closes { return finish(completion) }
        lock {
            defer { subscriber = nil }
            return subscriber
        }?.receive(completion: completion)
    }

    private func finish(_ completion: Subscribers.Completion<S.Failure>) {
        let (subscriber, live) = close()
        for subscription in live { subscription.cancel() }
        subscriber?.receive(completion: completion)
    }
    func request(_ demand: Subscribers.Demand) {
        lock {
            if !link.isLive { self.demand += demand }
            return link.subscription
        }?.request(demand)
    }
    func cancel() { for subscription in close().1 { subscription.cancel() } }

    private func close() -> (S?, [any Subscription]) {
        lock {
            defer { subscriber = nil }
            return (subscriber, [link.take(), other.take()].compactMap(\.self))
        }
    }

    /// The subscriber for the other publisher. `end` turns its completion into this one's, if it should end early.
    func signal<Input, Failure: Error>(
        end: ((Subscribers.Completion<Failure>) -> Subscribers.Completion<S.Failure>)? = nil
    ) -> AnySubscriber<Input, Failure> {
        AnySubscriber(
            receiveSubscription: { [self] in
                if other.accept($0, lock) { $0.request(.max(1)) }
            },
            receiveValue: { [self] _ in
                let live = lock {
                    signalled = true
                    open = !closes
                    _ = other.take()
                    return link.isLive
                }
                if closes, live { finish(.finished) }
                return .none
            },
            receiveCompletion: { [self] completion in
                let ends = lock {
                    _ = other.take()
                    return !signalled
                }
                if ends, let end { finish(end(completion)) }
            })
    }
}

extension Publisher {
    public func multicast<S: Subject>(_ createSubject: @escaping () -> S) -> Publishers.Multicast<Self, S>
        where Failure == S.Failure, Output == S.Output {
        .init(upstream: self, createSubject: createSubject)
    }
    public func multicast<S: Subject>(subject: S) -> Publishers.Multicast<Self, S>
        where Failure == S.Failure, Output == S.Output {
        .init(upstream: self) { subject }
    }
    public func share() -> Publishers.Share<Self> { .init(upstream: self) }
    public func buffer(size: Int, prefetch: Publishers.PrefetchStrategy,
                       whenFull: Publishers.BufferingStrategy<Failure>) -> Publishers.Buffer<Self> {
        .init(upstream: self, size: size, prefetch: prefetch, whenFull: whenFull)
    }
    public func prefix<P: Publisher>(untilOutputFrom publisher: P) -> Publishers.PrefixUntilOutput<Self, P> {
        .init(upstream: self, other: publisher)
    }
    public func drop<P: Publisher>(untilOutputFrom publisher: P) -> Publishers.DropUntilOutput<Self, P>
        where Failure == P.Failure {
        .init(upstream: self, other: publisher)
    }
}

extension Publisher where Failure == Never {
    public func makeConnectable() -> Publishers.MakeConnectable<Self> { .init(upstream: self) }
}

extension ConnectablePublisher {
    public func autoconnect() -> Publishers.Autoconnect<Self> { .init(upstream: self) }
}

// MARK: - Async sequences

/// Asks for one value for each call of `next`.
private final class AsyncInput<Input, Failure: Error>: Subscriber, @unchecked Sendable {
    private struct Carried: @unchecked Sendable { let value: Input? }
    private let lock = Lock()
    private var link = Link.idle
    private var owed = 0
    private var waiting: [CheckedContinuation<Carried, any Error>] = []
    private var end: Subscribers.Completion<Failure>?

    func receive(subscription: any Subscription) {
        guard link.accept(subscription, lock) else { return }
        let owed = lock {
            defer { self.owed = 0 }
            return self.owed
        }
        if owed > 0 { subscription.request(.max(owed)) }
    }
    func receive(_ input: Input) -> Subscribers.Demand {
        lock { waiting.isEmpty ? nil : waiting.removeFirst() }?.resume(returning: Carried(value: input))
        return .none
    }
    func receive(completion: Subscribers.Completion<Failure>) { finish(completion) }

    private func finish(_ completion: Subscribers.Completion<Failure>) {
        let waiting = lock {
            _ = link.take()
            if self.waiting.isEmpty { end = completion } else { end = .finished }
            defer { self.waiting = [] }
            return self.waiting
        }
        for (index, continuation) in waiting.enumerated() {
            if index == 0, case .failure(let error) = completion {
                continuation.resume(throwing: error)
            } else {
                continuation.resume(returning: Carried(value: nil))
            }
        }
    }
    func cancel() {
        lock { link.subscription }?.cancel()
        finish(.finished)
    }

    func next() async throws -> Input? {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let (ended, subscription) = lock {
                    defer { if end != nil { end = .finished } }
                    if end == nil {
                        waiting.append(continuation)
                        if !link.isLive { owed += 1 }
                    }
                    return (end, link.subscription)
                }
                switch ended {
                case nil: subscription?.request(.max(1))
                case .finished: continuation.resume(returning: Carried(value: nil))
                case .failure(let error): continuation.resume(throwing: error)
                }
            }.value
        } onCancel: {
            cancel()
        }
    }
}

public struct AsyncPublisher<P: Publisher>: AsyncSequence where P.Failure == Never {
    public typealias Element = P.Output
    public struct Iterator: AsyncIteratorProtocol {
        fileprivate let input: AsyncInput<P.Output, Never>
        fileprivate let token: AnyCancellable
        public mutating func next() async -> P.Output? { try? await input.next() }
    }
    private let publisher: P
    public init(_ publisher: P) { self.publisher = publisher }
    public func makeAsyncIterator() -> Iterator {
        let input = AsyncInput<P.Output, Never>()
        publisher.subscribe(input)
        return Iterator(input: input, token: AnyCancellable(input.cancel))
    }
}

public struct AsyncThrowingPublisher<P: Publisher>: AsyncSequence {
    public typealias Element = P.Output
    public struct Iterator: AsyncIteratorProtocol {
        fileprivate let input: AsyncInput<P.Output, P.Failure>
        fileprivate let token: AnyCancellable
        public mutating func next() async throws -> P.Output? { try await input.next() }
    }
    private let publisher: P
    public init(_ publisher: P) { self.publisher = publisher }
    public func makeAsyncIterator() -> Iterator {
        let input = AsyncInput<P.Output, P.Failure>()
        publisher.subscribe(input)
        return Iterator(input: input, token: AnyCancellable(input.cancel))
    }
}

extension Publisher {
    public var values: AsyncThrowingPublisher<Self> { AsyncThrowingPublisher(self) }
}
extension Publisher where Failure == Never {
    public var values: AsyncPublisher<Self> { AsyncPublisher(self) }
}

extension Future {
    /// Waits for the result.
    public var value: Output {
        get async throws {
            for try await value in values { return value }
            throw CancellationError()
        }
    }
}
extension Future where Failure == Never {
    public var value: Output {
        get async {
            let input = AsyncInput<Output, Never>()
            subscribe(input)
            guard let value = try? await input.next() else { fatalError("Future ended without a value") }
            return value
        }
    }
}
