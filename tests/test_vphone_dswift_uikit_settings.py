"""Check UIAccessibility, quick actions and other small names of UIKit on Linux."""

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

APP = """import SwiftUI
import UIKit

final class Page: UIViewController {
    let told: (String) -> Void
    init(_ told: @escaping (String) -> Void) { self.told = told; super.init(nibName: nil, bundle: nil) }
    required init?(coder: NSCoder) { nil }
    override func viewDidLoad() {
        super.viewDidLoad()
        let label = UILabel(frame: CGRect(x: 0, y: 0, width: 200, height: 40))
        label.text = "Spoken"
        label.accessibilityTraits.insert(.header)
        label.accessibilityCustomActions = [UIAccessibilityCustomAction(name: "Delete") { _ in true }]
        view.isMultipleTouchEnabled = true
        view.addSubview(label)
    }
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if isBeingDismissed || presentingViewController == nil { told("gone") }
    }
}
struct Show: UIViewControllerRepresentable {
    let told: (String) -> Void
    func makeUIViewController(context: Context) -> Page { Page(told) }
    func updateUIViewController(_ controller: Page, context: Context) {}
}

struct Root: View {
    @State private var state = "start"
    @State private var isShown = true
    private func set() throws -> String {
        UIAccessibility.post(notification: .announcement, argument: "Saved")
        UIApplication.shared.shortcutItems = [UIApplicationShortcutItem(
            type: "new", localizedTitle: "New", localizedSubtitle: nil, icon: UIApplicationShortcutIcon(systemImageName: "plus"), userInfo: ["id": "7" as NSString])]
        let item = UIApplication.shared.shortcutItems?.first
        let count = try autoreleasepool { try JSONDecoder().decode([Int].self, from: Data("[1, 2]".utf8)).count }
        let id = (item?.userInfo?["id"] as? NSString).map { $0.substring(from: 0) } ?? ""
        return "\\(item?.localizedTitle ?? "") \\(id) \\(count) \\(UIAccessibility.isVoiceOverRunning) \\(UIAccessibility.isReduceMotionEnabled)"
    }
    var body: some View { VStack {
        Text(state).onReceive(NotificationCenter.default.publisher(for: UIAccessibility.voiceOverStatusDidChangeNotification)) { _ in state = "never" }
        Button("Set") { state = (try? set()) ?? "failed" }
        Button("Hide") { isShown = false }
        if isShown { Show { state = $0 }.frame(height: 60) }
    } }
}
"""


class Choice(unittest.TestCase):
    def test_only_apps_with_a_pool_get_one(self):
        self.assertIn("VPhoneNames", needed("autoreleasepool { }"))
        self.assertNotIn("VPhoneNames", needed("import UIKit"))


@unittest.skipUnless(shutil.which("swiftc") and sys.platform == "linux", "Swift on Linux")
class Apps(unittest.TestCase):
    def test_an_app_that_uses_them(self):
        steps = [["expect", "Spoken"], ["tap", "Set"], ["expect", "New 7 2 false false"], ["tap", "Hide"], ["expect", "gone"]]
        with tempfile.TemporaryDirectory() as temp:
            temp = Path(temp)
            (temp / "Root.swift").write_text(APP)
            (temp / "checks.json").write_text(json.dumps({"names": steps}))
            result = subprocess.run([ROOT / "vphone", "swift", temp / "Root.swift", "--view", "Root", "--checks", temp / "checks.json",
                                     "--output", temp / "out"], capture_output=True, text=True, timeout=900)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)


if __name__ == "__main__":
    unittest.main()
