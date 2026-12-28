@_spi(Resources) import SwiftUI
import UIKit

/// What the App Store wants to tell the customer. It never says anything here.
public struct Message: Hashable, Sendable {
    public struct Reason: RawRepresentable, Hashable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let generic = Self(rawValue: 0), priceIncreaseConsent = Self(rawValue: 1)
        public static let billingIssue = Self(rawValue: 2), winBackOffer = Self(rawValue: 3)
    }
    public let reason: Reason

    @MainActor public func display(in scene: UIWindowScene) throws {}

    /// Has no element and never ends, as on an iPhone without news from the App Store.
    public struct Messages: AsyncSequence, Sendable {
        public struct AsyncIterator: AsyncIteratorProtocol {
            public mutating func next() async -> Message? { await forever(); return nil }
        }
        public func makeAsyncIterator() -> AsyncIterator { AsyncIterator() }
    }
    public static var messages: Messages { Messages() }
}

@MainActor public struct DisplayMessageAction: Sendable {
    public func callAsFunction(_ message: Message) throws {}
}
extension EnvironmentValues {
    @MainActor public var displayStoreKitMessage: DisplayMessageAction { DisplayMessageAction() }
}
