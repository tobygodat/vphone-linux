import CoreLocation
@_exported import Foundation

/// What a record can hold.
public protocol CKRecordValueProtocol {}
public typealias CKRecordValue = any CKRecordValueProtocol
extension String: CKRecordValueProtocol {}
extension Bool: CKRecordValueProtocol {}
extension Int: CKRecordValueProtocol {}
extension Int8: CKRecordValueProtocol {}
extension Int16: CKRecordValueProtocol {}
extension Int32: CKRecordValueProtocol {}
extension Int64: CKRecordValueProtocol {}
extension UInt: CKRecordValueProtocol {}
extension UInt8: CKRecordValueProtocol {}
extension UInt16: CKRecordValueProtocol {}
extension UInt32: CKRecordValueProtocol {}
extension UInt64: CKRecordValueProtocol {}
extension Double: CKRecordValueProtocol {}
extension Float: CKRecordValueProtocol {}
extension Date: CKRecordValueProtocol {}
extension Data: CKRecordValueProtocol {}
extension Array: CKRecordValueProtocol where Element: CKRecordValueProtocol {}
extension NSString: CKRecordValueProtocol {}
extension NSNumber: CKRecordValueProtocol {}
extension NSDate: CKRecordValueProtocol {}
extension NSData: CKRecordValueProtocol {}
extension NSArray: CKRecordValueProtocol {}
extension CLLocation: CKRecordValueProtocol {}

public let CKCurrentUserDefaultName = "__defaultOwner__"

public final class CKAsset: NSObject, CKRecordValueProtocol, @unchecked Sendable {
    public let fileURL: URL?
    public init(fileURL: URL) { self.fileURL = fileURL }
}

/// Values of a record by key. `encryptedValues` is another one, so that a plain value and an encrypted one stay apart.
public protocol CKRecordKeyValueSetting: AnyObject {
    subscript(key: String) -> CKRecordValue? { get set }
    func allKeys() -> [String]
    func changedKeys() -> [String]
}
extension CKRecordKeyValueSetting {
    public subscript<Value: CKRecordValueProtocol>(key: String) -> Value? {
        get { self[key] as CKRecordValue? as? Value }
        set { self[key] = newValue as CKRecordValue? }
    }
    public func object(forKey key: String) -> CKRecordValue? { self[key] }
    public func setObject(_ value: CKRecordValue?, forKey key: String) { self[key] = value }
    public func value(forKey key: String) -> Any? { self[key] as CKRecordValue? }
}
private final class Values: CKRecordKeyValueSetting {
    var all: [String: CKRecordValue] = [:]
    var changed: Set<String> = []
    subscript(key: String) -> CKRecordValue? {
        get { all[key] }
        set {
            all[key] = newValue
            changed.insert(key)
        }
    }
    func allKeys() -> [String] { all.keys.sorted() }
    func changedKeys() -> [String] { changed.sorted() }
}

// Foundation on Linux archives only classes at the top level, so these two are not inside CKRecord and CKRecordZone.
public final class CKRecordID: NSObject, NSSecureCoding, NSCopying, @unchecked Sendable {
    public let recordName: String
    public let zoneID: CKRecordZone.ID
    public init(recordName: String = UUID().uuidString, zoneID: CKRecordZone.ID = .default) { (self.recordName, self.zoneID) = (recordName, zoneID) }
    public override func isEqual(_ object: Any?) -> Bool { (object as? CKRecordID).map { $0.recordName == recordName && $0.zoneID == zoneID } ?? false }
    public override var hash: Int { recordName.hashValue ^ zoneID.hash }
    public override var description: String { "<CKRecordID: recordName=\(recordName), zoneID=\(zoneID)>" }
    public static var supportsSecureCoding: Bool { true }
    public init?(coder: NSCoder) {
        guard let name = coder.decodeObject(of: NSString.self, forKey: "RecordName"), let zone = coder.decodeObject(of: CKRecordZone.ID.self, forKey: "ZoneID") else { return nil }
        (recordName, zoneID) = (name as String, zone)
    }
    public func encode(with coder: NSCoder) {
        coder.encode(recordName as NSString, forKey: "RecordName")
        coder.encode(zoneID, forKey: "ZoneID")
    }
    public func copy(with zone: NSZone? = nil) -> Any { self }
}
public final class CKRecordZoneID: NSObject, NSSecureCoding, NSCopying, @unchecked Sendable {
    public static let defaultZoneName = "_defaultZone"
    public static let `default` = CKRecordZoneID()
    public let zoneName, ownerName: String
    public init(zoneName: String = CKRecordZoneID.defaultZoneName, ownerName: String = CKCurrentUserDefaultName) { (self.zoneName, self.ownerName) = (zoneName, ownerName) }
    public override func isEqual(_ object: Any?) -> Bool { (object as? CKRecordZoneID).map { $0.zoneName == zoneName && $0.ownerName == ownerName } ?? false }
    public override var hash: Int { zoneName.hashValue ^ ownerName.hashValue }
    public override var description: String { "<CKRecordZoneID: zoneName=\(zoneName), ownerName=\(ownerName)>" }
    public static var supportsSecureCoding: Bool { true }
    public init?(coder: NSCoder) {
        guard let zone = coder.decodeObject(of: NSString.self, forKey: "ZoneName"), let owner = coder.decodeObject(of: NSString.self, forKey: "OwnerName") else { return nil }
        (zoneName, ownerName) = (zone as String, owner as String)
    }
    public func encode(with coder: NSCoder) {
        coder.encode(zoneName as NSString, forKey: "ZoneName")
        coder.encode(ownerName as NSString, forKey: "OwnerName")
    }
    public func copy(with zone: NSZone? = nil) -> Any { self }
}

open class CKRecord: NSObject, NSSecureCoding, NSCopying, CKRecordKeyValueSetting, @unchecked Sendable {
    public typealias RecordType = String
    public typealias FieldKey = String
    public enum ReferenceAction: UInt, Sendable { case none, deleteSelf }
    public enum SystemType {
        public static let userRecord = "Users", share = "cloudkit.share"
    }
    public enum SystemFieldKey {
        public static let parent = "parent", share = "share", creationDate = "creationDate", creatorUserRecordID = "createdUserRecordName"
        public static let modificationDate = "modificationDate", lastModifiedUserRecordID = "modifiedUserRecordName", recordID = "recordName"
    }

    public typealias ID = CKRecordID
    public final class Reference: NSObject, CKRecordValueProtocol, @unchecked Sendable {
        public let recordID: ID
        public let action: ReferenceAction
        public init(recordID: ID, action: ReferenceAction) { (self.recordID, self.action) = (recordID, action) }
        public convenience init(record: CKRecord, action: ReferenceAction) { self.init(recordID: record.recordID, action: action) }
        public override func isEqual(_ object: Any?) -> Bool { (object as? Reference).map { $0.recordID == recordID && $0.action == action } ?? false }
        public override var hash: Int { recordID.hash }
    }

    public let recordType: RecordType
    public let recordID: ID
    /// The server sets these, so they stay empty.
    open var creationDate: Date? { nil }
    open var modificationDate: Date? { nil }
    open var creatorUserRecordID: ID? { nil }
    open var lastModifiedUserRecordID: ID? { nil }
    open var recordChangeTag: String? { nil }
    open var share: Reference? { nil }
    open var parent: Reference?
    private var values = Values(), encrypted = Values()

    public init(recordType: RecordType, recordID: ID = ID()) { (self.recordType, self.recordID) = (recordType, recordID) }
    public convenience init(recordType: RecordType, zoneID: CKRecordZone.ID) { self.init(recordType: recordType, recordID: ID(zoneID: zoneID)) }
    open func setParent(_ record: CKRecord?) { setParent(record?.recordID) }
    open func setParent(_ recordID: ID?) { parent = recordID.map { Reference(recordID: $0, action: .none) } }

    open subscript(key: String) -> CKRecordValue? {
        get { values[key] }
        set { values[key] = newValue }
    }
    open func allKeys() -> [String] { values.allKeys() }
    open func changedKeys() -> [String] { values.changedKeys() }
    open var encryptedValues: any CKRecordKeyValueSetting { encrypted }

    public class var supportsSecureCoding: Bool { true }
    public required init?(coder: NSCoder) {
        guard let type = coder.decodeObject(of: NSString.self, forKey: "RecordType"), let id = coder.decodeObject(of: ID.self, forKey: "RecordID") else { return nil }
        (recordType, recordID) = (type as String, id)
    }
    open func encode(with coder: NSCoder) { encodeSystemFields(with: coder) }
    open func encodeSystemFields(with coder: NSCoder) {
        coder.encode(recordType as NSString, forKey: "RecordType")
        coder.encode(recordID, forKey: "RecordID")
    }
    open func copy(with zone: NSZone? = nil) -> Any {
        let copy = CKRecord(recordType: recordType, recordID: recordID)
        (copy.values.all, copy.values.changed, copy.encrypted.all, copy.encrypted.changed) = (values.all, values.changed, encrypted.all, encrypted.changed)
        copy.parent = parent
        return copy
    }
}

open class CKRecordZone: NSObject, @unchecked Sendable {
    public typealias ID = CKRecordZoneID
    public struct Capabilities: OptionSet, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let fetchChanges = Self(rawValue: 1), atomic = Self(rawValue: 2), sharing = Self(rawValue: 4), zoneWideSharing = Self(rawValue: 8)
    }
    public let zoneID: ID
    open var capabilities: Capabilities { zoneID == .default ? [] : [.fetchChanges, .atomic, .sharing, .zoneWideSharing] }
    open var share: CKRecord.Reference? { nil }
    public init(zoneID: ID) { self.zoneID = zoneID }
    public convenience init(zoneName: String) { self.init(zoneID: ID(zoneName: zoneName)) }
    open class func `default`() -> CKRecordZone { CKRecordZone(zoneID: .default) }
}

open class CKShare: CKRecord, @unchecked Sendable {
    public enum ParticipantAcceptanceStatus: Int, Sendable { case unknown, pending, accepted, removed }
    public enum ParticipantPermission: Int, Sendable { case unknown, none, readOnly, readWrite }
    public enum ParticipantRole: Int, Sendable { case unknown = 0, owner = 1, administrator = 2, privateUser = 3, publicUser = 4 }
    public enum SystemFieldKey {
        public static let title = "cloudkit.title", thumbnailImageData = "cloudkit.thumbnailImageData", shareType = "cloudkit.type"
    }
    open class Participant: NSObject, @unchecked Sendable {
        public let userIdentity: CKUserIdentity
        public let participantID = UUID().uuidString
        open var role: ParticipantRole
        open var permission: ParticipantPermission
        public let acceptanceStatus: ParticipantAcceptanceStatus
        init(_ role: ParticipantRole, _ permission: ParticipantPermission, _ status: ParticipantAcceptanceStatus) {
            (userIdentity, self.role, self.permission, acceptanceStatus) = (CKUserIdentity(), role, permission, status)
        }
    }
    open class Metadata: NSObject, @unchecked Sendable {
        public let share: CKShare
        public let containerIdentifier: String
        init(_ share: CKShare, _ container: String) { (self.share, containerIdentifier) = (share, container) }
        open var rootRecordID: CKRecord.ID { share.recordID }
        open var hierarchicalRootRecordID: CKRecord.ID? { nil }
        open var rootRecord: CKRecord? { nil }
        open var participantRole: ParticipantRole { .unknown }
        open var participantStatus: ParticipantAcceptanceStatus { .unknown }
        open var participantPermission: ParticipantPermission { .unknown }
        open var ownerIdentity: CKUserIdentity { share.owner.userIdentity }
    }

    open var publicPermission: ParticipantPermission = .none
    open private(set) var participants: [Participant] = [Participant(.owner, .readWrite, .accepted)]
    open var owner: Participant { participants[0] }
    open var currentUserParticipant: Participant? { owner }
    /// The server gives a share its address when it saves it.
    open var url: URL? { nil }
    public convenience init(rootRecord: CKRecord) { self.init(rootRecord: rootRecord, shareID: CKRecord.ID(zoneID: rootRecord.recordID.zoneID)) }
    public init(rootRecord: CKRecord, shareID: CKRecord.ID) { super.init(recordType: CKRecord.SystemType.share, recordID: shareID) }
    public init(recordZoneID: CKRecordZone.ID) {
        super.init(recordType: CKRecord.SystemType.share, recordID: CKRecord.ID(recordName: CKRecordNameZoneWideShare, zoneID: recordZoneID))
    }
    public required init?(coder: NSCoder) { super.init(coder: coder) }
    open func addParticipant(_ participant: Participant) { participants.append(participant) }
    open func removeParticipant(_ participant: Participant) { participants.removeAll { $0 === participant && $0.role != .owner } }
}
public let CKRecordNameZoneWideShare = "cloudkit.zoneshare"

open class CKUserIdentity: NSObject, @unchecked Sendable {
    public final class LookupInfo: NSObject, @unchecked Sendable {
        public let emailAddress, phoneNumber: String?
        public let userRecordID: CKRecord.ID?
        public init(emailAddress: String) { (self.emailAddress, phoneNumber, userRecordID) = (emailAddress, nil, nil) }
        public init(phoneNumber: String) { (emailAddress, self.phoneNumber, userRecordID) = (nil, phoneNumber, nil) }
        public init(userRecordID: CKRecord.ID) { (emailAddress, phoneNumber, self.userRecordID) = (nil, nil, userRecordID) }
    }
    open var userRecordID: CKRecord.ID? { nil }
    open var lookupInfo: LookupInfo? { nil }
    open var nameComponents: PersonNameComponents? { nil }
    open var hasiCloudAccount: Bool { false }
    open var contactIdentifiers: [String] { [] }
}

extension PersonNameComponents {
    /// Names in Western order, whatever the language.
    public struct FormatStyle: Foundation.FormatStyle, Sendable {
        public enum Style: Codable, Hashable, Sendable { case short, medium, long, abbreviated }
        public var style: Style
        public init(style: Style = .medium) { self.style = style }
        public func format(_ value: PersonNameComponents) -> String {
            let parts: [String?] = switch style {
            case .short: [value.nickname ?? value.givenName ?? value.familyName]
            case .medium: [value.givenName, value.familyName]
            case .long: [value.namePrefix, value.givenName, value.middleName, value.familyName, value.nameSuffix]
            case .abbreviated: [value.givenName, value.familyName].map { $0.map { String($0.prefix(1)) } }
            }
            return parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: style == .abbreviated ? "" : " ")
        }
    }
    public func formatted() -> String { formatted(FormatStyle()) }
    public func formatted<S: Foundation.FormatStyle>(_ style: S) -> S.FormatOutput where S.FormatInput == PersonNameComponents { style.format(self) }
}
extension FormatStyle where Self == PersonNameComponents.FormatStyle {
    public static func name(style: PersonNameComponents.FormatStyle.Style) -> Self { Self(style: style) }
}

public final class CKServerChangeToken: NSObject, NSSecureCoding, NSCopying, @unchecked Sendable {
    override init() {}
    public static var supportsSecureCoding: Bool { true }
    public init?(coder: NSCoder) {}
    public func encode(with coder: NSCoder) {}
    public func copy(with zone: NSZone? = nil) -> Any { self }
}
