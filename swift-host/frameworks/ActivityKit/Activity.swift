import Foundation
@_spi(Resources) import SwiftUI

/// Sends values to every loop that is waiting for them.
final class Listeners<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var waiting: [UUID: AsyncStream<Value>.Continuation] = [:]

    func stream() -> AsyncStream<Value> {
        AsyncStream { continuation in
            let id = UUID()
            lock.withLock { waiting[id] = continuation }
            continuation.onTermination = { [weak self] _ in _ = self?.lock.withLock { self?.waiting.removeValue(forKey: id) } }
        }
    }
    func send(_ value: Value) {
        nonisolated(unsafe) let value = value
        for continuation in lock.withLock({ Array(waiting.values) }) { continuation.yield(value) }
    }
}

/// The app's activities of every type, and who waits for new ones.
private final class Started: @unchecked Sendable {
    static let shared = Started()
    let lock = NSLock()
    var activities: [AnyObject] = []
    var listeners: [ObjectIdentifier: AnyObject] = [:]

    func listeners<A: ActivityAttributes>(_ type: A.Type) -> Listeners<Activity<A>> {
        lock.withLock {
            if let known = listeners[ObjectIdentifier(type)] as? Listeners<Activity<A>> { return known }
            let new = Listeners<Activity<A>>()
            listeners[ObjectIdentifier(type)] = new
            return new
        }
    }
}

/// Keeps what an app puts in it. Nothing is shown, because the host has no Lock Screen and no Dynamic Island.
public final class Activity<Attributes: ActivityAttributes>: Identifiable, @unchecked Sendable {
    public typealias ContentState = Attributes.ContentState

    public let id = UUID().uuidString
    public let attributes: Attributes
    public let activityStyle: ActivityStyle
    private let lock = NSLock()
    private var kept: ActivityContent<ContentState>
    private var end: Date?
    private let contents = Listeners<ActivityContent<ContentState>>(), states = Listeners<ActivityState>()

    private init(_ attributes: Attributes, _ content: ActivityContent<ContentState>, _ style: ActivityStyle) {
        (self.attributes, kept, activityStyle) = (attributes, content, style)
    }

    public var content: ActivityContent<ContentState> { lock.withLock { kept } }
    public var contentState: ContentState { content.state }
    public var activityState: ActivityState {
        lock.withLock {
            if let end { return end <= Date() ? .dismissed : .ended }
            return kept.staleDate.map { $0 <= Date() } == true ? .stale : .active
        }
    }
    /// The host gets no pushes, so there is never a token.
    public var pushToken: Data? { nil }
    public var pushTokenUpdates: AsyncStream<Data> { AsyncStream { _ in } }
    public var contentUpdates: AsyncStream<ActivityContent<ContentState>> { contents.stream() }
    public var activityStateUpdates: AsyncStream<ActivityState> { states.stream() }

    public static var activities: [Activity] {
        let all = Started.shared.lock.withLock { Started.shared.activities }
        return all.compactMap { $0 as? Activity }.filter { $0.activityState != .dismissed }
    }
    public static var activityUpdates: AsyncStream<Activity> { Started.shared.listeners(Attributes.self).stream() }
    public static var pushToStartToken: Data? { nil }
    public static var pushToStartTokenUpdates: AsyncStream<Data> { AsyncStream { _ in } }

    /// The attributes and the content may take 4 KB together.
    @discardableResult public static func request(
        attributes: Attributes, content: ActivityContent<ContentState>, pushType: PushType? = nil, style: ActivityStyle = .standard
    ) throws -> Activity {
        let encoder = JSONEncoder()
        guard try encoder.encode(attributes).count + encoder.encode(content.state).count <= 4096 else { throw ActivityAuthorizationError.attributesTooLarge }
        let activity = Activity(attributes, content, style)
        Started.shared.lock.withLock { Started.shared.activities.append(activity) }
        activity.tell("start", "nothing is shown on a Lock Screen or in the Dynamic Island")
        Started.shared.listeners(Attributes.self).send(activity)
        return activity
    }
    @discardableResult public static func request(attributes: Attributes, contentState: ContentState, pushType: PushType? = nil) throws -> Activity {
        try request(attributes: attributes, content: ActivityContent(state: contentState, staleDate: nil), pushType: pushType)
    }

    public func update(_ content: ActivityContent<ContentState>) async {
        guard change({ kept = content }) else { return }
        contents.send(content)
    }
    public func update(using contentState: ContentState) async { await update(ActivityContent(state: contentState, staleDate: nil)) }

    /// An ended activity stays on the Lock Screen for up to four hours.
    public func end(_ content: ActivityContent<ContentState>?, dismissalPolicy: ActivityUIDismissalPolicy = .default) async {
        let latest = Date(timeIntervalSinceNow: 4 * 3600)
        let gone = switch dismissalPolicy.kind {
        case .standard: latest
        case .immediate: Date()
        case .after(let date): min(date, latest)
        }
        guard change({ (kept, end) = (content ?? kept, gone) }) else { return }
        tell("end", nil)
        if let content { contents.send(content) }
        states.send(activityState)
    }
    public func end(using contentState: ContentState? = nil, dismissalPolicy: ActivityUIDismissalPolicy = .default) async {
        await end(contentState.map { ActivityContent(state: $0, staleDate: nil) }, dismissalPolicy: dismissalPolicy)
    }

    /// Changes an activity that has not ended. Returns whether it did.
    private func change(_ change: () -> Void) -> Bool {
        lock.withLock {
            guard end == nil else { return false }
            change()
            return true
        }
    }

    private func tell(_ what: String, _ note: String?) {
        let value = "\(what) \(Attributes.self)"
        let say: @MainActor @Sendable () -> Void = {
            if let note { SideEffects.reached("Activity.request", note) }
            SideEffects.record("activity", value)
        }
        if Thread.isMainThread { MainActor.assumeIsolated(say) } else { DispatchQueue.main.async(execute: say) }
    }
}
