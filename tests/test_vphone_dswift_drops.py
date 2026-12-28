"""Drag and drop between the views of an app, with the step ["drop", what, where]."""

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

from support import Support


@unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
class Drops(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory(prefix="vphone-drops-")
        cls.addClassCleanup(temp.cleanup)
        cls.base = Path(temp.name)
        cls.env = {**os.environ, "VPHONE_DATA_DIR": str(cls.base / "data")}

    def exercise(self, source, steps, error=None):
        work = Path(tempfile.mkdtemp(dir=self.base))
        (work / "Main.swift").write_text(source)
        (work / "check.json").write_text(json.dumps({"check": steps}))
        result = subprocess.run(
            [ROOT / "vphone", "swift", "Main.swift", "--view", "Root", "--checks", "check.json", "--output", "out"],
            cwd=work, env=self.env, capture_output=True, text=True, timeout=180,
        )
        self.assertEqual(result.returncode, int(error is not None), result.stdout + result.stderr)
        if error:
            self.assertIn(error, result.stdout + result.stderr)
        return (work / "out/swift-host/0001/app.log").read_text().splitlines()

    def test_values_move_to_a_destination(self):
        printed = self.exercise("""import SwiftUI
struct Root: View {
    @State private var done: [String] = []
    var body: some View {
        VStack {
            ForEach(["One", "Two"], id: \\.self) { name in Text(name).draggable(name) { Text("Preview") } }
            Text("Link").draggable(URL(string: "https://example.com")!)
            VStack { Text("Done \\(done.joined(separator: ","))") }.frame(width: 200, height: 100).accessibilityIdentifier("box")
                .dropDestination(for: String.self) { items, place in
                    print("at", place.x, place.y)
                    done += items
                    return true
                } isTargeted: { print("over", $0) }
            Text("Plain")
        }
    }
}
""", [["drop", "Two", "box"], ["expect", "Done Two"], ["drop", "Link", "box"], ["expect", "Done Two"], ["drop", "One", "box"], ["expect", "Done Two,One"]])
        self.assertEqual(printed, ["over true", "over false", "at 100.0 50.0"] * 2)

    def test_what_cannot_be_dragged_says_so(self):
        source = """import SwiftUI
struct Root: View { var body: some View { VStack { Text("Card").draggable("card"); Text("Plain") } } }
"""
        self.exercise(source, [["expect", "Card"], ["drop", "Plain", "Card"]], "Plain can't be dragged")
        self.exercise(source, [["expect", "Card"], ["drop", "Card", "Plain"]], "Nothing can be dropped on Plain")
        self.exercise(source, [["expect", "Card"], ["drop", "Card", "Other"]], 'Nothing named "Other" to drop on')

    def test_a_delegate_reorders_and_refuses(self):
        printed = self.exercise("""import SwiftUI
import UniformTypeIdentifiers
struct Mover: DropDelegate {
    let name: String
    @Binding var names: [String]
    @Binding var dragged: String?
    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [UTType.text]) }
    func dropEntered(info: DropInfo) {
        guard let dragged, dragged != name, let from = names.firstIndex(of: dragged), let to = names.firstIndex(of: name) else { return }
        names.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
    }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: name == "C" ? .forbidden : .move) }
    func dropExited(info: DropInfo) { print("left", name) }
    func performDrop(info: DropInfo) -> Bool {
        dragged = nil
        for provider in info.itemProviders(for: [.plainText]) {
            _ = provider.loadObject(ofClass: NSString.self) { text, _ in print("got", text!) }
            provider.loadItem(forTypeIdentifier: "public.text", options: nil) { item, _ in print("bytes", (item as? Data)?.count ?? -1) }
            provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, error in print("image", data == nil, error != nil) }
        }
        return true
    }
}
struct Root: View {
    @State private var names = ["A", "B", "C"]
    @State private var dragged: String?
    @State private var isOver = false
    var body: some View {
        VStack {
            Text(names.joined())
            ForEach(names, id: \\.self) { name in
                Text(name)
                    .onDrag { dragged = name; return NSItemProvider(object: name as NSString) }
                    .onDrop(of: [UTType.text], delegate: Mover(name: name, names: $names, dragged: $dragged))
            }
            Text("Images").onDrop(of: [.image], isTargeted: $isOver) { _ in print("never"); return true }
            Text("Files").onDrop(of: ["public.item"], isTargeted: nil) { print("files", $0.count); return true }
        }
    }
}
""", [["drop", "A", "B"], ["expect", "BAC"], ["drop", "B", "C"], ["expect", "ACB"], ["drop", "A", "Images"], ["drop", "A", "Files"]])
        self.assertEqual(printed, ["got A", "bytes 1", "image true true", "left C", "files 1"])


class Choice(unittest.TestCase):
    def test_only_apps_with_drops_get_their_module(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp, "Main.swift")
            for line, needed in (("Text(name).onDrag { provider }", True), ("struct Mover: DropDelegate {", True),
                                 ("import LinkPresentation", True), ("DragGesture().onChanged(onDragged)", False), ('.draggable("a")', False)):
                path.write_text(line)
                self.assertEqual("VPhoneDrops" in Support([path]).modules, needed, line)


if __name__ == "__main__":
    unittest.main()
