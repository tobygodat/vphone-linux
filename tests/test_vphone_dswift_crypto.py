"""Check the hashes, codes and keys of CryptoKit and more names that Foundation lacks on Linux."""

import json
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
with patch.object(sys, "path", [str(ROOT / "swift-host"), *sys.path]):
    from support import needed

ROOT_VIEW = """import SwiftUI
import UIKit
import CryptoKit
struct Root: View {
    @State private var icon = "untouched"
    private func hex(_ bytes: some Sequence<UInt8>) -> String { bytes.map { String(format: "%02x", $0) }.joined() }
    private var sealed: String {
        let key = SymmetricKey(size: .bits256), text = Data("secret".utf8)
        guard let box = try? AES.GCM.seal(text, using: key), let combined = box.combined,
              let again = try? AES.GCM.SealedBox(combined: combined), let back = try? AES.GCM.open(again, using: key),
              let chacha = try? ChaChaPoly.seal(text, using: key), let other = try? ChaChaPoly.open(chacha, using: key) else { return "broken" }
        let wrong = (try? AES.GCM.open(again, using: SymmetricKey(size: .bits256))) == nil
        return "\\(back == text) \\(other == text) \\(wrong)"
    }
    private var signed: String {
        let one = Curve25519.Signing.PrivateKey(), two = P256.Signing.PrivateKey(), text = Data("hello".utf8), other = Data("jello".utf8)
        guard let a = try? one.signature(for: text), let b = try? two.signature(for: text) else { return "broken" }
        return "\\(one.publicKey.isValidSignature(a, for: text)) \\(one.publicKey.isValidSignature(a, for: other)) "
            + "\\(two.publicKey.isValidSignature(b, for: text)) \\(two.publicKey.isValidSignature(b, for: other))"
    }
    private var group: Bool {
        guard let folder = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.a") else { return false }
        let file = folder.appendingPathComponent("a.txt")
        guard file.startAccessingSecurityScopedResource() else { return false }
        defer { file.stopAccessingSecurityScopedResource() }
        try? Data("a".utf8).write(to: file)
        return (try? String(contentsOf: file, encoding: .utf8)) == "a"
    }
    private var memory: Bool {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size) / 4
        func ask(_ flavor: Int32) -> kern_return_t {
            withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(flavor), $0, &count) }
            }
        }
        return ask(5) != KERN_SUCCESS && info.resident_size == 0 && ask(MACH_TASK_BASIC_INFO) == KERN_SUCCESS
            && info.resident_size > 1 << 20 && info.resident_size < info.virtual_size
    }
    var body: some View { VStack {
        Text(verbatim: "memory \(memory)")
        Text(hex(SHA256.hash(data: Data("abc".utf8))))
        Text(hex(Insecure.MD5.hash(data: Data("abc".utf8))))
        Text(hex(HMAC<SHA256>.authenticationCode(for: Data("what do ya want for nothing?".utf8), using: SymmetricKey(data: Data("Jefe".utf8)))))
        Text("sealed " + sealed)
        Text("signed " + signed)
        Text(verbatim: "group \\(group), time \\(CFAbsoluteTimeGetCurrent() > 0)")
        Text(verbatim: "mac \\(ProcessInfo.processInfo.isiOSAppOnMac || ProcessInfo.processInfo.isMacCatalystApp)")
        Text(ListFormatter.localizedString(byJoining: ["a", "b", "c"]))
        Text(icon)
        Button("Icon") { UIApplication.shared.setAlternateIconName("Dark") { icon = $0 == nil ? "changed" : "kept" } }
    } }
}
"""


class Choice(unittest.TestCase):
    def test_only_apps_that_name_them_get_them(self):
        for line, module in (("import CryptoKit", "CryptoKit"), ("// CryptoKit", None), ("CFAbsoluteTimeGetCurrent()", "VPhoneNames"),
                             ("ListFormatter()", "VPhoneNames"), ("info.isiOSAppOnMac", "VPhoneNames"), ('store.value(forKey: "a")', "VPhoneNames"),
                             ("store.setValue(1, forKey: key)", "VPhoneNames"), ("extension UserDefaults { func a() { setValue(1, forKey: key) } }", "VPhoneNames"),
                             ("var info = mach_task_basic_info()", "VPhoneNames"), ("picker.value(for: key)", None), ("let list = 1", None)):
            self.assertEqual([name for name in needed(line) if name in ("CryptoKit", "VPhoneNames")], [module] if module else [], line)


@unittest.skipUnless(shutil.which("swiftc") and sys.platform == "linux", "Swift on Linux")
class Apps(unittest.TestCase):
    def test_known_answers(self):
        # The first three are test vectors from FIPS 180-2, RFC 1321 and RFC 4231.
        steps = [["expect", text] for text in (
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad", "900150983cd24fb0d6963f7d28e17f72",
            "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843", "sealed true true true", "signed true false true false",
            "group true, time true", "memory true", "a, b, and c", "mac false")]
        steps += [["tap", "Icon"], ["eventually", "kept", "5000"]]
        with tempfile.TemporaryDirectory() as temp:
            temp = Path(temp)
            (temp / "Root.swift").write_text(ROOT_VIEW)
            (temp / "checks.json").write_text(json.dumps({"crypto": steps}))
            result = subprocess.run([ROOT / "vphone", "swift", temp / "Root.swift", "--view", "Root", "--checks", temp / "checks.json",
                                     "--output", temp / "out"], capture_output=True, text=True, timeout=900)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("UIApplication.setAlternateIconName: the app keeps its icon", result.stdout + result.stderr)


if __name__ == "__main__":
    unittest.main()
