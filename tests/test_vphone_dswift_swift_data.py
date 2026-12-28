"""Keep, query and change SwiftData models in real SwiftUI apps on Linux."""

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
EXAMPLES = ROOT / "swift-host/examples"
FIXTURE = ROOT / "tests/fixtures/SwiftData"
with patch.object(sys, "path", [str(ROOT / "swift-host"), *sys.path]):
    from support import Support


class Choice(unittest.TestCase):
    def test_only_apps_that_import_swift_data_get_it(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "App.swift"
            for line, isBuilt in (("// SwiftData", False), ("import SwiftDatabase", False), ("import CoreData", False), ("import SwiftData", True)):
                path.write_text(f"import SwiftUI\n{line}\n")
                support = Support([path])
                self.assertEqual("SwiftData" in support.modules, isBuilt, line)
                if not isBuilt:
                    self.assertEqual(support.macros(None, None, None, None, None, None), [], line)


@unittest.skipUnless(shutil.which("swiftc") and sys.platform == "linux", "Swift on Linux")
class SwiftData(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.base = Path(temp.name)

    def run_checks(self, source, checks, *more):
        out = Path(tempfile.mkdtemp(dir=self.base)) / "out"
        result = subprocess.run([ROOT / "vphone", "swift", source, *more, "--checks", checks, "--output", out],
                                env=dict(os.environ, XDG_CACHE_HOME=str(self.base / "cache")), capture_output=True, text=True, timeout=600)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        return out / "swift-host"

    def run_view(self, text, view, steps, *more):
        work = Path(tempfile.mkdtemp(dir=self.base))
        (work / "App.swift").write_text(text)
        (work / "check.json").write_text(json.dumps({"check": steps}))
        folder = self.run_checks(work / "App.swift", work / "check.json", "--view", view, *more) / "0001"
        return (folder / "app.log").read_text().splitlines()

    def test_the_example(self):
        report = json.loads((self.run_checks(EXAMPLES / "Greenhouse.swift", EXAMPLES / "greenhouse.json") / "report.json").read_text())
        self.assertTrue(report["ok"])

    def test_what_apple_printed(self):
        log = self.run_view((FIXTURE / "Models.txt").read_text(), "Models", [["expect", "ran"]])
        self.assertEqual(log, json.loads((FIXTURE / "printed.json").read_text()))

    def test_queries_follow_every_change(self):
        """The results are from SwiftDataQuery in tobygodat/swiftui-reference."""
        log = self.run_view("""import SwiftData
import SwiftUI
@Model final class Job {
    var name: String
    var rank: Int
    init(_ name: String, rank: Int) { self.name = name; self.rank = rank }
}
struct Root: View { var body: some View { Jobs(over: 5).modelContainer(for: Job.self, inMemory: true) } }
struct Jobs: View {
    @Query(sort: \\Job.rank) private var all: [Job]
    @Query private var high: [Job]
    @Query var plain: [Job]
    @Environment(\\.modelContext) private var context
    init(over limit: Int) { _high = Query(filter: #Predicate { $0.rank > limit }) }
    var body: some View {
        let _ = print(all.map(\\.name), high.count, plain.count)
        VStack {
            Button("Insert") { context.insert(Job("t\\(all.count)", rank: 10 - all.count)) }
            Button("Raise") { all.first?.rank = 20 }
            Button("Rename") { all.first?.name = "renamed" }
            Button("Delete") { if let first = all.first { context.delete(first) } }
            Button("Roll back") { context.rollback() }
            Button("Save") { try? context.save() }
        }
    }
}
""", "Root", [*(["tap", name] for name in ("Insert", "Insert", "Save", "Raise", "Rename", "Save", "Delete", "Roll back")), ["expect", "Save"]])
        seen = [line for index, line in enumerate(log) if index == 0 or line != log[index - 1]]
        self.assertEqual(seen, ['[] 0 0', '["t0"] 1 1', '["t1", "t0"] 2 2', '["t0", "t1"] 2 2', '["renamed", "t1"] 2 2', '["t1"] 1 1', '["renamed", "t1"] 2 2'])

    def test_a_model_that_is_not_final(self):
        """Apple's SwiftData prints the same line."""
        log = self.run_view("""import SwiftData
import SwiftUI
@Model class Plant {
    #Unique<Plant>([\\.name])
    var name: String
    var height = 1
    init(name: String) { self.name = name }
}
@Model class Pot {
    var plant: Plant?
    init() {}
}
struct Root: View { var body: some View { Plants().modelContainer(for: [Plant.self, Pot.self], inMemory: true) } }
struct Plants: View {
    @Environment(\\.modelContext) private var context
    var body: some View {
        Button("Insert") {
            let pot = Pot()
            context.insert(pot)
            pot.plant = Plant(name: "ivy")
            pot.plant?.height += 1
            for _ in 0..<2 { context.insert(Plant(name: "fern")) }
            try? context.save()
            print((try? context.fetch(FetchDescriptor<Plant>(sortBy: [SortDescriptor(\\.name)])))?.map { "\\($0.name) \\($0.height)" } ?? [])
        }
    }
}
""", "Root", [["tap", "Insert"], ["expect", "Insert"]])
        self.assertEqual(log, ['["fern 1", "ivy 2"]'])

    def test_the_main_context_saves_by_itself(self):
        log = self.run_view("""import SwiftData
import SwiftUI
@Model final class Memo { var text = "a"; init() {} }
struct Root: View {
    var body: some View { Memos().modelContainer(for: Memo.self, inMemory: true) }
}
struct Memos: View {
    @Environment(\\.modelContext) private var context
    @State private var saves = 0
    var body: some View {
        Button("Insert") { context.insert(Memo()); print(context.hasChanges) }
        Text("Saved \\(saves) times").onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)) { _ in saves += 1 }
    }
}
""", "Root", [["tap", "Insert"], ["expect", "Saved 0 times"], ["eventually", "Saved 1 times", "25000"]], "--timeout", "40")
        self.assertEqual(log, ["true"])

    def test_values_actors_and_identifiers(self):
        log = self.run_view("""import SwiftData
import SwiftUI
enum Kind: String, Codable { case plain, loud }
struct Spot: Codable, Equatable { var x: Int, y: Int }
@Model final class Thing {
    #Unique<Thing>([\\.name, \\.number])
    var name: String
    var number: Int
    var kind = Kind.plain
    var spot: Spot?
    var tags: [String] = []
    var small: Int16 = 3
    var link: URL?
    let made: Date
    @Transient var note = "fresh"
    var label: String { "\\(name)-\\(number)" }
    init(_ name: String, _ number: Int) { self.name = name; self.number = number; made = Date(timeIntervalSince1970: 60) }
}
enum First: VersionedSchema {
    static let versionIdentifier = Schema.Version(1, 0, 0)
    static var models: [any PersistentModel.Type] { [Thing.self] }
}
enum Plan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [First.self] }
    static var stages: [MigrationStage] { [] }
}
@ModelActor actor Store {
    func add(_ name: String) throws -> PersistentIdentifier {
        let thing = Thing(name, 7)
        modelContext.insert(thing)
        try modelContext.save()
        return thing.persistentModelID
    }
}
@MainActor func play() async throws {
    let container = try ModelContainer(for: Schema(versionedSchema: First.self), migrationPlan: Plan.self, configurations: ModelConfiguration(cloudKitDatabase: .none))
    let context = container.mainContext
    let thing = Thing("a", 1)
    (thing.kind, thing.spot, thing.tags, thing.link) = (.loud, Spot(x: 1, y: 2), ["p", "q"], URL(string: "https://example.com"))
    context.insert(thing)
    context.insert(Thing("a", 2))
    context.insert(Thing("a", 1))
    try context.save()
    let all = try context.fetch(FetchDescriptor<Thing>(sortBy: [SortDescriptor(\\.number)]))
    print(all.map(\\.label), all.map(\\.kind.rawValue))
    let other = ModelContext(container)
    let copy = Thing("b", 3)
    (copy.kind, copy.spot, copy.tags, copy.link) = (.loud, Spot(x: 1, y: 2), ["p", "q"], URL(string: "https://example.com"))
    context.insert(copy)
    try context.save()
    let read = try other.fetch(FetchDescriptor<Thing>(predicate: #Predicate { $0.name == "b" }))[0]
    print(read === copy, read.kind, read.spot!.y, read.tags, read.small, read.link!, read.made.timeIntervalSince1970, read.note)
    let id = try await Store(modelContainer: container).add("actor")
    print((context.model(for: id) as! Thing).label)
    let coded = try JSONDecoder().decode(PersistentIdentifier.self, from: JSONEncoder().encode(id))
    print(coded == id, (context.model(for: coded) as! Thing).label, coded.entityName)
    try context.delete(model: Thing.self, where: #Predicate { $0.name == "a" })
    print(try context.fetchCount(FetchDescriptor<Thing>()))
    print(URL.applicationSupportDirectory.isFileURL)
}
struct Root: View {
    @State private var text = "running"
    var body: some View { Text(text).task { try! await play(); text = "ran" } }
}
""", "Root", [["expect", "ran"]])
        self.assertEqual(log, ['["a-1", "a-2"] ["plain", "plain"]', 'false loud 2 ["p", "q"] 3 https://example.com 60.0 fresh', "actor-7",
                               "true actor-7 Thing", "2", "true"])


if __name__ == "__main__":
    unittest.main()
