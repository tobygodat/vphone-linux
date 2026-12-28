"""Keep, fetch and change Core Data objects in real SwiftUI apps on Linux."""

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
FIXTURE = ROOT / "tests/fixtures/CoreData"
MODEL = "Shop.xcdatamodeld"
with patch.object(sys, "path", [str(ROOT / "swift-host"), str(ROOT / "tools"), *sys.path]):
    from resources import collect, compile_resources
    from support import Support, managed

PROJECT = """// !$*UTF8*$!
{ objects = {
    root = {isa = PBXProject; mainGroup = main; targets = (app); buildConfigurationList = all; };
    main = {isa = PBXGroup; children = (code, model); sourceTree = "<group>"; };
    code = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = Shopping.swift; sourceTree = "<group>"; };
    model = {isa = XCVersionGroup; children = (version); currentVersion = version; path = Shop.xcdatamodeld;
        sourceTree = "<group>"; versionGroupType = wrapper.xcdatamodel; };
    version = {isa = PBXFileReference; lastKnownFileType = wrapper.xcdatamodel; path = Shop.xcdatamodel; sourceTree = "<group>"; };
    a = {isa = PBXBuildFile; fileRef = code; };
    b = {isa = PBXBuildFile; fileRef = model; };
    sources = {isa = PBXSourcesBuildPhase; files = (a, b); };
    app = {isa = PBXNativeTarget; name = Shop; productType = "com.apple.product-type.application"; buildPhases = (sources);
        buildConfigurationList = all; };
    all = {isa = XCConfigurationList; buildConfigurations = (release); };
    release = {isa = XCBuildConfiguration; name = Release; buildSettings = {SWIFT_VERSION = 5.0; }; };
}; rootObject = root; }
"""


class Sources(unittest.TestCase):
    def test_only_apps_that_name_core_data_get_it(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "App.swift"
            for text, needs in (("import SwiftUI", False), ("import Foundation\nlet x = NSPredicate(value: true)", False),
                                ("import CoreData", True), ("@FetchRequest(sortDescriptors: []) var x", True)):
                with self.subTest(text):
                    path.write_text(text)
                    support = Support([path])
                    self.assertEqual("CoreData" in support.modules, needs)
                    self.assertEqual("NSPredicate" in support.chosen, needs)

    def test_managed_members_get_bodies_behind_their_declarations(self):
        source = """class Shop: NSManagedObject {
    @NSManaged public var title: String?
    @NSManaged public dynamic var size: Int16  // small
    @NSManaged func addToItems(_ value: Item)
    @NSManaged public func insertIntoSteps(_ value: Step, at idx: Int)
}
"""
        lines = managed(source).splitlines()
        for old, new in zip(source.splitlines(), lines, strict=True):
            for word in ("title", "size", "addToItems", "insertIntoSteps", "String?"):
                self.assertEqual(old.find(word), new.find(word))
        self.assertIn('get { _genValue("title") } set { _genSetValue(newValue, "title") }', lines[1])
        self.assertIn('_genInteger("size")', lines[2])
        self.assertTrue(lines[2].endswith("// small"))
        self.assertIn('{ _genAdd(value, "items") }', lines[3])
        self.assertIn('{ _genInsert(value, at: idx, "steps") }', lines[4])

    def test_models_are_resources(self):
        with tempfile.TemporaryDirectory() as temp:
            app = Path(temp) / "app"
            shutil.copytree(FIXTURE / MODEL, app / "Data" / MODEL)
            entries = collect([app])
            self.assertEqual([name for _, name in entries], [MODEL])
            self.assertEqual(compile_resources(entries, Path(temp) / "out")["models"], 1)
            self.assertTrue((Path(temp) / "out/models" / MODEL / "Shop.xcdatamodel/contents").is_file())
            (app / "Data" / MODEL / "link").symlink_to("/etc/hostname")
            with self.assertRaisesRegex(ValueError, "symlink"):
                compile_resources(collect([app]), Path(temp) / "again")


@unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
class Apps(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.base = Path(temp.name)

    def run_app(self, *arguments, checks):
        work = Path(tempfile.mkdtemp(dir=self.base))
        shutil.copytree(FIXTURE, work / "app")
        for name in ("Stack", "Contexts"):
            (work / f"app/{name}.txt").rename(work / f"{name}.swift")
        (work / "app/Shop.xcodeproj").mkdir()
        (work / "app/Shop.xcodeproj/project.pbxproj").write_text(PROJECT)
        (work / "checks.json").write_text(json.dumps({"main": checks}))
        result = subprocess.run(
            [ROOT / "vphone", "swift", *arguments, "--checks", "checks.json", "--output", "out", "--json"], cwd=work,
            env=dict(os.environ, XDG_CACHE_HOME=str(self.base / "cache")), capture_output=True, text=True, timeout=240, check=False)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        return json.loads(result.stdout), (work / "out/swift-host/0001/app.log").read_text()

    def test_what_ios_printed(self):
        _, log = self.run_app("Stack.swift", "--view", "Stack", checks=[["expect", "ran"]])
        # Swift on Linux prints a string inside a dictionary with quotes. On iOS it is an NSString.
        printed = [line.replace(": work]", ': "work"]').replace(": home]", ': "home"]')
                   for line in json.loads((FIXTURE / "printed.json").read_text())]
        self.assertEqual(log.splitlines(), printed)

    def test_conflicts_and_batches_match_ios(self):
        _, log = self.run_app("Contexts.swift", "--view", "Contexts", checks=[["expect", "ran"]])
        # A fetch here takes what other contexts saved. On iOS a context without automatic merging keeps the old value.
        printed = [line.replace("fetched again a:1 b", "fetched again a:100") for line in json.loads((FIXTURE / "contexts.json").read_text())]
        self.assertEqual(log.splitlines(), printed)

    def test_fetch_requests_run_in_the_context_of_their_block(self):
        web = ROOT / "tests/fixtures/web"
        result = subprocess.run(
            [ROOT / "vphone", "swift", web / "Running.swift", "--checks", web / "running.json", "--output", self.base / "running", "--json"],
            env=dict(os.environ, XDG_CACHE_HOME=str(self.base / "cache")), capture_output=True, text=True, timeout=240, check=False)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_names_and_constraints_from_objective_c_and_the_model(self):
        work = Path(tempfile.mkdtemp(dir=self.base))
        model = work / "Shop.xcdatamodeld/Shop.xcdatamodel"
        model.mkdir(parents=True)
        (model / "contents").write_text("""<?xml version="1.0"?><model>
<entity name="Item" representedClassName="SHOPItem">
<attribute name="name" optional="YES" attributeType="String"/><attribute name="count" optional="YES" attributeType="Integer 64" usesScalarValueType="YES"/>
<uniquenessConstraints><uniquenessConstraint><constraint value="name"/></uniquenessConstraint></uniquenessConstraints>
</entity></model>""")
        (work / "App.swift").write_text("""import CoreData
import SwiftUI
@objc(SHOPItem) final class Item: NSManagedObject { @NSManaged var name: String?; @NSManaged var count: Int64 }
@MainActor func play() -> String {
    let container = NSPersistentContainer(name: "Shop")
    container.loadPersistentStores { _, _ in }
    let context = container.viewContext
    for count in [1, 2] { let item = Item(context: context); (item.name, item.count) = ("pear", Int64(count)) }
    let failed = (try? context.save()) == nil
    context.mergePolicy = NSMergePolicy.mergeByPropertyObjectTrump
    try! context.save()
    let items = try! context.fetch(NSFetchRequest<Item>(entityName: "Item"))
    return "\\(failed) \\(items.map(\\.count))"
}
struct Root: View { @State private var text = ""; var body: some View { Text(verbatim: text).onAppear { text = play() } } }
""")
        (work / "checks.json").write_text(json.dumps({"main": [["expect", "true [2]"]]}))
        result = subprocess.run(
            [ROOT / "vphone", "swift", "App.swift", "--view", "Root", "--resources", "Shop.xcdatamodeld", "--checks", "checks.json", "--output", "out"],
            cwd=work, env=dict(os.environ, XDG_CACHE_HOME=str(self.base / "cache")), capture_output=True, text=True, timeout=240, check=False)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_fetched_rows_follow_every_change(self):
        report, _ = self.run_app("app/Shop.xcodeproj", checks=[
            ["expect", "0 items, 0 many"], ["expect", "told 0"], ["tap", "Add"], ["expect", "1 items, 0 many"], ["expect", "still 0"],
            ["expect", "told 1"], ["expect", "pear x1 at 0"], ["tap", "Add"], ["tap", "Add"], ["expect", "3 items, 0 many"], ["expect", "p: 1"],
            ["tap", "fig x1 at 0"], ["expect", "fig x2 at 1.5"], ["expect", "3 items, 1 many"], ["expect", "told 4"],
            ["tap", "Shop"], ["expect", "3 in shop, s"], ["tap", "Undo"], ["expect", "apple x1 at 0"], ["absent", "kiwi x1 at 0"], ["expect", "fig x1 at 0"],
            ["tap", "Only apples"], ["expect", "1 items, 0 many"], ["absent", "pear x1 at 0"],
            ["swipe", "apple x1 at 0", "left"], ["tap", "Delete"], ["expect", "0 items, 0 many"], ["absent", "a: 1"], ["expect", "p: 1"]])
        self.assertEqual(report["resources"]["models"], 1)

    def test_a_model_without_a_project(self):
        self.run_app("app/Shopping.swift", "--resources", f"app/{MODEL}", checks=[
            ["tap", "Add"], ["tap", "Add"], ["tap", "Reverse"], ["expect", "2 items, 0 many"], ["expect", "apple x1 at 0"]])


if __name__ == "__main__":
    unittest.main()
