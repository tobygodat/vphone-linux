@_exported import Foundation

public struct UNNotificationSoundName: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ rawValue: String) { self.rawValue = rawValue }
}
open class UNNotificationSound: NSObject, @unchecked Sendable {
    public static let `default` = UNNotificationSound(), defaultCritical = UNNotificationSound(), defaultRingtone = UNNotificationSound()
    override init() {}
    public init(named name: UNNotificationSoundName) {}
}
public enum UNNotificationInterruptionLevel: UInt, Sendable { case passive, active, timeSensitive, critical }

open class UNNotificationAttachment: NSObject, @unchecked Sendable {
    public let identifier: String
    public let url: URL
    public init(identifier: String, url: URL, options: [AnyHashable: Any]? = nil) throws { (self.identifier, self.url) = (identifier, url) }
}

open class UNNotificationContent: NSObject, @unchecked Sendable {
    fileprivate(set) public var _title = "", _subtitle = "", _body = "", _category = "", _thread = ""
    fileprivate(set) public var _badge: NSNumber?
    fileprivate(set) public var _sound: UNNotificationSound?
    fileprivate(set) public var _userInfo: [AnyHashable: Any] = [:]
    fileprivate(set) public var _attachments: [UNNotificationAttachment] = []
    fileprivate(set) public var _level = UNNotificationInterruptionLevel.active
    fileprivate(set) public var _relevance = 0.0
    public override init() {}
    open var title: String { _title }
    open var subtitle: String { _subtitle }
    open var body: String { _body }
    open var categoryIdentifier: String { _category }
    open var threadIdentifier: String { _thread }
    open var badge: NSNumber? { _badge }
    open var sound: UNNotificationSound? { _sound }
    open var userInfo: [AnyHashable: Any] { _userInfo }
    open var attachments: [UNNotificationAttachment] { _attachments }
    open var interruptionLevel: UNNotificationInterruptionLevel { _level }
    open var relevanceScore: Double { _relevance }

    fileprivate func fill(_ other: UNNotificationContent) {
        (other._title, other._subtitle, other._body, other._category, other._thread) = (_title, _subtitle, _body, _category, _thread)
        (other._badge, other._sound, other._userInfo, other._attachments) = (_badge, _sound, _userInfo, _attachments)
        (other._level, other._relevance) = (_level, _relevance)
    }
    open override func copy() -> Any { let new = UNNotificationContent(); fill(new); return new }
    open override func mutableCopy() -> Any { let new = UNMutableNotificationContent(); fill(new); return new }
}
open class UNMutableNotificationContent: UNNotificationContent, @unchecked Sendable {
    open override var title: String { get { _title } set { _title = newValue } }
    open override var subtitle: String { get { _subtitle } set { _subtitle = newValue } }
    open override var body: String { get { _body } set { _body = newValue } }
    open override var categoryIdentifier: String { get { _category } set { _category = newValue } }
    open override var threadIdentifier: String { get { _thread } set { _thread = newValue } }
    open override var badge: NSNumber? { get { _badge } set { _badge = newValue } }
    open override var sound: UNNotificationSound? { get { _sound } set { _sound = newValue } }
    open override var userInfo: [AnyHashable: Any] { get { _userInfo } set { _userInfo = newValue } }
    open override var attachments: [UNNotificationAttachment] { get { _attachments } set { _attachments = newValue } }
    open override var interruptionLevel: UNNotificationInterruptionLevel { get { _level } set { _level = newValue } }
    open override var relevanceScore: Double { get { _relevance } set { _relevance = newValue } }
}

open class UNNotificationTrigger: NSObject, @unchecked Sendable {
    public let repeats: Bool
    init(repeats: Bool) { self.repeats = repeats }
}
open class UNTimeIntervalNotificationTrigger: UNNotificationTrigger, @unchecked Sendable {
    public let timeInterval: TimeInterval
    public init(timeInterval: TimeInterval, repeats: Bool) {
        precondition(timeInterval > 0, "time interval must be greater than 0")
        precondition(!repeats || timeInterval >= 60, "time interval must be at least 60 if repeating")
        self.timeInterval = timeInterval
        super.init(repeats: repeats)
    }
    open func nextTriggerDate() -> Date? { Date(timeIntervalSinceNow: timeInterval) }
}
open class UNCalendarNotificationTrigger: UNNotificationTrigger, @unchecked Sendable {
    public let dateComponents: DateComponents
    public init(dateMatching dateComponents: DateComponents, repeats: Bool) {
        self.dateComponents = dateComponents
        super.init(repeats: repeats)
    }
    open func nextTriggerDate() -> Date? {
        (dateComponents.calendar ?? .current).nextDate(after: Date(), matching: dateComponents, matchingPolicy: .nextTime)
    }
}

open class UNNotificationRequest: NSObject, @unchecked Sendable {
    public let identifier: String
    public let content: UNNotificationContent
    public let trigger: UNNotificationTrigger?
    public init(identifier: String, content: UNNotificationContent, trigger: UNNotificationTrigger?) {
        (self.identifier, self.content, self.trigger) = (identifier, content.copy() as! UNNotificationContent, trigger)
    }
}
open class UNNotification: NSObject, @unchecked Sendable {
    public let request: UNNotificationRequest
    public let date = Date()
    init(_ request: UNNotificationRequest) { self.request = request }
}
