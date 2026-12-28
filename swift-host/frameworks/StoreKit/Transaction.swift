import Foundation
import FoundationNetworking
import UIKit

/// The result of StoreKit verifying a signed value (a transaction, renewal details, the app
/// transaction).
public enum VerificationResult<SignedType> {
    case unverified(SignedType, VerificationResult<SignedType>.VerificationError)
    case verified(SignedType)

    /// The reason StoreKit couldn't verify a value.
    public enum VerificationError: Error, Equatable, Hashable, Sendable {
        case revokedCertificate
        case invalidCertificateChain
        case invalidDeviceVerification
        case invalidEncoding
        case invalidSignature
        case missingRequiredProperties
    }

    /// The verified value; throws the verification error for an unverified one.
    public var payloadValue: SignedType {
        get throws {
            switch self {
            case .verified(let value): return value
            case .unverified(_, let error): throw error
            }
        }
    }

    /// The value, whether or not StoreKit verified it.
    public var unsafePayloadValue: SignedType {
        switch self {
        case .verified(let value), .unverified(let value, _): return value
        }
    }

    /// The signed value as a JSON web signature. Nothing is signed, so it is empty.
    public var jwsRepresentation: String { "" }
}

extension VerificationResult: Sendable where SignedType: Sendable {}
extension VerificationResult: Equatable where SignedType: Equatable {}
extension VerificationResult: Hashable where SignedType: Hashable {}

/// A purchase the customer made in the app.
public struct Transaction: Identifiable, Equatable, Hashable, Sendable {
    public let id: UInt64
    public let originalID: UInt64
    public let productID: String
    public let productType: Product.ProductType
    public let subscriptionGroupID: String?
    public let appBundleID: String
    public let purchaseDate: Date
    public let originalPurchaseDate: Date
    public let expirationDate: Date?
    public let purchasedQuantity: Int
    public let isUpgraded: Bool
    public let ownershipType: OwnershipType
    public let signedDate: Date
    public let revocationDate: Date?
    public let revocationReason: RevocationReason?
    public let appAccountToken: UUID?
    public let environment: AppStore.Environment
    /// What the customer paid, in `currency`: nil when the App Store didn't say.
    public let price: Decimal?
    /// The currency of `price`.
    public let currency: Locale.Currency?
    /// The offer the purchase redeemed, if any.
    public let offer: Offer?
    /// Why the transaction happened.
    public let reason: Reason
    /// The App Store country the purchase was made in.
    public let storefront: Storefront
    /// The three-letter code of `storefront`'s country ("USA").
    @available(*, deprecated, renamed: "storefront.countryCode")
    public var storefrontCountryCode: String { storefront.countryCode }

    /// The ISO 4217 code of `currency`.
    public var currencyCode: String? { currency?.identifier }
    /// The type of `offer`.
    public var offerType: OfferType? { offer?.type }
    /// The identifier of `offer`.
    public var offerID: String? { offer?.id }
    /// `environment` as its raw string ("Production").
    public var environmentStringRepresentation: String { environment.rawValue }
    /// The payment mode of `offer`, as its raw string.
    public var offerPaymentModeStringRepresentation: String? { offer?.paymentMode?.rawValue }

    /// A transaction with these details. Only the App Store makes transactions; none
    /// exist, so only tests make one.
    init(id: UInt64, productID: String, productType: Product.ProductType, purchaseDate: Date,
                 expirationDate: Date? = nil, purchasedQuantity: Int = 1, subscriptionGroupID: String? = nil,
                 revocationDate: Date? = nil, revocationReason: RevocationReason? = nil, storefront: String = "USA") {
        self.id = id
        self.originalID = id
        self.productID = productID
        self.productType = productType
        self.subscriptionGroupID = subscriptionGroupID
        self.appBundleID = ""
        self.purchaseDate = purchaseDate
        self.originalPurchaseDate = purchaseDate
        self.expirationDate = expirationDate
        self.purchasedQuantity = purchasedQuantity
        self.isUpgraded = false
        self.ownershipType = .purchased
        self.signedDate = purchaseDate
        self.revocationDate = revocationDate
        self.revocationReason = revocationReason
        self.appAccountToken = nil
        self.environment = .production
        self.price = nil
        self.currency = nil
        self.offer = nil
        self.reason = .purchase
        self.storefront = Storefront(countryCode: storefront, id: "")
    }

    /// The kind of offer a transaction redeemed.
    public struct OfferType: RawRepresentable, Equatable, Hashable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let introductory = OfferType(rawValue: 1)
        public static let promotional = OfferType(rawValue: 2)
        public static let code = OfferType(rawValue: 3)
        public static let winBack = OfferType(rawValue: 4)
    }

    /// How the customer pays for an offer.
    public struct OfferPaymentMode: RawRepresentable, Equatable, Hashable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public static let freeTrial = OfferPaymentMode(rawValue: "FREE_TRIAL")
        public static let payAsYouGo = OfferPaymentMode(rawValue: "PAY_AS_YOU_GO")
        public static let payUpFront = OfferPaymentMode(rawValue: "PAY_UP_FRONT")
        public static let oneTime = OfferPaymentMode(rawValue: "ONE_TIME")
    }

    /// The offer a transaction redeemed.
    public struct Offer: Equatable, Hashable, Sendable {
        public let id: String?
        public let type: OfferType
        public let paymentMode: OfferPaymentMode?
        /// How long the offer lasts, for a subscription offer.
        public let period: Product.SubscriptionPeriod?
        init(id: String?, type: OfferType, paymentMode: OfferPaymentMode?, period: Product.SubscriptionPeriod? = nil) {
            self.id = id
            self.type = type
            self.paymentMode = paymentMode
            self.period = period
        }
    }

    /// Why a transaction happened: a purchase, or the renewal of a subscription.
    public struct Reason: RawRepresentable, Equatable, Hashable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public static let purchase = Reason(rawValue: "PURCHASE")
        public static let renewal = Reason(rawValue: "RENEWAL")
    }

    /// Tells the App Store the app delivered the purchase. Nothing is waiting.
    public func finish() async {}

    /// The transaction's JSON. Nothing is signed, so it is empty.
    public var jsonRepresentation: Data { Data() }

    /// Has no element. The sequence of updates, like iOS's, never ends.
    public struct Transactions: AsyncSequence, Sendable {
        let waits: Bool
        public struct AsyncIterator: AsyncIteratorProtocol {
            let waits: Bool
            public mutating func next() async -> VerificationResult<Transaction>? {
                if waits { await forever() }
                return nil
            }
        }
        public func makeAsyncIterator() -> AsyncIterator { AsyncIterator(waits: waits) }
    }

    /// Transactions made outside the app or on another device, as they arrive.
    public static var updates: Transactions { Transactions(waits: true) }
    /// Every transaction the customer made in the app.
    public static var all: Transactions { Transactions(waits: false) }
    /// The transactions that entitle the customer to products now.
    public static var currentEntitlements: Transactions {
        reached("Transaction.currentEntitlements", "there are no purchases")
        return Transactions(waits: false)
    }
    /// Transactions the app hasn't finished.
    public static var unfinished: Transactions { Transactions(waits: false) }

    /// The transactions that entitle the customer to one product now.
    public static func currentEntitlements(for productID: String) -> Transactions { Transactions(waits: false) }
    /// All transactions for one product.
    public static func all(for productID: String) -> Transactions { Transactions(waits: false) }

    /// The transaction that entitles the customer to a product: none.
    public static func currentEntitlement(for productID: String) async -> VerificationResult<Transaction>? {
        reached("Transaction.currentEntitlement", "there are no purchases")
        return nil
    }

    /// The customer's latest transaction for a product: none.
    public static func latest(for productID: String) async -> VerificationResult<Transaction>? { nil }

    /// Asks the App Store for a refund of a transaction. There is no App Store, so
    /// this throws `RefundRequestError.failed`.
    @MainActor
    public static func beginRefundRequest(for transactionID: UInt64, in scene: UIWindowScene) async throws -> RefundRequestStatus {
        throw RefundRequestError.failed
    }

    /// Asks the App Store for a refund of this transaction (throws).
    @MainActor
    public func beginRefundRequest(in scene: UIWindowScene) async throws -> RefundRequestStatus {
        throw RefundRequestError.failed
    }

    /// Whether the customer bought the product or a family member shared it.
    public struct OwnershipType: RawRepresentable, Equatable, Hashable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public static let purchased = OwnershipType(rawValue: "PURCHASED")
        public static let familyShared = OwnershipType(rawValue: "FAMILY_SHARED")
    }

    /// Why the App Store refunded or revoked a transaction.
    public struct RevocationReason: RawRepresentable, Equatable, Hashable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let developerIssue = RevocationReason(rawValue: 1)
        public static let other = RevocationReason(rawValue: 0)

        public var localizedDescription: String {
            self == .developerIssue ? "Developer issue" : "Other"
        }
    }

    /// How a refund request ended.
    public enum RefundRequestStatus: Equatable, Hashable, Sendable {
        case success
        case userCancelled
    }

    /// Why a refund request failed.
    public enum RefundRequestError: Error, Equatable, Hashable, Sendable {
        case duplicateRequest
        case failed
    }
}

/// The App Store: syncing purchases, the review prompt, managing subscriptions.
public enum AppStore {
    /// The server environment a transaction comes from.
    public struct Environment: RawRepresentable, Equatable, Hashable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public static let production = Environment(rawValue: "Production")
        public static let sandbox = Environment(rawValue: "Sandbox")
        public static let xcode = Environment(rawValue: "Xcode")
    }

    public static var canMakePayments: Bool { true }

    public static func sync() async throws { reached("AppStore.sync", "there are no purchases to restore") }

    @MainActor public static func requestReview(in scene: UIWindowScene) { askForReview() }

    /// Shows the App Store's subscription management. None opens.
    @MainActor
    public static func showManageSubscriptions(in scene: UIWindowScene) async throws { reached("AppStore.showManageSubscriptions", "no sheet opens") }

    /// Shows the App Store's subscription management for one group (nothing).
    @MainActor
    public static func showManageSubscriptions(in scene: UIWindowScene, subscriptionGroupID: String) async throws { reached("AppStore.showManageSubscriptions", "no sheet opens") }

    /// Shows the App Store's offer code redemption. None opens, so this throws.
    @MainActor
    public static func presentOfferCodeRedeemSheet(in scene: UIWindowScene) async throws {
        throw StoreKitError.unsupported
    }
}

/// The App Store's signed record of the customer's purchase of the app itself.
public struct AppTransaction: Equatable, Hashable, Sendable {
    public let environment: AppStore.Environment
    public let appVersion: String
    public let originalAppVersion: String
    public let bundleID: String
    public let originalPurchaseDate: Date
    public let signedDate: Date

    /// The app transaction. None is signed here, so this throws.
    public static var shared: VerificationResult<AppTransaction> {
        get async throws { throw StoreKitError.unsupported }
    }

    /// Asks the App Store for the app transaction again (throws).
    public static func refresh() async throws -> VerificationResult<AppTransaction> {
        throw StoreKitError.unsupported
    }
}

/// The errors StoreKit throws.
public enum StoreKitError: Error, Sendable {
    case unknown
    case userCancelled
    case networkError(URLError)
    case systemError(any Error)
    case notAvailableInStorefront
    case notEntitled
    case unsupported
}

/// The App Store of one country. None is signed in to.
public struct Storefront: Identifiable, Equatable, Hashable, Sendable {
    public let countryCode: String
    public let id: String
    public var currency: Locale.Currency? { nil }

    public static var current: Storefront? { get async { nil } }
    public static var updates: Storefronts { Storefronts() }
    public struct Storefronts: AsyncSequence, Sendable {
        public struct AsyncIterator: AsyncIteratorProtocol {
            public mutating func next() async -> Storefront? { await forever(); return nil }
        }
        public func makeAsyncIterator() -> AsyncIterator { AsyncIterator() }
    }
}
