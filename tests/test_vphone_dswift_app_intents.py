"""Check apps that offer App Intents and Spotlight items, on Linux."""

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

SOURCE = """import SwiftUI
import AppIntents
import CoreSpotlight

enum Size: String, AppEnum {
    case small, large
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Size"
    static let caseDisplayRepresentations: [Size: DisplayRepresentation] = [.small: "Small", .large: DisplayRepresentation(title: "Large", subtitle: "For two")]
}
struct Tea: AppEntity, IndexedEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Tea"
    static let defaultQuery = TeaQuery()
    let id: String
    @Property(title: "Minutes") var minutes: Int
    init(_ id: String, _ minutes: Int) { self.id = id; self.minutes = minutes }
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\\(id)", image: .init(systemName: "cup.and.saucer")) }
}
struct TeaQuery: EntityStringQuery {
    static let all = [Tea("Green", 2), Tea("Black", 4)]
    func entities(for identifiers: [Tea.ID]) async throws -> [Tea] { Self.all.filter { identifiers.contains($0.id) } }
    func entities(matching string: String) async throws -> [Tea] { Self.all.filter { $0.id.localizedCaseInsensitiveContains(string) } }
    func suggestedEntities() async throws -> [Tea] { Self.all }
}
@MainActor final class Kitchen: ObservableObject {
    static let shared = Kitchen()
    @Published var said = "ready"
}
struct Brew: AppIntent {
    static var title: LocalizedStringResource { "Brew" }
    static let description = IntentDescription("Makes tea.")
    static let openAppWhenRun = true
    @Parameter(title: "Tea") var tea: Tea
    @Parameter(title: "Size", default: .large) var size: Size
    @Parameter(title: "Note", inputOptions: String.IntentInputOptions(multiline: true)) var note: String?
    @Parameter(title: "Cups", default: 1, inclusiveRange: (1, 4)) var cups: Int
    init() {}
    init(_ tea: Tea) { self.tea = tea }
    static var parameterSummary: some ParameterSummary { Summary("Brew \\(\\.$tea) in \\(\\.$size)") { \\.$note; \\.$cups } }
    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<Tea> & ProvidesDialog {
        Kitchen.shared.said = "\\(tea.id) \\(tea.minutes) \\(size.rawValue) \\(note ?? "plain") \\(cups)"
        return .result(value: tea, dialog: "Your \\(tea.id) tea is ready.")
    }
}
struct Rename: AppIntent {
    static var title: LocalizedStringResource { "Rename" }
    @Parameter(title: "Name", requestValueDialog: "What name?") var name: String?
    @MainActor func perform() async throws -> some IntentResult {
        do { _ = try await $name.requestValue("What name?") } catch { Kitchen.shared.said = "nobody answered" }
        return .result()
    }
}
struct Docs: AppIntent {
    static var title: LocalizedStringResource { "Docs" }
    func perform() async throws -> some IntentResult & OpensIntent { .result(opensIntent: OpenURLIntent(URL(string: "https://example.com/tea")!)) }
}
struct Shown: AppIntent {
    static var title: LocalizedStringResource { "Shown" }
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView { .result(dialog: "Tea", view: Text("Tea")) }
}
struct Quiet: SetFocusFilterIntent {
    static var title: LocalizedStringResource { "Quiet" }
    @Parameter(title: "Quiet", default: false) var isQuiet: Bool
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: isQuiet ? "Quiet" : "All") }
    func perform() async throws -> some IntentResult { .result() }
}
struct Spot: WidgetConfigurationIntent {
    static var title: LocalizedStringResource { "Spot" }
    @Parameter(title: "Size", default: .small) var size: Size
}
struct TeaShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: Brew(), phrases: ["Brew \\(\\.$tea) with \\(.applicationName)", "Tea"], shortTitle: "Brew", systemImageName: "cup.and.saucer")
        AppShortcut(intent: Docs(), phrases: ["\\(.applicationName) help"])
    }
}
struct Root: View {
    @ObservedObject private var kitchen = Kitchen.shared
    var body: some View { VStack {
        Text(kitchen.said).appEntityIdentifier(EntityIdentifier(for: Tea.self, identifier: "Green"))
        Button("Brew", intent: Brew(Tea("Green", 2)))
        Button(intent: Docs()) { Label("Docs", systemImage: "book") }
        Button("Rename", intent: Rename())
        Toggle("Shown", isOn: false, intent: Shown())
        Button("Find") { Task {
            let found = try await Tea.defaultQuery.entities(matching: "bl")
            let result = try await Brew(found[0]).perform()
            kitchen.said = "found \\(result.value?.id ?? "none") \\(Size.large.localizedStringResource.key)"
        } }
        Button("Index") { Task {
            try await CSSearchableIndex.default().indexAppEntities(TeaQuery.all)
            TeaShortcuts.updateAppShortcutParameters()
            kitchen.said = "indexed \\(TeaShortcuts.appShortcuts.count)"
        } }
        SiriTipView(intent: Docs())
    } }
}
"""


class Choice(unittest.TestCase):
    def test_only_apps_that_import_them_get_them(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "App.swift"
            for line, wanted in (("// AppIntents", set()), ("import AppIntents", {"AppIntents", "CoreSpotlight"}), ("import CoreSpotlight", {"CoreSpotlight"})):
                path.write_text(f'import SwiftUI\n{line}\nlet text = "\\(1)"\n')
                modules = Support([path]).modules
                self.assertEqual({"AppIntents", "CoreSpotlight"} & set(modules), wanted, line)
                self.assertFalse({"VPhoneStrings", "VPhoneNumbers"} <= set(modules), line)


@unittest.skipUnless(shutil.which("swiftc") and sys.platform == "linux", "Swift on Linux")
class Apps(unittest.TestCase):
    def test_buttons_run_intents_and_siri_is_not_there(self):
        steps = [["expect", "ready"], ["tap", "Brew"], ["eventually", "Green 2 large plain 1", "5000"],
                 ["tap", "Rename"], ["eventually", "nobody answered", "5000"],
                 ["tap", "Find"], ["eventually", "found Black Large", "5000"],
                 ["tap", "Index"], ["eventually", "indexed 2", "5000"]]
        with tempfile.TemporaryDirectory() as temp:
            work = Path(temp)
            (work / "Root.swift").write_text(SOURCE)
            (work / "check.json").write_text(json.dumps({"check": steps}))
            result = subprocess.run(
                [ROOT / "vphone", "swift", "Root.swift", "--view", "Root", "--checks", "check.json", "--output", "out"],
                cwd=work, env=dict(os.environ, XDG_CACHE_HOME=str(work / "cache")), capture_output=True, text=True, timeout=600)
            output = result.stdout + result.stderr
            self.assertEqual(result.returncode, 0, output)
        for line in ("IntentParameter.requestValue: nobody can answer, because there is no Siri or Shortcuts",
                     "CSSearchableIndex.indexSearchableItems: there is no Spotlight, so nothing can be found there",
                     "AppShortcutsProvider.updateAppShortcutParameters: there is no Siri or Shortcuts app",
                     "SiriTipView: there is no Siri, so no tip is shown"):
            self.assertIn("Not real: " + line, output)


if __name__ == "__main__":
    unittest.main()
