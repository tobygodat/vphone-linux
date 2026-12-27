// Operators with one upstream that answer each value at once, or once at the end.

/// What an operator does with one value.
enum Step<Output, Failure: Error> {
    case send(Output)
    case skip
    /// Sends this value, then finishes and cancels the upstream.
    case last(Output)
    /// Completes and cancels the upstream.
    case stop(Subscribers.Completion<Failure>)

    static func attempt(_ body: () throws -> Step) -> Step where Failure == any Error {
        do { return try body() } catch { return .stop(.failure(error)) }
    }
}

/// Runs a step for each value. Demand passes straight through; a skipped value asks for another.
final class Stage<S: Subscriber, Input, Failure: Error>: Subscriber, Subscription, CustomStringConvertible,
                                                         @unchecked Sendable {
    let description: String
    private let lock = Lock()
    private var link = Link.idle
    private let subscriber: S
    private let step: (Input) -> Step<S.Input, S.Failure>
    private let end: (Subscribers.Completion<Failure>) -> Subscribers.Completion<S.Failure>

    init(_ name: String, _ subscriber: S, step: @escaping (Input) -> Step<S.Input, S.Failure>,
         end: @escaping (Subscribers.Completion<Failure>) -> Subscribers.Completion<S.Failure>) {
        description = name
        self.subscriber = subscriber
        self.step = step
        self.end = end
    }

    func receive(subscription: any Subscription) {
        if link.accept(subscription, lock) { subscriber.receive(subscription: self) }
    }

    func receive(_ input: Input) -> Subscribers.Demand {
        guard lock({ link.isLive }) else { return .none }
        switch step(input) {
        case .send(let value):
            return subscriber.receive(value)
        case .skip:
            return .max(1)
        case .last(let value):
            _ = subscriber.receive(value)
            guard let subscription = lock({ link.take() }) else { return .none }
            subscription.cancel()
            subscriber.receive(completion: .finished)
        case .stop(let completion):
            guard let subscription = lock({ link.take() }) else { return .none }
            subscription.cancel()
            subscriber.receive(completion: completion)
        }
        return .none
    }

    func receive(completion: Subscribers.Completion<Failure>) {
        guard lock({ link.take() }) != nil else { return }
        subscriber.receive(completion: end(completion))
    }

    func request(_ demand: Subscribers.Demand) {
        guard demand > 0 else { return }
        lock { link.subscription }?.request(demand)
    }
    func cancel() { lock { link.take() }?.cancel() }
}

/// A step that never ends early or keeps state of its own, so the subscriber gets the upstream's subscription.
struct Passage<S: Subscriber, Input, Failure: Error>: Subscriber {
    let subscriber: S
    let step: (Input) -> S.Input?
    let end: (Subscribers.Completion<Failure>) -> Subscribers.Completion<S.Failure>
    var combineIdentifier: CombineIdentifier { subscriber.combineIdentifier }
    func receive(subscription: any Subscription) { subscriber.receive(subscription: subscription) }
    func receive(_ input: Input) -> Subscribers.Demand { step(input).map(subscriber.receive) ?? .max(1) }
    func receive(completion: Subscribers.Completion<Failure>) { subscriber.receive(completion: end(completion)) }
}

/// Reads every value, then sends at most one result, when it is asked for.
final class Reduction<S: Subscriber, Input, Failure: Error>: Subscriber, Subscription, CustomStringConvertible,
                                                             @unchecked Sendable {
    let description: String
    private let lock = Lock()
    private var link = Link.idle
    private var subscriber: S?
    private var wanted = false
    private var settled = false
    private var result: S.Input?
    private let step: (Input) -> Step<S.Input, S.Failure>
    private let end: (Subscribers.Completion<Failure>) -> Step<S.Input, S.Failure>

    /// A `.skip` or `.send` from `step` keeps reading. `end` gives the result, or `.skip` for none.
    init(_ name: String, _ subscriber: S, step: @escaping (Input) -> Step<S.Input, S.Failure>,
         end: @escaping (Subscribers.Completion<Failure>) -> Step<S.Input, S.Failure>) {
        description = name
        self.subscriber = subscriber
        self.step = step
        self.end = end
    }

    func receive(subscription: any Subscription) {
        guard link.accept(subscription, lock) else { return }
        subscriber?.receive(subscription: self)
        subscription.request(.unlimited)
    }

    func receive(_ input: Input) -> Subscribers.Demand {
        guard lock({ link.isLive }) else { return .none }
        let step = step(input)
        switch step {
        case .send, .skip: break
        case .last, .stop:
            guard let subscription = lock({ link.take() }) else { return .none }
            subscription.cancel()
            settle(step)
        }
        return .none
    }

    func receive(completion: Subscribers.Completion<Failure>) {
        if lock({ link.take() }) != nil { settle(end(completion)) }
    }

    private func settle(_ step: Step<S.Input, S.Failure>) {
        switch step {
        case .send(let value), .last(let value):
            lock { (settled, result) = (true, value) }
            deliver()
        case .skip:
            lock { settled = true }
            deliver()
        case .stop(let completion): close()?.receive(completion: completion)
        }
    }

    private func deliver() {
        let ready: (S, S.Input?)? = lock {
            let value = result
            guard wanted, settled, let subscriber = close() else { return nil }
            return (subscriber, value)
        }
        guard let (subscriber, value) = ready else { return }
        if let value { _ = subscriber.receive(value) }
        subscriber.receive(completion: .finished)
    }

    private func close() -> S? {
        lock {
            defer {
                subscriber = nil
                result = nil
            }
            return subscriber
        }
    }

    func request(_ demand: Subscribers.Demand) {
        guard demand > 0 else { return }
        lock { wanted = true }
        deliver()
    }
    func cancel() {
        let subscription = lock {
            _ = close()
            return link.take()
        }
        subscription?.cancel()
    }
}

extension Publisher {
    func pass<S: Subscriber>(to subscriber: S, _ step: @escaping (Output) -> S.Input?) where S.Failure == Failure {
        subscribe(Passage(subscriber: subscriber, step: step, end: { $0 }))
    }
    func stage<S: Subscriber>(_ name: String, _ subscriber: S, _ step: @escaping (Output) -> Step<S.Input, Failure>)
        where S.Failure == Failure {
        subscribe(Stage(name, subscriber, step: step, end: { $0 }))
    }
    func attempt<S: Subscriber>(_ name: String, _ subscriber: S,
                                _ step: @escaping (Output) throws -> Step<S.Input, any Error>)
        where S.Failure == any Error {
        subscribe(Stage(name, subscriber, step: { value in .attempt { try step(value) } }, end: widen))
    }
    func reduction<S: Subscriber>(_ name: String, _ subscriber: S, _ end: @escaping () -> S.Input?,
                                  _ step: @escaping (Output) -> Step<S.Input, Failure>) where S.Failure == Failure {
        subscribe(Reduction(name, subscriber, step: step) { (completion: Subscribers.Completion<Failure>) in
            if case .failure = completion { return .stop(completion) }
            return end().map { .last($0) } ?? .skip
        })
    }
    func attemptReduction<S: Subscriber>(_ name: String, _ subscriber: S, _ end: @escaping () -> S.Input?,
                                         _ step: @escaping (Output) throws -> Step<S.Input, any Error>)
        where S.Failure == any Error {
        subscribe(Reduction(name, subscriber, step: { value in .attempt { try step(value) } }) {
            (completion: Subscribers.Completion<Failure>) in
            if case .failure(let error) = completion { return .stop(.failure(error)) }
            return end().map { .last($0) } ?? .skip
        })
    }
}

func widen<Failure: Error>(_ completion: Subscribers.Completion<Failure>) -> Subscribers.Completion<any Error> {
    switch completion {
    case .finished: .finished
    case .failure(let error): .failure(error)
    }
}

// MARK: - Mapping

extension Publishers {
    public struct Map<Upstream: Publisher, Output>: Publisher {
        public typealias Failure = Upstream.Failure
        public let upstream: Upstream
        public let transform: (Upstream.Output) -> Output
        public init(upstream: Upstream, transform: @escaping (Upstream.Output) -> Output) {
            self.upstream = upstream
            self.transform = transform
        }
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            let transform = transform
            upstream.pass(to: subscriber) { transform($0) }
        }
    }

    public struct TryMap<Upstream: Publisher, Output>: Publisher {
        public typealias Failure = any Error
        public let upstream: Upstream
        public let transform: (Upstream.Output) throws -> Output
        public init(upstream: Upstream, transform: @escaping (Upstream.Output) throws -> Output) {
            self.upstream = upstream
            self.transform = transform
        }
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            let transform = transform
            upstream.attempt("TryMap", subscriber) { .send(try transform($0)) }
        }
    }

    public struct MapKeyPath<Upstream: Publisher, Output>: Publisher {
        public typealias Failure = Upstream.Failure
        public let upstream: Upstream
        public let keyPath: KeyPath<Upstream.Output, Output>
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            let keyPath = keyPath
            upstream.pass(to: subscriber) { $0[keyPath: keyPath] }
        }
    }

    public struct MapKeyPath2<Upstream: Publisher, Output0, Output1>: Publisher {
        public typealias Output = (Output0, Output1)
        public typealias Failure = Upstream.Failure
        public let upstream: Upstream
        public let keyPath0: KeyPath<Upstream.Output, Output0>
        public let keyPath1: KeyPath<Upstream.Output, Output1>
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            let (first, second) = (keyPath0, keyPath1)
            upstream.pass(to: subscriber) { ($0[keyPath: first], $0[keyPath: second]) }
        }
    }

    public struct MapKeyPath3<Upstream: Publisher, Output0, Output1, Output2>: Publisher {
        public typealias Output = (Output0, Output1, Output2)
        public typealias Failure = Upstream.Failure
        public let upstream: Upstream
        public let keyPath0: KeyPath<Upstream.Output, Output0>
        public let keyPath1: KeyPath<Upstream.Output, Output1>
        public let keyPath2: KeyPath<Upstream.Output, Output2>
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            let (first, second, third) = (keyPath0, keyPath1, keyPath2)
            upstream.pass(to: subscriber) { ($0[keyPath: first], $0[keyPath: second], $0[keyPath: third]) }
        }
    }

    public struct MapError<Upstream: Publisher, Failure: Error>: Publisher {
        public typealias Output = Upstream.Output
        public let upstream: Upstream
        public let transform: (Upstream.Failure) -> Failure
        public init(upstream: Upstream, transform: @escaping (Upstream.Failure) -> Failure) {
            self.upstream = upstream
            self.transform = transform
        }
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            let transform = transform
            upstream.subscribe(Passage(subscriber: subscriber, step: { $0 }) {
                (completion: Subscribers.Completion<Upstream.Failure>) in
                switch completion {
                case .finished: .finished
                case .failure(let error): .failure(transform(error))
                }
            })
        }
    }

    public struct SetFailureType<Upstream: Publisher, Failure: Error>: Publisher where Upstream.Failure == Never {
        public typealias Output = Upstream.Output
        public let upstream: Upstream
        public init(upstream: Upstream) { self.upstream = upstream }
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            upstream.subscribe(Passage(subscriber: subscriber, step: { $0 }) {
                (_: Subscribers.Completion<Never>) in .finished
            })
        }
    }

    public struct AssertNoFailure<Upstream: Publisher>: Publisher {
        public typealias Output = Upstream.Output
        public typealias Failure = Never
        public let upstream: Upstream
        public let prefix: String
        public let file: StaticString
        public let line: UInt
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, S.Failure == Never {
            let (prefix, file, line) = (prefix, file, line)
            upstream.subscribe(Passage(subscriber: subscriber, step: { $0 }) {
                (completion: Subscribers.Completion<Upstream.Failure>) in
                if case .failure(let error) = completion {
                    fatalError("\(prefix.isEmpty ? "" : prefix + ": ")\(error)", file: file, line: line)
                }
                return .finished
            })
        }
    }

    public struct Scan<Upstream: Publisher, Output>: Publisher {
        public typealias Failure = Upstream.Failure
        public let upstream: Upstream
        public let initialResult: Output
        public let nextPartialResult: (Output, Upstream.Output) -> Output
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            var result = initialResult
            let combine = nextPartialResult
            upstream.pass(to: subscriber) {
                result = combine(result, $0)
                return result
            }
        }
    }

    public struct TryScan<Upstream: Publisher, Output>: Publisher {
        public typealias Failure = any Error
        public let upstream: Upstream
        public let initialResult: Output
        public let nextPartialResult: (Output, Upstream.Output) throws -> Output
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            var result = initialResult
            let combine = nextPartialResult
            upstream.attempt("TryScan", subscriber) {
                result = try combine(result, $0)
                return .send(result)
            }
        }
    }

    public struct Decode<Upstream: Publisher, Output: Decodable, Coder: TopLevelDecoder>: Publisher
        where Upstream.Output == Coder.Input {
        public typealias Failure = any Error
        public let upstream: Upstream
        let decoder: Coder
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            let decoder = decoder
            upstream.attempt("Decode", subscriber) { .send(try decoder.decode(Output.self, from: $0)) }
        }
    }

    public struct Encode<Upstream: Publisher, Coder: TopLevelEncoder>: Publisher where Upstream.Output: Encodable {
        public typealias Output = Coder.Output
        public typealias Failure = any Error
        public let upstream: Upstream
        let encoder: Coder
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            let encoder = encoder
            upstream.attempt("Encode", subscriber) { .send(try encoder.encode($0)) }
        }
    }
}

public protocol TopLevelDecoder<Input> {
    associatedtype Input
    func decode<T: Decodable>(_ type: T.Type, from: Input) throws -> T
}

public protocol TopLevelEncoder<Output> {
    associatedtype Output
    func encode<T: Encodable>(_ value: T) throws -> Output
}

extension Publisher {
    public func map<T>(_ transform: @escaping (Output) -> T) -> Publishers.Map<Self, T> {
        .init(upstream: self, transform: transform)
    }
    public func tryMap<T>(_ transform: @escaping (Output) throws -> T) -> Publishers.TryMap<Self, T> {
        .init(upstream: self, transform: transform)
    }
    public func map<T>(_ keyPath: KeyPath<Output, T>) -> Publishers.MapKeyPath<Self, T> {
        .init(upstream: self, keyPath: keyPath)
    }
    public func map<T0, T1>(_ keyPath0: KeyPath<Output, T0>,
                            _ keyPath1: KeyPath<Output, T1>) -> Publishers.MapKeyPath2<Self, T0, T1> {
        .init(upstream: self, keyPath0: keyPath0, keyPath1: keyPath1)
    }
    public func map<T0, T1, T2>(_ keyPath0: KeyPath<Output, T0>, _ keyPath1: KeyPath<Output, T1>,
                                _ keyPath2: KeyPath<Output, T2>) -> Publishers.MapKeyPath3<Self, T0, T1, T2> {
        .init(upstream: self, keyPath0: keyPath0, keyPath1: keyPath1, keyPath2: keyPath2)
    }
    public func replaceNil<T>(with output: T) -> Publishers.Map<Self, T> where Output == T? { map { $0 ?? output } }
    public func mapError<E: Error>(_ transform: @escaping (Failure) -> E) -> Publishers.MapError<Self, E> {
        .init(upstream: self, transform: transform)
    }
    public func assertNoFailure(_ prefix: String = "", file: StaticString = #file,
                                line: UInt = #line) -> Publishers.AssertNoFailure<Self> {
        .init(upstream: self, prefix: prefix, file: file, line: line)
    }
    public func scan<T>(_ initialResult: T, _ nextPartialResult: @escaping (T, Output) -> T) -> Publishers.Scan<Self, T> {
        .init(upstream: self, initialResult: initialResult, nextPartialResult: nextPartialResult)
    }
    public func tryScan<T>(_ initialResult: T,
                           _ nextPartialResult: @escaping (T, Output) throws -> T) -> Publishers.TryScan<Self, T> {
        .init(upstream: self, initialResult: initialResult, nextPartialResult: nextPartialResult)
    }
    public func decode<Item: Decodable, Coder: TopLevelDecoder>(
        type: Item.Type, decoder: Coder
    ) -> Publishers.Decode<Self, Item, Coder> where Output == Coder.Input {
        .init(upstream: self, decoder: decoder)
    }
    public func encode<Coder: TopLevelEncoder>(encoder: Coder) -> Publishers.Encode<Self, Coder> where Output: Encodable {
        .init(upstream: self, encoder: encoder)
    }
}

extension Publisher where Failure == Never {
    public func setFailureType<E: Error>(to failureType: E.Type) -> Publishers.SetFailureType<Self, E> {
        .init(upstream: self)
    }
}

// MARK: - Filtering

extension Publishers {
    public struct Filter<Upstream: Publisher>: Publisher {
        public typealias Output = Upstream.Output
        public typealias Failure = Upstream.Failure
        public let upstream: Upstream
        public let isIncluded: (Output) -> Bool
        public init(upstream: Upstream, isIncluded: @escaping (Output) -> Bool) {
            self.upstream = upstream
            self.isIncluded = isIncluded
        }
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            let isIncluded = isIncluded
            upstream.pass(to: subscriber) { isIncluded($0) ? $0 : nil }
        }
    }

    public struct TryFilter<Upstream: Publisher>: Publisher {
        public typealias Output = Upstream.Output
        public typealias Failure = any Error
        public let upstream: Upstream
        public let isIncluded: (Output) throws -> Bool
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            let isIncluded = isIncluded
            upstream.attempt("TryFilter", subscriber) { try isIncluded($0) ? .send($0) : .skip }
        }
    }

    public struct CompactMap<Upstream: Publisher, Output>: Publisher {
        public typealias Failure = Upstream.Failure
        public let upstream: Upstream
        public let transform: (Upstream.Output) -> Output?
        public init(upstream: Upstream, transform: @escaping (Upstream.Output) -> Output?) {
            self.upstream = upstream
            self.transform = transform
        }
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            upstream.pass(to: subscriber, transform)
        }
    }

    public struct TryCompactMap<Upstream: Publisher, Output>: Publisher {
        public typealias Failure = any Error
        public let upstream: Upstream
        public let transform: (Upstream.Output) throws -> Output?
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            let transform = transform
            upstream.attempt("TryCompactMap", subscriber) { try transform($0).map { .send($0) } ?? .skip }
        }
    }

    public struct RemoveDuplicates<Upstream: Publisher>: Publisher {
        public typealias Output = Upstream.Output
        public typealias Failure = Upstream.Failure
        public let upstream: Upstream
        public let predicate: (Output, Output) -> Bool
        public init(upstream: Upstream, predicate: @escaping (Output, Output) -> Bool) {
            self.upstream = upstream
            self.predicate = predicate
        }
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            let same = predicate
            var last: Output?
            upstream.stage("RemoveDuplicates", subscriber) { value in
                defer { last = value }
                if let last, same(last, value) { return .skip }
                return .send(value)
            }
        }
    }

    public struct TryRemoveDuplicates<Upstream: Publisher>: Publisher {
        public typealias Output = Upstream.Output
        public typealias Failure = any Error
        public let upstream: Upstream
        public let predicate: (Output, Output) throws -> Bool
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            let same = predicate
            var last: Output?
            upstream.attempt("TryRemoveDuplicates", subscriber) { value in
                defer { last = value }
                if let last, try same(last, value) { return .skip }
                return .send(value)
            }
        }
    }

    public struct Drop<Upstream: Publisher>: Publisher {
        public typealias Output = Upstream.Output
        public typealias Failure = Upstream.Failure
        public let upstream: Upstream
        public let count: Int
        public init(upstream: Upstream, count: Int) {
            self.upstream = upstream
            self.count = count
        }
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            let skipper = Skipper(subscriber, count)
            subscriber.receive(subscription: skipper)
            upstream.subscribe(skipper)
        }
    }

    /// Asks for the values it drops on top of the ones its subscriber wants.
    private final class Skipper<S: Subscriber>: Subscriber, Subscription, CustomStringConvertible, @unchecked Sendable {
        let description = "Drop"
        private let lock = Lock()
        private var link = Link.idle
        private let subscriber: S
        private var left: Int
        private var demand: Subscribers.Demand
        init(_ subscriber: S, _ count: Int) {
            self.subscriber = subscriber
            left = count
            demand = .max(count)
        }
        func receive(subscription: any Subscription) {
            guard link.accept(subscription, lock) else { return }
            let demand = lock {
                defer { self.demand = .none }
                return self.demand
            }
            if demand > 0 { subscription.request(demand) }
        }
        func receive(_ input: S.Input) -> Subscribers.Demand {
            let sends: Bool = lock {
                guard link.isLive else { return false }
                guard left > 0 else { return true }
                left -= 1
                return false
            }
            return sends ? subscriber.receive(input) : .none
        }
        func receive(completion: Subscribers.Completion<S.Failure>) {
            if lock({ link.take() }) != nil { subscriber.receive(completion: completion) }
        }
        func request(_ demand: Subscribers.Demand) {
            guard demand > 0 else { return }
            let subscription = lock {
                if !link.isLive { self.demand += demand }
                return link.subscription
            }
            subscription?.request(demand)
        }
        func cancel() { lock { link.take() }?.cancel() }
    }

    public struct DropWhile<Upstream: Publisher>: Publisher {
        public typealias Output = Upstream.Output
        public typealias Failure = Upstream.Failure
        public let upstream: Upstream
        public let predicate: (Output) -> Bool
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            let predicate = predicate
            var dropping = true
            upstream.stage("DropWhile", subscriber) {
                dropping = dropping && predicate($0)
                return dropping ? .skip : .send($0)
            }
        }
    }

    public struct TryDropWhile<Upstream: Publisher>: Publisher {
        public typealias Output = Upstream.Output
        public typealias Failure = any Error
        public let upstream: Upstream
        public let predicate: (Output) throws -> Bool
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            let predicate = predicate
            var dropping = true
            upstream.attempt("TryDropWhile", subscriber) {
                dropping = try dropping && predicate($0)
                return dropping ? .skip : .send($0)
            }
        }
    }

    public struct PrefixWhile<Upstream: Publisher>: Publisher {
        public typealias Output = Upstream.Output
        public typealias Failure = Upstream.Failure
        public let upstream: Upstream
        public let predicate: (Output) -> Bool
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            let predicate = predicate
            upstream.stage("PrefixWhile", subscriber) { predicate($0) ? .send($0) : .stop(.finished) }
        }
    }

    public struct TryPrefixWhile<Upstream: Publisher>: Publisher {
        public typealias Output = Upstream.Output
        public typealias Failure = any Error
        public let upstream: Upstream
        public let predicate: (Output) throws -> Bool
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            let predicate = predicate
            upstream.attempt("TryPrefixWhile", subscriber) { try predicate($0) ? .send($0) : .stop(.finished) }
        }
    }

    /// The values in a range of positions; backs `prefix(_:)` and `output(in:)`.
    public struct Output<Upstream: Publisher>: Publisher {
        public typealias Output = Upstream.Output
        public typealias Failure = Upstream.Failure
        public let upstream: Upstream
        public let range: CountableRange<Int>
        public init(upstream: Upstream, range: CountableRange<Int>) {
            self.upstream = upstream
            self.range = range
        }
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            guard !range.isEmpty else { return Empty().receive(subscriber: subscriber) }
            let range = range
            var index = 0
            upstream.stage("Output", subscriber) {
                defer { index += 1 }
                guard range.contains(index) else { return .skip }
                return index == range.upperBound - 1 ? .last($0) : .send($0)
            }
        }
    }

    public struct IgnoreOutput<Upstream: Publisher>: Publisher {
        public typealias Output = Never
        public typealias Failure = Upstream.Failure
        public let upstream: Upstream
        public init(upstream: Upstream) { self.upstream = upstream }
        public func receive<S: Subscriber>(subscriber: S) where S.Input == Never, Failure == S.Failure {
            upstream.subscribe(Ignoring<S, Upstream.Output>(subscriber: subscriber))
        }
    }

    private struct Ignoring<S: Subscriber, Input>: Subscriber {
        let subscriber: S
        var combineIdentifier: CombineIdentifier { subscriber.combineIdentifier }
        func receive(subscription: any Subscription) {
            subscriber.receive(subscription: subscription)
            subscription.request(.unlimited)
        }
        func receive(_ input: Input) -> Subscribers.Demand { .none }
        func receive(completion: Subscribers.Completion<S.Failure>) { subscriber.receive(completion: completion) }
    }
}

extension Publisher {
    public func filter(_ isIncluded: @escaping (Output) -> Bool) -> Publishers.Filter<Self> {
        .init(upstream: self, isIncluded: isIncluded)
    }
    public func tryFilter(_ isIncluded: @escaping (Output) throws -> Bool) -> Publishers.TryFilter<Self> {
        .init(upstream: self, isIncluded: isIncluded)
    }
    public func compactMap<T>(_ transform: @escaping (Output) -> T?) -> Publishers.CompactMap<Self, T> {
        .init(upstream: self, transform: transform)
    }
    public func tryCompactMap<T>(_ transform: @escaping (Output) throws -> T?) -> Publishers.TryCompactMap<Self, T> {
        .init(upstream: self, transform: transform)
    }
    public func removeDuplicates(by predicate: @escaping (Output, Output) -> Bool) -> Publishers.RemoveDuplicates<Self> {
        .init(upstream: self, predicate: predicate)
    }
    public func tryRemoveDuplicates(
        by predicate: @escaping (Output, Output) throws -> Bool
    ) -> Publishers.TryRemoveDuplicates<Self> {
        .init(upstream: self, predicate: predicate)
    }
    public func dropFirst(_ count: Int = 1) -> Publishers.Drop<Self> {
        precondition(count >= 0, "count must not be negative")
        return .init(upstream: self, count: count)
    }
    public func drop(while predicate: @escaping (Output) -> Bool) -> Publishers.DropWhile<Self> {
        .init(upstream: self, predicate: predicate)
    }
    public func tryDrop(while predicate: @escaping (Output) throws -> Bool) -> Publishers.TryDropWhile<Self> {
        .init(upstream: self, predicate: predicate)
    }
    public func prefix(while predicate: @escaping (Output) -> Bool) -> Publishers.PrefixWhile<Self> {
        .init(upstream: self, predicate: predicate)
    }
    public func tryPrefix(while predicate: @escaping (Output) throws -> Bool) -> Publishers.TryPrefixWhile<Self> {
        .init(upstream: self, predicate: predicate)
    }
    public func prefix(_ maxLength: Int) -> Publishers.Output<Self> { output(in: ..<maxLength) }
    public func output(at index: Int) -> Publishers.Output<Self> { output(in: index...index) }
    public func output<R: RangeExpression>(in range: R) -> Publishers.Output<Self> where R.Bound == Int {
        .init(upstream: self, range: range.relative(to: 0..<Int.max))
    }
    public func ignoreOutput() -> Publishers.IgnoreOutput<Self> { .init(upstream: self) }
}

extension Publisher where Output: Equatable {
    public func removeDuplicates() -> Publishers.RemoveDuplicates<Self> { removeDuplicates(by: ==) }
}

// MARK: - Reducing to one value

extension Publishers {
    public struct Collect<Upstream: Publisher>: Publisher {
        public typealias Output = [Upstream.Output]
        public typealias Failure = Upstream.Failure
        public let upstream: Upstream
        public init(upstream: Upstream) { self.upstream = upstream }
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            var values: Output = []
            upstream.reduction("Collect", subscriber, { values }) {
                values.append($0)
                return .skip
            }
        }
    }

    public struct Reduce<Upstream: Publisher, Output>: Publisher {
        public typealias Failure = Upstream.Failure
        public let upstream: Upstream
        public let initial: Output
        public let nextPartialResult: (Output, Upstream.Output) -> Output
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            var result = initial
            let combine = nextPartialResult
            upstream.reduction("Reduce", subscriber, { result }) {
                result = combine(result, $0)
                return .skip
            }
        }
    }

    public struct TryReduce<Upstream: Publisher, Output>: Publisher {
        public typealias Failure = any Error
        public let upstream: Upstream
        public let initial: Output
        public let nextPartialResult: (Output, Upstream.Output) throws -> Output
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            var result = initial
            let combine = nextPartialResult
            upstream.attemptReduction("TryReduce", subscriber, { result }) {
                result = try combine(result, $0)
                return .skip
            }
        }
    }

    public struct Count<Upstream: Publisher>: Publisher {
        public typealias Output = Int
        public typealias Failure = Upstream.Failure
        public let upstream: Upstream
        public init(upstream: Upstream) { self.upstream = upstream }
        public func receive<S: Subscriber>(subscriber: S) where S.Input == Int, Failure == S.Failure {
            var count = 0
            upstream.reduction("Count", subscriber, { count }) { _ in
                count += 1
                return .skip
            }
        }
    }

    public struct First<Upstream: Publisher>: Publisher {
        public typealias Output = Upstream.Output
        public typealias Failure = Upstream.Failure
        public let upstream: Upstream
        public init(upstream: Upstream) { self.upstream = upstream }
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            upstream.reduction("First", subscriber, { nil }) { .last($0) }
        }
    }

    public struct FirstWhere<Upstream: Publisher>: Publisher {
        public typealias Output = Upstream.Output
        public typealias Failure = Upstream.Failure
        public let upstream: Upstream
        public let predicate: (Output) -> Bool
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            let predicate = predicate
            upstream.reduction("TryFirst", subscriber, { nil }) { predicate($0) ? .last($0) : .skip }
        }
    }

    public struct TryFirstWhere<Upstream: Publisher>: Publisher {
        public typealias Output = Upstream.Output
        public typealias Failure = any Error
        public let upstream: Upstream
        public let predicate: (Output) throws -> Bool
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            let predicate = predicate
            upstream.attemptReduction("TryFirstWhere", subscriber, { nil }) { try predicate($0) ? .last($0) : .skip }
        }
    }

    public struct Last<Upstream: Publisher>: Publisher {
        public typealias Output = Upstream.Output
        public typealias Failure = Upstream.Failure
        public let upstream: Upstream
        public init(upstream: Upstream) { self.upstream = upstream }
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            var last: Output?
            upstream.reduction("Last", subscriber, { last }) {
                last = $0
                return .skip
            }
        }
    }

    public struct LastWhere<Upstream: Publisher>: Publisher {
        public typealias Output = Upstream.Output
        public typealias Failure = Upstream.Failure
        public let upstream: Upstream
        public let predicate: (Output) -> Bool
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            let predicate = predicate
            var last: Output?
            upstream.reduction("LastWhere", subscriber, { last }) {
                if predicate($0) { last = $0 }
                return .skip
            }
        }
    }

    public struct TryLastWhere<Upstream: Publisher>: Publisher {
        public typealias Output = Upstream.Output
        public typealias Failure = any Error
        public let upstream: Upstream
        public let predicate: (Output) throws -> Bool
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            let predicate = predicate
            var last: Output?
            upstream.attemptReduction("TryLastWhere", subscriber, { last }) {
                if try predicate($0) { last = $0 }
                return .skip
            }
        }
    }

    public struct Contains<Upstream: Publisher>: Publisher where Upstream.Output: Equatable {
        public typealias Output = Bool
        public typealias Failure = Upstream.Failure
        public let upstream: Upstream
        public let output: Upstream.Output
        public func receive<S: Subscriber>(subscriber: S) where S.Input == Bool, Failure == S.Failure {
            let output = output
            upstream.reduction("Contains", subscriber, { false }) { $0 == output ? .last(true) : .skip }
        }
    }

    public struct ContainsWhere<Upstream: Publisher>: Publisher {
        public typealias Output = Bool
        public typealias Failure = Upstream.Failure
        public let upstream: Upstream
        public let predicate: (Upstream.Output) -> Bool
        public func receive<S: Subscriber>(subscriber: S) where S.Input == Bool, Failure == S.Failure {
            let predicate = predicate
            upstream.reduction("ContainsWhere", subscriber, { false }) { predicate($0) ? .last(true) : .skip }
        }
    }

    public struct TryContainsWhere<Upstream: Publisher>: Publisher {
        public typealias Output = Bool
        public typealias Failure = any Error
        public let upstream: Upstream
        public let predicate: (Upstream.Output) throws -> Bool
        public func receive<S: Subscriber>(subscriber: S) where S.Input == Bool, Failure == S.Failure {
            let predicate = predicate
            upstream.attemptReduction("TryContainsWhere", subscriber, { false }) {
                try predicate($0) ? .last(true) : .skip
            }
        }
    }

    public struct AllSatisfy<Upstream: Publisher>: Publisher {
        public typealias Output = Bool
        public typealias Failure = Upstream.Failure
        public let upstream: Upstream
        public let predicate: (Upstream.Output) -> Bool
        public func receive<S: Subscriber>(subscriber: S) where S.Input == Bool, Failure == S.Failure {
            let predicate = predicate
            upstream.reduction("AllSatisfy", subscriber, { true }) { predicate($0) ? .skip : .last(false) }
        }
    }

    public struct TryAllSatisfy<Upstream: Publisher>: Publisher {
        public typealias Output = Bool
        public typealias Failure = any Error
        public let upstream: Upstream
        public let predicate: (Upstream.Output) throws -> Bool
        public func receive<S: Subscriber>(subscriber: S) where S.Input == Bool, Failure == S.Failure {
            let predicate = predicate
            upstream.attemptReduction("TryAllSatisfy", subscriber, { true }) {
                try predicate($0) ? .skip : .last(false)
            }
        }
    }

    /// The smallest or largest value; backs `min` and `max`.
    public struct Comparison<Upstream: Publisher>: Publisher {
        public typealias Output = Upstream.Output
        public typealias Failure = Upstream.Failure
        public let upstream: Upstream
        public let areInIncreasingOrder: (Output, Output) -> Bool
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            let replaces = areInIncreasingOrder
            var best: Output?
            upstream.reduction("Comparison", subscriber, { best }) {
                if best.map({ [value = $0] in replaces($0, value) }) ?? true { best = $0 }
                return .skip
            }
        }
    }

    public struct TryComparison<Upstream: Publisher>: Publisher {
        public typealias Output = Upstream.Output
        public typealias Failure = any Error
        public let upstream: Upstream
        public let areInIncreasingOrder: (Output, Output) throws -> Bool
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            let replaces = areInIncreasingOrder
            var best: Output?
            upstream.attemptReduction("TryComparison", subscriber, { best }) {
                if try best.map({ [value = $0] in try replaces($0, value) }) ?? true { best = $0 }
                return .skip
            }
        }
    }
}

extension Publisher {
    public func collect() -> Publishers.Collect<Self> { .init(upstream: self) }
    public func reduce<T>(_ initialResult: T,
                          _ nextPartialResult: @escaping (T, Output) -> T) -> Publishers.Reduce<Self, T> {
        .init(upstream: self, initial: initialResult, nextPartialResult: nextPartialResult)
    }
    public func tryReduce<T>(_ initialResult: T,
                             _ nextPartialResult: @escaping (T, Output) throws -> T) -> Publishers.TryReduce<Self, T> {
        .init(upstream: self, initial: initialResult, nextPartialResult: nextPartialResult)
    }
    public func count() -> Publishers.Count<Self> { .init(upstream: self) }
    public func first() -> Publishers.First<Self> { .init(upstream: self) }
    public func first(where predicate: @escaping (Output) -> Bool) -> Publishers.FirstWhere<Self> {
        .init(upstream: self, predicate: predicate)
    }
    public func tryFirst(where predicate: @escaping (Output) throws -> Bool) -> Publishers.TryFirstWhere<Self> {
        .init(upstream: self, predicate: predicate)
    }
    public func last() -> Publishers.Last<Self> { .init(upstream: self) }
    public func last(where predicate: @escaping (Output) -> Bool) -> Publishers.LastWhere<Self> {
        .init(upstream: self, predicate: predicate)
    }
    public func tryLast(where predicate: @escaping (Output) throws -> Bool) -> Publishers.TryLastWhere<Self> {
        .init(upstream: self, predicate: predicate)
    }
    public func contains(where predicate: @escaping (Output) -> Bool) -> Publishers.ContainsWhere<Self> {
        .init(upstream: self, predicate: predicate)
    }
    public func tryContains(where predicate: @escaping (Output) throws -> Bool) -> Publishers.TryContainsWhere<Self> {
        .init(upstream: self, predicate: predicate)
    }
    public func allSatisfy(_ predicate: @escaping (Output) -> Bool) -> Publishers.AllSatisfy<Self> {
        .init(upstream: self, predicate: predicate)
    }
    public func tryAllSatisfy(_ predicate: @escaping (Output) throws -> Bool) -> Publishers.TryAllSatisfy<Self> {
        .init(upstream: self, predicate: predicate)
    }
    public func min(by areInIncreasingOrder: @escaping (Output, Output) -> Bool) -> Publishers.Comparison<Self> {
        .init(upstream: self) { areInIncreasingOrder($1, $0) }
    }
    public func max(by areInIncreasingOrder: @escaping (Output, Output) -> Bool) -> Publishers.Comparison<Self> {
        .init(upstream: self, areInIncreasingOrder: areInIncreasingOrder)
    }
    public func tryMin(by areInIncreasingOrder: @escaping (Output, Output) throws -> Bool) -> Publishers.TryComparison<Self> {
        .init(upstream: self) { try areInIncreasingOrder($1, $0) }
    }
    public func tryMax(by areInIncreasingOrder: @escaping (Output, Output) throws -> Bool) -> Publishers.TryComparison<Self> {
        .init(upstream: self, areInIncreasingOrder: areInIncreasingOrder)
    }
}

extension Publisher where Output: Equatable {
    public func contains(_ output: Output) -> Publishers.Contains<Self> { .init(upstream: self, output: output) }
}

extension Publisher where Output: Comparable {
    public func min() -> Publishers.Comparison<Self> { min(by: <) }
    public func max() -> Publishers.Comparison<Self> { max(by: <) }
}

// MARK: - Watching

extension Publishers {
    public struct HandleEvents<Upstream: Publisher>: Publisher {
        public typealias Output = Upstream.Output
        public typealias Failure = Upstream.Failure
        public let upstream: Upstream
        public var receiveSubscription: ((any Subscription) -> Void)?
        public var receiveOutput: ((Output) -> Void)?
        public var receiveCompletion: ((Subscribers.Completion<Failure>) -> Void)?
        public var receiveCancel: (() -> Void)?
        public var receiveRequest: ((Subscribers.Demand) -> Void)?
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            upstream.subscribe(Watcher(self, subscriber))
        }
    }

    private final class Watcher<Upstream: Publisher, S: Subscriber>: Subscriber, Subscription, CustomStringConvertible,
                                                                     @unchecked Sendable
        where Upstream.Output == S.Input, Upstream.Failure == S.Failure {
        let description = "HandleEvents"
        private let lock = Lock()
        private var link = Link.idle
        private var events: HandleEvents<Upstream>?
        private let subscriber: S
        init(_ events: HandleEvents<Upstream>, _ subscriber: S) {
            self.events = events
            self.subscriber = subscriber
        }
        func receive(subscription: any Subscription) {
            events?.receiveSubscription?(subscription)
            if link.accept(subscription, lock) { subscriber.receive(subscription: self) }
        }
        func receive(_ input: S.Input) -> Subscribers.Demand {
            let events = lock { self.events }
            events?.receiveOutput?(input)
            let demand = subscriber.receive(input)
            if demand > 0 { events?.receiveRequest?(demand) }
            return demand
        }
        func receive(completion: Subscribers.Completion<S.Failure>) {
            let events = close().0
            events?.receiveCompletion?(completion)
            subscriber.receive(completion: completion)
        }
        func request(_ demand: Subscribers.Demand) {
            let (events, subscription) = lock { (self.events, link.subscription) }
            events?.receiveRequest?(demand)
            subscription?.request(demand)
        }
        func cancel() {
            let (events, subscription) = close()
            events?.receiveCancel?()
            subscription?.cancel()
        }
        private func close() -> (HandleEvents<Upstream>?, (any Subscription)?) {
            lock {
                defer { events = nil }
                return (events, link.take())
            }
        }
    }

    public struct Print<Upstream: Publisher>: Publisher {
        public typealias Output = Upstream.Output
        public typealias Failure = Upstream.Failure
        public let prefix: String
        public let upstream: Upstream
        public let stream: (any TextOutputStream)?
        public init(upstream: Upstream, prefix: String, to stream: (any TextOutputStream)? = nil) {
            self.upstream = upstream
            self.prefix = prefix.isEmpty ? "" : "\(prefix): "
            self.stream = stream
        }
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            upstream.subscribe(Printer(subscriber, prefix, stream))
        }
    }

    /// Logs every event, even one that arrives after the end.
    private final class Printer<S: Subscriber>: Subscriber, Subscription, CustomStringConvertible, @unchecked Sendable {
        let description = "Print"
        private let lock = Lock()
        private var link = Link.idle
        private let subscriber: S
        private let prefix: String
        private var stream: (any TextOutputStream)?
        init(_ subscriber: S, _ prefix: String, _ stream: (any TextOutputStream)?) {
            self.subscriber = subscriber
            self.prefix = prefix
            self.stream = stream
        }
        private func log(_ line: String) {
            lock {
                guard stream != nil else { return Swift.print(prefix + line) }
                for part in ["", prefix + line, "\n"] { stream!.write(part) }
            }
        }
        private func log(_ demand: Subscribers.Demand, _ note: String = "") {
            log("request \(demand.max.map { "max: (\($0))" } ?? "unlimited")\(note)")
        }
        func receive(subscription: any Subscription) {
            log("receive subscription: (\(subscription))")
            if link.accept(subscription, lock) { subscriber.receive(subscription: self) }
        }
        func receive(_ input: S.Input) -> Subscribers.Demand {
            log("receive value: (\(input))")
            let demand = subscriber.receive(input)
            if demand > 0 { log(demand, " (synchronous)") }
            return demand
        }
        func receive(completion: Subscribers.Completion<S.Failure>) {
            switch completion {
            case .finished: log("receive finished")
            case .failure(let error): log("receive error: (\(error))")
            }
            lock { _ = link.take() }
            subscriber.receive(completion: completion)
        }
        func request(_ demand: Subscribers.Demand) {
            log(demand)
            lock { link.subscription }?.request(demand)
        }
        func cancel() {
            log("receive cancel")
            lock { link.take() }?.cancel()
        }
    }
}

extension Publisher {
    public func handleEvents(
        receiveSubscription: ((any Subscription) -> Void)? = nil, receiveOutput: ((Output) -> Void)? = nil,
        receiveCompletion: ((Subscribers.Completion<Failure>) -> Void)? = nil, receiveCancel: (() -> Void)? = nil,
        receiveRequest: ((Subscribers.Demand) -> Void)? = nil
    ) -> Publishers.HandleEvents<Self> {
        .init(upstream: self, receiveSubscription: receiveSubscription, receiveOutput: receiveOutput,
              receiveCompletion: receiveCompletion, receiveCancel: receiveCancel, receiveRequest: receiveRequest)
    }
    public func print(_ prefix: String = "", to stream: (any TextOutputStream)? = nil) -> Publishers.Print<Self> {
        .init(upstream: self, prefix: prefix, to: stream)
    }
}
