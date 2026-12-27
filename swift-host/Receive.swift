@_exported import protocol Combine.ObservableObject
@_exported import struct Combine.Published
import Combine
#if VPHONE_COMBINE
@_exported import Foundation
#endif
import Glibc

extension View {
    /// Runs the action for each value while the view is on screen.
    public func onReceive<P: Publisher>(_ publisher: P, perform action: @escaping (P.Output) -> Void) -> some View
        where P.Failure == Never {
        let content = group
        return Group { tree in
            tree.keep(beside: content) { (previous: Receiver<P>?) in
                if let previous, previous.watches(publisher) {
                    previous.action = action
                    return previous
                }
                let receiver = Receiver(publisher, action)
                tree.receivers.append(receiver.subscribe)
                return receiver
            }
        }
    }
}

extension ViewTree {
    /// Subscribes the views that were just built, and returns whether any value arrived at once.
    func subscribeReceivers() -> Bool {
        let waiting = receivers
        receivers = []
        return waiting.reduce(false) { $1() || $0 }
    }
}

/// One onReceive of one view. Going away ends its subscription.
private final class Receiver<P: Publisher> where P.Failure == Never {
    private let publisher: P
    private let listener: Listener<P.Output>
    var action: (P.Output) -> Void {
        get { listener.action }
        set { listener.action = newValue }
    }

    init(_ publisher: P, _ action: @escaping (P.Output) -> Void) {
        self.publisher = publisher
        listener = Listener(action)
    }

    deinit { listener.cancel() }

    /// SwiftUI also keeps a subscription while the view passes the same publisher. This compares stored
    /// bytes, because publishers need not be Equatable.
    func watches(_ other: P) -> Bool {
        withUnsafeBytes(of: publisher) { a in
            withUnsafeBytes(of: other) { b in a.count == 0 || memcmp(a.baseAddress!, b.baseAddress!, a.count) == 0 }
        }
    }

    func subscribe() -> Bool {
        publisher.subscribe(listener)
        return listener.received
    }
}

private final class Listener<Input>: Subscriber {
    var action: (Input) -> Void
    private(set) var received = false
    private var subscription: (any Subscription)?
    private var cancelled = false

    init(_ action: @escaping (Input) -> Void) { self.action = action }

    func cancel() {
        cancelled = true
        subscription?.cancel()
        subscription = nil
    }
    func receive(subscription: any Subscription) {
        guard !cancelled, self.subscription == nil else { return subscription.cancel() }
        self.subscription = subscription
        subscription.request(.unlimited)
    }
    func receive(_ input: Input) -> Subscribers.Demand {
        if !cancelled {
            received = true
            action(input)
        }
        return .none
    }
    func receive(completion: Subscribers.Completion<Never>) { subscription = nil }
}
