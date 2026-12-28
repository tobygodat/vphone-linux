"""Check Core Foundation's basic names, iCloud's calls, and Darwin's own on Linux."""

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
from support import needed, rewrite  # noqa: E402

SOURCE = r"""import SwiftUI
import UIKit
import Security
import ImageIO
import CoreFoundation

func kind(_ value: Any?) -> String {
    guard let number = value as? NSNumber else { return "none" }
    return CFGetTypeID(number) == CFBooleanGetTypeID() ? "boolean" : "number"
}
struct Root: View {
    @State private var heard = "nothing"
    var body: some View {
        let json = try! JSONSerialization.jsonObject(with: Data(#"{"a": true, "b": 1, "c": 0.5, "d": null}"#.utf8)) as! [String: Any]
        let query: CFDictionary = [kSecClass as String: kSecClassGenericPassword, kSecReturnData as String: kCFBooleanTrue!] as CFDictionary
        let status: OSStatus = noErr
        VStack {
            Text("a \(kind(json["a"])) b \(kind(json["b"])) c \(kind(json["c"])) d \(json["d"] is NSNull)")
            Text("made \(kind(true)) \(kind(1)) \(kind(NSNumber(value: false)))")
            Text("query \(query.count) \(status == noErr) \(autoreleasepool { 7 }) \(kCFAllocatorDefault == nil)")
            Text("selector \(NSStringFromSelector(NSSelectorFromString("openURL:")))")
            Text(String(data: Data([0xc4, 0xe3]), encoding: .init(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))) ?? "no text")
            Text("heard \(heard)")
            Button("Post") {
                let center = CFNotificationCenterGetDarwinNotifyCenter()
                CFNotificationCenterAddObserver(center, nil, { _, _, name, _, _ in Told.name = name!.rawValue as String }, "com.example.saved" as CFString, nil, .deliverImmediately)
                CFNotificationCenterPostNotification(center, CFNotificationName("com.example.saved" as CFString), nil, nil, true)
                CFNotificationCenterPostNotification(center, CFNotificationName("com.example.other" as CFString), nil, nil, true)
                DispatchQueue.main.async { heard = Told.name }
            }
        }
    }
}
@MainActor enum Told { nonisolated(unsafe) static var name = "nothing" }
"""
CLOUD = r"""import SwiftUI
import Darwin

struct Root: View {
    @State private var log = "none"
    var body: some View {
        Text(log)
        Button("Look") {
            let files = FileManager.default, store = NSUbiquitousKeyValueStore.default
            let url = URL(fileURLWithPath: "/tmp/a")
            var words = ["\(files.ubiquityIdentityToken == nil)", "\(files.url(forUbiquityContainerIdentifier: nil) == nil)", "\(files.isUbiquitousItem(at: url))"]
            do { try files.startDownloadingUbiquitousItem(at: url) } catch { words.append("\((error as? CocoaError)?.code == .ubiquitousFileUnavailable)") }
            store.set(true, forKey: "on"); store.set("text", forKey: "name"); store.set(Int64(3), forKey: "count")
            words += ["\(store.bool(forKey: "on"))", store.string(forKey: "name")!, "\(store.longLong(forKey: "count"))", "\(store.double(forKey: "none"))"]
            let file = Darwin.open("/dev/null", O_RDONLY), closed = Darwin.close(file), again = Darwin.close(-1)
            words.append("\(closed) \(again == -1 && errno == EBADF)")
            log = words.joined(separator: " ")
        }
    }
}
"""


class Names(unittest.TestCase):
    def test_which_apps_get_the_names(self):
        for line, wanted in (("autoreleasepool { }", True), ("CFGetTypeID(a)", True), ("status == noErr", True), ("files.ubiquityIdentityToken", True),
                             ('info["CFBundleShortVersionString"]', False), ("let pool = 1", False)):
            self.assertEqual("VPhoneNames" in needed(line), wanted, line)

    def test_functions_of_darwin(self):
        self.assertEqual(rewrite("import Darwin\nlet a = Darwin.close(3), b = x.Darwin.close(3), c = Darwin.Thing() // Darwin.close(3)\n"),
                         "import Glibc \nlet a = Glibc .close(3), b = x.Darwin.close(3), c = Darwin.Thing() // Darwin.close(3)\n")

    def drive(self, source, checks):
        with tempfile.TemporaryDirectory() as temp:
            work = Path(temp)
            (work / "Root.swift").write_text(source)
            (work / "check.json").write_text(json.dumps(checks))
            result = subprocess.run(
                [ROOT / "vphone", "swift", "Root.swift", "--view", "Root", "--checks", "check.json", "--output", "out"],
                cwd=work, env=dict(os.environ, XDG_CACHE_HOME=str(work / "cache")), capture_output=True, text=True, timeout=300)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            return result.stdout + result.stderr + (work / "out/swift-host/0001/app.log").read_text()

    @unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
    def test_core_foundation(self):
        log = self.drive(SOURCE, {"a": [
            ["expect", "a boolean b number c number d true"], ["expect", "made boolean number boolean"], ["expect", "query 2 true 7 true"],
            ["expect", "selector openURL:"], ["expect", "你"], ["tap", "Post"], ["eventually", "heard com.example.saved", "5000"]]})
        self.assertIn("CFNotificationCenterPostNotification", log)

    @unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
    def test_nobody_is_signed_in_to_icloud(self):
        log = self.drive(CLOUD, {"a": [["tap", "Look"], ["expect", "true true false true true text 3 0.0 0 true"]]})
        self.assertIn("nobody is signed in to iCloud", log)


if __name__ == "__main__":
    unittest.main()
