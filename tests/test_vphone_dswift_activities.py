"""Check the stand-in for Live Activities on Linux."""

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

APP = """import ActivityKit
import SwiftUI

struct OrderAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable { var step: Int }
    var name: String
}

struct Root: View {
    @State private var shown = "none"
    @State private var seen = "nothing seen"
    @State private var started = "none started"
    var body: some View { VStack {
        Text(shown)
        Text(seen)
        Text(started)
        Button("Start") {
            do {
                let activity = try Activity.request(attributes: OrderAttributes(name: "tea"), content: .init(state: .init(step: 1), staleDate: nil), pushType: nil)
                shown = "\\(activity.content.state.step) \\(activity.activityState) \\(Activity<OrderAttributes>.activities.count)"
                Task { for await state in activity.activityStateUpdates { seen = "seen \\(state)" } }
            } catch { shown = error.localizedDescription }
        }
        Button("Update") { Task {
            guard let activity = Activity<OrderAttributes>.activities.first else { return }
            await activity.update(ActivityContent(state: .init(step: 2), staleDate: .distantPast))
            shown = "\\(activity.contentState.step) \\(activity.activityState)"
        } }
        Button("Finish") { Task {
            for activity in Activity<OrderAttributes>.activities {
                await activity.end(nil)
                let kept = Activity<OrderAttributes>.activities.count
                await activity.update(ActivityContent(state: .init(step: 3), staleDate: nil))
                shown = "\\(activity.content.state.step) \\(activity.activityState) \\(kept)"
            }
        } }
        Button("Large") {
            do { _ = try Activity.request(attributes: OrderAttributes(name: String(repeating: "a", count: 5000)), contentState: .init(step: 1)) }
            catch ActivityAuthorizationError.attributesTooLarge { shown = "too large" } catch { shown = "another error" }
        }
        Button("Brief") { Task {
            let activity = try Activity.request(attributes: OrderAttributes(name: "cake"), contentState: .init(step: 1))
            let before = Activity<OrderAttributes>.activities.count
            await activity.end(nil, dismissalPolicy: .immediate)
            shown = "brief \\(before - Activity<OrderAttributes>.activities.count) \\(activity.activityState)"
        } }
    }
    .task { for await activity in Activity<OrderAttributes>.activityUpdates { started = "started \\(activity.attributes.name)" } }
    }
}
"""


class Choice(unittest.TestCase):
    def test_only_apps_that_import_it_get_it(self):
        self.assertIn("ActivityKit", needed("import ActivityKit"))
        self.assertNotIn("ActivityKit", needed("// ActivityKit"))


@unittest.skipUnless(shutil.which("swiftc") and sys.platform == "linux", "Swift on Linux")
class Apps(unittest.TestCase):
    def test_an_activity_from_start_to_end(self):
        steps = [["tap", "Start"], ["expect", "1 active 1"], ["did", "activity", "start OrderAttributes"], ["eventually", "started tea", "5000"],
                 ["tap", "Update"], ["eventually", "2 stale", "5000"],
                 ["tap", "Finish"], ["eventually", "2 ended 1", "5000"], ["eventually", "seen ended", "5000"], ["did", "activity", "end OrderAttributes"],
                 ["tap", "Large"], ["expect", "too large"], ["tap", "Brief"], ["eventually", "brief 1 dismissed", "5000"]]
        with tempfile.TemporaryDirectory() as temp:
            temp = Path(temp)
            (temp / "Root.swift").write_text(APP)
            (temp / "checks.json").write_text(json.dumps({"activity": steps}))
            result = subprocess.run([ROOT / "vphone", "swift", temp / "Root.swift", "--view", "Root", "--checks", temp / "checks.json",
                                     "--output", temp / "out"], capture_output=True, text=True, timeout=900)
        output = result.stdout + result.stderr
        self.assertEqual(result.returncode, 0, output)
        self.assertIn("Not real: Activity.request: ", output)


if __name__ == "__main__":
    unittest.main()
