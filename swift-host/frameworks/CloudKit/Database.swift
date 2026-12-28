import Foundation

/// A database without an iCloud account behind it: every request fails with `CKError.notAuthenticated`.
public final class CKDatabase: NSObject, @unchecked Sendable {
    public enum Scope: Int, Sendable { case `public` = 1, `private`, shared }
    public enum DatabaseChange {
        public struct Modification: Hashable, Sendable { public let zoneID: CKRecordZone.ID }
        public struct Deletion: Hashable, Sendable {
            public enum Reason: Sendable { case deleted, purged, encryptedDataReset }
            public let zoneID: CKRecordZone.ID
            public let reason: Reason
            public var purged: Bool { reason == .purged }
        }
    }
    public enum RecordZoneChange {
        public struct Modification: Hashable, Sendable { public let record: CKRecord }
        public struct Deletion: Hashable, Sendable {
            public let recordID: CKRecord.ID
            public let recordType: CKRecord.RecordType
        }
    }

    public let databaseScope: Scope
    init(_ scope: Scope) { databaseScope = scope }
    public func add(_ operation: CKDatabaseOperation) {
        operation.database = self
        queue.addOperation(operation)
    }

    public func record(for recordID: CKRecord.ID) async throws -> CKRecord { throw signedOut("CKDatabase.record") }
    public func fetch(withRecordID recordID: CKRecord.ID, completionHandler: @escaping @Sendable (CKRecord?, (any Error)?) -> Void) {
        let error = signedOut("CKDatabase.record")
        later { completionHandler(nil, error) }
    }
    public func save(_ record: CKRecord) async throws -> CKRecord { throw signedOut("CKDatabase.save") }
    public func save(_ record: CKRecord, completionHandler: @escaping @Sendable (CKRecord?, (any Error)?) -> Void) {
        let error = signedOut("CKDatabase.save")
        later { completionHandler(nil, error) }
    }
    @discardableResult public func deleteRecord(withID recordID: CKRecord.ID) async throws -> CKRecord.ID { throw signedOut("CKDatabase.deleteRecord") }
    public func delete(withRecordID recordID: CKRecord.ID, completionHandler: @escaping @Sendable (CKRecord.ID?, (any Error)?) -> Void) {
        let error = signedOut("CKDatabase.deleteRecord")
        later { completionHandler(nil, error) }
    }
    public func allRecordZones() async throws -> [CKRecordZone] { throw signedOut("CKDatabase.allRecordZones") }
    public func fetchAllRecordZones(completionHandler: @escaping @Sendable ([CKRecordZone]?, (any Error)?) -> Void) {
        let error = signedOut("CKDatabase.allRecordZones")
        later { completionHandler(nil, error) }
    }
    public func recordZone(for zoneID: CKRecordZone.ID) async throws -> CKRecordZone { throw signedOut("CKDatabase.recordZone") }
    public func fetch(withRecordZoneID zoneID: CKRecordZone.ID, completionHandler: @escaping @Sendable (CKRecordZone?, (any Error)?) -> Void) {
        let error = signedOut("CKDatabase.recordZone")
        later { completionHandler(nil, error) }
    }
    public func save(_ zone: CKRecordZone) async throws -> CKRecordZone { throw signedOut("CKDatabase.save") }
    public func save(_ zone: CKRecordZone, completionHandler: @escaping @Sendable (CKRecordZone?, (any Error)?) -> Void) {
        let error = signedOut("CKDatabase.save")
        later { completionHandler(nil, error) }
    }
    @discardableResult public func deleteRecordZone(withID zoneID: CKRecordZone.ID) async throws -> CKRecordZone.ID { throw signedOut("CKDatabase.deleteRecordZone") }
    public func delete(withRecordZoneID zoneID: CKRecordZone.ID, completionHandler: @escaping @Sendable (CKRecordZone.ID?, (any Error)?) -> Void) {
        let error = signedOut("CKDatabase.deleteRecordZone")
        later { completionHandler(nil, error) }
    }
    public func allSubscriptions() async throws -> [CKSubscription] { throw signedOut("CKDatabase.allSubscriptions") }
    public func fetchAllSubscriptions(completionHandler: @escaping @Sendable ([CKSubscription]?, (any Error)?) -> Void) {
        let error = signedOut("CKDatabase.allSubscriptions")
        later { completionHandler(nil, error) }
    }
    public func subscription(for subscriptionID: CKSubscription.ID) async throws -> CKSubscription { throw signedOut("CKDatabase.subscription") }
    public func fetch(withSubscriptionID subscriptionID: CKSubscription.ID, completionHandler: @escaping @Sendable (CKSubscription?, (any Error)?) -> Void) {
        let error = signedOut("CKDatabase.subscription")
        later { completionHandler(nil, error) }
    }
    public func save(_ subscription: CKSubscription) async throws -> CKSubscription { throw signedOut("CKDatabase.save") }
    public func save(_ subscription: CKSubscription, completionHandler: @escaping @Sendable (CKSubscription?, (any Error)?) -> Void) {
        let error = signedOut("CKDatabase.save")
        later { completionHandler(nil, error) }
    }
    @discardableResult public func deleteSubscription(withID subscriptionID: CKSubscription.ID) async throws -> CKSubscription.ID { throw signedOut("CKDatabase.deleteSubscription") }
    public func delete(withSubscriptionID subscriptionID: CKSubscription.ID, completionHandler: @escaping @Sendable (CKSubscription.ID?, (any Error)?) -> Void) {
        let error = signedOut("CKDatabase.deleteSubscription")
        later { completionHandler(nil, error) }
    }
    public func perform(_ query: CKQuery, inZoneWith zoneID: CKRecordZone.ID?) async throws -> [CKRecord] { throw signedOut("CKDatabase.perform") }
    public func perform(_ query: CKQuery, inZoneWith zoneID: CKRecordZone.ID?, completionHandler: @escaping @Sendable ([CKRecord]?, (any Error)?) -> Void) {
        let error = signedOut("CKDatabase.perform")
        later { completionHandler(nil, error) }
    }

    public func records(
        for ids: [CKRecord.ID], desiredKeys: [CKRecord.FieldKey]? = nil
    ) async throws -> [CKRecord.ID: Result<CKRecord, any Error>] { throw signedOut("CKDatabase.records") }
    public func fetch(
        withRecordIDs recordIDs: [CKRecord.ID], desiredKeys: [CKRecord.FieldKey]? = nil,
        completionHandler: @escaping @Sendable (Result<[CKRecord.ID: Result<CKRecord, any Error>], any Error>) -> Void
    ) {
        let error = signedOut("CKDatabase.records")
        later { completionHandler(.failure(error)) }
    }

    public func records(
        matching query: CKQuery, inZoneWith zoneID: CKRecordZone.ID? = nil, desiredKeys: [CKRecord.FieldKey]? = nil, resultsLimit: Int = CKQueryOperation.maximumResults
    ) async throws -> (matchResults: [(CKRecord.ID, Result<CKRecord, any Error>)], queryCursor: CKQueryOperation.Cursor?) { throw signedOut("CKDatabase.records") }
    public func fetch(
        withQuery query: CKQuery, inZoneWith zoneID: CKRecordZone.ID? = nil, desiredKeys: [CKRecord.FieldKey]? = nil, resultsLimit: Int = CKQueryOperation.maximumResults,
        completionHandler: @escaping @Sendable (Result<(matchResults: [(CKRecord.ID, Result<CKRecord, any Error>)], queryCursor: CKQueryOperation.Cursor?), any Error>) -> Void
    ) {
        let error = signedOut("CKDatabase.records")
        later { completionHandler(.failure(error)) }
    }

    public func records(
        continuingMatchFrom queryCursor: CKQueryOperation.Cursor, desiredKeys: [CKRecord.FieldKey]? = nil, resultsLimit: Int = CKQueryOperation.maximumResults
    ) async throws -> (matchResults: [(CKRecord.ID, Result<CKRecord, any Error>)], queryCursor: CKQueryOperation.Cursor?) { throw signedOut("CKDatabase.records") }
    public func fetch(
        withCursor queryCursor: CKQueryOperation.Cursor, desiredKeys: [CKRecord.FieldKey]? = nil, resultsLimit: Int = CKQueryOperation.maximumResults,
        completionHandler: @escaping @Sendable (Result<(matchResults: [(CKRecord.ID, Result<CKRecord, any Error>)], queryCursor: CKQueryOperation.Cursor?), any Error>) -> Void
    ) {
        let error = signedOut("CKDatabase.records")
        later { completionHandler(.failure(error)) }
    }

    @discardableResult public func modifyRecords(
        saving recordsToSave: [CKRecord], deleting recordIDsToDelete: [CKRecord.ID], savePolicy: CKModifyRecordsOperation.RecordSavePolicy = .ifServerRecordUnchanged, atomically: Bool = true
    ) async throws -> (saveResults: [CKRecord.ID: Result<CKRecord, any Error>], deleteResults: [CKRecord.ID: Result<Void, any Error>]) { throw signedOut("CKDatabase.modifyRecords") }
    public func modifyRecords(
        saving recordsToSave: [CKRecord], deleting recordIDsToDelete: [CKRecord.ID], savePolicy: CKModifyRecordsOperation.RecordSavePolicy = .ifServerRecordUnchanged, atomically: Bool = true,
        completionHandler: @escaping @Sendable (Result<(saveResults: [CKRecord.ID: Result<CKRecord, any Error>], deleteResults: [CKRecord.ID: Result<Void, any Error>]), any Error>) -> Void
    ) {
        let error = signedOut("CKDatabase.modifyRecords")
        later { completionHandler(.failure(error)) }
    }

    public func recordZones(
        for ids: [CKRecordZone.ID]
    ) async throws -> [CKRecordZone.ID: Result<CKRecordZone, any Error>] { throw signedOut("CKDatabase.recordZones") }
    public func fetch(
        withRecordZoneIDs zoneIDs: [CKRecordZone.ID],
        completionHandler: @escaping @Sendable (Result<[CKRecordZone.ID: Result<CKRecordZone, any Error>], any Error>) -> Void
    ) {
        let error = signedOut("CKDatabase.recordZones")
        later { completionHandler(.failure(error)) }
    }

    @discardableResult public func modifyRecordZones(
        saving recordZonesToSave: [CKRecordZone], deleting recordZoneIDsToDelete: [CKRecordZone.ID]
    ) async throws -> (saveResults: [CKRecordZone.ID: Result<CKRecordZone, any Error>], deleteResults: [CKRecordZone.ID: Result<Void, any Error>]) { throw signedOut("CKDatabase.modifyRecordZones") }
    public func modifyRecordZones(
        saving recordZonesToSave: [CKRecordZone], deleting recordZoneIDsToDelete: [CKRecordZone.ID],
        completionHandler: @escaping @Sendable (Result<(saveResults: [CKRecordZone.ID: Result<CKRecordZone, any Error>], deleteResults: [CKRecordZone.ID: Result<Void, any Error>]), any Error>) -> Void
    ) {
        let error = signedOut("CKDatabase.modifyRecordZones")
        later { completionHandler(.failure(error)) }
    }

    public func subscriptions(
        for ids: [CKSubscription.ID]
    ) async throws -> [CKSubscription.ID: Result<CKSubscription, any Error>] { throw signedOut("CKDatabase.subscriptions") }
    public func fetch(
        withSubscriptionIDs subscriptionIDs: [CKSubscription.ID],
        completionHandler: @escaping @Sendable (Result<[CKSubscription.ID: Result<CKSubscription, any Error>], any Error>) -> Void
    ) {
        let error = signedOut("CKDatabase.subscriptions")
        later { completionHandler(.failure(error)) }
    }

    @discardableResult public func modifySubscriptions(
        saving subscriptionsToSave: [CKSubscription], deleting subscriptionIDsToDelete: [CKSubscription.ID]
    ) async throws -> (saveResults: [CKSubscription.ID: Result<CKSubscription, any Error>], deleteResults: [CKSubscription.ID: Result<Void, any Error>]) { throw signedOut("CKDatabase.modifySubscriptions") }
    public func modifySubscriptions(
        saving subscriptionsToSave: [CKSubscription], deleting subscriptionIDsToDelete: [CKSubscription.ID],
        completionHandler: @escaping @Sendable (Result<(saveResults: [CKSubscription.ID: Result<CKSubscription, any Error>], deleteResults: [CKSubscription.ID: Result<Void, any Error>]), any Error>) -> Void
    ) {
        let error = signedOut("CKDatabase.modifySubscriptions")
        later { completionHandler(.failure(error)) }
    }

    public func databaseChanges(
        since changeToken: CKServerChangeToken?, resultsLimit: Int? = nil
    ) async throws -> (modifications: [DatabaseChange.Modification], deletions: [DatabaseChange.Deletion], changeToken: CKServerChangeToken, moreComing: Bool) { throw signedOut("CKDatabase.databaseChanges") }
    public func fetchDatabaseChanges(
        since changeToken: CKServerChangeToken?, resultsLimit: Int? = nil,
        completionHandler: @escaping @Sendable (Result<(modifications: [DatabaseChange.Modification], deletions: [DatabaseChange.Deletion], changeToken: CKServerChangeToken, moreComing: Bool), any Error>) -> Void
    ) {
        let error = signedOut("CKDatabase.databaseChanges")
        later { completionHandler(.failure(error)) }
    }

    public func recordZoneChanges(
        inZoneWith zoneID: CKRecordZone.ID, since changeToken: CKServerChangeToken?, desiredKeys: [CKRecord.FieldKey]? = nil, resultsLimit: Int? = nil
    ) async throws -> (modificationResultsByID: [CKRecord.ID: Result<RecordZoneChange.Modification, any Error>], deletions: [RecordZoneChange.Deletion], changeToken: CKServerChangeToken, moreComing: Bool) { throw signedOut("CKDatabase.recordZoneChanges") }
    public func fetchRecordZoneChanges(
        inZoneWith zoneID: CKRecordZone.ID, since changeToken: CKServerChangeToken?, desiredKeys: [CKRecord.FieldKey]? = nil, resultsLimit: Int? = nil,
        completionHandler: @escaping @Sendable (Result<(modificationResultsByID: [CKRecord.ID: Result<RecordZoneChange.Modification, any Error>], deletions: [RecordZoneChange.Deletion], changeToken: CKServerChangeToken, moreComing: Bool), any Error>) -> Void
    ) {
        let error = signedOut("CKDatabase.recordZoneChanges")
        later { completionHandler(.failure(error)) }
    }
}
