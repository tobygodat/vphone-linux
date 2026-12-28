"""Check CommonCrypto's functions on Linux against published values."""

import hashlib
import hmac
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "swift-host"))
from support import needed  # noqa: E402

SOURCE = r"""import SwiftUI
import CommonCrypto

func hex(_ bytes: some Sequence<UInt8>) -> String { bytes.map { String(format: "%02x", $0) }.joined() }
func bytes(_ hex: String) -> [UInt8] {
    let digits = hex.compactMap(\.hexDigitValue)
    return stride(from: 0, to: digits.count, by: 2).map { UInt8(digits[$0] * 16 + digits[$0 + 1]) }
}
func derive(_ prf: Int, _ password: String, _ rounds: UInt32, _ count: Int) -> String {
    let salt = Data("salt".utf8)
    var key = [UInt8](repeating: 0, count: count)
    let status = salt.withUnsafeBytes {
        CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), password, password.utf8.count, $0.bindMemory(to: UInt8.self).baseAddress, salt.count,
                             CCPseudoRandomAlgorithm(prf), rounds, &key, key.count)
    }
    return status == kCCSuccess ? hex(key) : "failed"
}
func crypt(_ op: Int, _ options: Int, _ key: String, _ iv: String?, _ data: String, algorithm: Int = kCCAlgorithmAES, room: Int = 80) -> String {
    let key = bytes(key), data = bytes(data), iv = iv.map(bytes)
    var out = [UInt8](repeating: 0, count: room), moved = 0
    let status = CCCrypt(CCOperation(op), CCAlgorithm(algorithm), CCOptions(options), key, key.count, iv, data, data.count, &out, out.count, &moved)
    return status == kCCSuccess ? hex(out.prefix(moved)) : "\(status) \(moved)"
}
func counter(_ data: String) -> String {
    let key = bytes("2b7e151628aed2a6abf7158809cf4f3c"), iv = bytes("f0f1f2f3f4f5f6f7f8f9fafbfcfdfeff"), data = bytes(data)
    var cryptor: CCCryptorRef?
    guard CCCryptorCreateWithMode(CCOperation(kCCEncrypt), CCMode(kCCModeCTR), CCAlgorithm(kCCAlgorithmAES), CCPadding(ccNoPadding), iv, key, key.count,
                                  nil, 0, 0, CCModeOptions(kCCModeOptionCTR_BE), &cryptor) == kCCSuccess else { return "failed" }
    defer { CCCryptorRelease(cryptor) }
    var all: [UInt8] = []
    for part in [data.prefix(5), data.dropFirst(5)] {
        var out = [UInt8](repeating: 0, count: part.count), moved = 0
        guard CCCryptorUpdate(cryptor, Array(part), part.count, &out, out.count, &moved) == kCCSuccess else { return "failed" }
        all += out.prefix(moved)
    }
    return hex(all)
}

struct Root: View {
    @State private var lines: [String] = []
    var body: some View {
        VStack {
            ForEach(lines, id: \.self) { Text(verbatim: $0) }
            Button("Run") {
                let abc = Data("abc".utf8)
                func digest(_ length: Int32, _ make: (UnsafeRawPointer?, CC_LONG, UnsafeMutablePointer<UInt8>?) -> UnsafeMutablePointer<UInt8>?) -> String {
                    var out = [UInt8](repeating: 0, count: Int(length))
                    abc.withUnsafeBytes { _ = make($0.baseAddress, CC_LONG(abc.count), &out) }
                    return hex(out)
                }
                lines = ["md5 " + digest(CC_MD5_DIGEST_LENGTH, CC_MD5), "sha1 " + digest(CC_SHA1_DIGEST_LENGTH, CC_SHA1),
                         "sha256 " + digest(CC_SHA256_DIGEST_LENGTH, CC_SHA256), "sha384 " + digest(CC_SHA384_DIGEST_LENGTH, CC_SHA384),
                         "sha512 " + digest(CC_SHA512_DIGEST_LENGTH, CC_SHA512)]
                var context = CC_SHA256_CTX(), out = [UInt8](repeating: 0, count: 32)
                CC_SHA256_Init(&context)
                for part in ["a", "bc"] { CC_SHA256_Update(&context, part, CC_LONG(part.utf8.count)) }
                CC_SHA256_Final(&out, &context)
                lines.append("parts " + hex(out))
                for (name, algorithm, length) in [("sha1", kCCHmacAlgSHA1, 20), ("sha256", kCCHmacAlgSHA256, 32), ("sha512", kCCHmacAlgSHA512, 64)] {
                    var code = [UInt8](repeating: 0, count: length)
                    let key = "Jefe", text = "what do ya want for nothing?"
                    CCHmac(CCHmacAlgorithm(algorithm), key, key.utf8.count, text, text.utf8.count, &code)
                    lines.append("hmac \(name) " + hex(code))
                }
                lines += ["pbkdf2 a " + derive(kCCPRFHmacAlgSHA1, "password", 4096, 20), "pbkdf2 b " + derive(kCCPRFHmacAlgSHA256, "password", 4096, 32),
                          "pbkdf2 c " + derive(kCCPRFHmacAlgSHA512, "password", 1000, 64), "pbkdf2 d " + derive(kCCPRFHmacAlgSHA384, "password", 2, 48),
                          "pbkdf2 e " + derive(kCCPRFHmacAlgSHA256, String(repeating: "p", count: 100), 1000, 40)]
                let block = "6bc1bee22e409f96e93d7e117393172a", iv = "000102030405060708090a0b0c0d0e0f", key = "2b7e151628aed2a6abf7158809cf4f3c"
                let long = "603deb1015ca71be2b73aef0857d77811f352c073b6108d72d9810a30914dff4"
                lines += ["ecb " + crypt(kCCEncrypt, kCCOptionECBMode, key, nil, block), "ecb256 " + crypt(kCCEncrypt, kCCOptionECBMode, long, nil, block),
                          "cbc " + crypt(kCCEncrypt, 0, key, iv, block + "ae2d8a571e03ac9c9eb76fac45af8e51"), "ctr " + counter(block + "ae2d8a571e03ac9c9eb76fac45af8e51")]
                let sealed = crypt(kCCEncrypt, kCCOptionPKCS7Padding, key, iv, block + "0102")
                lines += ["padded \(sealed.count / 2)", "opened " + crypt(kCCDecrypt, kCCOptionPKCS7Padding, key, iv, sealed),
                          "uneven " + crypt(kCCEncrypt, 0, key, iv, "0102"), "small " + crypt(kCCEncrypt, kCCOptionPKCS7Padding, key, iv, block, room: 16),
                          "short key " + crypt(kCCEncrypt, 0, "0102", iv, block), "des " + crypt(kCCEncrypt, 0, "0102030405060708", nil, block, algorithm: kCCAlgorithmDES)]
                var random = [UInt8](repeating: 0, count: 32)
                lines.append("random \(CCRandomGenerateBytes(&random, random.count) == kCCSuccess && Set(random).count > 8)")
            }
        }
    }
}
"""
TEXT, KEY = b"what do ya want for nothing?", b"Jefe"
SAME = [f"{name} {hashlib.new(name, b'abc').hexdigest()}" for name in ("md5", "sha1", "sha256", "sha384", "sha512")]
SAME += ["parts " + hashlib.sha256(b"abc").hexdigest()]
SAME += [f"hmac {name} {hmac.new(KEY, TEXT, name).hexdigest()}" for name in ("sha1", "sha256", "sha512")]
SAME += [f"pbkdf2 {name} {hashlib.pbkdf2_hmac(kind, password, b'salt', rounds, count).hex()}" for name, kind, password, rounds, count in (
    ("a", "sha1", b"password", 4096, 20), ("b", "sha256", b"password", 4096, 32), ("c", "sha512", b"password", 1000, 64),
    ("d", "sha384", b"password", 2, 48), ("e", "sha256", b"p" * 100, 1000, 40))]
# RFC 6070 and NIST SP 800-38A, sections F.1.1, F.1.5, F.2.1 and F.5.1.
PUBLISHED = [
    "sha256 ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
    "hmac sha256 5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843",
    "pbkdf2 a 4b007901b765489abead49d926f721d065a429c1",
    "ecb 3ad77bb40d7a3660a89ecaf32466ef97",
    "ecb256 f3eed1bdb5d2a03c064b5a7e3db181f8",
    "cbc 7649abac8119b246cee98e9b12e9197d5086cb9b507219ee95db113a917678b2",
    "ctr 874d6191b620e3261bef6864990db6ce9806f66b7970fdff8617187bb9fffdff",
]
RULES = ["padded 32", "opened 6bc1bee22e409f96e93d7e117393172a0102", "small -4301 32", "short key -4310 0", "des -4305 0", "random true"]


class CommonCrypto(unittest.TestCase):
    def test_which_apps_get_it(self):
        self.assertIn("CommonCrypto", needed("import CommonCrypto"))
        self.assertNotIn("CommonCrypto", needed("import CryptoKit"))

    @unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
    def test_values(self):
        with tempfile.TemporaryDirectory() as temp:
            work = Path(temp)
            (work / "Root.swift").write_text(SOURCE)
            (work / "check.json").write_text(json.dumps({"a": [["tap", "Run"], *(["expect", line] for line in SAME + PUBLISHED + RULES)]}))
            result = subprocess.run(
                [ROOT / "vphone", "swift", "Root.swift", "--view", "Root", "--checks", "check.json", "--output", "out"],
                cwd=work, env=dict(os.environ, XDG_CACHE_HOME=str(work / "cache")), capture_output=True, text=True, timeout=300)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)


if __name__ == "__main__":
    unittest.main()
