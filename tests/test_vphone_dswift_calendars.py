"""Check the stand-ins for calendars and reminders on Linux."""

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

APP = """import EventKitUI
import SwiftUI

struct Editor: UIViewControllerRepresentable {
    let event: EKEvent, store: EKEventStore
    let done: (String) -> Void

    func makeUIViewController(context: Context) -> EKEventEditViewController {
        let controller = EKEventEditViewController()
        controller.eventStore = store
        controller.event = event
        controller.editViewDelegate = context.coordinator
        return controller
    }
    func updateUIViewController(_ controller: EKEventEditViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(done) }

    @MainActor final class Coordinator: NSObject, EKEventEditViewDelegate {
        let done: (String) -> Void
        init(_ done: @escaping (String) -> Void) { self.done = done }
        func eventEditViewController(_ controller: EKEventEditViewController, didCompleteWith action: EKEventEditViewAction) {
            done("\\(action) \\(controller.event?.title ?? "")")
        }
    }
}

struct Root: View {
    @State private var shown = "nothing"
    @State private var editing = false
    private let store = EKEventStore()

    private var event: EKEvent {
        let event = EKEvent(eventStore: store)
        event.title = "Oil change"
        event.startDate = Date(timeIntervalSince1970: 0)
        event.endDate = Date(timeIntervalSince1970: 300)
        event.recurrenceRules = [EKRecurrenceRule(recurrenceWith: .monthly, interval: 3, end: .init(occurrenceCount: 1))]
        event.addAlarm(EKAlarm(relativeOffset: -60))
        return event
    }
    private func status(_ type: EKEntityType) -> String { "\\(EKEventStore.authorizationStatus(for: type))" }

    var body: some View {
        VStack {
            Text(shown)
            Button("Ask") {
                let before = status(.event)
                Task {
                    let allowed = try await store.requestFullAccessToEvents()
                    shown = "\\(before) \\(allowed) \\(status(.event)) \\(status(.reminder))"
                }
            }
            Button("Save") {
                do { try store.save(event, span: .thisEvent) }
                catch { shown = "\\((error as? EKError)?.code == .eventStoreNotAuthorized) \\(event.recurrenceRules?.first?.interval ?? 0) \\(store.calendars(for: .event).count)" }
            }
            Button("Remind") {
                store.requestFullAccessToReminders { allowed, error in
                    Task { @MainActor in shown = "reminders \\(allowed) \\(error == nil)" }
                }
            }
            Button("Edit") { editing = true }
        }
        .sheet(isPresented: $editing) { Editor(event: event, store: store) { shown = $0; editing = false } }
    }
}
"""


class Choice(unittest.TestCase):
    def test_only_apps_that_import_them_get_them(self):
        self.assertEqual([name for name in needed("import EventKit") if name.startswith("EventKit")], ["EventKit"])
        self.assertIn("EventKitUI", needed("import EventKitUI"))
        self.assertNotIn("EventKit", needed("// EventKit"))


@unittest.skipUnless(shutil.which("swiftc") and sys.platform == "linux", "Swift on Linux")
class Apps(unittest.TestCase):
    def test_calendars_are_refused(self):
        steps = [["tap", "Ask"], ["eventually", "notDetermined false denied notDetermined", "5000"], ["tap", "Save"], ["expect", "true 3 0"],
                 ["tap", "Remind"], ["eventually", "reminders false true", "5000"], ["tap", "Edit"], ["expect", "Oil change"],
                 ["tap", "Cancel"], ["expect", "canceled Oil change"]]
        with tempfile.TemporaryDirectory() as temp:
            temp = Path(temp)
            (temp / "Root.swift").write_text(APP)
            (temp / "checks.json").write_text(json.dumps({"calendars": steps}))
            result = subprocess.run([ROOT / "vphone", "swift", temp / "Root.swift", "--view", "Root", "--checks", temp / "checks.json",
                                     "--output", temp / "out"], capture_output=True, text=True, timeout=900)
        output = result.stdout + result.stderr
        self.assertEqual(result.returncode, 0, output)
        self.assertIn("Not real: EKEventStore: ", output)
        self.assertIn("Not real: EKEventEditViewController: ", output)


if __name__ == "__main__":
    unittest.main()
