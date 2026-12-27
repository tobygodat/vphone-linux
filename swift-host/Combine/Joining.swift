// Operators over several publishers: running them together, one after another, or shared.

/// Subscribes to publishers one after another for one subscriber, carrying its unmet demand along.
final class Relay<S: Subscriber>: Subscription, CustomStringConvertible, @unchecked Sendable {
    let description: String
    private let lock = Lock()
    private let delivery = Lock()
    private var subscriber: S?
    private var current: (any Subscription)?
    private var extra: (any Subscription)?
    private var demand = Subscribers.Demand.none
    private var turn = 0
    private var begun = false

    init(_ name: String, _ subscriber: S) {
        description = name
        self.subscriber = subscriber
    }

    /// Gives the subscriber its subscription now, not with the first publisher's.
    func begin() {
        lock { begun = true }
        subscriber?.receive(subscription: self)
    }

    /// Cancels `extra` along with the current publisher. Returns false if that has already happened.
    func hold(_ extra: any Subscription) -> Bool {
        lock {
            guard subscriber != nil else { return false }
            self.extra = extra
            return true
        }
    }

    /// Drops the current publisher and subscribes to another. `end` hears how that one completed.
    func follow<P: Publisher>(_ publisher: P, end: @escaping (Subscribers.Completion<P.Failure>) -> Void)
        where P.Output == S.Input {
        let (turn, old) = lock {
            self.turn += 1
            defer { current = nil }
            return (self.turn, current)
        }
        old?.cancel()
        publisher.subscribe(Side(self, turn, end))
    }

    func finish(_ completion: Subscribers.Completion<S.Failure>) {
        guard let subscriber = close().0 else { return }
        delivery { subscriber.receive(completion: completion) }
    }

    func request(_ demand: Subscribers.Demand) {
        guard demand > 0 else { return }
        lock {
            self.demand += demand
            return current
        }?.request(demand)
    }

    func cancel() {
        let (_, current, extra) = close()
        current?.cancel()
        extra?.cancel()
    }

    private func close() -> (S?, (any Subscription)?, (any Subscription)?) {
        lock {
            defer {
                turn += 1
                subscriber = nil
                current = nil
                extra = nil
            }
            return (subscriber, current, extra)
        }
    }

    private final class Side<Failure: Error>: Subscriber, @unchecked Sendable {
        private let relay: Relay
        private let turn: Int
        private let end: (Subscribers.Completion<Failure>) -> Void
        init(_ relay: Relay, _ turn: Int, _ end: @escaping (Subscribers.Completion<Failure>) -> Void) {
            self.relay = relay
            self.turn = turn
            self.end = end
        }

        func receive(subscription: any Subscription) {
            let state: (first: S?, demand: Subscribers.Demand)? = relay.lock {
                guard relay.turn == turn, relay.current == nil, let subscriber = relay.subscriber else { return nil }
                relay.current = subscription
                defer { relay.begun = true }
                return (relay.begun ? nil : subscriber, relay.demand)
            }
            guard let state else { return subscription.cancel() }
            state.first?.receive(subscription: relay)
            if state.demand > 0 { subscription.request(state.demand) }
        }

        func receive(_ input: S.Input) -> Subscribers.Demand {
            let subscriber: S? = relay.lock {
                guard relay.turn == turn else { return nil }
                relay.demand -= 1
                return relay.subscriber
            }
            guard let subscriber else { return .none }
            let more = relay.delivery { subscriber.receive(input) }
            if more > 0 { relay.lock { relay.demand += more } }
            return more
        }

        func receive(completion: Subscribers.Completion<Failure>) {
            let live = relay.lock {
                guard relay.turn == turn else { return false }
                relay.current = nil
                return true
            }
            if live { end(completion) }
        }
    }
}

extension Publishers {
    public struct Catch<Upstream: Publisher, NewPublisher: Publisher>: Publisher
        where Upstream.Output == NewPublisher.Output {
        public typealias Output = Upstream.Output
        public typealias Failure = NewPublisher.Failure
        public let upstream: Upstream
        public let handler: (Upstream.Failure) -> NewPublisher
        public init(upstream: Upstream, handler: @escaping (Upstream.Failure) -> NewPublisher) {
            self.upstream = upstream
            self.handler = handler
        }
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            let relay = Relay("Catch", subscriber)
            let handler = handler
            relay.follow(upstream) {
                switch $0 {
                case .finished: relay.finish(.finished)
                case .failure(let error): relay.follow(handler(error), end: relay.finish)
                }
            }
        }
    }

    public struct TryCatch<Upstream: Publisher, NewPublisher: Publisher>: Publisher
        where Upstream.Output == NewPublisher.Output {
        public typealias Output = Upstream.Output
        public typealias Failure = any Error
        public let upstream: Upstream
        public let handler: (Upstream.Failure) throws -> NewPublisher
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            let relay = Relay("TryCatch", subscriber)
            let handler = handler
            relay.follow(upstream) {
                switch $0 {
                case .finished: relay.finish(.finished)
                case .failure(let error):
                    do {
                        relay.follow(try handler(error)) { relay.finish(widen($0)) }
                    } catch {
                        relay.finish(.failure(error))
                    }
                }
            }
        }
    }

    public struct ReplaceError<Upstream: Publisher>: Publisher {
        public typealias Output = Upstream.Output
        public typealias Failure = Never
        public let output: Output
        public let upstream: Upstream
        public init(upstream: Upstream, output: Output) {
            self.upstream = upstream
            self.output = output
        }
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, S.Failure == Never {
            let relay = Relay("ReplaceError", subscriber)
            let output = output
            relay.follow(upstream) {
                switch $0 {
                case .finished: relay.finish(.finished)
                case .failure: relay.follow(Just(output), end: relay.finish)
                }
            }
        }
    }

    public struct ReplaceEmpty<Upstream: Publisher>: Publisher {
        public typealias Output = Upstream.Output
        public typealias Failure = Upstream.Failure
        public let output: Output
        public let upstream: Upstream
        public init(upstream: Upstream, output: Output) {
            self.upstream = upstream
            self.output = output
        }
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            upstream.subscribe(Substitute(subscriber, output))
        }
    }

    /// Passes values through and also asks for them all, so that it learns whether there are any.
    private final class Substitute<S: Subscriber>: Subscriber, Subscription, CustomStringConvertible, @unchecked Sendable {
        let description = "ReplaceEmpty"
        private let lock = Lock()
        private var link = Link.idle
        private var subscriber: S?
        private var output: S.Input?
        private var (wanted, empty) = (false, false)
        init(_ subscriber: S, _ output: S.Input) {
            self.subscriber = subscriber
            self.output = output
        }
        func receive(subscription: any Subscription) {
            guard link.accept(subscription, lock) else { return }
            subscriber?.receive(subscription: self)
            subscription.request(.unlimited)
        }
        func receive(_ input: S.Input) -> Subscribers.Demand {
            lock {
                output = nil
                return subscriber
            }?.receive(input) ?? .none
        }
        func receive(completion: Subscribers.Completion<S.Failure>) {
            let ended = lock {
                guard link.take() != nil else { return false }
                if case .finished = completion, output != nil { empty = true }
                return !empty
            }
            if ended { close()?.receive(completion: completion) } else { fill() }
        }
        func request(_ demand: Subscribers.Demand) {
            guard demand > 0 else { return }
            lock {
                wanted = true
                return link.subscription
            }?.request(demand)
            fill()
        }
        func cancel() {
            _ = close()
            lock { link.take() }?.cancel()
        }
        private func fill() {
            guard let output = lock({ wanted && empty ? output : nil }), let subscriber = close() else { return }
            _ = subscriber.receive(output)
            subscriber.receive(completion: .finished)
        }
        private func close() -> S? {
            lock {
                defer { subscriber = nil }
                return subscriber
            }
        }
    }

    public struct Retry<Upstream: Publisher>: Publisher {
        public typealias Output = Upstream.Output
        public typealias Failure = Upstream.Failure
        public let upstream: Upstream
        public let retries: Int?
        public init(upstream: Upstream, retries: Int?) {
            self.upstream = upstream
            self.retries = retries
        }
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            let relay = Relay("Retry", subscriber)
            let upstream = upstream
            let lock = Lock()
            var left = retries
            var (busy, again) = (false, false)
            /// Loops when a failure arrives during the subscribe, so many quick failures do not use up the stack.
            func attempt() {
                let starts = lock {
                    defer { (busy, again) = (true, busy) }
                    return !busy
                }
                while starts {
                    lock { again = false }
                    relay.follow(upstream) {
                        guard case .failure = $0, left != 0 else { return relay.finish($0) }
                        left = left.map { $0 - 1 }
                        attempt()
                    }
                    if lock({
                        busy = again
                        return !again
                    }) { return }
                }
            }
            attempt()
        }
    }

    public struct Concatenate<Prefix: Publisher, Suffix: Publisher>: Publisher
        where Prefix.Failure == Suffix.Failure, Prefix.Output == Suffix.Output {
        public typealias Output = Suffix.Output
        public typealias Failure = Suffix.Failure
        public let prefix: Prefix
        public let suffix: Suffix
        public init(prefix: Prefix, suffix: Suffix) {
            self.prefix = prefix
            self.suffix = suffix
        }
        public func receive<S: Subscriber>(subscriber: S) where Failure == S.Failure, Output == S.Input {
            let relay = Relay("Concatenate", subscriber)
            let suffix = suffix
            relay.follow(prefix) {
                if case .failure = $0 { relay.finish($0) } else { relay.follow(suffix, end: relay.finish) }
            }
        }
    }

    public struct SwitchToLatest<P: Publisher, Upstream: Publisher>: Publisher
        where P == Upstream.Output, P.Failure == Upstream.Failure {
        public typealias Output = P.Output
        public typealias Failure = P.Failure
        public let upstream: Upstream
        public init(upstream: Upstream) { self.upstream = upstream }
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            let relay = Relay("SwitchToLatest", subscriber)
            relay.begin()
            upstream.subscribe(Switcher<P, S>(relay))
        }
    }

    private final class Switcher<P: Publisher, S: Subscriber>: Subscriber, @unchecked Sendable
        where P.Output == S.Input, P.Failure == S.Failure {
        private let relay: Relay<S>
        private let lock = Lock()
        private var link = Link.idle
        private var turn = 0
        private var active = false
        init(_ relay: Relay<S>) { self.relay = relay }

        func receive(subscription: any Subscription) {
            guard link.accept(subscription, lock) else { return }
            if relay.hold(subscription) { subscription.request(.unlimited) } else { subscription.cancel() }
        }
        func receive(_ input: P) -> Subscribers.Demand {
            let turn = lock {
                self.turn += 1
                active = true
                return self.turn
            }
            relay.follow(input) { [self] completion in
                let over = lock {
                    if turn == self.turn { active = false }
                    return !link.isLive && !active
                }
                if case .failure = completion {
                    lock { link.take() }?.cancel()
                    relay.finish(completion)
                } else if over {
                    relay.finish(.finished)
                }
            }
            return .none
        }
        func receive(completion: Subscribers.Completion<P.Failure>) {
            let waiting = lock {
                _ = link.take()
                return active
            }
            if case .failure = completion {
                relay.cancel(completing: completion)
            } else if !waiting {
                relay.finish(completion)
            }
        }
    }
}

extension Relay {
    /// Ends the current publisher because another one failed.
    fileprivate func cancel(completing completion: Subscribers.Completion<S.Failure>) {
        lock { current }?.cancel()
        finish(completion)
    }
}

extension Publisher {
    public func `catch`<P: Publisher>(_ handler: @escaping (Failure) -> P) -> Publishers.Catch<Self, P>
        where Output == P.Output {
        .init(upstream: self, handler: handler)
    }
    public func tryCatch<P: Publisher>(_ handler: @escaping (Failure) throws -> P) -> Publishers.TryCatch<Self, P>
        where Output == P.Output {
        .init(upstream: self, handler: handler)
    }
    public func replaceError(with output: Output) -> Publishers.ReplaceError<Self> {
        .init(upstream: self, output: output)
    }
    public func replaceEmpty(with output: Output) -> Publishers.ReplaceEmpty<Self> {
        .init(upstream: self, output: output)
    }
    public func retry(_ retries: Int) -> Publishers.Retry<Self> { .init(upstream: self, retries: retries) }
    public func append(_ elements: Output...) -> Publishers.Concatenate<Self, Publishers.Sequence<[Output], Failure>> {
        append(elements)
    }
    public func append<S: Swift.Sequence>(_ elements: S) -> Publishers.Concatenate<Self, Publishers.Sequence<S, Failure>>
        where Output == S.Element {
        append(.init(sequence: elements))
    }
    public func append<P: Publisher>(_ publisher: P) -> Publishers.Concatenate<Self, P>
        where Failure == P.Failure, Output == P.Output {
        .init(prefix: self, suffix: publisher)
    }
    public func prepend(_ elements: Output...) -> Publishers.Concatenate<Publishers.Sequence<[Output], Failure>, Self> {
        prepend(elements)
    }
    public func prepend<S: Swift.Sequence>(_ elements: S) -> Publishers.Concatenate<Publishers.Sequence<S, Failure>, Self>
        where Output == S.Element {
        prepend(.init(sequence: elements))
    }
    public func prepend<P: Publisher>(_ publisher: P) -> Publishers.Concatenate<P, Self>
        where Failure == P.Failure, Output == P.Output {
        .init(prefix: publisher, suffix: self)
    }
}

extension Publisher where Output: Publisher, Output.Failure == Failure {
    public func switchToLatest() -> Publishers.SwitchToLatest<Output, Self> { .init(upstream: self) }
}

extension Publisher where Failure == Never, Output: Publisher {
    public func switchToLatest() -> Publishers.SwitchToLatest<Output, Publishers.SetFailureType<Self, Output.Failure>> {
        .init(upstream: setFailureType(to: Output.Failure.self))
    }
}

extension Publisher where Failure == Never, Output: Publisher, Output.Failure == Never {
    public func switchToLatest() -> Publishers.SwitchToLatest<Output, Self> { .init(upstream: self) }
}

// MARK: - Several publishers at once

/// Runs the publishers it is given side by side. With limited demand each one gets ahead by one value.
final class Crowd<S: Subscriber, Input>: Subscriber, Subscription, CustomStringConvertible, @unchecked Sendable {
    typealias Failure = S.Failure
    let description: String
    private let lock = Lock()
    private let delivery = Lock()
    private var link = Link.idle
    private var subscriber: S?
    private var demand = Subscribers.Demand.none
    private var members: [Int: (any Subscription)?] = [:]
    private var next = 0
    private var held: [(Int, S.Input)] = []
    private var draining = false
    private let limit: Subscribers.Demand
    private let together: Bool
    private let start: (Crowd, Int, Input) -> Void

    /// `together` means one failure cancels every publisher, even the one that failed.
    init<P: Publisher>(_ name: String, _ subscriber: S, _ limit: Subscribers.Demand, together: Bool = false,
                       _ publisher: @escaping (Input) -> P) where P.Output == S.Input, P.Failure == S.Failure {
        description = name
        self.subscriber = subscriber
        self.limit = limit
        self.together = together
        start = { crowd, id, input in publisher(input).subscribe(Member(crowd, id)) }
    }

    func follow<Upstream: Publisher>(_ upstream: Upstream) where Upstream.Output == Input, Upstream.Failure == Failure {
        subscriber?.receive(subscription: self)
        upstream.subscribe(self)
    }

    func receive(subscription: any Subscription) {
        if link.accept(subscription, lock) { subscription.request(limit) }
    }

    func receive(_ input: Input) -> Subscribers.Demand {
        let id: Int? = lock {
            guard subscriber != nil else { return nil }
            next += 1
            members[next] = .some(nil)
            return next
        }
        if let id { start(self, id, input) }
        return .none
    }

    func receive(completion: Subscribers.Completion<Failure>) {
        lock { _ = link.take() }
        if case .failure = completion { return fail(completion) }
        finishIfDone()
    }

    func request(_ demand: Subscribers.Demand) {
        guard demand > 0 else { return }
        let unlimited: [any Subscription] = lock {
            defer { self.demand += demand }
            return demand == .unlimited && self.demand != .unlimited ? inOrder : []
        }
        drain()
        for member in unlimited { member.request(.unlimited) }
    }

    func cancel() {
        for subscription in close().1 { subscription.cancel() }
    }

    private func close() -> (S?, [any Subscription]) {
        lock {
            defer {
                subscriber = nil
                members = [:]
                held = []
            }
            return (subscriber, inOrder + [link.take()].compactMap(\.self))
        }
    }

    private var inOrder: [any Subscription] { members.sorted { $0.key < $1.key }.compactMap(\.value) }

    /// Cancels the publishers side by side. The one that supplied them keeps running, as on Apple.
    private func fail(_ completion: Subscribers.Completion<Failure>) {
        let (subscriber, subscriptions): (S?, [any Subscription]) = lock {
            defer {
                self.subscriber = nil
                members = [:]
                held = []
            }
            return (self.subscriber, inOrder)
        }
        for subscription in subscriptions { subscription.cancel() }
        delivery { subscriber?.receive(completion: completion) }
    }

    private func finishIfDone() {
        let done = lock { link.isOver && members.isEmpty && held.isEmpty && !draining }
        guard done, let subscriber = close().0 else { return }
        delivery { subscriber.receive(completion: .finished) }
    }

    private func drain() {
        guard lock({
            defer { draining = true }
            return !draining
        }) else { return }
        while true {
            let ready: (S, S.Input, (any Subscription)?)? = lock {
                guard let subscriber, demand > 0, !held.isEmpty else {
                    draining = false
                    return nil
                }
                demand -= 1
                let (id, value) = held.removeFirst()
                return (subscriber, value, members[id] ?? nil)
            }
            guard let (subscriber, value, member) = ready else { break }
            let more = delivery { subscriber.receive(value) }
            lock { demand += more }
            member?.request(.max(1))
        }
        finishIfDone()
    }

    private final class Member: Subscriber, @unchecked Sendable {
        typealias Input = S.Input
        typealias Failure = S.Failure
        private let crowd: Crowd
        private let id: Int
        init(_ crowd: Crowd, _ id: Int) {
            self.crowd = crowd
            self.id = id
        }
        func receive(subscription: any Subscription) {
            let demand: Subscribers.Demand? = crowd.lock {
                guard case .some(.none) = crowd.members[id] else { return nil }
                crowd.members[id] = .some(subscription)
                return crowd.demand == .unlimited ? .unlimited : .max(1)
            }
            if let demand { subscription.request(demand) } else { subscription.cancel() }
        }
        func receive(_ input: S.Input) -> Subscribers.Demand {
            let subscriber: S? = crowd.lock {
                guard crowd.members[id] != nil, let subscriber = crowd.subscriber else { return nil }
                guard crowd.demand > 0, crowd.held.isEmpty else {
                    crowd.held.append((id, input))
                    return nil
                }
                crowd.demand -= 1
                return subscriber
            }
            guard let subscriber else { return .none }
            let more = crowd.delivery { subscriber.receive(input) }
            return crowd.lock {
                crowd.demand += more
                return crowd.demand == .unlimited ? .none : .max(1)
            }
        }
        func receive(completion: Subscribers.Completion<S.Failure>) {
            var failed = false
            if case .failure = completion { failed = true }
            let known = crowd.lock {
                failed && crowd.together ? crowd.members[id] != nil : crowd.members.removeValue(forKey: id) != nil
            }
            guard known else { return }
            if failed { return crowd.fail(completion) }
            crowd.finishIfDone()
            if crowd.limit != .unlimited { crowd.lock { crowd.link.subscription }?.request(.max(1)) }
        }
    }
}

extension Publishers {
    public struct FlatMap<NewPublisher: Publisher, Upstream: Publisher>: Publisher
        where NewPublisher.Failure == Upstream.Failure {
        public typealias Output = NewPublisher.Output
        public typealias Failure = Upstream.Failure
        public let upstream: Upstream
        public let maxPublishers: Subscribers.Demand
        public let transform: (Upstream.Output) -> NewPublisher
        public init(upstream: Upstream, maxPublishers: Subscribers.Demand,
                    transform: @escaping (Upstream.Output) -> NewPublisher) {
            self.upstream = upstream
            self.maxPublishers = maxPublishers
            self.transform = transform
        }
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            Crowd("FlatMap", subscriber, maxPublishers, transform).follow(upstream)
        }
    }

    public struct MergeMany<Upstream: Publisher>: Publisher {
        public typealias Output = Upstream.Output
        public typealias Failure = Upstream.Failure
        public let publishers: [Upstream]
        public init(_ upstream: Upstream...) { publishers = upstream }
        public init<S: Swift.Sequence>(_ upstream: S) where Upstream == S.Element { publishers = Array(upstream) }
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            Crowd("Merge", subscriber, .unlimited, together: true) { (publisher: Upstream) in publisher }
                .follow(Sequence<[Upstream], Failure>(sequence: publishers))
        }
        public func merge(with other: Upstream) -> MergeMany { MergeMany(publishers + [other]) }
    }

    public struct Merge<A: Publisher, B: Publisher>: Publisher where A.Failure == B.Failure, A.Output == B.Output {
        public typealias Output = A.Output
        public typealias Failure = A.Failure
        public let a: A
        public let b: B
        public init(_ a: A, _ b: B) { (self.a, self.b) = (a, b) }
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            MergeMany(AnyPublisher(a), AnyPublisher(b)).receive(subscriber: subscriber)
        }
    }

    public struct Merge3<A: Publisher, B: Publisher, C: Publisher>: Publisher
        where A.Failure == B.Failure, A.Output == B.Output, B.Failure == C.Failure, B.Output == C.Output {
        public typealias Output = A.Output
        public typealias Failure = A.Failure
        public let (a, b, c): (A, B, C)
        public init(_ a: A, _ b: B, _ c: C) { (self.a, self.b, self.c) = (a, b, c) }
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            MergeMany(AnyPublisher(a), AnyPublisher(b), AnyPublisher(c)).receive(subscriber: subscriber)
        }
    }

    public struct Merge4<A: Publisher, B: Publisher, C: Publisher, D: Publisher>: Publisher
        where A.Failure == B.Failure, A.Output == B.Output, B.Failure == C.Failure, B.Output == C.Output, C.Failure == D.Failure, C.Output == D.Output {
        public typealias Output = A.Output
        public typealias Failure = A.Failure
        public let (a, b, c, d): (A, B, C, D)
        public init(_ a: A, _ b: B, _ c: C, _ d: D) { (self.a, self.b, self.c, self.d) = (a, b, c, d) }
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            MergeMany(AnyPublisher(a), AnyPublisher(b), AnyPublisher(c), AnyPublisher(d)).receive(subscriber: subscriber)
        }
    }

    public struct Merge5<A: Publisher, B: Publisher, C: Publisher, D: Publisher, E: Publisher>: Publisher
        where A.Failure == B.Failure, A.Output == B.Output, B.Failure == C.Failure, B.Output == C.Output, C.Failure == D.Failure, C.Output == D.Output, D.Failure == E.Failure, D.Output == E.Output {
        public typealias Output = A.Output
        public typealias Failure = A.Failure
        public let (a, b, c, d, e): (A, B, C, D, E)
        public init(_ a: A, _ b: B, _ c: C, _ d: D, _ e: E) { (self.a, self.b, self.c, self.d, self.e) = (a, b, c, d, e) }
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            MergeMany(AnyPublisher(a), AnyPublisher(b), AnyPublisher(c), AnyPublisher(d), AnyPublisher(e)).receive(subscriber: subscriber)
        }
    }

    public struct Merge6<A: Publisher, B: Publisher, C: Publisher, D: Publisher, E: Publisher, F: Publisher>: Publisher
        where A.Failure == B.Failure, A.Output == B.Output, B.Failure == C.Failure, B.Output == C.Output, C.Failure == D.Failure, C.Output == D.Output, D.Failure == E.Failure, D.Output == E.Output, E.Failure == F.Failure, E.Output == F.Output {
        public typealias Output = A.Output
        public typealias Failure = A.Failure
        public let (a, b, c, d, e, f): (A, B, C, D, E, F)
        public init(_ a: A, _ b: B, _ c: C, _ d: D, _ e: E, _ f: F) { (self.a, self.b, self.c, self.d, self.e, self.f) = (a, b, c, d, e, f) }
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            MergeMany(AnyPublisher(a), AnyPublisher(b), AnyPublisher(c), AnyPublisher(d), AnyPublisher(e), AnyPublisher(f)).receive(subscriber: subscriber)
        }
    }

    public struct Merge7<A: Publisher, B: Publisher, C: Publisher, D: Publisher, E: Publisher, F: Publisher, G: Publisher>: Publisher
        where A.Failure == B.Failure, A.Output == B.Output, B.Failure == C.Failure, B.Output == C.Output, C.Failure == D.Failure, C.Output == D.Output, D.Failure == E.Failure, D.Output == E.Output, E.Failure == F.Failure, E.Output == F.Output, F.Failure == G.Failure, F.Output == G.Output {
        public typealias Output = A.Output
        public typealias Failure = A.Failure
        public let (a, b, c, d, e, f, g): (A, B, C, D, E, F, G)
        public init(_ a: A, _ b: B, _ c: C, _ d: D, _ e: E, _ f: F, _ g: G) { (self.a, self.b, self.c, self.d, self.e, self.f, self.g) = (a, b, c, d, e, f, g) }
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            MergeMany(AnyPublisher(a), AnyPublisher(b), AnyPublisher(c), AnyPublisher(d), AnyPublisher(e), AnyPublisher(f), AnyPublisher(g)).receive(subscriber: subscriber)
        }
    }

    public struct Merge8<A: Publisher, B: Publisher, C: Publisher, D: Publisher, E: Publisher, F: Publisher, G: Publisher, H: Publisher>: Publisher
        where A.Failure == B.Failure, A.Output == B.Output, B.Failure == C.Failure, B.Output == C.Output, C.Failure == D.Failure, C.Output == D.Output, D.Failure == E.Failure, D.Output == E.Output, E.Failure == F.Failure, E.Output == F.Output, F.Failure == G.Failure, F.Output == G.Output, G.Failure == H.Failure, G.Output == H.Output {
        public typealias Output = A.Output
        public typealias Failure = A.Failure
        public let (a, b, c, d, e, f, g, h): (A, B, C, D, E, F, G, H)
        public init(_ a: A, _ b: B, _ c: C, _ d: D, _ e: E, _ f: F, _ g: G, _ h: H) { (self.a, self.b, self.c, self.d, self.e, self.f, self.g, self.h) = (a, b, c, d, e, f, g, h) }
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            MergeMany(AnyPublisher(a), AnyPublisher(b), AnyPublisher(c), AnyPublisher(d), AnyPublisher(e), AnyPublisher(f), AnyPublisher(g), AnyPublisher(h)).receive(subscriber: subscriber)
        }
    }
}

extension Publisher {
    public func flatMap<P: Publisher>(
        maxPublishers: Subscribers.Demand = .unlimited, _ transform: @escaping (Output) -> P
    ) -> Publishers.FlatMap<P, Self> where Failure == P.Failure {
        .init(upstream: self, maxPublishers: maxPublishers, transform: transform)
    }
    public func merge<B: Publisher>(with other: B) -> Publishers.Merge<Self, B>
        where Failure == B.Failure, Output == B.Output {
        .init(self, other)
    }
    public func merge<B: Publisher, C: Publisher>(
        with b: B, _ c: C
    ) -> Publishers.Merge3<Self, B, C>
        where Failure == B.Failure, Output == B.Output, B.Failure == C.Failure, B.Output == C.Output {
        .init(self, b, c)
    }
    public func merge<B: Publisher, C: Publisher, D: Publisher>(
        with b: B, _ c: C, _ d: D
    ) -> Publishers.Merge4<Self, B, C, D>
        where Failure == B.Failure, Output == B.Output, B.Failure == C.Failure, B.Output == C.Output, C.Failure == D.Failure, C.Output == D.Output {
        .init(self, b, c, d)
    }
    public func merge<B: Publisher, C: Publisher, D: Publisher, E: Publisher>(
        with b: B, _ c: C, _ d: D, _ e: E
    ) -> Publishers.Merge5<Self, B, C, D, E>
        where Failure == B.Failure, Output == B.Output, B.Failure == C.Failure, B.Output == C.Output, C.Failure == D.Failure, C.Output == D.Output, D.Failure == E.Failure, D.Output == E.Output {
        .init(self, b, c, d, e)
    }
    public func merge<B: Publisher, C: Publisher, D: Publisher, E: Publisher, F: Publisher>(
        with b: B, _ c: C, _ d: D, _ e: E, _ f: F
    ) -> Publishers.Merge6<Self, B, C, D, E, F>
        where Failure == B.Failure, Output == B.Output, B.Failure == C.Failure, B.Output == C.Output, C.Failure == D.Failure, C.Output == D.Output, D.Failure == E.Failure, D.Output == E.Output, E.Failure == F.Failure, E.Output == F.Output {
        .init(self, b, c, d, e, f)
    }
    public func merge<B: Publisher, C: Publisher, D: Publisher, E: Publisher, F: Publisher, G: Publisher>(
        with b: B, _ c: C, _ d: D, _ e: E, _ f: F, _ g: G
    ) -> Publishers.Merge7<Self, B, C, D, E, F, G>
        where Failure == B.Failure, Output == B.Output, B.Failure == C.Failure, B.Output == C.Output, C.Failure == D.Failure, C.Output == D.Output, D.Failure == E.Failure, D.Output == E.Output, E.Failure == F.Failure, E.Output == F.Output, F.Failure == G.Failure, F.Output == G.Output {
        .init(self, b, c, d, e, f, g)
    }
    public func merge<B: Publisher, C: Publisher, D: Publisher, E: Publisher, F: Publisher, G: Publisher, H: Publisher>(
        with b: B, _ c: C, _ d: D, _ e: E, _ f: F, _ g: G, _ h: H
    ) -> Publishers.Merge8<Self, B, C, D, E, F, G, H>
        where Failure == B.Failure, Output == B.Output, B.Failure == C.Failure, B.Output == C.Output, C.Failure == D.Failure, C.Output == D.Output, D.Failure == E.Failure, D.Output == E.Output, E.Failure == F.Failure, E.Output == F.Output, F.Failure == G.Failure, F.Output == G.Output, G.Failure == H.Failure, G.Output == H.Output {
        .init(self, b, c, d, e, f, g, h)
    }
    public func merge(with other: Self) -> Publishers.MergeMany<Self> { .init(self, other) }
}

extension Publisher where Failure == Never {
    public func flatMap<P: Publisher>(
        maxPublishers: Subscribers.Demand = .unlimited, _ transform: @escaping (Output) -> P
    ) -> Publishers.FlatMap<P, Publishers.SetFailureType<Self, P.Failure>> {
        .init(upstream: setFailureType(to: P.Failure.self), maxPublishers: maxPublishers, transform: transform)
    }
    public func flatMap<P: Publisher>(
        maxPublishers: Subscribers.Demand = .unlimited, _ transform: @escaping (Output) -> P
    ) -> Publishers.FlatMap<P, Self> where P.Failure == Never {
        .init(upstream: self, maxPublishers: maxPublishers, transform: transform)
    }
}

extension Publisher {
    public func flatMap<P: Publisher>(
        maxPublishers: Subscribers.Demand = .unlimited, _ transform: @escaping (Output) -> P
    ) -> Publishers.FlatMap<Publishers.SetFailureType<P, Failure>, Self> where P.Failure == Never {
        .init(upstream: self, maxPublishers: maxPublishers) { transform($0).setFailureType(to: Failure.self) }
    }
}

// MARK: - Values from every publisher

/// One upstream of a `Join`, and the values it has waiting.
class JoinInput: @unchecked Sendable {
    fileprivate var link = Link.idle
    fileprivate var hasValue: Bool { false }
    fileprivate func advance() {}
}

final class JoinSlot<Value>: JoinInput, @unchecked Sendable {
    fileprivate var values: [Value] = []
    override var hasValue: Bool { !values.isEmpty }
    override func advance() { values.removeFirst() }
    var value: Value { values[0] }
}

/// Combines the values of its slots into one, either in pairs (`zip`) or whenever one changes.
final class Join<S: Subscriber>: Subscription, CustomStringConvertible, @unchecked Sendable {
    let description: String
    private let lock = Lock()
    private let delivery = Lock()
    private let pairs: Bool
    private let slots: [JoinInput]
    private let make: () -> S.Input
    private var subscriber: S?
    private var demand = Subscribers.Demand.none
    private var ready = 0

    init(_ name: String, _ subscriber: S, pairs: Bool, _ slots: [JoinInput], _ make: @escaping () -> S.Input) {
        description = name
        self.subscriber = subscriber
        self.pairs = pairs
        self.slots = slots
        self.make = make
    }

    func subscribe<P: Publisher>(_ slot: JoinSlot<P.Output>, to publisher: P) where P.Failure == S.Failure {
        publisher.subscribe(Side(self, slot))
    }

    func request(_ demand: Subscribers.Demand) {
        guard demand > 0 else { return }
        let live = lock {
            self.demand += demand
            return slots.compactMap(\.link.subscription)
        }
        for subscription in live { subscription.request(demand) }
    }

    func cancel() {
        for subscription in close().1 { subscription.cancel() }
    }

    private func close() -> (S?, [any Subscription]) {
        lock {
            defer { subscriber = nil }
            return (subscriber, slots.compactMap { $0.link.take() })
        }
    }

    private func end(_ completion: Subscribers.Completion<S.Failure>) {
        let (subscriber, live) = close()
        for subscription in live { subscription.cancel() }
        delivery { subscriber?.receive(completion: completion) }
    }

    private var isOver: Bool {
        lock { pairs ? slots.contains { !$0.link.isLive && !$0.hasValue } : slots.allSatisfy { !$0.link.isLive } }
    }

    private final class Side<Value>: Subscriber, @unchecked Sendable {
        typealias Input = Value
        typealias Failure = S.Failure
        private let join: Join
        private let slot: JoinSlot<Value>
        init(_ join: Join, _ slot: JoinSlot<Value>) {
            self.join = join
            self.slot = slot
        }

        func receive(subscription: any Subscription) {
            guard slot.link.accept(subscription, join.lock) else { return }
            let subscriber = join.lock {
                join.ready += 1
                return join.ready == join.slots.count ? join.subscriber : nil
            }
            subscriber?.receive(subscription: join)
        }

        func receive(_ input: Value) -> Subscribers.Demand {
            let more = join.delivery { () -> Subscribers.Demand in
                let ready: (S, S.Input)? = join.lock {
                    if !join.pairs { slot.values = [] }
                    slot.values.append(input)
                    guard join.demand > 0, let subscriber = join.subscriber,
                          join.slots.allSatisfy(\.hasValue) else { return nil }
                    join.demand -= 1
                    let value = join.make()
                    if join.pairs { join.slots.forEach { $0.advance() } }
                    return (subscriber, value)
                }
                guard let (subscriber, value) = ready else { return .none }
                return subscriber.receive(value)
            }
            if more > 0 {
                let others = join.lock {
                    join.demand += more
                    return join.slots.filter { $0 !== slot }.compactMap(\.link.subscription)
                }
                for subscription in others { subscription.request(more) }
            }
            if join.pairs, join.isOver { join.end(.finished) }
            return more
        }

        func receive(completion: Subscribers.Completion<S.Failure>) {
            guard join.lock({ slot.link.isLive }) else { return }
            // Apple's zip also cancels the publisher that failed. combineLatest does not.
            if case .failure = completion, join.pairs { return join.end(completion) }
            join.lock { _ = slot.link.take() }
            if case .finished = completion, !join.isOver { return }
            join.end(completion)
        }
    }
}

extension Publishers {
    public struct CombineLatest<A: Publisher, B: Publisher>: Publisher where A.Failure == B.Failure {
        public typealias Output = (A.Output, B.Output)
        public typealias Failure = A.Failure
        public let (a, b): (A, B)
        public init(_ a: A, _ b: B) { (self.a, self.b) = (a, b) }
        public func receive<S: Subscriber>(subscriber: S) where Failure == S.Failure, S.Input == Output {
            let (inA, inB) = (JoinSlot<A.Output>(), JoinSlot<B.Output>())
            let join = Join("CombineLatest", subscriber, pairs: false, [inA, inB]) { (inA.value, inB.value) }
            join.subscribe(inA, to: a)
            join.subscribe(inB, to: b)
        }
    }

    public struct CombineLatest3<A: Publisher, B: Publisher, C: Publisher>: Publisher where A.Failure == B.Failure, B.Failure == C.Failure {
        public typealias Output = (A.Output, B.Output, C.Output)
        public typealias Failure = A.Failure
        public let (a, b, c): (A, B, C)
        public init(_ a: A, _ b: B, _ c: C) { (self.a, self.b, self.c) = (a, b, c) }
        public func receive<S: Subscriber>(subscriber: S) where Failure == S.Failure, S.Input == Output {
            let (inA, inB, inC) = (JoinSlot<A.Output>(), JoinSlot<B.Output>(), JoinSlot<C.Output>())
            let join = Join("CombineLatest", subscriber, pairs: false, [inA, inB, inC]) { (inA.value, inB.value, inC.value) }
            join.subscribe(inA, to: a)
            join.subscribe(inB, to: b)
            join.subscribe(inC, to: c)
        }
    }

    public struct CombineLatest4<A: Publisher, B: Publisher, C: Publisher, D: Publisher>: Publisher where A.Failure == B.Failure, B.Failure == C.Failure, C.Failure == D.Failure {
        public typealias Output = (A.Output, B.Output, C.Output, D.Output)
        public typealias Failure = A.Failure
        public let (a, b, c, d): (A, B, C, D)
        public init(_ a: A, _ b: B, _ c: C, _ d: D) { (self.a, self.b, self.c, self.d) = (a, b, c, d) }
        public func receive<S: Subscriber>(subscriber: S) where Failure == S.Failure, S.Input == Output {
            let (inA, inB, inC, inD) = (JoinSlot<A.Output>(), JoinSlot<B.Output>(), JoinSlot<C.Output>(), JoinSlot<D.Output>())
            let join = Join("CombineLatest", subscriber, pairs: false, [inA, inB, inC, inD]) { (inA.value, inB.value, inC.value, inD.value) }
            join.subscribe(inA, to: a)
            join.subscribe(inB, to: b)
            join.subscribe(inC, to: c)
            join.subscribe(inD, to: d)
        }
    }

    public struct Zip<A: Publisher, B: Publisher>: Publisher where A.Failure == B.Failure {
        public typealias Output = (A.Output, B.Output)
        public typealias Failure = A.Failure
        public let (a, b): (A, B)
        public init(_ a: A, _ b: B) { (self.a, self.b) = (a, b) }
        public func receive<S: Subscriber>(subscriber: S) where Failure == S.Failure, S.Input == Output {
            let (inA, inB) = (JoinSlot<A.Output>(), JoinSlot<B.Output>())
            let join = Join("Zip", subscriber, pairs: true, [inA, inB]) { (inA.value, inB.value) }
            join.subscribe(inA, to: a)
            join.subscribe(inB, to: b)
        }
    }

    public struct Zip3<A: Publisher, B: Publisher, C: Publisher>: Publisher where A.Failure == B.Failure, B.Failure == C.Failure {
        public typealias Output = (A.Output, B.Output, C.Output)
        public typealias Failure = A.Failure
        public let (a, b, c): (A, B, C)
        public init(_ a: A, _ b: B, _ c: C) { (self.a, self.b, self.c) = (a, b, c) }
        public func receive<S: Subscriber>(subscriber: S) where Failure == S.Failure, S.Input == Output {
            let (inA, inB, inC) = (JoinSlot<A.Output>(), JoinSlot<B.Output>(), JoinSlot<C.Output>())
            let join = Join("Zip", subscriber, pairs: true, [inA, inB, inC]) { (inA.value, inB.value, inC.value) }
            join.subscribe(inA, to: a)
            join.subscribe(inB, to: b)
            join.subscribe(inC, to: c)
        }
    }

    public struct Zip4<A: Publisher, B: Publisher, C: Publisher, D: Publisher>: Publisher where A.Failure == B.Failure, B.Failure == C.Failure, C.Failure == D.Failure {
        public typealias Output = (A.Output, B.Output, C.Output, D.Output)
        public typealias Failure = A.Failure
        public let (a, b, c, d): (A, B, C, D)
        public init(_ a: A, _ b: B, _ c: C, _ d: D) { (self.a, self.b, self.c, self.d) = (a, b, c, d) }
        public func receive<S: Subscriber>(subscriber: S) where Failure == S.Failure, S.Input == Output {
            let (inA, inB, inC, inD) = (JoinSlot<A.Output>(), JoinSlot<B.Output>(), JoinSlot<C.Output>(), JoinSlot<D.Output>())
            let join = Join("Zip", subscriber, pairs: true, [inA, inB, inC, inD]) { (inA.value, inB.value, inC.value, inD.value) }
            join.subscribe(inA, to: a)
            join.subscribe(inB, to: b)
            join.subscribe(inC, to: c)
            join.subscribe(inD, to: d)
        }
    }
}

extension Publisher {
    public func combineLatest<B: Publisher>(_ other: B) -> Publishers.CombineLatest<Self, B>
        where Failure == B.Failure {
        .init(self, other)
    }
    public func combineLatest<B: Publisher, T>(
        _ other: B, _ transform: @escaping (Output, B.Output) -> T
    ) -> Publishers.Map<Publishers.CombineLatest<Self, B>, T> where Failure == B.Failure {
        combineLatest(other).map(transform)
    }
    public func combineLatest<B: Publisher, C: Publisher>(_ b: B, _ c: C) -> Publishers.CombineLatest3<Self, B, C>
        where Failure == B.Failure, B.Failure == C.Failure {
        .init(self, b, c)
    }
    public func combineLatest<B: Publisher, C: Publisher, T>(
        _ b: B, _ c: C, _ transform: @escaping (Output, B.Output, C.Output) -> T
    ) -> Publishers.Map<Publishers.CombineLatest3<Self, B, C>, T> where Failure == B.Failure, B.Failure == C.Failure {
        combineLatest(b, c).map(transform)
    }
    public func combineLatest<B: Publisher, C: Publisher, D: Publisher>(_ b: B, _ c: C, _ d: D) -> Publishers.CombineLatest4<Self, B, C, D>
        where Failure == B.Failure, B.Failure == C.Failure, C.Failure == D.Failure {
        .init(self, b, c, d)
    }
    public func combineLatest<B: Publisher, C: Publisher, D: Publisher, T>(
        _ b: B, _ c: C, _ d: D, _ transform: @escaping (Output, B.Output, C.Output, D.Output) -> T
    ) -> Publishers.Map<Publishers.CombineLatest4<Self, B, C, D>, T> where Failure == B.Failure, B.Failure == C.Failure, C.Failure == D.Failure {
        combineLatest(b, c, d).map(transform)
    }
    public func zip<B: Publisher>(_ other: B) -> Publishers.Zip<Self, B>
        where Failure == B.Failure {
        .init(self, other)
    }
    public func zip<B: Publisher, T>(
        _ other: B, _ transform: @escaping (Output, B.Output) -> T
    ) -> Publishers.Map<Publishers.Zip<Self, B>, T> where Failure == B.Failure {
        zip(other).map(transform)
    }
    public func zip<B: Publisher, C: Publisher>(_ b: B, _ c: C) -> Publishers.Zip3<Self, B, C>
        where Failure == B.Failure, B.Failure == C.Failure {
        .init(self, b, c)
    }
    public func zip<B: Publisher, C: Publisher, T>(
        _ b: B, _ c: C, _ transform: @escaping (Output, B.Output, C.Output) -> T
    ) -> Publishers.Map<Publishers.Zip3<Self, B, C>, T> where Failure == B.Failure, B.Failure == C.Failure {
        zip(b, c).map(transform)
    }
    public func zip<B: Publisher, C: Publisher, D: Publisher>(_ b: B, _ c: C, _ d: D) -> Publishers.Zip4<Self, B, C, D>
        where Failure == B.Failure, B.Failure == C.Failure, C.Failure == D.Failure {
        .init(self, b, c, d)
    }
    public func zip<B: Publisher, C: Publisher, D: Publisher, T>(
        _ b: B, _ c: C, _ d: D, _ transform: @escaping (Output, B.Output, C.Output, D.Output) -> T
    ) -> Publishers.Map<Publishers.Zip4<Self, B, C, D>, T> where Failure == B.Failure, B.Failure == C.Failure, C.Failure == D.Failure {
        zip(b, c, d).map(transform)
    }
}
