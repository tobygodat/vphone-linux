import CoreData
import Foundation

open class CKSubscription: NSObject, @unchecked Sendable {
    public typealias ID = String
    public enum SubscriptionType: Int, Sendable { case query = 1, recordZone, database }
    open class NotificationInfo: NSObject, @unchecked Sendable {
        open var alertBody, alertLocalizationKey, title, titleLocalizationKey, subtitle, subtitleLocalizationKey: String?
        open var alertActionLocalizationKey, alertLaunchImage, soundName, category, collapseIDKey: String?
        open var alertLocalizationArgs, titleLocalizationArgs, subtitleLocalizationArgs, desiredKeys: [CKRecord.FieldKey]?
        open var shouldBadge, shouldSendContentAvailable, shouldSendMutableContent: Bool
        public init(alertBody: String? = nil, alertLocalizationKey: String? = nil, alertLocalizationArgs: [CKRecord.FieldKey] = [], title: String? = nil,
                    titleLocalizationKey: String? = nil, titleLocalizationArgs: [CKRecord.FieldKey] = [], subtitle: String? = nil,
                    subtitleLocalizationKey: String? = nil, subtitleLocalizationArgs: [CKRecord.FieldKey] = [], alertActionLocalizationKey: String? = nil,
                    alertLaunchImage: String? = nil, soundName: String? = nil, desiredKeys: [CKRecord.FieldKey] = [], shouldBadge: Bool = false,
                    shouldSendContentAvailable: Bool = false, shouldSendMutableContent: Bool = false, category: String? = nil, collapseIDKey: String? = nil) {
            (self.alertBody, self.alertLocalizationKey, self.alertLocalizationArgs) = (alertBody, alertLocalizationKey, alertLocalizationArgs)
            (self.title, self.titleLocalizationKey, self.titleLocalizationArgs) = (title, titleLocalizationKey, titleLocalizationArgs)
            (self.subtitle, self.subtitleLocalizationKey, self.subtitleLocalizationArgs) = (subtitle, subtitleLocalizationKey, subtitleLocalizationArgs)
            (self.alertActionLocalizationKey, self.alertLaunchImage, self.soundName) = (alertActionLocalizationKey, alertLaunchImage, soundName)
            (self.desiredKeys, self.shouldBadge, self.shouldSendContentAvailable) = (desiredKeys, shouldBadge, shouldSendContentAvailable)
            (self.shouldSendMutableContent, self.category, self.collapseIDKey) = (shouldSendMutableContent, category, collapseIDKey)
        }
    }
    public let subscriptionID: ID
    public let subscriptionType: SubscriptionType
    open var notificationInfo: NotificationInfo?
    init(_ id: ID, _ type: SubscriptionType) { (subscriptionID, subscriptionType) = (id, type) }
}
open class CKQuerySubscription: CKSubscription, @unchecked Sendable {
    public struct Options: OptionSet, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let firesOnRecordCreation = Self(rawValue: 1), firesOnRecordUpdate = Self(rawValue: 2)
        public static let firesOnRecordDeletion = Self(rawValue: 4), firesOnce = Self(rawValue: 8)
    }
    public let recordType: CKRecord.RecordType?
    public let predicate: CoreData.NSPredicate
    public let querySubscriptionOptions: Options
    open var zoneID: CKRecordZone.ID?
    public init(recordType: CKRecord.RecordType, predicate: CoreData.NSPredicate, subscriptionID: ID = UUID().uuidString,
                options: Options = [.firesOnRecordCreation, .firesOnRecordUpdate, .firesOnRecordDeletion]) {
        (self.recordType, self.predicate, querySubscriptionOptions) = (recordType, predicate, options)
        super.init(subscriptionID, .query)
    }
}
open class CKRecordZoneSubscription: CKSubscription, @unchecked Sendable {
    public let zoneID: CKRecordZone.ID
    open var recordType: CKRecord.RecordType?
    public init(zoneID: CKRecordZone.ID, subscriptionID: ID = UUID().uuidString) {
        self.zoneID = zoneID
        super.init(subscriptionID, .recordZone)
    }
}
open class CKDatabaseSubscription: CKSubscription, @unchecked Sendable {
    open var recordType: CKRecord.RecordType?
    public init(subscriptionID: ID = UUID().uuidString) { super.init(subscriptionID, .database) }
}

/// Never made: no push arrives here.
open class CKNotification: NSObject, @unchecked Sendable {
    public enum NotificationType: Int, Sendable { case query = 1, recordZone, readNotification, database }
    open var notificationType: NotificationType { .query }
    open var containerIdentifier: String? { nil }
    open var subscriptionID: CKSubscription.ID? { nil }
    open var subscriptionOwnerUserRecordID: CKRecord.ID? { nil }
    open var isPruned: Bool { false }
    open var alertBody: String? { nil }
    open var alertLocalizationKey: String? { nil }
    open var alertLocalizationArgs: [String]? { nil }
    open var title: String? { nil }
    open var titleLocalizationKey: String? { nil }
    open var titleLocalizationArgs: [String]? { nil }
    open var subtitle: String? { nil }
    open var category: String? { nil }
    public init?(fromRemoteNotificationDictionary dictionary: [AnyHashable: Any]) { return nil }
}
open class CKQueryNotification: CKNotification, @unchecked Sendable {
    public enum Reason: Int, Sendable { case recordCreated = 1, recordUpdated, recordDeleted }
    open var queryNotificationReason: Reason { .recordCreated }
    open var recordFields: [String: Any]? { nil }
    open var recordID: CKRecord.ID? { nil }
    open var databaseScope: CKDatabase.Scope { .private }
}
open class CKRecordZoneNotification: CKNotification, @unchecked Sendable {
    open var recordZoneID: CKRecordZone.ID? { nil }
    open var databaseScope: CKDatabase.Scope { .private }
}
open class CKDatabaseNotification: CKNotification, @unchecked Sendable { open var databaseScope: CKDatabase.Scope { .private } }
