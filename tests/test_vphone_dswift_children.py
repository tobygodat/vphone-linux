"""Exercise child state through the same Swift compiler and CLI as a user app."""

import json
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
KIT = ROOT / "swift-host/examples/TrailKit"


@unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
class SwiftChildren(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.base = Path(temp.name)

    def check(self, suite, source=None, status=0):
        work = self.base / self._testMethodName
        work.mkdir()
        sources = sorted(KIT.glob("*.swift"))
        if source:
            (work / "Root.swift").write_text("import SwiftUI\n" + source)
            sources = ["Root.swift", "--view", "Root"]
        (work / "checks.json").write_text(json.dumps(suite))
        result = subprocess.run(
            [ROOT / "vphone", "swift", *sources, "--checks", "checks.json", "--output", "out"],
            cwd=work, env=dict(os.environ, XDG_CACHE_HOME=str(self.base / "cache")),
            capture_output=True, text=True, timeout=60, check=False,
        )
        self.assertEqual(result.returncode, status, result.stdout + result.stderr)
        self.host = work / "out/swift-host"
        results = json.loads((self.host / "report.json").read_text())["results"]
        self.assertEqual([r["name"] for r in results], list(suite))
        for r in results:
            self.assertEqual(r["steps"], suite[r["name"]])
            if r["ok"]:
                self.assertEqual(r["completed"], len(r["steps"]))
        return results

    def test_list_reorders_filters_and_updates_parent(self):
        result, = self.check(json.loads((KIT / "checks.json").read_text()))
        frames = json.loads((self.host / result["directory"] / "trace.json").read_text())["frames"]

        def switches(node):
            if node["kind"] == "toggle":
                yield node["identifier"], node["value"]
            for child in node.get("children", []):
                yield from switches(child)

        states = {f["step"]: list(switches(f["tree"][0])) for f in frames}
        self.assertEqual(states[0], [("pack-shell", "off"), ("pack-water", "off"), ("pack-lamp", "off")])
        self.assertEqual(states[3], [("pack-lamp", "off"), ("pack-water", "off"), ("pack-shell", "on")])
        self.assertEqual(states[13], [("pack-lamp", "on"), ("pack-water", "off")])
        self.assertEqual(states[16], [("pack-shell", "off"), ("pack-water", "off"), ("pack-lamp", "on")])

    def test_wrong_sibling_and_position_expectations_fail(self):
        sibling, position, removed = self.check({
            "sibling": [["tap", "pack-shell"], ["value", "pack-water", "on"]],
            "position": [["enter", "note-shell", "dry"], ["tap", "reverse"], ["value", "note-lamp", "dry"]],
            "removed": [["tap", "pack-shell"], ["tap", "filter"], ["tap", "filter"], ["value", "pack-shell", "on"]],
        }, status=1)
        for result, step, actual in [(sibling, 2, "off"), (position, 3, ""), (removed, 4, "off")]:
            self.assertEqual(result["failed_step"], step)
            self.assertIn(f'got "{actual}"', result["error"])

    def test_same_type_siblings_and_branch_replacement(self):
        self.check({"branches": [
            ["enter", "before", "first"], ["enter", "swap", "second"], ["enter", "after", "third"],
            ["tap", "Replace"], ["absent", "before"], ["value", "swap", ""], ["value", "after", "third"],
            ["enter", "swap", "fourth"], ["tap", "Replace"], ["value", "before", ""],
            ["value", "swap", ""], ["value", "after", "third"],
        ]}, """
struct Field: View {
    let name: String
    @State private var text = ""
    var body: some View { TextField(name, text: $text) }
}
struct Root: View {
    @State private var changed = false
    var body: some View {
        Button("Replace") { changed.toggle() }
        if !changed { Field(name: "before") }
        if changed { Field(name: "swap") } else { Field(name: "swap") }
        Field(name: "after").padding()
    }
}
""")

    def test_one_view_value_shows_in_several_places_and_again(self):
        result, = self.check({"all": [
            ["tap", "add"], ["expect", "left 1 1"], ["expect", "right 0 0"], ["tap", "Hide"], ["absent", "left 1 1"],
            ["tap", "Hide"], ["expect", "left 0 0"], ["expect", "right 0 0"],
        ]}, """
final class Model: ObservableObject { @Published var count = 0 }
struct Counter: View {
    var name = ""
    @State private var count = 0
    @StateObject private var model = Model()
    var body: some View {
        Text("\\(name) \\(count) \\(model.count)")
        Button(name == "left" ? "add" : "other") { count += 1; model.count += 1 }
    }
}
struct Root: View {
    private let counter = Counter()
    @State private var hides = false
    var body: some View {
        if !hides { named("left"); named("right") }
        Button("Hide") { hides.toggle() }
    }
    private func named(_ name: String) -> some View {
        var copy = counter
        copy.name = name
        return copy
    }
}
""")
        self.assertTrue(result["ok"], result.get("error"))

    def test_nested_key_scopes_and_multiple_fields(self):
        self.check({"groups": [
            ["enter", "a1", "left"], ["enter", "b1", "right"], ["enter", "b1-extra", "more"],
            ["tap", "Reverse"], ["value", "b1", "right"], ["value", "b1-extra", "more"],
            ["value", "a1", "left"], ["value", "a1-extra", ""], ["value", "a2", ""], ["value", "b2", ""],
        ]}, r"""
struct Key: Hashable, CustomStringConvertible {
    let name: String
    func hash(into hasher: inout Hasher) { hasher.combine(0) }
    var description: String { "key" }
}
struct Field: View {
    let name: String
    @State private var first = ""
    @State private var second = ""
    var body: some View {
        TextField(name, text: $first)
        TextField(name + "-extra", text: $second)
    }
}
struct Root: View {
    @State private var groups = [Key(name: "a"), Key(name: "b")]
    var body: some View {
        Button("Reverse") { groups.reverse() }
        ForEach(groups, id: \.self) { group in
            VStack {
                ForEach([1, 2], id: \.self) { index in
                    Field(name: "\(group.name)\(index)").disabled(false)
                }
            }
        }
    }
}
""")

    def test_duplicate_id_after_action(self):
        """As recorded on iOS 27.2 in the case RepeatedIDs, the first row shows again in place of the second."""
        result, = self.check({"duplicate": [["expect", "Add"], ["tap", "Add"]]}, r"""
struct Field: View {
    @State private var on = false
    var body: some View { Toggle("Visible", isOn: $on) }
}
struct Root: View {
    @State private var ids = [1]
    var body: some View {
        Button("Add") { ids.append(1) }
        ForEach(ids, id: \.self) { _ in Field() }
    }
}
""")
        frames = json.loads((self.host / result["directory"] / "trace.json").read_text())["frames"]
        self.assertEqual([json.dumps(frame["tree"]).count('"Visible"') for frame in frames], [1, 2])


if __name__ == "__main__":
    unittest.main()
