import CoreData
import Foundation
@_spi(Resources) import SwiftUI

/// Says that a call needs iCloud, and gives the error that an iPhone without an iCloud account gives.
func signedOut(_ call: String) -> CKError {
    let note = "there is no iCloud, so it fails as on an iPhone that is signed out"
    if Thread.isMainThread { MainActor.assumeIsolated { SideEffects.reached(call, note) } } else {
        DispatchQueue.main.async { SideEffects.reached(call, note) }
    }
    return CKError(.notAuthenticated, userInfo: [NSLocalizedDescriptionKey: "This request requires an authenticated account"])
}
/// Answers after the call and away from the main thread, as Apple does.
func later(_ body: @escaping () -> Void) {
    nonisolated(unsafe) let body = body
    DispatchQueue.global().async { body() }
}

public enum CKAccountStatus: Int, Sendable { case couldNotDetermine, available, restricted, noAccount, temporarilyUnavailable }
extension Notification.Name { public static let CKAccountChanged = Notification.Name("CKAccountChangedNotification") }

/// A container on a device where nobody is signed in to iCloud. Nothing is stored or sent.
public final class CKContainer: NSObject, @unchecked Sendable {
    public struct ApplicationPermissions: OptionSet, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let userDiscoverability = Self(rawValue: 1)
    }
    public enum ApplicationPermissionStatus: Int, Sendable { case initialState, couldNotComplete, denied, granted }

    private static let main = CKContainer(identifier: "iCloud.\(Bundle.main.bundleIdentifier ?? "app")")
    public class func `default`() -> CKContainer { main }
    public let containerIdentifier: String?
    public init(identifier: String) { containerIdentifier = identifier }
    public let privateCloudDatabase = CKDatabase(.private), publicCloudDatabase = CKDatabase(.public), sharedCloudDatabase = CKDatabase(.shared)
    public func database(with scope: CKDatabase.Scope) -> CKDatabase {
        switch scope {
        case .public: publicCloudDatabase
        case .private: privateCloudDatabase
        case .shared: sharedCloudDatabase
        }
    }
    public func add(_ operation: CKOperation) { queue.addOperation(operation) }

    public func accountStatus() async throws -> CKAccountStatus {
        _ = signedOut("CKContainer.accountStatus")
        return .noAccount
    }
    public func accountStatus(completionHandler: @escaping @Sendable (CKAccountStatus, (any Error)?) -> Void) {
        _ = signedOut("CKContainer.accountStatus")
        later { completionHandler(.noAccount, nil) }
    }
    public func status(forApplicationPermission permission: ApplicationPermissions,
                       completionHandler: @escaping @Sendable (ApplicationPermissionStatus, (any Error)?) -> Void) {
        let error = signedOut("CKContainer.status")
        later { completionHandler(.couldNotComplete, error) }
    }
    public func applicationPermissionStatus(for permission: ApplicationPermissions) async throws -> ApplicationPermissionStatus { throw signedOut("CKContainer.status") }
    public func requestApplicationPermission(_ permission: ApplicationPermissions,
                                             completionHandler: @escaping @Sendable (ApplicationPermissionStatus, (any Error)?) -> Void) {
        let error = signedOut("CKContainer.requestApplicationPermission")
        later { completionHandler(.couldNotComplete, error) }
    }
    public func requestApplicationPermission(_ permission: ApplicationPermissions) async throws -> ApplicationPermissionStatus {
        throw signedOut("CKContainer.requestApplicationPermission")
    }
    public func fetchUserRecordID(completionHandler: @escaping @Sendable (CKRecord.ID?, (any Error)?) -> Void) {
        let error = signedOut("CKContainer.userRecordID")
        later { completionHandler(nil, error) }
    }
    public func userRecordID() async throws -> CKRecord.ID { throw signedOut("CKContainer.userRecordID") }
    public func userIdentity(forUserRecordID userRecordID: CKRecord.ID) async throws -> CKUserIdentity? { throw signedOut("CKContainer.userIdentity") }
    public func userIdentity(forEmailAddress email: String) async throws -> CKUserIdentity? { throw signedOut("CKContainer.userIdentity") }
    public func userIdentity(forPhoneNumber phoneNumber: String) async throws -> CKUserIdentity? { throw signedOut("CKContainer.userIdentity") }
    public func discoverUserIdentity(withUserRecordID userRecordID: CKRecord.ID, completionHandler: @escaping @Sendable (CKUserIdentity?, (any Error)?) -> Void) {
        let error = signedOut("CKContainer.userIdentity")
        later { completionHandler(nil, error) }
    }
    public func shareParticipant(forEmailAddress email: String) async throws -> CKShare.Participant { throw signedOut("CKContainer.shareParticipant") }
    public func shareParticipant(forPhoneNumber phoneNumber: String) async throws -> CKShare.Participant { throw signedOut("CKContainer.shareParticipant") }
    public func shareParticipant(forUserRecordID userRecordID: CKRecord.ID) async throws -> CKShare.Participant { throw signedOut("CKContainer.shareParticipant") }
    public func shareMetadata(for url: URL) async throws -> CKShare.Metadata { throw signedOut("CKContainer.shareMetadata") }
    public func fetchShareMetadata(with url: URL, completionHandler: @escaping @Sendable (CKShare.Metadata?, (any Error)?) -> Void) {
        let error = signedOut("CKContainer.shareMetadata")
        later { completionHandler(nil, error) }
    }
    @discardableResult public func accept(_ metadata: CKShare.Metadata) async throws -> CKShare { throw signedOut("CKContainer.accept") }
    public func accept(_ metadata: CKShare.Metadata, completionHandler: @escaping @Sendable (CKShare?, (any Error)?) -> Void) {
        let error = signedOut("CKContainer.accept")
        later { completionHandler(nil, error) }
    }
}

let queue = OperationQueue()

open class CKQuery: NSObject, @unchecked Sendable {
    public let recordType: CKRecord.RecordType
    public let predicate: CoreData.NSPredicate
    open var sortDescriptors: [CoreData.NSSortDescriptor]?
    public init(recordType: CKRecord.RecordType, predicate: CoreData.NSPredicate) { (self.recordType, self.predicate) = (recordType, predicate) }
}
