"""Search fields and redacted views. Expected places come from recordings of Apple's simulator."""

import json
import os
import re
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "swift-host"))

import layout
from render import leaves, render


class Search(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory(prefix="vphone-search-")
        cls.addClassCleanup(temp.cleanup)
        cls.base = Path(temp.name)
        cls.env = {**os.environ, "VPHONE_DATA_DIR": str(cls.base / "data")}

    def exercise(self, source, steps, status=0):
        work = Path(tempfile.mkdtemp(dir=self.base))
        (work / "Main.swift").write_text("import SwiftUI\n" + source)
        (work / "check.json").write_text(json.dumps({"check": steps}))
        result = subprocess.run(
            [ROOT / "vphone", "swift", "Main.swift", "--view", "Root", "--checks", "check.json", "--output", "out"],
            cwd=work, env=self.env, capture_output=True, text=True, timeout=180,
        )
        self.assertEqual(result.returncode, status, result.stdout + result.stderr)
        trace = json.loads((work / "out/swift-host/0001/trace.json").read_text())
        return trace.get("failure"), {frame["step"]: frame["tree"] for frame in trace["frames"]}

    def named(self, tree):
        list(layout.checked(tree))
        for phone in (False, True):
            picture = render(tree, phone=phone)
            # The preview page pairs each element with one text that is not an aside.
            self.assertEqual(len(re.findall(r"<text(?! data-aside)", picture)), len([*leaves(tree)]))
        return {node["title"]: node for node, _ in leaves(tree)}

    def places(self, tree):
        return {item.get("title") or item.get("label"): item["rect"] for item in layout.positions(tree)}

    def test_typing_starts_a_search_that_close_and_the_screen_can_end(self):
        _, trees = self.exercise(r"""
            struct Results: View {
                @Environment(\.isSearching) private var isSearching
                @Environment(\.dismissSearch) private var dismissSearch
                let query: String
                var body: some View {
                    List {
                        Text(isSearching ? "Searching" : "Browsing")
                        ForEach(["Apple", "Pear", "Plum"].filter { query.isEmpty || $0.contains(query) }, id: \.self) { Text($0) }
                        Button("Stop") { dismissSearch() }
                    }
                }
            }
            struct Root: View {
                @State private var query = ""
                var body: some View {
                    NavigationStack {
                        Results(query: query).navigationTitle("Fruit").searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find fruit")
                    }
                }
            }
        """, [["enter", "Find fruit", "Pl"], ["tap", "Close"], ["enter", "Find fruit", "Pe"], ["tap", "Stop"], ["expect", "Browsing"]])
        places = [self.places(trees[step]) for step in range(5)]
        for step in range(5):
            self.named(trees[step])
        for step in (0, 2, 4):
            self.assertEqual(list(places[step]), ["Fruit", "Find fruit", "Browsing", "Apple", "Pear", "Plum", "Stop"])
            self.assertEqual(places[step]["Find fruit"], [16, 168, 370, 44])
            self.assertEqual(places[step]["Browsing"], [16, 222, 370, 52])
        self.assertEqual(list(places[1]), ["Find fruit", "Close", "Searching", "Plum", "Stop"])
        self.assertEqual(places[1]["Find fruit"], [16, 62, 315, 44])
        self.assertEqual(places[1]["Close"], [342, 62, 44, 44])
        self.assertEqual(places[1]["Searching"], [16, 151, 370, 52])
        self.assertEqual(list(places[3]), ["Find fruit", "Close", "Searching", "Pear", "Stop"])

    def test_search_around_a_stack_belongs_to_its_first_screen_and_can_be_opened_by_the_app(self):
        _, trees = self.exercise(r"""
            struct Root: View {
                @State private var query = ""
                @State private var isOpen = false
                var body: some View {
                    NavigationStack {
                        VStack {
                            Text(isOpen ? "Open" : "Closed")
                            Button("Search now") { isOpen = true }
                            NavigationLink("Next") { Text("Second").navigationTitle("Two") }
                        }.navigationTitle("One")
                    }.searchable(text: $query, isPresented: $isOpen)
                }
            }
        """, [["tap", "Search now"], ["tap", "close"], ["tap", "Next"], ["expect", "Second"]])
        for step in range(3):
            self.named(trees[step])
        self.assertEqual(list(self.places(trees[0])), ["One", "Closed", "Search now", "Next", "Search"])
        self.assertEqual(list(self.places(trees[1])), ["Open", "Search now", "Next", "Search", "close"])
        self.assertEqual(self.places(trees[0])["Search"], [28, 808, 346, 28])
        self.assertEqual(self.places(trees[1])["Search"], [8, 500, 326, 28])
        self.assertEqual(self.places(trees[1])["close"], [351, 495, 38, 38])
        self.assertEqual(self.places(trees[2]), self.places(trees[0]))
        self.assertNotIn("Search", {node.get("title") for node, _ in leaves(trees[3])})

    def test_search_in_a_tab_is_hidden_above_the_content(self):
        """The places are those of the recording SearchTabs."""
        _, trees = self.exercise(r"""
            struct Root: View {
                @State private var text = ""
                @State private var isShown = false
                var body: some View {
                    TabView {
                        Tab("Home", systemImage: "house") {
                            NavigationStack {
                                ScrollView {
                                    VStack(spacing: 10) {
                                        Button("Next") { isShown = true }
                                        ForEach(0..<30) { row in Text("Row \(row)") }
                                    }
                                }
                                .navigationTitle("Home")
                                .searchable(text: $text, prompt: Text("Find a row"))
                            }
                            .sheet(isPresented: $isShown) {
                                NavigationStack { Text("Sheet").searchable(text: $text, prompt: Text("Find here")) }
                            }
                        }
                        Tab("Other", systemImage: "gear") { Text("Other page") }
                    }
                }
            }
        """, [["enter", "Find a row", "Pl"], ["tap", "Close"], ["tap", "Next"], ["expect", "Sheet"]])
        for step in range(4):
            self.named(trees[step])
        for step in (0, 2):
            places = self.places(trees[step])
            self.assertEqual(places["Find a row"], [16, 168, 370, 0])
            self.assertEqual(places["Next"][1], 168)
        self.assertEqual(self.places(trees[1])["Find a row"], [16, 62, 315, 44])
        self.assertGreater(self.places(trees[3])["Find here"][1], 700)

    def test_scopes_show_while_someone_searches(self):
        """The places are those of the recording SearchScopes."""
        for modifiers, early, row, scopes, close in (
            ('.searchScopes($scope, activation: .onSearchPresentation)', True, 133, 62, "close"),
            ('.searchScopes($scope)', False, 133, 62, "close"),
            ('.searchScopes($scope, activation: .onSearchPresentation)', True, 187, 116, "Close"),
        ):
            place = ', placement: .navigationBarDrawer(displayMode: .always)' if close == "Close" else ""
            _, trees = self.exercise(f"""
                struct Root: View {{
                    @State private var text = ""
                    @State private var scope = "All"
                    var body: some View {{
                        NavigationStack {{
                            List {{ Text("Scope \\(scope)"); Text("Text \\(text)") }}
                                .navigationTitle("Search")
                                .searchable(text: $text{place}, prompt: "Find")
                                {modifiers} {{ ForEach(["All", "Stores", "Items"], id: \\.self) {{ Text($0).tag($0) }} }}
                        }}
                    }}
                }}
            """, [["enter", "Find", "a"], ["tap", "Stores"], ["expect", "Scope Stores"], ["enter", "Find", ""], ["tap", close], ["expect", "Scope Stores"]])
            for step in range(6):
                self.named(trees[step])
            for step in (0, 5):
                self.assertNotIn("Stores", self.places(trees[step]))
            for step in (1, 2, 4):
                places = self.places(trees[step])
                for index, name in enumerate(("All", "Stores", "Items")):
                    for ours, apples in zip(places[name], (16 + index * 123.33, scopes, 123.33, 36)):
                        self.assertAlmostEqual(ours, apples, delta=0.4)
                self.assertAlmostEqual(places["Scope All" if step == 1 else "Scope Stores"][1], row, delta=0.4)

    def test_redacted_text_keeps_its_place_and_shows_no_words(self):
        source = r"""
            struct Root: View {
                @State private var isLoading = true
                var body: some View {
                    VStack(spacing: 10) {
                        Text("Secret").redacted(reason: isLoading ? .placeholder : [])
                        VStack { Text("Shown").unredacted() }.redacted(reason: .placeholder)
                        Button("Load") { isLoading = false }
                    }
                }
            }
        """
        _, trees = self.exercise(source, [["tap", "Load"], ["expect", "Secret"]])
        before, after = (render(trees[step], phone=True) for step in (0, 1))
        self.assertNotIn("Secret", before)
        self.assertIn("Secret", after)
        for picture in (before, after):
            self.assertIn("Shown", picture)
        self.assertEqual(self.places(trees[0])["Load"], self.places(trees[1])["Load"])


if __name__ == "__main__":
    unittest.main()
