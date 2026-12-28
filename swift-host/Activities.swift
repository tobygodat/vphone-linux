import Foundation

/// What an app was doing, so that another device or a search result can continue it.
public final class NSUserActivity: NSObject {
    public let activityType: String
    public var title: String?
    public var userInfo: [AnyHashable: Any]?
    public var requiredUserInfoKeys: Set<String>?
    public var webpageURL: URL?
    public var referrerURL: URL?
    public var expirationDate: Date?
    public var keywords: Set<String> = []
    public var persistentIdentifier: String?
    public var targetContentIdentifier: String?
    public var needsSave = false
    public var isEligibleForHandoff = true
    public var isEligibleForSearch = false
    public var isEligibleForPublicIndexing = false
    public var isEligibleForPrediction = false

    public init(activityType: String) { self.activityType = activityType }
    public func addUserInfoEntries(from other: [AnyHashable: Any]) { userInfo = (userInfo ?? [:]).merging(other) { $1 } }
    public func becomeCurrent() {}
    public func resignCurrent() {}
    public func invalidate() {}
}

public let NSUserActivityTypeBrowsingWeb = "NSUserActivityTypeBrowsingWeb"

extension View {
    /// Never runs: a check can't hand an activity to the app.
    public func onContinueUserActivity(_ activityType: String, perform action: @escaping (NSUserActivity) -> Void) -> some View { self }

    /// Never runs: nothing outside the app asks what it is doing.
    public func userActivity(_ activityType: String, isActive: Bool = true, _ update: @escaping (NSUserActivity) -> Void) -> some View { self }
    public func userActivity<P>(_ activityType: String, element: P?, _ update: @escaping (P, NSUserActivity) -> Void) -> some View { self }
}
