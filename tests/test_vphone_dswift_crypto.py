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


COMMON = """import CommonCrypto
import SwiftUI

struct Common: View {
    let key = Array("0123456789abcdef".utf8), text = Array("The quick brown fox".utf8)
    func hex(_ bytes: some Sequence<UInt8>) -> String { bytes.map { String(format: "%02x", $0) }.joined() }
    var hash: String {
        var (digest, context) = ([UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH)), CC_SHA256_CTX())
        CC_SHA256_Init(&context)
        for byte in text { withUnsafePointer(to: byte) { _ = CC_SHA256_Update(&context, $0, 1) } }
        CC_SHA256_Final(&digest, &context)
        return hex(digest.prefix(8))
    }
    var mac: String {
        var mac = [UInt8](repeating: 0, count: Int(CC_SHA1_DIGEST_LENGTH))
        CCHmac(CCHmacAlgorithm(kCCHmacAlgSHA1), key, key.count, text, text.count, &mac)
        return hex(mac.prefix(8))
    }
    var derived: String {
        var key = [UInt8](repeating: 0, count: kCCKeySizeAES256)
        let status = CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), "secret", 6, text, text.count, CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), 1000, &key, key.count)
        return status == kCCSuccess ? hex(key.prefix(8)) : "\\(status)"
    }
    func crypt(_ operation: Int, _ given: [UInt8], room: Int = 64) -> (Int32, [UInt8]) {
        var (out, count) = ([UInt8](repeating: 0, count: room), 0)
        let status = CCCrypt(CCOperation(operation), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding), key, key.count, key, given, given.count, &out, room, &count)
        return (status, status == kCCSuccess ? Array(out.prefix(count)) : [])
    }
    var stream: String {
        var (cryptor, out, count): (CCCryptorRef?, [UInt8], Int) = (nil, [UInt8](repeating: 0, count: 19), 0)
        CCCryptorCreateWithMode(CCOperation(kCCEncrypt), CCMode(kCCModeCTR), CCAlgorithm(kCCAlgorithmAES), CCPadding(ccNoPadding), key, key, key.count, nil, 0, 0,
                                CCModeOptions(kCCModeOptionCTR_BE), &cryptor)
        defer { CCCryptorRelease(cryptor) }
        CCCryptorUpdate(cryptor, text, text.count, &out, out.count, &count)
        return hex(out.suffix(8))
    }
    var body: some View {
        Text("hash \\(hash)")
        Text("mac \\(mac)")
        Text("derived \\(derived)")
        Text("sealed \\(hex(crypt(kCCEncrypt, text).1.suffix(8)))")
        Text("opened \\(String(decoding: crypt(kCCDecrypt, crypt(kCCEncrypt, text).1).1, as: UTF8.self))")
        Text("small \\(crypt(kCCEncrypt, text, room: 20).0)")
        Text("stream \\(stream)")
    }
}
"""


@unittest.skipUnless(shutil.which("swiftc"), "needs Swift")
class CommonCryptoTests(unittest.TestCase):
    def test_it_computes_what_apple_does(self):
        """The values are from Apple's CommonCrypto."""
        with tempfile.TemporaryDirectory() as tmp:
            Path(tmp, "App.swift").write_text(COMMON)
            Path(tmp, "checks.json").write_text(json.dumps({"common": [["expect", text] for text in (
                "hash 5cac4f980fedc3d3", "mac 58029de7d71dde00", "derived 2a0cdfd11a722f33", "sealed 1fb8647e665751bc",
                "opened The quick brown fox", "small -4,301", "stream 1a167edb4597a2b3")]}))
            result = subprocess.run([ROOT / "vphone", "swift", "App.swift", "--view", "Common", "--checks", "checks.json", "--json", "--output", "out"],
                                    cwd=tmp, capture_output=True, text=True, check=False)
            self.assertTrue(json.loads(result.stdout)["ok"], result.stdout + result.stderr[-2000:])


if __name__ == "__main__":
    unittest.main()
