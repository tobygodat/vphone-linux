"""Apps that keep passwords in the keychain build, and get Apple's answers."""

import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SOURCE = r"""import SwiftUI
import Security

enum Store {
    static func query(_ account: String, _ more: [String: Any] = [:]) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "tests", kSecAttrAccount as String: account].merging(more) { $1 }
    }
    static func load(_ account: String) -> (OSStatus, String?) {
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query(account, [kSecReturnData as String: kCFBooleanTrue!, kSecMatchLimit as String: kSecMatchLimitOne]) as CFDictionary, &item)
        return (status, (item as? Data).flatMap { String(data: $0, encoding: .utf8) })
    }
}

struct Root: View {
    var body: some View { Button("Run") { run() } }
    func run() {
        print("missing", Store.load("ann"), SecItemDelete(Store.query("ann") as CFDictionary))
        print("add", SecItemAdd(Store.query("ann", [kSecValueData as String: Data("one".utf8), kSecAttrLabel as String: "Ann"]) as CFDictionary, nil))
        print("again", SecItemAdd(Store.query("ann", [kSecValueData as String: Data("two".utf8)]) as CFDictionary, nil))
        print("found", Store.load("ann"))
        print("update", SecItemUpdate(Store.query("ann") as CFDictionary, [kSecValueData as String: Data("three".utf8)] as CFDictionary), Store.load("ann"))
        SecItemAdd(Store.query("bo", [kSecValueData as String: Data("four".utf8)]) as CFDictionary, nil)
        let all: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "tests", kSecMatchLimit: kSecMatchLimitAll, kSecReturnAttributes: true]
        var items: AnyObject?
        print("all", SecItemCopyMatching(all as CFDictionary, &items), (items as? [[String: Any]] ?? []).map { ($0[kSecAttrAccount as String] as? String ?? "?") + " " + ($0[kSecAttrLabel as String] as? String ?? "-") })
        print("no class", SecItemCopyMatching([kSecAttrAccount: "ann"] as CFDictionary, nil), "key", SecItemDelete([kSecClass: kSecClassKey] as CFDictionary))
        print("delete", SecItemDelete(Store.query("ann") as CFDictionary), Store.load("ann"), Store.load("bo"))
        var bytes = [UInt8](repeating: 0, count: 32)
        print("random", SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes), Set(bytes).count > 8)
        print("message", SecCopyErrorMessageString(errSecItemNotFound, nil) as String? ?? "none")
        var error: Unmanaged<CFError>?
        let access = SecAccessControlCreateWithFlags(kCFAllocatorDefault, kSecAttrAccessibleWhenUnlocked, [.biometryAny, .or, .devicePasscode], &error)
        print("guarded", SecItemAdd(Store.query("cy", [kSecValueData as String: Data("five".utf8), kSecAttrAccessControl as String: access!]) as CFDictionary, nil), Store.load("cy"))
        let none = SecAccessControlCreateWithFlags(nil, "nonsense", .userPresence, &error)
        print("nonsense", none == nil, error.map { CFErrorGetCode($0.takeRetainedValue()) } ?? 0)
        SecRequestSharedWebCredential("example.com" as CFString, nil) { found, error in print("shared", found == nil, error.map(CFErrorGetCode) ?? 0) }
        print("made", (SecCreateSharedWebCredentialPassword()! as String).split(separator: "-").map(\.count))
    }
}
"""


@unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
class Keychain(unittest.TestCase):
    def test_passwords_are_kept_found_changed_and_deleted(self):
        with tempfile.TemporaryDirectory(prefix="vphone-keychain-") as temp:
            work = Path(temp)
            (work / "Root.swift").write_text(SOURCE)
            (work / "checks.json").write_text('{"check": [["tap", "Run"], ["expect", "Run"]]}')
            result = subprocess.run([ROOT / "vphone", "swift", "Root.swift", "--view", "Root", "--checks", "checks.json", "--output", "out"], cwd=work,
                                    env={**os.environ, "XDG_CACHE_HOME": str(work / "cache")}, capture_output=True, text=True, timeout=240, check=False)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertEqual((work / "out/swift-host/0001/app.log").read_text().splitlines(), [
                "missing (-25300, nil) -25300", "add 0", "again -25299", 'found (0, Optional("one"))', 'update 0 (0, Optional("three"))',
                'all 0 ["ann Ann", "bo -"]', "no class -50 key -4", 'delete 0 (-25300, nil) (0, Optional("four"))', "random 0 true",
                "message The specified item could not be found in the keychain.",
                'guarded 0 (0, Optional("five"))', "nonsense true -50", "shared true -25300", "made [3, 3, 3, 3]"])
            self.assertIn("empty when a run starts", result.stdout)


if __name__ == "__main__":
    unittest.main()
