"""Drive Swift destinations and bindings through the public Linux CLI."""

import json
import os
import shutil
import subprocess
import tempfile
import unittest
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DARKROOM = ROOT / "swift-host/examples/Darkroom"


@unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
class SwiftNavigation(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.base = Path(temp.name)

    def check(self, cases, source=None, status=0, app=False):
        work = self.base / self._testMethodName
        work.mkdir()
        sources = sorted(DARKROOM.glob("*.swift"))
        if source:
            (work / "Root.swift").write_text("import SwiftUI\n" + source)
            sources = ["Root.swift"] if app else ["Root.swift", "--view", "Root"]
        (work / "checks.json").write_text(json.dumps(cases))
        proc = subprocess.run(
            [ROOT / "vphone", "swift", *sources, "--checks", "checks.json", "--parallel", "2", "--output", "out"],
            cwd=work, env=dict(os.environ, XDG_CACHE_HOME=str(self.base / "cache")),
            capture_output=True, text=True, timeout=60, check=False,
        )
        self.assertEqual(proc.returncode, status, proc.stdout + proc.stderr)
        self.host = work / "out/swift-host"
        results = json.loads((self.host / "report.json").read_text())["results"]
        self.assertEqual([r["steps"] for r in results], list(cases.values()))
        self.assertEqual(len({r["pid"] for r in results}), len(cases))
        return results

    def test_rows_keep_orders_but_pop_discards_draft(self):
        cases = json.loads((DARKROOM / "checks.json").read_text())
        result, = self.check(cases)
        path = self.host / result["directory"]
        trace = json.loads((path / "trace.json").read_text())
        self.assertEqual(trace["completed"], 30)
        steps = [0, 2, 3, 6, 7, 8, 10, 15, 18, 19, 20, 24, 28]
        self.assertEqual([f["step"] for f in trace["frames"]], steps)
        for step in steps:
            labels = ["".join(t.itertext()) for t in ET.parse(path / f"{step:03}.svg").findall(".//{*}text")]
            if step in (0, 2, 10, 20, 28):
                self.assertEqual(labels[0], "Contact sheet")
                self.assertNotIn("Back", labels)
                self.assertNotIn("Queue prints", labels)
            else:
                title = "Proof 12" if step in (15, 18, 19) else "Proof 18"
                self.assertEqual(labels[:2], ["Back", title])
                self.assertNotIn("Contact sheet", labels)
                self.assertNotIn("Your name", labels)

    def test_disabled_covered_and_stale_targets_fail_in_place(self):
        enter = ["enter", "Your name", "Mira"]
        open_frame = [enter, ["tap", "Night ferry"]]
        results = self.check({
            "locked": [["expect", "Queue empty"], ["tap", "Night ferry"]],
            "wrong row": [*open_frame, ["expect", "Proof 12"]],
            "covered": [*open_frame, ["expect", "Proof 18"], ["tap", "Harbor fog"]],
            "text not link": [*open_frame, ["expect", "Night ferry"], ["tap", "Night ferry"]],
            "hidden field": [*open_frame, ["value", "Your name", "Mira"]],
            "popped": [*open_frame, ["tap", "Back"], ["expect", "Mira"], ["tap", "Add copy"]],
            "old draft": [*open_frame, ["tap", "Add copy"], ["tap", "Back"],
                          ["tap", "Night ferry"], ["expect", "Copies: 2"]],
            "root": [["expect", "Contact sheet"], ["tap", "Back"]],
        }, status=1)
        for result, (step, reason) in zip(results, [
            (2, "disabled"), (3, "Proof 18"), (4, "found 0"), (4, "found 0"),
            (3, "found 0"), (5, "found 0"), (6, "Copies: 1"), (2, "found 0"),
        ], strict=True):
            self.assertEqual(result["failed_step"], step)
            self.assertIn(reason, result["error"])
            self.assertNotIn(f"{step:03}.svg", result["frames"])

    def test_rebuild_selected_destination_by_key_and_pop_one_level(self):
        self.check({"move": [
            ["tap", "two"], ["expect", "two at 1"], ["enter", "Note", "Draft"],
            ["tap", "Reverse"], ["expect", "two at 0"], ["value", "Note", "Draft"],
            ["tap", "Review"], ["expect", "Draft"], ["enter", "Note", "Sent"],
            ["tap", "vphone.back"], ["value", "Note", "Sent"], ["tap", "Back"],
            ["absent", "Note"], ["tap", "two"], ["value", "Note", ""],
        ]}, r"""
struct Root: View {
    @State private var names = ["one", "two"]
    var body: some View {
        NavigationStack {
            List(names, id: \.self) { name in
                NavigationLink(name) {
                    Detail(name: name, first: names.first == name, reverse: { names.reverse() })
                }
            }
        }
    }
}
struct Detail: View {
    let name: String
    let first: Bool
    let reverse: () -> Void
    @State private var note = ""
    var body: some View {
        VStack {
            TextField("Note", text: $note)
            Button("Reverse", action: reverse)
            NavigationLink("Review", destination: TextField("Note", text: $note))
        }
        .navigationTitle("\(name) at \(first ? 0 : 1)")
    }
}
""")

    def test_duplicate_label_select_by_id_and_never_build_unselected_destinations(self):
        duplicate, blocked, second, back = self.check({
            "duplicate": [["expect", "Shelf"], ["tap", "Open"]],
            "blocked": [["expect", "Shelf"], ["tap", "Locked"]],
            "second": [["tap", "second"], ["expect", "B"], ["tap", "vphone.back"],
                       ["value", "first", "book"], ["tap", "first"], ["expect", "A"]],
            "back": [["tap", "second"], ["expect", "B"], ["tap", "Back"]],
        }, """
struct Root: View {
    var trap: Text { fatalError("evaluated an unselected destination") }
    var body: some View {
        NavigationView {
            List {
                NavigationLink(destination: Text("A")) {
                    HStack { Text("Open"); Image(systemName: "book") }
                }.accessibilityIdentifier("first")
                NavigationLink {
                    Text("B")
                    Button("Back") {}
                } label: { Text("Open") }.accessibilityIdentifier("second")
                VStack { NavigationLink("Locked") { trap } }.disabled(true)
            }
            .navigationBarTitle(Text("Shelf"))
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
""", status=1)
        self.assertTrue(second["ok"])
        self.assertIn("disabled", blocked["error"])
        for case in (duplicate, back):
            self.assertIn("found 2", case["error"])
        frame = json.loads((self.host / "0001/trace.json").read_text())["frames"][0]
        header = frame["tree"][0]["children"][0]
        self.assertEqual(header["children"][0]["font"], "headline")

    def test_a_navigation_view_shows_its_title_without_links(self):
        self.check({"title": [["expect", "Shelf"], ["expect", "Row"]]}, """
struct Root: View { var body: some View { NavigationView { VStack { Text("Row") }.navigationBarTitle(Text("Shelf")) } } }
""")

    def test_window_stack_is_live_and_a_popped_task_cannot_rewrite_the_new_visit(self):
        self.check({"late": [
            ["enter", "Name", "Mira"], ["tap", "Start"], ["tap", "Submit"], ["tap", "Back"],
            ["tap", "Start"], ["eventually", "Saved Mira", "3000"], ["expect", "Draft"],
            ["tap", "Back"], ["value", "Name", "Mira"],
        ]}, """
@main struct Demo: App {
    var body: some Scene { WindowGroup { NavigationStack { Root() } } }
}
struct Root: View {
    @State private var name = ""
    @State private var result = "Pending"
    var body: some View {
        TextField("Name", text: $name)
        NavigationLink("Start") { Editor(name: name, result: $result) }
    }
}
struct Editor: View {
    let name: String
    @Binding var result: String
    @State private var status = "Draft"
    var body: some View {
        Text(status)
        Text(result)
        Button("Submit") {
            Task { @MainActor in
                status = "Complete"
                result = "Saved " + name
            }
        }
    }
}
""", app=True)

    def test_unsupported_navigation_does_not_fall_back_to_buttons(self):
        outside, nested, removed, titles = self.check({
            "outside": [["expect", "Show"], ["tap", "Show"]],
            "nested": [["expect", "Nested"], ["tap", "Nested"]],
            "removed": [["expect", "Open"], ["tap", "Open"], ["tap", "Delete"]],
            "titles": [["expect", "Titles"], ["tap", "Titles"]],
        }, """
struct Root: View {
    @State private var show = false
    @State private var deleted = false
    var body: some View {
        if show {
            NavigationLink("Orphan") { Text("Unreachable") }
        } else {
            NavigationStack {
                Button("Show") { show = true }
                NavigationLink("Nested") { NavigationStack { Text("Inner") } }
                NavigationLink("Titles") {
                    Text("Left").navigationTitle("A")
                    Text("Right").navigationTitle("B")
                }
                if !deleted {
                    NavigationLink("Open") { Button("Delete") { deleted = true } }
                }
            }
        }
    }
}
""", status=1)
        self.assertIn("needs a NavigationStack", outside["error"])
        self.assertIn("Nested", nested["error"])
        self.assertIn("disappeared", removed["error"])
        self.assertIn("one navigation title", titles["error"])


if __name__ == "__main__":
    unittest.main()
