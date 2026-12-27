"""Check what Swift 5 and Swift 6 apps may do with views and state outside the main actor."""

import json
import os
import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

# IsolationForms in swiftui-reference.
FORMS = """import SwiftUI
struct Badge: View {
    let count: Int
    var body: some View { Text("Badge \\(count)") }
    func label() -> String { "Label \\(count)" }
}
struct Loud: ViewModifier {
    let mark: String
    func body(content: Content) -> some View { HStack { content; Text(mark) } }
    func note() -> String { "Loud \\(mark)" }
}
struct Maker {
    func title(_ count: Int) -> String { Badge(count: count).label() }
    func loud() -> String { Loud(mark: "!").note() }
    func close(_ dismiss: DismissAction) { dismiss() }
    func open(_ action: OpenURLAction, _ url: URL) { action(url) }
}
struct Parts {
    @ViewBuilder func pair(_ flag: Bool) -> some View {
        if flag { Text("Yes") } else { Text("No") }
        Image(systemName: "star")
    }
    func fixed() -> Binding<Bool> { .constant(true) }
    func reset(_ value: Binding<Int>) { value.wrappedValue = 0 }
}
struct Root: View {
    @State private var count = 1
    var body: some View {
        VStack {
            Text(Maker().title(count))
            Text(Maker().loud()).modifier(Loud(mark: "?"))
            Parts().pair(count > 1)
            Text("Fixed \\(String(Parts().fixed().wrappedValue))")
            Button("Add") { count += 1 }
            Button("Reset") { Parts().reset($count) }
        }
    }
}
"""

BACKGROUND = """import SwiftUI
import Dispatch
func later(_ work: @escaping @Sendable () -> Void) { DispatchQueue.global().async(execute: work) }
struct Child: View {
    @Binding var name: String
    var body: some View { VStack { Text("Name \\(name)"); Button("Bind") { later { name = "loaded" } } } }
}
struct Panel: View {
    @Environment(\\.dismiss) private var dismiss
    @Environment(\\.presentationMode) private var mode
    var body: some View {
        VStack {
            Button("Close") { later { dismiss() } }
            Button("Old close") { later { mode.wrappedValue.dismiss() } }
        }
    }
}
struct Root: View {
    @State private var count = 0
    @State private var name = "none"
    @State private var shows = false
    @SceneStorage("kept") private var kept = 0
    @FocusState private var focus
    @Environment(\\.openURL) private var openURL
    var body: some View {
        VStack {
            Text("Count \\(count), kept \\(kept)")
            Button("Set") { later { count = 1 } }
            Button("Same") { later { count = 0 } }
            Button("Read") { later { print(count) } }
            Button("Keep") { later { kept = 1 } }
            Button("Focus") { later { focus = true } }
            Button("Open") { later { openURL(URL(string: "https://example.com")!) } }
            Button("Main") { later { DispatchQueue.main.async { count = 7 } } }
            Button("Show") { shows = true }
            TextField("Field", text: $name).focused($focus)
            Child(name: $name)
        }.sheet(isPresented: $shows) { Panel() }
    }
}
"""


@unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
class Isolation(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.base = Path(temp.name)
        cls.env = dict(os.environ, XDG_CACHE_HOME=str(cls.base / "cache"), SWIFT_BACKTRACE="enable=no")

    def run_app(self, source, checks, mode):
        work = Path(tempfile.mkdtemp(dir=self.base))
        (work / "Root.swift").write_text(source)
        (work / "checks.json").write_text(json.dumps(checks))
        result = subprocess.run(
            [ROOT / "swift-host/run", "Root.swift", "--view", "Root", "--swift-version", mode, "--checks", "checks.json",
             "--jobs", "2", "--output", "out"],
            cwd=work, env=self.env, capture_output=True, text=True, timeout=180, check=False)
        return result, work / "out"

    def test_code_without_an_actor_can_use_views_as_on_apple(self):
        steps = [["expect", "Label 1"], ["expect", "Loud !"], ["expect", "?"], ["expect", "No"], ["expect", "Fixed true"],
                 ["tap", "Add"], ["expect", "Label 2"], ["expect", "Yes"], ["tap", "Reset"], ["expect", "Label 0"]]
        for mode in ("5", "6"):
            with self.subTest(mode=mode):
                result, _ = self.run_app(FORMS, {"main": steps}, mode)
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_swift_6_still_rejects_what_apple_rejects(self):
        # IsolationErrors in swiftui-reference.
        source = """import SwiftUI
            final class Ledger: ObservableObject { @Published var lines = 0 }
            struct Desk { @StateObject var ledger = Ledger() }
            extension Desk: View { var body: some View { Text("Lines \\(ledger.lines)") } }
            final class Notebook { static var shared = Notebook(); var pages = 1 }
            struct Root: View { var body: some View { VStack { Desk(); Text("Pages \\(Notebook.shared.pages)") } } }
        """
        checks = {"main": [["expect", "Lines 0"], ["expect", "Pages 1"]]}
        self.assertEqual(self.run_app(source, checks, "5")[0].returncode, 0)
        result, _ = self.run_app(source, checks, "6")
        self.assertEqual(result.returncode, 2, result.stdout + result.stderr)
        self.assertIn("static property 'shared' is not concurrency-safe", result.stdout)
        version = re.search(r"Swift version (\d+)\.(\d+)", subprocess.check_output(["swiftc", "--version"], text=True))
        if tuple(map(int, version.groups())) >= (6, 4):
            self.assertIn("memberwise initializer for 'Desk' cannot be both nonisolated and main actor-isolated", result.stdout)

    def test_the_apps_own_main_actor_code_stays_checked(self):
        source = """import SwiftUI
            @MainActor final class Desk { func tidy() {} }
            struct Helper { func run(_ desk: Desk) { desk.tidy() } }
            struct Root: View { var body: some View { Text("Never") } }
        """
        for mode in ("5", "6"):
            with self.subTest(mode=mode):
                result, _ = self.run_app(source, {"main": [["expect", "Never"]]}, mode)
                self.assertEqual(result.returncode, 2, result.stdout + result.stderr)
                self.assertIn("call to main actor-isolated instance method 'tidy()'", result.stdout)

    def test_state_used_from_a_background_thread_stops_the_app(self):
        said = {"Set": "@State was set", "Same": "@State was set", "Bind": "@State was set", "Read": "@State was read",
                "Keep": "@SceneStorage was set", "Focus": "@State was read", "Open": "A URL was opened",
                "Close": "A screen was dismissed", "Old close": "A screen was dismissed"}
        checks = {name: [*([["tap", "Show"]] if "lose" in name else []), ["tap", name], ["eventually", "Never", "5000"]]
                  for name in said}
        checks["Main"] = [["tap", "Main"], ["eventually", "Count 7, kept 0", "5000"]]
        _, output = self.run_app(BACKGROUND, checks, "5")
        results = json.loads((output / "report.json").read_text())["results"]
        self.assertEqual([r["name"] for r in results if r["ok"]], ["Main"])
        for result in results[:-1]:
            with self.subTest(result["name"]):
                log = (output / result["directory"] / "app.log").read_text()
                self.assertIn(f"{said[result['name']]} from a background thread. This host needs the main thread", log)


if __name__ == "__main__":
    unittest.main()
