// Adapted from SwiftUIWeb: see swift-host/notices/SwiftUIWeb.txt.
@_exported import Foundation

public protocol ActivityAttributes: Codable {
    associatedtype ContentState: Codable, Hashable
}

public struct ActivityContent<State: Codable & Hashable>: Hashable {
    public var state: State
    public var staleDate: Date?
    public var relevanceScore: Double
    public init(state: State, staleDate: Date?, relevanceScore: Double = 0) {
        (self.state, self.staleDate, self.relevanceScore) = (state, staleDate, relevanceScore)
    }
}
extension ActivityContent: Sendable where State: Sendable {}

public enum ActivityState: Hashable, Codable, Sendable { case pending, active, ended, dismissed, stale }
public enum ActivityStyle: Hashable, Sendable { case standard, transient }

public struct ActivityUIDismissalPolicy: Hashable, Sendable {
    enum Kind: Hashable { case standard, immediate, after(Date) }
    let kind: Kind
    public static let `default` = Self(kind: .standard), immediate = Self(kind: .immediate)
    public static func after(_ date: Date) -> Self { Self(kind: .after(date)) }
}

public struct PushType: Hashable, Sendable {
    let channel: String?
    public static let token = Self(channel: nil)
    public static func channel(_ channelId: String) -> Self { Self(channel: channelId) }
}

public enum ActivityAuthorizationError: Error, Hashable, Sendable, LocalizedError {
    case attributesTooLarge, denied, globalMaximumExceeded, malformedActivityIdentifier, missingProcessIdentifier, persistenceFailure
    case reconnectNotPermitted, targetMaximumExceeded, unentitled, unsupported, unsupportedTarget, visibility

    public var errorDescription: String? {
        switch self {
        case .attributesTooLarge: "The activity's attributes are too large."
        case .denied: "Live Activities are turned off for this app."
        case .globalMaximumExceeded: "The device has too many activities."
        case .malformedActivityIdentifier: "The activity identifier is malformed."
        case .missingProcessIdentifier: "The process has no identifier."
        case .persistenceFailure: "The activity could not be saved."
        case .reconnectNotPermitted: "The process may not reconnect to the activity."
        case .targetMaximumExceeded: "The app has too many activities."
        case .unentitled: "The app is not entitled to start activities."
        case .unsupported: "This device does not support Live Activities."
        case .unsupportedTarget: "The target does not support Live Activities."
        case .visibility: "The app must be in the foreground to start an activity."
        }
    }
}

/// Live Activities are on, as on an iPhone where nobody has turned them off, and that never changes.
public final class ActivityAuthorizationInfo: Sendable {
    public init() {}
    public var areActivitiesEnabled: Bool { true }
    public var frequentPushesEnabled: Bool { false }
    public var activityEnablementUpdates: AsyncStream<Bool> { AsyncStream { _ in } }
    public var frequentPushEnablementUpdates: AsyncStream<Bool> { AsyncStream { _ in } }
}
