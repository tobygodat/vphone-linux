import Foundation
import UIKit

/// An error from the App Store.
public struct SKError: Error, Hashable, @unchecked Sendable {
    public enum Code: Int, Hashable, Sendable {
        case unknown = 0
        case clientInvalid = 1
        case paymentCancelled = 2
        case paymentInvalid = 3
        case paymentNotAllowed = 4
        case storeProductNotAvailable = 5
        case cloudServicePermissionDenied = 6
        case cloudServiceNetworkConnectionFailed = 7
        case cloudServiceRevoked = 8
        case privacyAcknowledgementRequired = 9
        case unauthorizedRequestData = 10
        case invalidOfferIdentifier = 11
        case invalidSignature = 12
        case missingOfferParams = 13
        case invalidOfferPrice = 14
        case overlayCancelled = 15
        case overlayInvalidConfiguration = 16
        case overlayTimeout = 17
        case ineligibleForOffer = 18
        case unsupportedPlatform = 19
        case overlayPresentedInBackgroundScene = 20
        case paymentMethodBindingConfigurationRequired = 21
    }

    public let code: Code
    /// What the store said about the error, as Foundation's `userInfo`.
    public let userInfo: [String: Any]
    public init(_ code: Code, userInfo: [String: Any] = [:]) {
        self.code = code
        self.userInfo = userInfo
    }
    /// The App Store error an `NSError` of `SKErrorDomain` stands for, as Foundation's bridged
    /// errors are made (SwiftyStoreKit's `SKError(_nsError: error)`); an unknown code reads as
    /// `.unknown`.
    public init(_nsError error: NSError) {
        self.init(Code(rawValue: error.code) ?? .unknown, userInfo: error.userInfo)
    }
    /// The error's code, as Foundation's `errorCode`.
    public var errorCode: Int { code.rawValue }
    public static var errorDomain: String { SKErrorDomain }

    public static func == (lhs: SKError, rhs: SKError) -> Bool { lhs.code == rhs.code }
    public func hash(into hasher: inout Hasher) { hasher.combine(code) }

    public static var unknown: Code { .unknown }
    public static var clientInvalid: Code { .clientInvalid }
    public static var paymentCancelled: Code { .paymentCancelled }
    public static var paymentInvalid: Code { .paymentInvalid }
    public static var paymentNotAllowed: Code { .paymentNotAllowed }
    public static var storeProductNotAvailable: Code { .storeProductNotAvailable }
    public static var cloudServicePermissionDenied: Code { .cloudServicePermissionDenied }
    public static var cloudServiceNetworkConnectionFailed: Code { .cloudServiceNetworkConnectionFailed }
    public static var cloudServiceRevoked: Code { .cloudServiceRevoked }
    public static var privacyAcknowledgementRequired: Code { .privacyAcknowledgementRequired }
    public static var unauthorizedRequestData: Code { .unauthorizedRequestData }
    public static var invalidOfferIdentifier: Code { .invalidOfferIdentifier }
    public static var invalidSignature: Code { .invalidSignature }
    public static var missingOfferParams: Code { .missingOfferParams }
    public static var invalidOfferPrice: Code { .invalidOfferPrice }
    public static var overlayCancelled: Code { .overlayCancelled }
    public static var overlayInvalidConfiguration: Code { .overlayInvalidConfiguration }
    public static var overlayTimeout: Code { .overlayTimeout }
    public static var ineligibleForOffer: Code { .ineligibleForOffer }
    public static var unsupportedPlatform: Code { .unsupportedPlatform }
    public static var overlayPresentedInBackgroundScene: Code { .overlayPresentedInBackgroundScene }
    public static var paymentMethodBindingConfigurationRequired: Code { .paymentMethodBindingConfigurationRequired }
}

/// The domain of App Store errors.
public let SKErrorDomain = "SKErrorDomain"

/// Matches an error against an App Store error code (`catch SKError.paymentCancelled`).
public func ~= (code: SKError.Code, error: any Error) -> Bool {
    (error as? SKError)?.code == code
}

open class SKStoreReviewController: NSObject {
    @MainActor open class func requestReview() { askForReview() }
    @MainActor open class func requestReview(in windowScene: UIWindowScene) { askForReview() }
}

/// What the customer's Apple Music account can do.
public struct SKCloudServiceCapability: OptionSet, Hashable, Sendable {
    public let rawValue: UInt
    public init(rawValue: UInt) { self.rawValue = rawValue }
    public static let musicCatalogPlayback = SKCloudServiceCapability(rawValue: 1 << 0)
    public static let musicCatalogSubscriptionEligible = SKCloudServiceCapability(rawValue: 1 << 1)
    public static let addToCloudMusicLibrary = SKCloudServiceCapability(rawValue: 1 << 8)
}

/// Whether the app may use the customer's Apple Music account.
public enum SKCloudServiceAuthorizationStatus: Int, Sendable {
    case notDetermined = 0
    case denied = 1
    case restricted = 2
    case authorized = 3
}

/// Apple Music without an account, where the person refuses the app.
open class SKCloudServiceController: NSObject {
    public override init() { super.init() }

    nonisolated(unsafe) private static var asked = false
    open class func authorizationStatus() -> SKCloudServiceAuthorizationStatus { asked ? .denied : .notDetermined }
    open class func requestAuthorization(_ handler: @escaping @Sendable (SKCloudServiceAuthorizationStatus) -> Void) {
        reached("SKCloudServiceController.requestAuthorization", "Apple Music is refused")
        asked = true
        DispatchQueue.global().async { handler(.denied) }
    }

    open func requestCapabilities(completionHandler: @escaping @Sendable (SKCloudServiceCapability, (any Error)?) -> Void) {
        DispatchQueue.global().async { completionHandler([], nil) }
    }

    open func requestStorefrontCountryCode(completionHandler: @escaping @Sendable (String?, (any Error)?) -> Void) {
        DispatchQueue.global().async { completionHandler(nil, SKError(.cloudServiceNetworkConnectionFailed)) }
    }

    open func requestStorefrontIdentifier(completionHandler: @escaping @Sendable (String?, (any Error)?) -> Void) {
        DispatchQueue.global().async { completionHandler(nil, SKError(.cloudServiceNetworkConnectionFailed)) }
    }

    open func requestUserToken(forDeveloperToken developerToken: String, completionHandler: @escaping @Sendable (String?, (any Error)?) -> Void) {
        DispatchQueue.global().async { completionHandler(nil, SKError(.cloudServicePermissionDenied)) }
    }
}

/// Where a payment stands. No payment is ever made here.
public enum SKPaymentTransactionState: Int, Sendable {
    case purchasing = 0, purchased, failed, restored, deferred
}

/// Only its names. The host's store sells through `Product`.
open class SKProduct: NSObject {
    public enum PeriodUnit: UInt, Sendable { case day = 0, week, month, year }
}
