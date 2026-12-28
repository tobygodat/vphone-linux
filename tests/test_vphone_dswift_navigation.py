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


BACK = r"""
    struct Open: View {
        let kind: String
        var body: some View {
            Group {
                switch kind {
                case "List": List(0..<8, id: \.self) { Text("row \($0)") }
                case "Shelf": ScrollView(.horizontal) { HStack(spacing: 0) { ForEach(0..<8, id: \.self) { Text("s \($0)").frame(width: 100, height: 200) } } }
                case "Mine": Text("mine").gesture(DragGesture().onEnded { _ in print("mine") })
                case "Taps": Text("taps").onTapGesture { print("tapped") }
                case "Fixed": Text("fixed").navigationBarBackButtonHidden()
                default: Text("Middle")
                }
            }
            .navigationTitle(kind).onAppear { print("appear \(kind)") }.onDisappear { print("disappear \(kind)") }
        }
    }
    struct Root: View {
        var body: some View {
            NavigationStack {
                VStack { ForEach(["Plain", "List", "Shelf", "Mine", "Taps", "Fixed"], id: \.self) { kind in NavigationLink("Open \(kind)") { Open(kind: kind) } } }
                    .navigationTitle("Home").onAppear { print("appear Home") }.onDisappear { print("disappear Home") }
            }
        }
    }
"""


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

    def test_a_function_gives_the_destination(self):
        self.check({"push": [["tap", "Push"], ["expect", "Number 4"], ["tap", "Back"], ["tap", "Flag"], ["expect", "Plain"]],
                    "sheet": [["tap", "Sheet"], ["expect", "Shown note"], ["tap", "vphone.dismiss"], ["tap", "Cover"], ["expect", "Plain"]]}, r"""
struct Note: Identifiable { let id: String }
struct Root: View {
    @State private var path: [Int] = []
    @State private var note: Note?
    @State private var isPushed = false
    @State private var isCovered = false
    var body: some View {
        NavigationStack(path: $path) {
            VStack {
                Button("Push") { path = [4] }
                Button("Flag") { isPushed = true }
                Button("Sheet") { note = Note(id: "note") }
                Button("Cover") { isCovered = true }
            }
            .navigationDestination(for: Int.self, destination: number)
            .navigationDestination(isPresented: $isPushed, destination: plain)
            .sheet(item: $note, content: shown)
            .fullScreenCover(isPresented: $isCovered, content: plain)
        }
    }
    @ViewBuilder func number(_ value: Int) -> some View {
        if value > 3 { Text("Number \(value)") } else { Text("Small") }
    }
    @ViewBuilder func shown(_ note: Note) -> some View { Text("Shown \(note.id)") }
    func plain() -> some View { Text("Plain") }
}
""")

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
struct Trap: View {
    var words: String { fatalError("evaluated an unselected destination") }
    var body: some View { Text(words) }
}
struct Root: View {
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
                VStack { NavigationLink("Locked") { Trap() } }.disabled(true)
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
        nested, removed = self.check({
            "nested": [["expect", "Nested"], ["tap", "Nested"]],
            "removed": [["expect", "Open"], ["tap", "Open"], ["tap", "Delete"]],
        }, """
struct Root: View {
    @State private var deleted = false
    var body: some View {
        NavigationStack {
            NavigationLink("Nested") { NavigationSplitView { Text("Inner") } detail: { Text("Detail") } }
            if !deleted {
                NavigationLink("Open") { Button("Delete") { deleted = true } }
            }
        }
    }
}
""", status=1)
        self.assertIn("NavigationSplitView inside another", nested["error"])
        self.assertIn("disappeared", removed["error"])

    def test_a_link_outside_a_stack_is_disabled(self):
        """As the row Trash in Apple's recording Badges."""
        closed, = self.check({"closed": [["expect", "Trash"], ["expect", "Value"], ["tap", "Trash"]]}, """
struct Root: View {
    var body: some View {
        List {
            NavigationLink("Trash") { Text("Trash page") }.badge(3)
            NavigationLink("Value", value: 1)
        }
    }
}
""", status=1)
        self.assertIn("disabled", closed["error"])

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

    def test_a_screen_goes_and_returns_in_apples_order(self):
        """The orders are those of a recording from iOS 27.2."""
        still = "root e item2 item1 d no c b row a"
        shown = "root item2 item1 d yes c b row a e"
        added = "root item3 e item2 item1 d no c b row a"
        def order(line, sign): return " ".join(sign + name for name in line.split())
        trip = [["tap", "Clear"], ["tap", "Open"], ["tap", "Back"], ["tap", "Report"]]
        def after(line): return ["expect", f"log {order(line, '-')} {order(line, '+')}"]
        self.check({
            "still": [["tap", "Report"], ["expect", f"log {order(still, '+')}"], *trip, after(still), *trip, after(still)],
            "shown": [["tap", "Show"], *trip, after(shown)],
            "added": [["tap", "Append"], *trip, after(added)],
        }, """
final class Log { var lines: [String] = [] }
@MainActor let log = Log()
struct Mark: View {
    let name: String
    init(_ name: String) { self.name = name }
    var body: some View { Text(name).onAppear { log.lines.append("+" + name) }.onDisappear { log.lines.append("-" + name) } }
}
struct Root: View {
    @State private var shown = false
    @State private var numbers = [1, 2]
    @State private var text = ""
    var body: some View {
        VStack {
            Text(text)
            Button("Clear") { log.lines = [] }
            Button("Report") { text = (["log"] + log.lines).joined(separator: " ") }
            Button("Show") { shown.toggle() }
            Button("Append") { numbers.append(numbers.count + 1) }
            NavigationStack {
                VStack {
                    NavigationLink("Open") { Text("Detail") }
                    Mark("a")
                    HStack { Mark("b"); Mark("c") }.onAppear { log.lines.append("+row") }.onDisappear { log.lines.append("-row") }
                    if shown { Mark("yes") } else { Mark("no") }
                    Mark("d")
                    ForEach(numbers, id: \\.self) { Mark("item\\($0)") }
                    Mark("e")
                }.onAppear { log.lines.append("+root") }.onDisappear { log.lines.append("-root") }
            }
        }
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

    def test_a_hidden_tab_tells_its_views_from_the_inside_out(self):
        """The order is that of Apple's recording HiddenTabOrder."""
        self.check({
            "texts": [["tap", "Texts"], ["expect", "log +b +a +column"], ["tap", "Two"], ["expect", "log +b +a +column +second -b -a -column"],
                      ["tap", "Clear"], ["tap", "One"], ["expect", "log +b +a +column -second"]],
            "root": [["tap", "Stack"], ["expect", "log +stack +root"], ["tap", "Clear"], ["tap", "Two"], ["expect", "log +second -root -stack"],
                     ["tap", "Clear"], ["tap", "One"], ["expect", "log +root +stack -second"]],
            "pushed": [["tap", "Stack"], ["tap", "Go 1"], ["tap", "Go 2"], ["tap", "Clear"], ["tap", "Two"], ["expect", "log +second -2 -stack"],
                       ["tap", "Clear"], ["tap", "One"], ["expect", "log +2 +stack -second"]],
        }, """
struct Root: View {
    @State private var kind = ""
    @State private var path: [Int] = []
    @State private var log: [String] = []
    private func says(_ name: String, _ view: some View) -> some View {
        view.onAppear { log.append("+" + name) }.onDisappear { log.append("-" + name) }
    }
    var body: some View {
        Text((["log"] + log).joined(separator: " "))
        Button("Clear") { log = [] }
        if kind.isEmpty {
            Button("Texts") { kind = "texts" }
            Button("Stack") { kind = "stack" }
        } else {
            TabView {
                Tab("One", systemImage: "star") {
                    if kind == "texts" {
                        says("column", VStack { says("a", Text("a")); says("b", Text("b")) })
                    } else {
                        says("stack", NavigationStack(path: $path) {
                            says("root", Button("Go 1") { path = [1] }.navigationDestination(for: Int.self) { number in
                                says("\\(number)", Button("Go \\(number + 1)") { path.append(number + 1) })
                            })
                        })
                    }
                }
                Tab("Two", systemImage: "circle") { says("second", Text("Second")) }
            }
        }
    }
}
""")

    def test_a_stack_inside_another_shares_its_bar(self):
        """The screens, titles, items and actions are those of Apple's recording NestedStacks."""
        shared = [["expect", "Inner"], ["absent", "Outer"], ["expect", "Inner item"]]
        opened = [["tap", "Go on"], ["expect", "Leaf"], ["absent", "Inner"], ["absent", "Outer"], ["absent", "Inner item"], ["absent", "Outer item"], ["absent", "above"]]
        cases = {
            "direct": [["tap", "direct"], *shared, ["expect", "Outer item"], *opened, ["tap", "Back"], *shared, ["expect", "Outer item"], ["absent", "Back"]],
            "beside": [["tap", "beside"], *shared, ["expect", "above"], *opened, ["tap", "Dismiss"], *shared, ["expect", "above"]],
            "pushed": [["tap", "pushed"], ["expect", "Outer"], ["tap", "Open stack"], *shared, *opened, ["tap", "Back"], *shared, ["tap", "Back"], ["expect", "Outer"], ["absent", "Inner"]],
            "tabs": [["tap", "tabs"], ["expect", "Outer"], ["absent", "Inner"], ["absent", "Inner item"], *opened, ["tap", "Dismiss"], ["expect", "Outer"], ["absent", "Inner"]],
            "old": [["tap", "old"], ["expect", "Outer"], ["expect", "Inner"], ["tap", "Go on"], ["expect", "Outer"], ["absent", "Inner"], ["expect", "Leaf"],
                    ["tap", "Back"], ["expect", "Outer"], ["expect", "Inner"]],
            "mixed": [["tap", "mixed"], ["tap", "Open view"], ["expect", "Inner"], ["absent", "Outer"], *opened, ["tap", "Dismiss"], ["expect", "Inner"], ["tap", "Back"], ["expect", "Outer"]],
        }
        results = self.check(cases, """
struct Root: View {
    @State private var kind = ""
    var body: some View {
        switch kind {
        case "direct": NavigationStack { InnerStack().toolbar { Button("Outer item") {} } }
        case "beside": NavigationStack { VStack { Text("above"); InnerStack() }.navigationTitle("Outer") }
        case "pushed": NavigationStack { List { NavigationLink("Open stack") { InnerStack() } }.navigationTitle("Outer") }
        case "tabs":
            NavigationStack {
                TabView {
                    InnerStack().tabItem { Label("One", systemImage: "star") }
                    Text("two").tabItem { Label("Two", systemImage: "heart") }
                }.navigationTitle("Outer")
            }
        case "old": NavigationView { InnerOld().navigationBarTitle("Outer") }
        case "mixed": NavigationStack { List { NavigationLink("Open view") { InnerOld() } }.navigationTitle("Outer") }
        default: VStack { ForEach(["direct", "beside", "pushed", "tabs", "old", "mixed"], id: \\.self) { name in Button(name) { kind = name } } }
        }
    }
}
struct InnerStack: View {
    var body: some View {
        NavigationStack {
            List { NavigationLink("Go on") { Leaf() } }.navigationTitle("Inner").toolbar { Button("Inner item") {} }
                .onAppear { print("+root") }.onDisappear { print("-root") }
        }.onAppear { print("+stack") }.onDisappear { print("-stack") }
    }
}
struct InnerOld: View {
    var body: some View {
        NavigationView {
            List { NavigationLink("Go on", destination: Leaf()) }.navigationBarTitle("Inner").onAppear { print("+root") }.onDisappear { print("-root") }
        }
    }
}
struct Leaf: View {
    @Environment(\\.dismiss) private var dismiss
    var body: some View {
        VStack { Text("text of Leaf"); Button("Dismiss") { dismiss() } }.navigationTitle("Leaf")
            .onAppear { print("+leaf") }.onDisappear { print("-leaf") }
    }
}
""")
        stack = "+root +stack +leaf -root -stack +root +stack -leaf"
        logs = {"old": "+root +leaf -root +root -leaf", "mixed": "+root +leaf -root +root -leaf -root"}
        for name, result in zip(cases, results, strict=True):
            with self.subTest(name):
                log, expected = (self.host / result["directory"] / "app.log").read_text().split(), logs.get(name, stack).split()
                # The recording ends before the last step of `pushed`, so the order in which that screen leaves is unknown.
                self.assertEqual(log[:len(expected)] if name == "pushed" else log, expected)
                if name == "pushed":
                    self.assertCountEqual(log[len(expected):], ["-root", "-stack"])

    def test_a_stack_that_a_value_opened_leaves_at_once(self):
        """As in all variants of Apple's recording StackValues."""
        names = ["value", "own path", "outer path", "link"]
        cases = {name: [["tap", name], ["tap", "Open 7"], ["expect", "Outer"], ["absent", "Inner"], ["absent", "Go on"]] for name in names}
        cases["outer path"] += [["expect", "path [7]"], ["tap", "Empty"], ["expect", "path []"], ["expect", "Outer"]]
        results = self.check(cases, """
struct Root: View {
    @State private var kind = ""
    @State private var outer: [Int] = []
    @State private var inner: [Int] = []
    var body: some View {
        switch kind {
        case "value": NavigationStack { opener.navigationDestination(for: Int.self) { _ in NavigationStack { root } } }
        case "own path": NavigationStack { opener.navigationDestination(for: Int.self) { _ in NavigationStack(path: $inner) { root } } }
        case "outer path":
            Text("path \\(outer)")
            Button("Empty") { outer = [] }
            NavigationStack(path: $outer) { opener.navigationDestination(for: Int.self) { _ in NavigationStack { root } } }
        case "link": NavigationStack { List { NavigationLink("Open 7") { NavigationStack(path: $inner) { root } } }.navigationTitle("Outer") }
        default: VStack { ForEach(["value", "own path", "outer path", "link"], id: \\.self) { name in Button(name) { kind = name } } }
        }
    }
    var opener: some View { List { NavigationLink("Open 7", value: 7) }.navigationTitle("Outer") }
    var root: some View {
        List { NavigationLink("Go on") { Text("Leaf") } }.navigationTitle("Inner").onAppear { print("+root") }.onDisappear { print("-root") }
    }
}
""")
        for name, result in zip(cases, results, strict=True):
            with self.subTest(name):
                self.assertEqual((self.host / result["directory"] / "app.log").read_text().split(), ["+root", "-root"])

    def test_a_link_takes_its_screen_at_once_and_opens_it_anew(self):
        """Apple's initializers don't keep the closure, so an app can pass on one that does not escape."""
        result, = self.check({"all": [
            ["tap", "Open"], ["tap", "Add"], ["expect", "Count 1 of 0"], ["tap", "Raise"], ["expect", "Count 1 of 1"],
            ["tap", "vphone.back"], ["tap", "Open"], ["expect", "Count 0 of 1"], ["tap", "vphone.back"],
            ["tap", "Whole"], ["tap", "Add"], ["expect", "Count 1 of 1"], ["tap", "vphone.back"], ["tap", "Whole"], ["expect", "Count 0 of 1"],
        ]}, """
struct Detail: View {
    @Binding var total: Int
    @State private var count = 0
    var body: some View {
        Text("Count \(count) of \(total)")
        Button("Add") { count += 1 }
        Button("Raise") { total += 1 }
    }
}
struct Card<Inside: View>: View {
    let link: AnyLink
    init(@ViewBuilder destination: () -> Inside) { link = AnyLink(destination: destination) }
    var body: some View { link }
}
struct AnyLink: View {
    let made: NavigationLink
    init(@ViewBuilder destination: () -> some View) { made = NavigationLink { destination() } label: { Text("Open") } }
    var body: some View { made }
}
struct Root: View {
    @State private var total = 0
    var body: some View {
        NavigationStack {
            List {
                Card { Detail(total: $total) }
                NavigationLink("Whole", destination: Detail(total: $total))
            }
        }
    }
}
""")
        self.assertTrue(result["ok"], result.get("error"))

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

    def test_split_columns_are_one_stack(self):
        """The order of the log is that of the NavSplit recordings in swiftui-reference, except where a button selects."""
        self.check({
            "selection": [
                ["expect", "Items"], ["expect", "log +Nothing"], ["absent", "Nothing 0"], ["absent", "Back"],
                ["tap", "item 1"], ["expect", "Item 1 0"], ["absent", "Items"], ["expect", "log +Nothing item1 +Item 1 -Nothing"],
                ["tap", "Add"], ["expect", "Item 1 1"], ["tap", "Clear log"],
                ["tap", "Back"], ["expect", "Items"], ["expect", "picked 0"], ["expect", "log item0 +Nothing -Item 1 -Nothing"],
                ["tap", "Clear log"], ["tap", "Pick 2"], ["expect", "Item 2 0"], ["expect", "log item2 +Item 2"],
                ["tap", "Pick none"], ["expect", "Items"], ["absent", "Item 2 0"]],
        }, """
struct Counter: View {
    let name: String
    let log: (String) -> Void
    @State private var count = 0
    var body: some View {
        VStack { Text("\\(name) \\(count)"); Button("Add") { count += 1 } }.onAppear { log("+" + name) }.onDisappear { log("-" + name) }
    }
}
struct Root: View {
    @State private var item: Int?
    @State private var log: [String] = []
    var body: some View {
        VStack {
            Text("picked \\(item ?? 0)"); Text("log " + log.joined(separator: " "))
            Button("Pick 2") { item = 2 }; Button("Pick none") { item = nil }; Button("Clear log") { log = [] }
            NavigationSplitView {
                List(1..<4, id: \\.self, selection: $item) { Text("item \\($0)") }.navigationTitle("Items")
            } detail: {
                if let item { Counter(name: "Item \\(item)") { log.append($0) } } else { Counter(name: "Nothing") { log.append($0) } }
            }
        }
        .onChange(of: item) { log.append("item\\(item ?? 0)") }
    }
}
""")

    def test_links_and_stacks_in_split_columns(self):
        """As in Apple's food truck app: value links in a list with a selection, and a stack of its own in the detail column."""
        self.check({
            "links select": [
                ["tap", "Orders"], ["expect", "Orders list"], ["expect", "panel orders"], ["absent", "Menu"],
                ["tap", "Order 7"], ["expect", "Order 7 here"], ["absent", "Orders list"], ["expect", "path 1"],
                ["tap", "Back"], ["expect", "Orders list"], ["expect", "path 0"], ["expect", "panel orders"],
                ["tap", "Back"], ["expect", "Menu"], ["expect", "panel none"],
                ["tap", "Donuts"], ["expect", "Donuts list"], ["tap", "Order 8"], ["expect", "Order 8 here"]],
            "other links": [
                ["tap", "About"], ["expect", "About us"], ["expect", "panel none"], ["tap", "Back"], ["expect", "Menu"],
                ["tap", "Number"], ["expect", "Number 5"], ["tap", "Back"], ["expect", "Menu"]],
        }, """
enum Panel: String { case orders, donuts }
struct Root: View {
    @State private var panel: Panel?
    @State private var path: [Int] = []
    var body: some View {
        VStack {
            Text("panel \\(panel?.rawValue ?? "none")"); Text("path \\(path.count)")
            NavigationSplitView {
                List(selection: $panel) {
                    NavigationLink("Orders", value: Panel.orders)
                    Section { NavigationLink(value: Panel.donuts) { Label("Donuts", systemImage: "star") } }
                    NavigationLink("About") { Text("About us") }
                    NavigationLink("Number", value: 5)
                }
                .navigationTitle("Menu")
                .navigationDestination(for: Int.self) { Text("Number \\($0)") }
            } detail: {
                NavigationStack(path: $path) {
                    List { Text("\\(panel == .donuts ? "Donuts" : "Orders") list"); ForEach(7..<9) { NavigationLink("Order \\($0)", value: $0) } }
                        .navigationDestination(for: Int.self) { Text("Order \\($0) here") }
                }
            }
            .navigationSplitViewStyle(.balanced)
        }
    }
}
""")

    def test_the_preferred_column_of_a_split_view(self):
        self.check({
            "three": [
                ["expect", "Main"], ["expect", "column detail"], ["tap", "Back"], ["expect", "Middle"], ["expect", "column content"],
                ["tap", "Back"], ["expect", "Side"], ["expect", "column sidebar"], ["absent", "Back"],
                ["tap", "Show content"], ["expect", "Middle"], ["tap", "Close"], ["expect", "Side"], ["expect", "column sidebar"]],
        }, """
struct Closing: View {
    @Environment(\\.dismiss) private var dismiss
    var body: some View { VStack { Text("Middle"); Button("Close") { dismiss() } } }
}
struct Root: View {
    @State private var column = NavigationSplitViewColumn.detail
    @State private var columns = NavigationSplitViewVisibility.all
    var body: some View {
        VStack {
            Text("column \\(column == .detail ? "detail" : column == .content ? "content" : "sidebar")")
            Button("Show content") { column = .content }
            NavigationSplitView(columnVisibility: $columns, preferredCompactColumn: $column) {
                Text("Side").navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 320)
            } content: {
                Closing().navigationSplitViewColumnWidth(300)
            } detail: {
                Text("Main")
            }
        }
    }
}
""")

    @staticmethod
    def goes(kind, name, *steps): return [["tap", f"Open {kind}"], *([op, name, way] for op, way in steps)]

    def test_a_finger_goes_back(self):
        """Apple's NavBackDrags: a slow drag goes back from 200 points on, a quick one always, and a sideways scroll view takes both."""
        goes = self.goes
        here, away = lambda kind: [["expect", kind], ["absent", "Home"]], [["expect", "Home"]]
        results = self.check({
            "near": goes("Plain", "Middle", ("drag", "190 0"), ("drag", "190 0 0.5")) + here("Plain"),
            "far": goes("Plain", "Middle", ("drag", "200 0")) + away,
            "quick": goes("Plain", "Middle", ("swipe", "right")) + away,
            "list": goes("List", "row 3", ("drag", "190 0")) + here("List") + [["drag", "row 3", "220 10"]] + away,
            "list quick": goes("List", "row 3", ("swipe", "right")) + away,
            "shelf": goes("Shelf", "s 1", ("drag", "260 0")) + here("Shelf"),
            "mine": goes("Mine", "mine", ("drag", "260 0")) + here("Mine"),
            "taps": goes("Taps", "taps", ("drag", "260 0")) + away,
        }, BACK)
        log = (self.host / results[1]["directory"] / "app.log").read_text().splitlines()
        self.assertEqual(log[-2:], ["appear Home", "disappear Plain"])

    def test_a_finger_that_cannot_go_back_fails(self):
        goes, rest = self.goes, [["expect", "Home"]]
        results = self.check({
            "left": goes("Plain", "Middle", ("swipe", "left")) + rest, "down": goes("Plain", "Middle", ("drag", "20 260")) + rest,
            "root": [["swipe", "Home", "right"]] + rest, "fixed": goes("Fixed", "fixed", ("swipe", "right")) + rest,
        }, BACK, status=1)
        for result in results: self.assertIn("Nothing to", result["error"])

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
