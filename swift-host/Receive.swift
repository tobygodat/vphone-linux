@_exported import protocol Combine.ObservableObject
@_exported import struct Combine.Published
#if VPHONE_COMBINE
import Combine
#if VPHONE_FOUNDATION
@_exported import Foundation
#endif
import Glibc

extension View {
    /// Runs the action for each value while the view is on screen.
    public func onReceive<P: Publisher>(_ publisher: P, perform action: @escaping (P.Output) -> Void) -> some View
        where P.Failure == Never {
        let content = group
        return Group { tree in
            var receiver: Receiver<P>!
            let nodes = tree.keep(beside: content) { (previous: Receiver<P>?) in
                if let previous, previous.watches(publisher) {
                    previous.listener.action = action
                    receiver = previous
                } else {
                    receiver = Receiver(publisher, Listener(tree.receivers, action))
                }
                return receiver
            }
            tree.receivers.add(receiver, at: tree.place)
            return nodes
        }
    }
}

/// The onReceive actions of one screen. Values that a publisher sends as it is subscribed run at once. Later ones
/// wait until the button action or timer that sent them is over, as on Apple.
final class Receivers: @unchecked Sendable {
    private let lock = UnsafeMutablePointer<pthread_mutex_t>.allocate(capacity: 1)
    private var sent: [() -> Void] = []
    fileprivate private(set) var subscribing = false
    private var built: [(place: Place, receiver: any Subscribing)] = []
    private var shown: String?

    init() { pthread_mutex_init(lock, nil) }
    deinit {
        pthread_mutex_destroy(lock)
        lock.deallocate()
    }
    private func locked<T>(_ body: () -> T) -> T {
        pthread_mutex_lock(lock)
        defer { pthread_mutex_unlock(lock) }
        return body()
    }

    func reset() { built = [] }
    fileprivate func add(_ receiver: any Subscribing, at place: Place) { built.append((place, receiver)) }
    fileprivate func send(_ action: @escaping () -> Void) { locked { sent.append(action) } }

    /// Runs the actions that are waiting, and any they cause. Returns whether there were any.
    @MainActor @discardableResult func deliver() -> Bool {
        var count = 0
        while count < 10_000, let action = locked({ sent.isEmpty ? nil : sent.removeFirst() }) {
            count += 1
            action()
        }
        if count == 10_000 { Host.unsupported = "onReceive actions keep sending more values, so they never end." }
        return count > 0
    }

    /// Subscribes the views that were just built, in Apple's order. A publisher that has finished,
    /// such as Just, is subscribed again whenever the screen changes. Returns whether an action ran.
    @MainActor func subscribe(to nodes: [Node]) -> Bool {
        var waiting = built.enumerated().sorted { a, b in
            a.offset < b.offset ? a.element.place.runsBefore(later: b.element.place)
                : a.offset > b.offset && !b.element.place.runsBefore(later: a.element.place)
        }.map(\.element.receiver)
        built = []
        var screen: String?
        if waiting.contains(where: \.isFinished) {
            screen = Node.text(of: nodes)
            if screen == shown { waiting.removeAll(where: \.isFinished) }
        }
        subscribing = true
        var ran = false
        for receiver in waiting where receiver.subscribe() { ran = true }
        subscribing = false
        if waiting.contains(where: \.isFinished) { shown = screen ?? Node.text(of: nodes) }
        return deliver() || ran
    }
}

private protocol Subscribing: AnyObject {
    var isFinished: Bool { get }
    /// Subscribes unless a subscription is still running. Returns whether a value arrived.
    func subscribe() -> Bool
}

/// One onReceive of one view. Going away ends its subscription.
private final class Receiver<P: Publisher>: Subscribing where P.Failure == Never {
    private let publisher: P
    let listener: Listener<P.Output>

    init(_ publisher: P, _ listener: Listener<P.Output>) {
        self.publisher = publisher
        self.listener = listener
    }

    deinit { listener.cancel() }

    /// SwiftUI also keeps a subscription while the view passes the same publisher. This compares stored
    /// bytes, because publishers need not be Equatable.
    func watches(_ other: P) -> Bool {
        withUnsafeBytes(of: publisher) { a in
            withUnsafeBytes(of: other) { b in a.count == 0 || memcmp(a.baseAddress!, b.baseAddress!, a.count) == 0 }
        }
    }

    var isFinished: Bool { listener.state == .finished }

    func subscribe() -> Bool {
        guard listener.state != .running else { return false }
        listener.state = .running
        listener.received = false
        publisher.subscribe(listener)
        return listener.received
    }
}

private final class Listener<Input>: Subscriber {
    enum State { case new, running, finished, cancelled }
    var action: (Input) -> Void
    var state = State.new
    var received = false
    private let receivers: Receivers
    private var subscription: (any Subscription)?

    init(_ receivers: Receivers, _ action: @escaping (Input) -> Void) {
        self.receivers = receivers
        self.action = action
    }

    func cancel() {
        state = .cancelled
        subscription?.cancel()
        subscription = nil
    }
    func receive(subscription: any Subscription) {
        guard state == .running, self.subscription == nil else { return subscription.cancel() }
        self.subscription = subscription
        subscription.request(.unlimited)
    }
    func receive(_ input: Input) -> Subscribers.Demand {
        if receivers.subscribing {
            received = true
            action(input)
        } else {
            receivers.send { [weak self] in
                guard let self, state != .cancelled else { return }
                action(input)
            }
        }
        return .none
    }
    func receive(completion: Subscribers.Completion<Never>) {
        subscription = nil
        if state == .running { state = .finished }
    }
}
#endif
