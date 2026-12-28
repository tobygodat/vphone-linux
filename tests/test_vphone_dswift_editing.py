"""Edit mode and selection in lists, against the recordings ListEdits and ListPicks of iOS 27.2."""

import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "swift-host"))

import layout
from render import leaves, render


@unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
class Editing(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.base = Path(temp.name)
        cls.env = dict(os.environ, XDG_CACHE_HOME=str(cls.base / "cache"))

    def run_app(self, source, steps):
        """The titles on each screen, and the last tree."""
        work = Path(tempfile.mkdtemp(dir=self.base))
        (work / "Root.swift").write_text("import SwiftUI\n" + source)
        (work / "checks.json").write_text(json.dumps({"all": steps}))
        result = subprocess.run(
            [ROOT / "vphone", "swift", "Root.swift", "--view", "Root", "--checks", "checks.json", "--output", "out"],
            cwd=work, env=self.env, capture_output=True, text=True, timeout=180,
        )
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        trees = [frame["tree"] for frame in json.loads((work / "out/swift-host/0001/trace.json").read_text())["frames"]]
        for tree in trees:
            list(layout.checked(tree))
            for phone in (False, True):
                self.assertEqual(len(re.findall(r"<text(?! data-aside)", render(tree, phone=phone))), len([*leaves(tree)]))
        return [[item.get("label") or item["title"] for item in layout.positions(tree)] for tree in trees], trees

    def test_edit_mode_names_what_a_row_can_do(self):
        titles, trees = self.run_app("""
struct Root: View {
    @State private var names = ["Ada", "Bo", "Cy", "Di"]
    var body: some View {
        NavigationStack {
            List {
                ForEach(names, id: \\.self) { name in Text(name).deleteDisabled(name == "Cy").moveDisabled(name == "Di") }
                    .onDelete { names.remove(atOffsets: $0) }
                    .onMove { names.move(fromOffsets: $0, toOffset: $1) }
                Text("plain")
            }
            .toolbar { EditButton() }
        }
    }
}
""", [["expect", "Bo"], ["tap", "Edit"], ["expect", "Bo"], ["move", "Ada", "Cy"], ["swipe", "Bo", "left"], ["tap", "Delete"], ["tap", "Done"]])
        self.assertEqual(titles[0], ["Edit", "Ada", "Bo", "Cy", "Di", "plain"])
        self.assertEqual(titles[1], ["Done", "Remove, Ada", "Reorder Ada", "Remove, Bo", "Reorder Bo", "Cy", "Reorder Cy", "Remove, Di", "plain"])
        self.assertEqual(titles[-1], ["Edit", "Cy", "Ada", "Di", "plain"])
        rects = {item.get("label") or item["title"]: item["rect"] for item in layout.positions(trees[1])}
        plain = {item["title"]: item["rect"] for item in layout.positions(trees[0])}
        for name in ("Bo", "Di"):
            self.assertEqual(rects["Remove, " + name], plain[name])
        self.assertEqual(rects["Done"], [346, 66, 36, 36])
        x, y, width, height = rects["Remove, Bo"]
        self.assertEqual(rects["Reorder Bo"], [340.5, y + 4, 27, 44])

    def test_rows_of_an_open_group_and_with_badges_can_be_edited(self):
        titles, _ = self.run_app("""
struct Root: View {
    @State private var names = (0..<40).map { "n\\($0)" }
    var body: some View {
        NavigationStack {
            List {
                DisclosureGroup("Group", isExpanded: .constant(true)) {
                    ForEach(names, id: \\.self) { Text($0).badge(3) }.onDelete { names.remove(atOffsets: $0) }
                }
            }.toolbar { EditButton() }
        }
    }
}
""", [["expect", "n1"], ["tap", "Edit"], ["swipe", "n1", "left"], ["tap", "Delete"], ["scroll", "n39"], ["scroll", "n0"]])
        self.assertEqual(titles[1][:4], ["Done", "Group", "Remove, n0", "Remove, n1"])
        self.assertEqual(titles[3][:4], ["Done", "Group", "Remove, n0", "Remove, n2"])
        self.assertIn("Remove, n39", titles[4])
        self.assertNotIn("Remove, n0", titles[4])
        self.assertEqual(titles[5][:4], titles[3][:4])

    def test_rows_are_selected_by_id_or_tag(self):
        titles, trees = self.run_app("""
struct Root: View {
    @State private var one: Int?
    @State private var many = Set<Int>()
    @State private var log = "none"
    @State private var tagged = false
    var body: some View {
        NavigationStack {
            VStack {
                Text("one \\(one ?? -1) many \\(many.sorted()) \\(log)")
                Button("Tags") { tagged = true }
                if tagged {
                    List(selection: $one) {
                        Text("tag 1").tag(1); Text("no tag"); Text("own id").id(3); Text("optional").tag(Optional(6))
                        Button("button") { log = "button" }.tag(4)
                    }
                } else {
                    List(0..<3, id: \\.self, selection: $one) { Text("row \\($0)") }.frame(height: 200)
                    List(3..<6, id: \\.self, selection: $many) { Text("row \\($0)") }
                }
            }.toolbar { EditButton() }
        }
    }
}
""", [["expect", "row 1"], ["tap", "row 1"], ["tap", "row 1"], ["tap", "row 4"], ["tap", "row 5"], ["tap", "Edit"], ["tap", "row 3"], ["tap", "row 5"],
      ["tap", "row 3"], ["tap", "Done"], ["tap", "Tags"], ["tap", "tag 1"], ["tap", "button"]])
        seen = [next(title for title in page if title.startswith("one ")) for page in titles]
        self.assertEqual(seen, [
            "one -1 many [] none", "one 1 many [] none", "one 1 many [] none", "one 1 many [4] none", "one 1 many [5] none", "one 1 many [] none",
            "one 1 many [3] none", "one 1 many [3, 5] none", "one 1 many [5] none", "one 1 many [] none", "one 1 many [] none", "one 1 many [] none",
            "one 1 many [] button"])
        taps = {node["title"]: "taps" in node or node.get("gesture") for node, _ in leaves(trees[-1])}
        self.assertEqual([bool(taps[name]) for name in ("tag 1", "no tag", "own id", "optional")], [True, False, False, False])

    def test_an_app_can_hold_the_edit_mode(self):
        titles, _ = self.run_app("""
struct Root: View {
    @State private var mode = EditMode.active
    @State private var names = ["Ada"]
    var body: some View {
        VStack {
            Button("Toggle") { mode = mode.isEditing ? .inactive : .active }
            EditButton()
            List { ForEach(names, id: \\.self) { Text($0) }.onDelete { names.remove(atOffsets: $0) } }
        }.environment(\\.editMode, $mode)
    }
}
""", [["expect", "Done"], ["tap", "Toggle"], ["tap", "Edit"]])
        self.assertEqual(titles, [["Toggle", "Done", "Remove, Ada"], ["Toggle", "Edit", "Ada"], ["Toggle", "Done", "Remove, Ada"]])

    def test_each_screen_has_its_own_edit_mode(self):
        titles, _ = self.run_app("""
struct Mode: View {
    let place: String
    @Environment(\\.editMode) private var mode
    var body: some View { Text("\\(place) \\(mode.map { "\\($0.wrappedValue)" } ?? "nil")") }
}
struct Root: View {
    @Environment(\\.editMode) private var mode
    @State private var own = EditMode.inactive
    @State private var shows = false
    @State private var pushes = false
    var body: some View {
        VStack {
            Mode(place: "beside")
            NavigationStack {
                List {
                    Mode(place: "row")
                    Button("Push") { pushes = true }
                    Button("Sheet") { shows = true }
                }.toolbar { EditButton() }
                    .navigationDestination(isPresented: $pushes) { VStack { Mode(place: "pushed"); EditButton() } }
            }.sheet(isPresented: $shows) { VStack { Mode(place: "sheet"); EditButton() } }
            Mode(place: "bound").environment(\\.editMode, $own)
            Button("Set") { own = .active }
            Button("Outer") { mode?.wrappedValue = .active }
        }
    }
}
""", [["expect", "Push"], ["tap", "Edit"], ["tap", "Set"], ["tap", "Push"], ["tap", "Edit"], ["tap", "Back"], ["tap", "Done"], ["tap", "Outer"], ["tap", "Sheet"]])
        modes = [[title for title in page if title.endswith("active")] for page in titles]
        self.assertEqual(modes, [
            ["beside inactive", "row inactive", "bound inactive"], ["beside inactive", "row active", "bound inactive"],
            ["beside inactive", "row active", "bound active"], ["beside inactive", "pushed inactive", "bound active"],
            ["beside inactive", "pushed active", "bound active"], ["beside inactive", "row active", "bound active"],
            ["beside inactive", "row inactive", "bound active"], ["beside active", "row inactive", "bound active"], ["sheet inactive"]])

    def test_links_stay_shut_while_the_list_is_edited(self):
        """As recorded in EditLinks."""
        _, trees = self.run_app("""
struct Root: View {
    @State private var names = ["Ada", "Bo"]
    @State private var count = 0
    var body: some View {
        NavigationStack {
            List {
                ForEach(names, id: \\.self) { name in NavigationLink(name) { Text("Page \\(name)") } }.onDelete { names.remove(atOffsets: $0) }
                NavigationLink("Fixed") { Text("Page fixed") }
                NavigationLink("Value", value: 7)
                Section("More") { NavigationLink("Inner", value: 8) }
                Button("Add") { count += 1 }
                Text("Count \\(count)")
            }
            .navigationDestination(for: Int.self) { Text("Page \\($0)") }
            .toolbar { EditButton() }
        }
    }
}
""", [["tap", "Edit"], ["tap", "Value"], ["tap", "Inner"], ["expect", "Fixed"], ["tap", "Add"], ["expect", "Count 1"],
      ["swipe", "Bo", "left"], ["tap", "Delete"], ["absent", "Remove, Bo"], ["tap", "Done"], ["tap", "Ada"], ["expect", "Page Ada"], ["tap", "Back"], ["tap", "Value"], ["expect", "Page 7"]])
        found = {node.get("label") or node["title"]: disabled for node, disabled in leaves(trees[1])}
        self.assertEqual([found[name] for name in ("Remove, Ada", "Remove, Bo", "Fixed", "Value", "Inner", "Add")], [True, True, True, False, False, False])


if __name__ == "__main__":
    unittest.main()
