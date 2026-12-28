"""Check apps that schedule notifications, on Linux."""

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


class Choice(unittest.TestCase):
    def test_only_apps_that_import_it_get_it(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "App.swift"
            for line, needed in (("// UserNotifications", False), ("import UserNotifications", True), ("@preconcurrency import UserNotifications", True)):
                path.write_text(f"import SwiftUI\n{line}\n")
                self.assertEqual("UserNotifications" in Support([path]).modules, needed, line)


@unittest.skipUnless(shutil.which("swiftc") and sys.platform == "linux", "Swift on Linux")
class Apps(unittest.TestCase):
    def test_notifications_are_refused_and_kept(self):
        source = """import SwiftUI
import UIKit
import UserNotifications
final class Taps: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .sound] }
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler done: @escaping () -> Void) { done() }
}
struct Root: View {
    @State private var said = "ready"
    private let taps = Taps()
    private let center = UNUserNotificationCenter.current()
    private func add(_ id: String, _ title: String, _ body: String, _ trigger: UNNotificationTrigger?) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.userInfo = ["id": id]
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger)) { error in if let error { print(error) } }
        content.title = "changed later"
    }
    var body: some View { VStack {
        Text(said)
        Button("Ask") {
            center.delegate = taps
            center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in said = "granted \\(granted)" }
            print(said)
            UIApplication.shared.registerForRemoteNotifications()
        }
        Button("Status") { Task { said = await center.notificationSettings().authorizationStatus == .denied ? "denied" : "open" } }
        Button("Plan") {
            add("a", "Drink", "Some water", UNTimeIntervalNotificationTrigger(timeInterval: 60, repeats: true))
            add("b", "", "Go to bed", UNCalendarNotificationTrigger(dateMatching: DateComponents(hour: 22), repeats: true))
            add("a", "Drink more", "", UNTimeIntervalNotificationTrigger(timeInterval: 5, repeats: false))
        }
        Button("Pending") { center.getPendingNotificationRequests { said = $0.map { "\\($0.identifier) \\($0.content.title) \\($0.content.userInfo["id"]!)" }.joined(separator: ", ") + "!" } }
        Button("Clear") { center.removePendingNotificationRequests(withIdentifiers: ["b"]) }
    } }
}
"""
        steps = [["tap", "Ask"], ["eventually", "granted false", "5000"], ["tap", "Status"], ["eventually", "denied", "5000"],
                 ["tap", "Plan"], ["did", "notification", "Drink"], ["did", "notification", "Go to bed"], ["did", "notification", "Drink more"],
                 ["tap", "Pending"], ["eventually", "b  b, a Drink more a!", "5000"], ["tap", "Clear"], ["tap", "Pending"], ["eventually", "a Drink more a!", "5000"]]
        with tempfile.TemporaryDirectory() as temp:
            work = Path(temp)
            (work / "Root.swift").write_text(source)
            (work / "check.json").write_text(json.dumps({"check": steps}))
            result = subprocess.run(
                [ROOT / "vphone", "swift", "Root.swift", "--view", "Root", "--checks", "check.json", "--output", "out"],
                cwd=work, env=dict(os.environ, XDG_CACHE_HOME=str(work / "cache")), capture_output=True, text=True, timeout=300)
            output = result.stdout + result.stderr
            self.assertEqual(result.returncode, 0, output)
            self.assertEqual((work / "out/swift-host/0001/app.log").read_text(), "ready\n")
        for line in ("UNUserNotificationCenter.requestAuthorization: notifications are refused", "UNUserNotificationCenter.add: the notification is never shown",
                     "UIApplication.registerForRemoteNotifications: there is no push service, so the app never gets a device token"):
            self.assertIn("Not real: " + line, output)


if __name__ == "__main__":
    unittest.main()
