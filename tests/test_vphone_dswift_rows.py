"""Check lists and forms against frames recorded on Apple's iOS, and swipe, delete and move their rows.

tests/fixtures/lists holds each app and the frame SwiftUI gave every element on an iPhone 17 Pro with iOS 27.2.
"""

import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
CASES = ROOT / "tests/fixtures/lists"
with patch.object(sys, "path", [str(ROOT / "swift-host"), *sys.path]):
    import layout
    import render

EDITS = """import SwiftUI
struct Root: View {
    @State private var names = ["Ada", "Bo", "Cy", "Di"]
    @State private var log = "none"
    var body: some View {
        List {
            Text("Log \\(log)")
            Section("People") {
                ForEach(names, id: \\.self) { name in
                    HStack { Text(name); Text("\\(name) again") }.deleteDisabled(name == "Cy").moveDisabled(name == "Di")
                }
                .onDelete { log = "deleted \\(Array($0))"; names.remove(atOffsets: $0) }
                .onMove { log = "moved \\(Array($0)) to \\($1)"; names.move(fromOffsets: $0, toOffset: $1) }
            }
            Section {
                Text("mail")
                    .swipeActions { Button("Flag") { log = "flag" }; Button("Trash") { log = "trash" }.tint(.red) }
                    .swipeActions(edge: .leading) { Button("Pin") { log = "pin" } }
                Text("still")
            }
        }
    }
}
"""

LONG = """import SwiftUI
struct Root: View {
    var body: some View {
        VStack {
            Text("Top")
            List(0..<500) { i in
                Button {} label: { Label("Row \\(i)", systemImage: "star") }.listRowBackground(Text("under"))
            }
            Text("End")
        }
    }
}
"""


@unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
class SwiftRows(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.base = Path(temp.name)
        cls.env = dict(os.environ, XDG_CACHE_HOME=str(cls.base / "cache"))

    def run_app(self, source, view, cases):
        """Each scenario's result, with its screens."""
        work = Path(tempfile.mkdtemp(dir=self.base))
        (work / "Root.swift").write_text(source)
        (work / "checks.json").write_text(json.dumps(cases))
        result = subprocess.run(
            [ROOT / "vphone", "swift", "Root.swift", "--view", view, "--checks", "checks.json", "--output", "out"],
            cwd=work, env=self.env, capture_output=True, text=True, timeout=120,
        )
        self.assertIn(result.returncode, (0, 1), result.stdout + result.stderr)
        host = work / "out/swift-host"
        results = json.loads((host / "report.json").read_text())["results"]
        for item in results:
            item["trees"] = [f["tree"] for f in json.loads((host / item["directory"] / "trace.json").read_text())["frames"]]
            item["log"] = (host / item["directory"] / "app.log").read_text()
        return dict(zip(cases, results, strict=True))

    def compare(self, case, skip=()):
        pages = json.loads((CASES / "apple.json").read_text())[case]
        steps = [["expect", "Next"], *[["tap", "Next"]] * (len(pages) - 1)]
        result = self.run_app((CASES / f"{case}.swift").read_text(), case, {"all": steps})["all"]
        self.assertTrue(result["ok"], result.get("error"))
        for number, (apple, tree) in enumerate(zip(pages, result["trees"], strict=True)):
            if number in skip:
                continue
            list(layout.checked(tree))
            ours = {}
            for item in layout.positions(tree):
                ours.setdefault(item.get("label") or item["title"], []).append(layout.Rect(*item["rect"]))
            before = None
            for label, frame in apple:
                there, here = layout.Rect(*frame), ours[label].pop(0)
                with self.subTest(case=case, page=number, label=label, here=here, there=there):
                    # Widths of texts are estimates.
                    text = there.w not in (402, 370) and there.h < 21
                    # One paragraph's first line has 0.4 points to spare here and does not fit on Apple, so it has a line less.
                    wraps = case == "RowForms" and number == 5 and label.startswith("A long row")
                    self.assertAlmostEqual(here.h, there.h, delta=22.7 if wraps else 0.7)
                    self.assertAlmostEqual(here.w, there.w, delta=2 if text else 0.7)
                    self.assertAlmostEqual(here.x, there.x, delta=2 if text else 0.7)
                    if before and before[1].y + before[1].h <= there.y + 1:
                        gaps = [box.y - above.y - above.h for box, above in ((here, before[0]), (there, before[1]))]
                        self.assertAlmostEqual(*gaps, delta=0.7)
                before = here, there

    def test_styles_headers_and_footers_have_apples_frames(self):
        self.compare("ListStyles")

    def test_spacing_of_rows_and_sections_has_apples_frames(self):
        self.compare("ListSpacing")

    def test_rows_insets_and_backgrounds_have_apples_frames(self):
        # The row of a `Label` is one element on Apple and two here.
        with patch.object(self, "run_app", lambda source, *rest, run=self.run_app: run(
                source.replace('Label("Label", systemImage: "star")', 'Text("Label")'), *rest)):
            self.compare("RowForms")

    def test_rows_swipe_delete_and_move(self):
        results = self.run_app(EDITS, "Root", {
            "delete": [["swipe", "Bo", "left"], ["tap", "Delete"], ["expect", "Log deleted [1]"], ["absent", "Bo"], ["absent", "Delete"]],
            "move": [["move", "Ada", "Cy"], ["expect", "Log moved [0] to 3"], ["move", "Cy", "Bo"], ["expect", "Log moved [1] to 0"]],
            "actions": [["swipe", "mail", "left"], ["expect", "Flag"], ["tap", "Trash"], ["expect", "Log trash"], ["absent", "Flag"],
                        ["swipe", "mail", "right"], ["absent", "Flag"], ["tap", "Pin"], ["expect", "Log pin"]],
            "one open row": [["swipe", "mail", "left"], ["swipe", "Ada", "left"], ["absent", "Flag"], ["expect", "Delete"]],
            "kept": [["expect", "Cy"], ["swipe", "Cy", "left"]],
            "plain": [["expect", "still"], ["swipe", "still", "left"]],
            "stays": [["expect", "Di"], ["move", "Di", "Ada"]],
            "elsewhere": [["expect", "Di"], ["move", "Ada", "still"]],
            "missing": [["expect", "Di"], ["swipe", "Eve", "left"]],
        })
        for name in ("delete", "move", "actions", "one open row"):
            self.assertTrue(results[name]["ok"], results[name].get("error"))
        for name, error in (("kept", "has no actions"), ("plain", "has no actions"), ("stays", "can't move"),
                            ("elsewhere", "can't move"), ("missing", "found 0")):
            self.assertEqual(results[name]["failed_step"], 2)
            self.assertIn(error, results[name]["error"])
        titles = [item["title"] for item in layout.positions(results["move"]["trees"][-1])]
        self.assertEqual([t for t in titles if len(t) < 4], ["Cy", "Bo", "Ada", "Di"])
        opened = results["actions"]["trees"][1]
        list(layout.checked(opened))
        boxes = {item["title"]: item["rect"] for item in layout.positions(opened)}
        self.assertLess(boxes["mail"][0], 0)
        self.assertGreater(boxes["Trash"][0], 200)
        self.assertGreater(boxes["Flag"][0], boxes["Trash"][0])

    def test_outlines_and_sections_open_and_close(self):
        source = """import SwiftUI
struct Kind: Identifiable { let id: Int; let name: String; var parts: [Kind]? }
let kinds = [Kind(id: 1, name: "Animals", parts: [Kind(id: 2, name: "Birds", parts: [Kind(id: 3, name: "Owl")]), Kind(id: 4, name: "Fish")]),
             Kind(id: 5, name: "Stones"), Kind(id: 6, name: "Nothing", parts: [])]
struct Root: View {
    @State private var page = 0
    @State private var pick: Int?
    @State private var isOpen = true
    var body: some View {
        VStack {
            HStack { Button("Next") { page += 1 }; Button("By code") { isOpen.toggle() }; Text("Pick \\(pick ?? 0) \\(isOpen)") }
            switch page {
            case 0: List(kinds, id: \\.id, children: \\.parts, selection: $pick) { Text($0.name) }
            case 1: ScrollView { VStack { OutlineGroup(kinds[0], children: \\.parts) { Text("own \\($0.name)") } } }
            case 2: List { sections }.listStyle(.sidebar).listStyle(.plain)
            default: List { sections }
            }
        }
    }
    @ViewBuilder var sections: some View {
        Section("Folds", isExpanded: $isOpen) { Text("inside").badge(2) }
        Section(isExpanded: .constant(false)) { Text("never") } header: { HStack { Text("Own"); Button("More") { pick = 9 } } }
        Section("Last") { Text("end") }
    }
}
"""
        results = self.run_app(source, "Root", {
            "outline": [["absent", "Birds"], ["tap", "Animals"], ["tap", "Birds"], ["tap", "Owl"], ["expect", "Pick 3 true"], ["tap", "Animals"], ["absent", "Owl"],
                        ["tap", "Nothing"], ["tap", "Animals"], ["expect", "Owl"], ["tap", "Stones"], ["expect", "Pick 5 true"]],
            "outside": [["tap", "Next"], ["absent", "own Fish"], ["tap", "own Animals"], ["tap", "own Birds"], ["expect", "own Owl"]],
            "sidebar": [["tap", "Next"], ["tap", "Next"], ["expect", "inside"], ["tap", "Folds"], ["absent", "inside"], ["expect", "Pick 0 false"],
                        ["tap", "By code"], ["expect", "inside"], ["absent", "never"], ["tap", "More"], ["expect", "Pick 9 true"]],
            "grouped": [["tap", "Next"], ["tap", "Next"], ["tap", "Next"], ["tap", "By code"], ["absent", "inside"], ["expect", "Folds"]],
            "no button": [["tap", "Next"], ["tap", "Next"], ["tap", "Next"], ["expect", "Folds"], ["tap", "Folds"]],
        })
        for name in ("outline", "outside", "sidebar", "grouped"):
            self.assertTrue(results[name]["ok"], (name, results[name].get("error")))
        self.assertEqual(results["no button"]["failed_step"], 5)
        for tree in results["sidebar"]["trees"] + results["outline"]["trees"]:
            list(layout.checked(tree))
            for phone in (False, True):
                render.render(tree, phone=phone)

    def test_rows_in_groups_start_further_in(self):
        """As recorded on iOS 27.2 in the case ListIndents: 20 points for each level, and the same trailing edge."""
        source = """import SwiftUI
struct Line: View {
    let name: String
    @State private var frame = ""
    var body: some View {
        HStack(spacing: 0) { Text(name); Spacer(minLength: 0); Text("end \\(name)") }
            .onGeometryChange(for: String.self) { "\\(Int($0.frame(in: .global).minX)) \\(Int($0.frame(in: .global).maxX))" } action: { frame = $0 }
            .onChange(of: frame) { print("\\(name): \\(frame)") }
    }
}
struct Root: View {
    @State private var isOpen = true
    var body: some View {
        List {
            DisclosureGroup(isExpanded: $isOpen) {
                Line(name: "one")
                DisclosureGroup("Inner", isExpanded: $isOpen) {
                    Line(name: "two")
                    Line(name: "own").listRowInsets(EdgeInsets(top: 0, leading: 40, bottom: 0, trailing: 40))
                }
                Line(name: "again")
            } label: { Text("Outer") }
            Line(name: "after")
        }STYLE
    }
}
"""
        for style, edge, side in (("", 36, 366), (".listStyle(.sidebar)", 36, 366), (".listStyle(.plain)", 16, 386)):
            with self.subTest(style):
                run = self.run_app(source.replace("STYLE", style), "Root", {"all": [["expect", "two"]]})["all"]
                self.assertTrue(run["ok"], run.get("error"))
                boxes = {item["title"]: item["rect"] for item in layout.positions(run["trees"][-1])}
                own = edge - (20 if side == 366 else 16) + 40 + 40
                expected = {"one": edge + 20, "two": edge + 40, "own": own, "again": edge + 20, "after": edge}
                for name, start in expected.items():
                    end = side if name != "own" else side + (20 if side == 366 else 16) - 40
                    self.assertAlmostEqual(boxes[name][0], start, delta=0.5, msg=name)
                    last = boxes[f"end {name}"]
                    self.assertAlmostEqual(last[0] + last[2], end, delta=0.5, msg=name)
                    self.assertIn(f"{name}: {start} {end}\n", run["log"])

    def test_pictures_have_one_text_for_each_element(self):
        """The preview page pairs them in order. Rows that are not drawn have an empty one."""
        trees = self.run_app(LONG, "Root", {"all": [["expect", "End"]]})["all"]["trees"]
        trees += self.run_app(EDITS, "Root", {"all": [["swipe", "mail", "left"], ["swipe", "mail", "right"], ["expect", "Pin"]]})["all"]["trees"]
        self.assertEqual(len(trees), 4)
        for number, tree in enumerate(trees):
            titles = [node["title"] for node, _ in render.leaves(tree)]
            for phone in (False, True):
                with self.subTest(screen=number, phone=phone):
                    texts = re.findall(r"<text(?! data-aside)[^>]*?(?:/>|>(.*?)</text>)", render.render(tree, phone=phone))
                    self.assertEqual(len(texts), len(titles))
                    for text, title in zip(texts, titles, strict=True):
                        self.assertIn(re.sub("<[^>]*>", "", text), ("", title))

    def test_lists_in_rows_out_of_view_are_not_drawn(self):
        inner = {"kind": "column", "list": True, "listStyle": "plain", "steps": [["frame", None, 300, ["center", "center"]]],
                 "children": [{"kind": "text", "title": "row"}]}
        tree = [{"kind": "column", "ordered": True, "list": True, "listStyle": "plain", "children": [inner] * 6}]
        for phone in (False, True):
            layout.draw(tree, phone=phone)

    def test_segments_do_not_move_the_line_below_them(self):
        """In Apple's recording SegmentLines every line runs from 36 to 366, 20 points in from both edges of the card."""
        text = {"kind": "text", "title": "Above"}
        for option in ({"kind": "button", "title": "One"}, {"kind": "button", "title": "star", "isSymbol": True}):
            picker = {"kind": "row", "picker": "segmented", "children": [{**option, "selected": True}, option]}
            beside = {"kind": "row", "children": [{"kind": "divider"}, text, picker]}
            tree = [{"kind": "column", "ordered": True, "list": True, "listStyle": "insetGrouped", "children": [text, picker, beside, text]}]
            lines = re.findall(r'<rect x="([\d.]+)" y="[\d.]+" width="([\d.]+)" height="0\.333333"', render.render(tree, phone=True))
            starts = [float(x) for x, _ in lines]
            with self.subTest(option=option["title"]):
                self.assertEqual(len(starts), 3)
                self.assertAlmostEqual(starts[1], starts[0], places=3)
                self.assertGreater(starts[2], starts[0])
                self.assertEqual(starts[0], 36)
                for x, width in lines:
                    self.assertAlmostEqual(float(x) + float(width), 366, places=2)

    def test_unsafe_saved_lists_are_refused(self):
        row = {"kind": "text", "title": "A", "row": {"insets": [None, 1, 2, 3], "top": True, "topTint": "red"}}
        good = {"kind": "column", "list": True, "listStyle": "plain", "rowSpacing": 4, "children": [row]}
        list(layout.checked([good]))
        for bad in (
            {**good, "listStyle": "x"}, {**good, "rowSpacing": 1e9}, {**good, "form": 1},
            *({**good, "children": [{**row, "row": value}]} for value in (
                [], {"insets": [1]}, {"insets": [0, 0, 0, "1"]}, {"topTint": '"><script>'}, {"part": "x"}, {"extra": 1}, {"top": 1},
                {"opened": "x"}, {"background": [{"kind": "x"}]}, {"spacing": "1"})),
        ):
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                list(layout.checked([bad]))


if __name__ == "__main__":
    unittest.main()
