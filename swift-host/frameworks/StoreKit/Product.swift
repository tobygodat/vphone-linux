import Foundation
import UIKit

/// Information about a product configured in App Store Connect.
public struct Product: Identifiable, Equatable, Hashable, Sendable {
    public typealias ID = String

    public let id: Product.ID
    public let type: Product.ProductType
    public let displayName: String
    public let description: String
    public let price: Decimal
    public let displayPrice: String
    public let isFamilyShareable: Bool
    public let subscription: Product.SubscriptionInfo?
    /// The currency of `price` (ISO 4217).
    let currencyCode: String

    /// A product with these details. The App Store makes products; none load, so
    /// only tests and previews make one.
    init(id: Product.ID, type: Product.ProductType, displayName: String, description: String = "",
                 price: Decimal, displayPrice: String, currencyCode: String = "USD", isFamilyShareable: Bool = false,
                 subscription: Product.SubscriptionInfo? = nil) {
        self.id = id
        self.type = type
        self.displayName = displayName
        self.description = description
        self.price = price
        self.displayPrice = displayPrice
        self.currencyCode = currencyCode
        self.isFamilyShareable = isFamilyShareable
        self.subscription = subscription
    }

    /// The format style that shows `price`, and amounts like it, in the product's currency.
    public var priceFormatStyle: Decimal.FormatStyle.Currency { .currency(code: currencyCode) }

    /// The format style for a subscription period unit ("month").
    public var subscriptionPeriodUnitFormatStyle: Product.SubscriptionPeriod.Unit.FormatStyle { .init() }

    /// The format style for a subscription period ("1 month").
    public var subscriptionPeriodFormatStyle: Product.SubscriptionPeriod.FormatStyle { .init() }

    /// The products with these identifiers that the App Store offers: none.
    public static func products<Identifiers: Collection>(for identifiers: Identifiers) async throws -> [Product]
        where Identifiers.Element == Product.ID {
        reached("Product.products", "the store has no products")
        return []
    }

    /// Nothing can be bought.
    public func purchase(options: Set<Product.PurchaseOption> = []) async throws -> Product.PurchaseResult {
        throw Product.PurchaseError.productUnavailable
    }

    /// The customer's current entitlement to this product: none.
    public var currentEntitlement: VerificationResult<Transaction>? {
        get async { nil }
    }

    /// The latest transaction for this product: none.
    public var latestTransaction: VerificationResult<Transaction>? {
        get async { nil }
    }

    /// The kind of in-app purchase.
    public struct ProductType: RawRepresentable, Equatable, Hashable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }

        public static let consumable = ProductType(rawValue: "Consumable")
        public static let nonConsumable = ProductType(rawValue: "Non-Consumable")
        public static let nonRenewable = ProductType(rawValue: "Non-Renewing Subscription")
        public static let autoRenewable = ProductType(rawValue: "Auto-Renewable Subscription")

        /// The type's name for display.
        public var localizedDescription: String { rawValue }
    }

    /// The result of a purchase.
    public enum PurchaseResult: Equatable, Sendable {
        case success(VerificationResult<Transaction>)
        case userCancelled
        case pending
    }

    /// An option for a purchase (an app account token, a quantity, a promotional offer).
    public struct PurchaseOption: Hashable, Sendable {
        let name: String
        let value: String

        public static func appAccountToken(_ token: UUID) -> PurchaseOption { PurchaseOption(name: "appAccountToken", value: token.uuidString) }
        public static func quantity(_ quantity: Int) -> PurchaseOption { PurchaseOption(name: "quantity", value: String(quantity)) }
        public static func simulatesAskToBuyInSandbox(_ simulatesAskToBuy: Bool) -> PurchaseOption {
            PurchaseOption(name: "simulatesAskToBuyInSandbox", value: String(simulatesAskToBuy))
        }
        public static func custom(key: String, value: String) -> PurchaseOption { PurchaseOption(name: key, value: value) }
        /// Applies a promotional offer with the signature the app's server made for it.
        public static func promotionalOffer(offerID: String, keyID: String, nonce: UUID, signature: Data, timestamp: Int) -> PurchaseOption {
            PurchaseOption(name: "promotionalOffer", value: [offerID, keyID, nonce.uuidString, signature.base64EncodedString(), String(timestamp)].joined(separator: ":"))
        }
    }

    /// The errors a purchase throws.
    public enum PurchaseError: Error, Equatable, Hashable, Sendable {
        case invalidQuantity
        case productUnavailable
        case purchaseNotAllowed
        case ineligibleForOffer
        case invalidOfferIdentifier
        case invalidOfferPrice
        case invalidOfferSignature
        case missingOfferParameters
    }

    /// The loading state of a product a store view shows.
    public enum TaskState: Sendable {
        case loading
        case unavailable
        case success(Product)
        case failure(any Error)
    }

    /// The loading state of the products a view asks for.
    public enum CollectionTaskState: Sendable {
        case loading
        case success([Product], unavailable: [Product.ID])
        case failure(any Error)
    }

    /// The relationships a subscription store shows, relative to the customer's subscription.
    public struct SubscriptionRelationship: OptionSet, Hashable, Sendable {
        public typealias RawValue = Int
        public typealias Element = SubscriptionRelationship
        public typealias ArrayLiteralElement = SubscriptionRelationship
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let upgrade = SubscriptionRelationship(rawValue: 1 << 0)
        public static let downgrade = SubscriptionRelationship(rawValue: 1 << 1)
        public static let crossgrade = SubscriptionRelationship(rawValue: 1 << 2)
        public static let current = SubscriptionRelationship(rawValue: 1 << 3)
        public static let all: SubscriptionRelationship = [.upgrade, .downgrade, .crossgrade, .current]
    }

    /// The length of a subscription period.
    public struct SubscriptionPeriod: Equatable, Hashable, Sendable {
        public let unit: Unit
        public let value: Int

        init(value: Int, unit: Unit) {
            self.value = value
            self.unit = unit
        }

        public static let weekly = SubscriptionPeriod(value: 1, unit: .week)
        public static let monthly = SubscriptionPeriod(value: 1, unit: .month)
        public static let everyTwoMonths = SubscriptionPeriod(value: 2, unit: .month)
        public static let everyThreeMonths = SubscriptionPeriod(value: 3, unit: .month)
        public static let everySixMonths = SubscriptionPeriod(value: 6, unit: .month)
        public static let yearly = SubscriptionPeriod(value: 1, unit: .year)

        /// A unit of time in a subscription period.
        public enum Unit: Int, Equatable, Hashable, Sendable, CaseIterable {
            case day = 0
            case week = 1
            case month = 2
            case year = 3

            /// The unit's name ("Month").
            public var localizedDescription: String {
                switch self {
                case .day: "Day"
                case .week: "Week"
                case .month: "Month"
                case .year: "Year"
                }
            }

            /// Formats a subscription period unit as its lowercase name ("month").
            public struct FormatStyle: Codable, Hashable, Sendable {
                public init() {}
                public func format(_ value: Unit) -> String { value.localizedDescription.lowercased() }
                // The style holds nothing: it encodes as an empty object and decodes from any.
                public init(from decoder: any Decoder) throws {}
                public func encode(to encoder: any Encoder) throws {
                    var container = encoder.singleValueContainer()
                    try container.encode([String: String]())
                }
            }
        }

        /// Formats a subscription period as a count and a unit ("1 month", "3 months").
        public struct FormatStyle: Codable, Hashable, Sendable {
            public init() {}
            public func format(_ value: SubscriptionPeriod) -> String {
                let unit = value.unit.localizedDescription.lowercased()
                return "\(value.value) \(unit)\(value.value == 1 ? "" : "s")"
            }
        }
    }

    /// An introductory or promotional offer on a subscription.
    public struct SubscriptionOffer: Equatable, Hashable, Sendable {
        public let id: String?
        public let type: OfferType
        public let price: Decimal
        public let displayPrice: String
        public let period: SubscriptionPeriod
        public let periodCount: Int
        public let paymentMode: PaymentMode

        /// An offer with these details. The App Store makes offers; none load, so
        /// only tests and previews make one.
        init(id: String?, type: OfferType, price: Decimal, displayPrice: String, period: SubscriptionPeriod,
                     periodCount: Int, paymentMode: PaymentMode) {
            self.id = id
            self.type = type
            self.price = price
            self.displayPrice = displayPrice
            self.period = period
            self.periodCount = periodCount
            self.paymentMode = paymentMode
        }

        public struct OfferType: RawRepresentable, Equatable, Hashable, Sendable {
            public let rawValue: String
            public init(rawValue: String) { self.rawValue = rawValue }
            public static let introductory = OfferType(rawValue: "introductory")
            public static let promotional = OfferType(rawValue: "promotional")
            public static let winBack = OfferType(rawValue: "winBack")
        }

        public struct PaymentMode: RawRepresentable, Equatable, Hashable, Sendable {
            public let rawValue: String
            public init(rawValue: String) { self.rawValue = rawValue }
            public static let freeTrial = PaymentMode(rawValue: "freeTrial")
            public static let payAsYouGo = PaymentMode(rawValue: "payAsYouGo")
            public static let payUpFront = PaymentMode(rawValue: "payUpFront")
        }
    }

    /// The subscription details of an auto-renewable product.
    public struct SubscriptionInfo: Equatable, Hashable, Sendable {
        public let subscriptionGroupID: String
        public let subscriptionPeriod: Product.SubscriptionPeriod
        public let groupLevel: Int
        public let groupDisplayName: String
        public let introductoryOffer: Product.SubscriptionOffer?
        public let promotionalOffers: [Product.SubscriptionOffer]
        /// The win-back offers for customers whose subscription lapsed.
        public let winBackOffers: [Product.SubscriptionOffer]

        init(subscriptionGroupID: String, subscriptionPeriod: Product.SubscriptionPeriod, groupLevel: Int = 1,
                     groupDisplayName: String = "", introductoryOffer: Product.SubscriptionOffer? = nil,
                     promotionalOffers: [Product.SubscriptionOffer] = [],
                     winBackOffers: [Product.SubscriptionOffer] = []) {
            self.winBackOffers = winBackOffers
            self.subscriptionGroupID = subscriptionGroupID
            self.subscriptionPeriod = subscriptionPeriod
            self.groupLevel = groupLevel
            self.groupDisplayName = groupDisplayName
            self.introductoryOffer = introductoryOffer
            self.promotionalOffers = promotionalOffers
        }

        /// Whether the customer can take the introductory offer: never, where
        /// nothing can be bought.
        public var isEligibleForIntroOffer: Bool {
            get async { false }
        }

        public static func isEligibleForIntroOffer(for groupID: String) async -> Bool { false }

        /// The statuses of this subscription for the customer and their family: none.
        public var status: [Product.SubscriptionInfo.Status] {
            get async throws { [] }
        }

        /// The statuses of a subscription group: none.
        public static func status(for groupID: String) async throws -> [Product.SubscriptionInfo.Status] { [] }

        /// The renewal state of a subscription.
        public struct RenewalState: RawRepresentable, Equatable, Hashable, Sendable {
            public let rawValue: Int
            public init(rawValue: Int) { self.rawValue = rawValue }
            public static let subscribed = RenewalState(rawValue: 1)
            public static let expired = RenewalState(rawValue: 2)
            public static let inBillingRetryPeriod = RenewalState(rawValue: 3)
            public static let inGracePeriod = RenewalState(rawValue: 4)
            public static let revoked = RenewalState(rawValue: 5)

            public var localizedDescription: String {
                switch self {
                case .subscribed: "Subscribed"
                case .expired: "Expired"
                case .inBillingRetryPeriod: "In Billing Retry Period"
                case .inGracePeriod: "In Grace Period"
                case .revoked: "Revoked"
                default: "Unknown"
                }
            }
        }

        /// Renewal details of a subscription.
        public struct RenewalInfo: Equatable, Hashable, Sendable {
            public let originalTransactionID: UInt64
            public let currentProductID: String
            public let willAutoRenew: Bool
            public let autoRenewPreference: String?
            public let renewalDate: Date?
            public let isInBillingRetry: Bool
            public let gracePeriodExpirationDate: Date?
            /// The win-back offers the customer may take: the App Store names them, so none here.
            public var eligibleWinBackOfferIDs: [String] { [] }
        }

        /// The renewal state, transaction and renewal details of a subscription.
        public struct Status: Equatable, Hashable, Sendable {
            public let state: RenewalState
            public let transaction: VerificationResult<Transaction>
            public let renewalInfo: VerificationResult<RenewalInfo>

            /// Never has an element, and like iOS never ends.
            public static var updates: Statuses { Statuses() }
            public struct Statuses: AsyncSequence, Sendable {
                public struct AsyncIterator: AsyncIteratorProtocol {
                    public mutating func next() async -> Product.SubscriptionInfo.Status? { await forever(); return nil }
                }
                public func makeAsyncIterator() -> AsyncIterator { AsyncIterator() }
            }

            /// All subscription statuses for the customer: none.
            public static var all: AsyncStream<(groupID: String, statuses: [Product.SubscriptionInfo.Status])> {
                AsyncStream { $0.finish() }
            }
        }
    }
}

extension Product.SubscriptionPeriod.Unit.FormatStyle: Foundation.FormatStyle {}
extension Product.SubscriptionPeriod.FormatStyle: Foundation.FormatStyle {}
extension Product.SubscriptionPeriod.Unit {
    public func formatted<S: Foundation.FormatStyle>(_ style: S) -> S.FormatOutput where S.FormatInput == Self { style.format(self) }
}
extension Product.SubscriptionPeriod {
    public func formatted<S: Foundation.FormatStyle>(_ style: S) -> S.FormatOutput where S.FormatInput == Self { style.format(self) }
}

extension Product {
    @MainActor public func purchase(confirmIn scene: some UIScene, options: Set<Product.PurchaseOption> = []) async throws -> Product.PurchaseResult {
        try await purchase(options: options)
    }
}

/// The renewal state of a subscription.
public typealias RenewalState = Product.SubscriptionInfo.RenewalState
/// Renewal details of a subscription.
public typealias RenewalInfo = Product.SubscriptionInfo.RenewalInfo
