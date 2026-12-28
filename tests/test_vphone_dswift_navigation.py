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
            capture_output=True, text=True, timeout=120, check=False,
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
        outside, nested, removed = self.check({
            "outside": [["expect", "Show"], ["tap", "Show"]],
            "nested": [["expect", "Nested"], ["tap", "Nested"]],
            "removed": [["expect", "Open"], ["tap", "Open"], ["tap", "Delete"]],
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

    def test_the_first_and_innermost_title_counts(self):
        """As in Apple's recording NavTitles. A NavigationView without links has a title too."""
        self.check({
            "stack": [["tap", "Outer"], ["expect", "A"], ["absent", "B"], ["absent", "C"]],
        }, """
struct Root: View {
    var body: some View {
        NavigationStack {
            NavigationLink("Outer") {
                VStack { Text("Left").navigationTitle("A"); Text("Right").navigationTitle("B") }.navigationTitle("C")
            }
        }
    }
}
""")

    def test_a_navigation_view_without_links_has_its_title(self):
        self.check({"title": [["expect", "Conversation"]]}, """
struct Root: View {
    var body: some View { NavigationView { VStack { Text("Hi") }.navigationBarTitle(Text("Conversation")) } }
}
""")

    def test_values_open_screens_and_back_changes_the_path(self):
        """The screens and actions are those of Apple's recording NavPaths."""
        self.check({
            "links": [["tap", "One"], ["expect", "Number 1"], ["tap", "Next"], ["expect", "Word next"], ["tap", "Close"], ["expect", "Number 1"],
                      ["tap", "Back"], ["expect", "Path []"]],
            "code": [["tap", "Three"], ["expect", "Number 3"], ["tap", "Back"], ["expect", "Number 2"], ["tap", "Home"], ["expect", "Path []"]],
            "unknown": [["tap", "Unknown"], ["expect", "Path []"]],
            "typed": [["tap", "Typed"], ["expect", "Letter b"], ["tap", "vphone.back"], ["expect", "Letter a"]],
        }, """
struct Root: View {
    @State private var path = NavigationPath()
    @State private var letters: [String] = []
    @State private var typed = false
    var body: some View {
        if typed {
            NavigationStack(path: $letters) {
                Text("Letters").navigationDestination(for: String.self) { Text("Letter \\($0)") }
            }
        } else {
            NavigationStack(path: $path) {
                List {
                    Text("Path \\(path.count == 0 ? "[]" : "\\(path.count)")")
                    NavigationLink("One", value: 1)
                    NavigationLink("Unknown", value: 1.5)
                    Button("Three") { for n in 1...3 { path.append(n) } }
                    Button("Typed") { typed = true; letters = ["a", "b"] }
                }
                .navigationDestination(for: Int.self) { Page(name: "Number \\($0)", path: $path) }
                .navigationDestination(for: String.self) { Page(name: "Word \\($0)", path: $path) }
            }
        }
    }
}
struct Page: View {
    let name: String
    @Binding var path: NavigationPath
    @Environment(\\.dismiss) private var dismiss
    var body: some View {
        Text(name)
        NavigationLink("Next", value: "next")
        Button("Close") { dismiss() }
        Button("Home") { path = NavigationPath() }
    }
}
""")

    def test_a_replaced_screen_appears_without_its_action(self):
        """The order is that of Apple's recordings NavChanges and NavInTabs."""
        self.check({
            "several": [["expect", "log stack home"], ["tap", "Clear"], ["tap", "Three"], ["expect", "log +3 +1 +2"]],
            "replaced": [["tap", "Three"], ["tap", "Clear"], ["tap", "Last"], ["expect", "Screen 9 count 0"], ["expect", "log"],
                         ["tap", "Both"], ["expect", "Screen 8 count 0"], ["expect", "log -9"]],
            "middle": [["tap", "Three"], ["tap", "Add"], ["expect", "Screen 3 count 1"], ["tap", "Clear"], ["tap", "Middle"],
                       ["expect", "Screen 3 count 0"], ["expect", "log -3"]],
        }, """
struct Root: View {
    @State private var path: [Int] = []
    @State private var log: [String] = []
    var body: some View {
        VStack {
            Text((["log"] + log).joined(separator: " "))
            Button("Clear") { log = [] }
            Button("Three") { path = [1, 2, 3] }
            Button("Last") { path[path.count - 1] = 9 }
            Button("Both") { path = [7, 8] }
            Button("Middle") { path.remove(at: 1) }
            NavigationStack(path: $path) {
                Text("Home").onAppear { log.append("home") }
                    .navigationDestination(for: Int.self) { number in
                        Screen(number: number).onAppear { log.append("+\\(number)") }.onDisappear { log.append("-\\(number)") }
                    }
            }
            .onAppear { log.append("stack") }
        }
    }
}
struct Screen: View {
    let number: Int
    @State private var count = 0
    var body: some View {
        VStack { Text("Screen \\(number) count \\(count)"); Button("Add") { count += 1 } }
    }
}
""")

    def test_a_link_without_a_value_is_disabled(self):
        disabled, = self.check({"nothing": [["expect", "Nothing"], ["tap", "Nothing"]]}, """
struct Root: View { var body: some View { NavigationStack { NavigationLink("Nothing", value: Int?.none) } } }
""", status=1)
        self.assertIn("disabled", disabled["error"])

    def test_bindings_open_and_close_screens(self):
        self.check({
            "active": [["tap", "Activate"], ["expect", "Page active"], ["tap", "Close"], ["expect", "off nil nil"], ["tap", "Active"],
                       ["expect", "Page active"], ["tap", "Back"], ["expect", "off nil nil"]],
            "tag": [["tap", "Two"], ["expect", "Page two"], ["tap", "Back"], ["tap", "Choose 1"], ["expect", "Page one"], ["tap", "Close"], ["expect", "off nil nil"]],
            "item": [["tap", "Item 1"], ["expect", "Page item 1"], ["tap", "Count 0"], ["tap", "Item 2"], ["expect", "Page item 2"], ["expect", "Count 1"],
                     ["tap", "Close"], ["expect", "off nil nil"]],
            "on top": [["tap", "Item 1"], ["tap", "Value"], ["expect", "Page item 1"], ["tap", "Close"], ["expect", "Page value 7"],
                       ["tap", "Close"], ["expect", "off nil nil"]],
        }, """
struct Thing: Identifiable, Hashable { let id: Int }
struct Root: View {
    @State private var active = false
    @State private var chosen: Int?
    @State private var thing: Thing?
    var body: some View {
        NavigationStack {
            VStack {
                Text("\\(active ? "on" : "off") \\(chosen.map(String.init) ?? "nil") \\((thing?.id).map(String.init) ?? "nil")")
                Button("Activate") { active = true }
                Button("Choose 1") { chosen = 1 }
                Button("Item 1") { thing = Thing(id: 1) }
                NavigationLink(destination: Page(name: "active"), isActive: $active) { Text("Active") }
                NavigationLink(destination: Page(name: "hidden"), isActive: .constant(false)) { EmptyView() }
                NavigationLink("One", destination: Page(name: "one"), tag: 1, selection: $chosen)
                NavigationLink("Two", tag: 2, selection: $chosen) { Page(name: "two") }
            }
            .navigationDestination(for: Int.self) { Page(name: "value \\($0)") }
            .navigationDestination(item: $thing) { thing in
                VStack { Page(name: "item \\(thing.id)"); Button("Item 2") { self.thing = Thing(id: 2) } }
            }
        }
    }
}
struct Page: View {
    let name: String
    @State private var count = 0
    @Environment(\\.presentationMode) private var mode
    var body: some View {
        Text("Page \\(name)")
        Button("Count \\(count)") { count += 1 }
        NavigationLink("Value", value: 7)
        Button("Close") { mode.wrappedValue.dismiss() }
    }
}
""")

    def test_a_path_can_be_saved(self):
        self.check({"saved": [["expect", "2 true Letter b"], ["tap", "Back"], ["expect", "Number 5"]]}, """
struct Odd: Hashable {}
struct Root: View {
    @State private var path: NavigationPath
    let isNil: Bool
    init() {
        var path = NavigationPath()
        path.append(Odd())
        isNil = path.codable == nil
        path = NavigationPath([5])
        path.append("b")
        let data = try! JSONEncoder().encode(path.codable)
        _path = State(initialValue: NavigationPath(try! JSONDecoder().decode(NavigationPath.CodableRepresentation.self, from: data)))
    }
    var body: some View {
        NavigationStack(path: $path) {
            Text("Root").navigationDestination(for: Int.self) { Text("Number \\($0)") }
                .navigationDestination(for: String.self) { Text("\\(path.count) \\(isNil) Letter \\($0)") }
        }
    }
}
""")


if __name__ == "__main__":
    unittest.main()
