"""Check apps that keep records in iCloud, on Linux."""

import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
with patch.object(sys, "path", [str(ROOT / "swift-host"), *sys.path]):
    from support import Support

SOURCE = """import SwiftUI
import CloudKit

struct Root: View {
    @State private var said = "ready"
    private let container = CKContainer(identifier: "iCloud.com.example.notes")
    private var zone: CKRecordZone.ID { CKRecordZone.ID(zoneName: "Notes", ownerName: CKCurrentUserDefaultName) }

    private func note() -> CKRecord {
        let record = CKRecord(recordType: "Note", recordID: CKRecord.ID(recordName: "one", zoneID: zone))
        record["title"] = "Milk"
        record["count"] = 2
        record["done"] = true as CKRecordValue
        record["tags"] = ["a", "b"] as CKRecordValue
        record.encryptedValues["secret"] = "key"
        record["list"] = CKRecord.Reference(recordID: CKRecord.ID(recordName: "home", zoneID: zone), action: .deleteSelf)
        return record
    }
    private func attempt(_ body: @escaping () async throws -> Void) {
        Task {
            do {
                try await body()
                said = "worked"
            } catch let error as CKError where error.code == .notAuthenticated {
                said = "signed out \\((error as NSError).domain) \\((error as NSError).code) \\(error.localizedDescription)"
            } catch { said = "\\(error)" }
        }
    }
    var body: some View { VStack {
        Text(said)
        Button("Record") {
            let record = note(), title: String? = record["title"]
            let list = record["list"] as? CKRecord.Reference
            let secret = record.encryptedValues["secret"] as? String ?? "", plain = record["secret"] as? String ?? "none"
            said = "\\(title ?? "") \\(record["count"] as? Int ?? 0) \\(record["done"] as? Bool ?? false) \\(record["tags"] as? [String] ?? []) \\(list?.recordID.recordName ?? "") \\(secret) \\(plain)"
        }
        Button("Same") {
            let ids: Set = [note().recordID, note().recordID]
            let archive = NSKeyedArchiver(requiringSecureCoding: true)
            note().encodeSystemFields(with: archive)
            archive.finishEncoding()
            let coder = try? NSKeyedUnarchiver(forReadingFrom: archive.encodedData)
            let back = coder.flatMap { CKRecord(coder: $0) }
            said = "\\(ids.count) \\(back?.recordID == note().recordID) \\(back?.recordType ?? "none")"
        }
        Button("Name") {
            var name = PersonNameComponents()
            (name.givenName, name.familyName) = ("Ada", "Lovelace")
            let sheet = UICloudSharingController(share: CKShare(recordZoneID: zone), container: container)
            sheet.modalPresentationStyle = .formSheet
            said = "\\(name.formatted()) \\(name.formatted(.name(style: .short))) \\(name.formatted(.name(style: .abbreviated))) \\(sheet.modalPresentationStyle == .formSheet)"
        }
        Button("Status") { Task { said = try await container.accountStatus() == .noAccount ? "no account" : "account" } }
        Button("Save") { attempt { _ = try await container.privateCloudDatabase.save(note()) } }
        Button("Query") { attempt {
            let query = CKQuery(recordType: "Note", predicate: NSPredicate(value: true))
            let (found, _) = try await container.publicCloudDatabase.records(matching: query)
            for (_, result) in found { _ = try result.get() }
        } }
        Button("Old") {
            container.publicCloudDatabase.save(note()) { record, error in
                let missing = record == nil && error != nil
                DispatchQueue.main.async { said = missing ? "old failed" : "old worked" }
            }
        }
        Button("Operation") {
            let operation = CKModifyRecordsOperation(recordsToSave: [note()], recordIDsToDelete: nil)
            operation.modifyRecordsResultBlock = { result in
                if case .failure(CKError.notAuthenticated) = result { DispatchQueue.main.async { said = "operation failed" } }
            }
            container.privateCloudDatabase.add(operation)
        }
        Button("Subscribe") { attempt {
            let subscription = CKQuerySubscription(recordType: "Note", predicate: NSPredicate(value: true), options: .firesOnRecordCreation)
            subscription.notificationInfo = CKSubscription.NotificationInfo(alertBody: "New", shouldBadge: true)
            _ = try await container.privateCloudDatabase.save(subscription)
        } }
    } }
}
"""


class Choice(unittest.TestCase):
    def test_only_apps_that_import_it_get_it(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "App.swift"
            for line, wanted in (("// CloudKit", False), ("import CloudKit", True), ("@preconcurrency import CloudKit", True)):
                path.write_text(f"import SwiftUI\n{line}\n")
                self.assertEqual("CloudKit" in Support([path]).modules, wanted, line)


@unittest.skipUnless(shutil.which("swiftc") and sys.platform == "linux", "Swift on Linux")
class Apps(unittest.TestCase):
    def test_records_work_and_requests_are_signed_out(self):
        out = "signed out CKErrorDomain 9 This request requires an authenticated account"
        steps = [["tap", "Record"], ["expect", 'Milk 2 true ["a", "b"] home key none'], ["tap", "Same"], ["expect", "1 true Note"],
                 ["tap", "Name"], ["expect", "Ada Lovelace Ada AL true"], ["tap", "Status"], ["eventually", "no account", "5000"], ["tap", "Save"], ["eventually", out, "5000"],
                 ["tap", "Old"], ["eventually", "old failed", "5000"], ["tap", "Query"], ["eventually", out, "5000"],
                 ["tap", "Operation"], ["eventually", "operation failed", "5000"], ["tap", "Subscribe"], ["eventually", out, "5000"]]
        with tempfile.TemporaryDirectory() as temp:
            work = Path(temp)
            (work / "Root.swift").write_text(SOURCE)
            (work / "check.json").write_text(json.dumps({"check": steps}))
            result = subprocess.run(
                [ROOT / "vphone", "swift", "Root.swift", "--view", "Root", "--checks", "check.json", "--output", "out"],
                cwd=work, env=dict(os.environ, XDG_CACHE_HOME=str(work / "cache")), capture_output=True, text=True, timeout=600)
            output = result.stdout + result.stderr
            self.assertEqual(result.returncode, 0, output)
        for call in ("CKContainer.accountStatus", "CKDatabase.save", "CKDatabase.records", "CKModifyRecordsOperation"):
            self.assertIn(f"Not real: {call}: there is no iCloud, so it fails as on an iPhone that is signed out", output)


if __name__ == "__main__":
    unittest.main()
