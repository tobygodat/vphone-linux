"""Check the names that Foundation has on iOS and lacks on Linux."""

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
    from support import needed


class Choice(unittest.TestCase):
    def test_only_apps_that_name_them_get_them(self):
        for line, module in (("Measurement(value: 1, unit: UnitLength.meters)", "VPhoneMeasurements"), ("MeasurementFormatter()", "VPhoneMeasurements"),
                             ("NSFileCoordinator()", "VPhoneFiles"), ("kCFBundleNameKey as String", "VPhoneFiles"), ("let measurements = 1", None),
                             ("NSHashTable<Thing>.weakObjects()", "VPhoneTables"), ("NSMapTable<NSString, Thing>", "VPhoneTables")):
            self.assertEqual([name for name in needed(line) if name in ("VPhoneMeasurements", "VPhoneFiles", "VPhoneTables")], [module] if module else [], line)


@unittest.skipUnless(shutil.which("swiftc") and sys.platform == "linux", "Swift on Linux")
class Apps(unittest.TestCase):
    def test_measurements_and_file_coordination(self):
        source = """import Foundation
import SwiftUI
struct Root: View {
    private let us = Locale(identifier: "en_US"), france = Locale(identifier: "en_FR")
    private let run = Measurement(value: 5000, unit: UnitLength.meters), heat = Measurement(value: 21.5, unit: UnitTemperature.celsius)
    @State private var copied = "nothing yet"
    private var unit: String {
        let formatter = MeasurementFormatter()
        formatter.unitStyle = .long
        return [UnitDuration.hours, .minutes, .seconds].map { formatter.string(from: $0) }.joined(separator: " ")
    }
    var body: some View { VStack {
        Text(run.formatted(.measurement(width: .abbreviated).locale(us)) + ", " + run.formatted(.measurement(width: .wide).locale(france)))
        Text(heat.formatted(.measurement(width: .abbreviated, usage: .weather).locale(us)))
        Text(heat.formatted(.measurement(width: .abbreviated, usage: .asProvided).locale(us)))
        Text(unit)
        Text(kCFBundleNameKey as String)
        Text(copied)
        Button("Copy") {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("routes", isDirectory: true)
            var error: NSError?
            NSFileCoordinator().coordinate(readingItemAt: folder, options: .forUploading, error: &error) { copied = $0.lastPathComponent }
        }
    } }
}
"""
        steps = [["expect", "3.1 mi, 5 kilometers"], ["expect", "71°F"], ["expect", "21.5°C"], ["expect", "hours minutes seconds"], ["expect", "CFBundleName"],
                 ["tap", "Copy"], ["expect", "routes"]]
        with tempfile.TemporaryDirectory() as temp:
            work = Path(temp)
            (work / "Root.swift").write_text(source)
            (work / "check.json").write_text(json.dumps({"check": steps}))
            result = subprocess.run(
                [ROOT / "vphone", "swift", "Root.swift", "--view", "Root", "--checks", "check.json", "--output", "out"],
                cwd=work, env=dict(os.environ, XDG_CACHE_HOME=str(work / "cache")), capture_output=True, text=True, timeout=300)
            output = result.stdout + result.stderr
            self.assertEqual(result.returncode, 0, output)
        self.assertIn("Not real: NSFileCoordinator.coordinate: a folder to upload is not zipped", output)

    def test_tables_that_hold_objects_weakly(self):
        """The lines are what Apple's Foundation prints."""
        source = r"""import SwiftUI
import Foundation
final class Word: NSObject {
    let text: String
    init(_ text: String) { self.text = text }
    override var hash: Int { text.count }
    override func isEqual(_ other: Any?) -> Bool { (other as? Word)?.text == text }
}
final class Plain {}

func tables() {
    let one = Word("one"), same = Word("one"), two = Word("two")
    let set = NSHashTable<Word>.weakObjects()
    for word in [one, same, two] { set.add(word) }
    print("set", set.allObjects.count, set.contains(same), set.member(same) === one, set.contains(Word("six")))
    autoreleasepool { let gone = Word("gone"); set.add(gone); print("held", set.allObjects.count) }
    set.remove(same)
    print("left", set.allObjects.map(\.text))
    let exact = NSHashTable<Word>(options: [.weakMemory, .objectPointerPersonality])
    for word in [one, same] { exact.add(word) }
    print("exact", exact.allObjects.count, exact.contains(Word("one")))
    let plain = NSHashTable<Plain>(options: .strongMemory)
    plain.add(Plain()); plain.add(nil)
    print("plain", plain.count, plain.anyObject != nil)

    let names = NSMapTable<Word, Plain>.strongToWeakObjects()
    let kept = Plain()
    names.setObject(kept, forKey: one)
    autoreleasepool { let gone = Plain(); names.setObject(gone, forKey: two); print("map", names.object(forKey: two) === gone) }
    print("map", names.object(forKey: same) === kept, names.object(forKey: two) == nil)
    names.setObject(nil, forKey: Word("none"))
    let notes = NSMapTable<Plain, Word>(keyOptions: .weakMemory, valueOptions: .strongMemory)
    notes.setObject(one, forKey: kept)
    for _ in 0..<100 { let gone = Plain(); notes.setObject(two, forKey: gone) }
    print("notes", (notes.keyEnumerator().allObjects as! [Plain]).map { $0 === kept }, (notes.objectEnumerator()!.allObjects as! [Word]).map(\.text))
    notes.removeObject(forKey: kept)
    print("notes", notes.object(forKey: kept) == nil, notes.keyEnumerator().allObjects.count)
}
struct Root: View {
    var body: some View { Button("Run") { tables() } }
}
"""
        with tempfile.TemporaryDirectory() as temp:
            work = Path(temp)
            (work / "Root.swift").write_text(source)
            (work / "check.json").write_text('{"check": [["tap", "Run"], ["expect", "Run"]]}')
            result = subprocess.run(
                [ROOT / "vphone", "swift", "Root.swift", "--view", "Root", "--checks", "check.json", "--output", "out"],
                cwd=work, env=dict(os.environ, XDG_CACHE_HOME=str(work / "cache")), capture_output=True, text=True, timeout=300)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertEqual((work / "out/swift-host/0001/app.log").read_text().splitlines(), [
                "set 2 true true false",
                "held 3",
                'left ["two"]',
                "exact 2 false",
                "plain 1 true",
                "map true",
                "map true true",
                'notes [true] ["one"]',
                "notes true 0"])


if __name__ == "__main__":
    unittest.main()
