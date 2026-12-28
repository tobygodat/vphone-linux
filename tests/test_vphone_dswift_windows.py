"""Check which rows of lists and lazy stacks are built, and that places found while the app runs match those that are drawn."""

import json
import os
import runpy
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
with patch.object(sys, "path", [str(ROOT / "swift-host"), *sys.path]):
    import layout
    import text

ROW = """import SwiftUI
struct Row: View {
    let name: String
    var height = 44.0
    @State private var taps = 0
    var body: some View {
        Button("\\(name) \\(taps)") { taps += 1 }.frame(height: height)
            .onAppear { print("in \\(name)") }.onDisappear { print("out \\(name)") }
    }
}
struct Root: View {
    @State private var count = 100
    var body: some View { VStack { Button("Fewer") { count = 2 }; Text("Count \\(count)"); CONTENT } }
}
"""

LONG = "List(0..<count, id: \\.self) { Row(name: \"r\\($0)\") }.listStyle(.plain).frame(height: 400)"

READER = """import SwiftUI
struct Root: View {
    @State private var log = "none"
    var body: some View {
        ScrollViewReader { proxy in
            VStack {
                Button("Middle") { proxy.scrollTo(50, anchor: .center) }
                Button("End") { proxy.scrollTo("end") }
                Button("Nowhere") { proxy.scrollTo("missing") }
                ScrollView { LazyVStack(spacing: 0) {
                    ForEach(0..<100, id: \\.self) { n in Button("r\\(n)") { log = "\\(n)" }.frame(height: 40) }
                    Text("The end").id("end")
                } }.frame(height: 400)
                Text("Log \\(log)")
            }
        }
    }
}
"""

LINES = """import SwiftUI
let texts: [String] = TEXTS
struct Root: View {
    var body: some View {
        List(0..<texts.count * 3, id: \\.self) { n in
            switch n / texts.count {
            case 0: Text(texts[n % texts.count])
            case 1: HStack { Text("\\(n)").font(.title); Text(texts[n % texts.count]).font(.footnote).bold() }.padding(5)
            default: VStack(alignment: .leading) { Text("Row \\(n)").font(.headline); Text(texts[n % texts.count]).lineLimits }
            }
        }
    }
}
extension View { var lineLimits: some View { frame(maxWidth: 200, alignment: .leading) } }
"""

STYLED = """import SwiftUI
let long = "A long paragraph that takes several lines, to see that both sides count the same lines."
struct Root: View {
    var body: some View {
        List(0..<84, id: \\.self) { n in
            VStack(alignment: .leading) { Text("Row \\(n)").font(.headline); sample(n % 28) }
        }
    }
    @ViewBuilder func sample(_ n: Int) -> some View {
        if n < 8 {
            switch n {
            case 0: Text(long).lineLimit(2)
            case 1: Text("Short").lineLimit(3, reservesSpace: true)
            case 2: Text(long).lineSpacing(9)
            case 3: Text(long).lineLimit(1).minimumScaleFactor(0.5)
            case 4: Text(long).tracking(3).textCase(.uppercase)
            case 5: Text(long).fontWeight(.black).fontDesign(.monospaced)
            case 6: Text("Up").baselineOffset(6) + Text(" and " + long).font(.title2)
            default: Text(long).font(.title).fontWeight(.light).frame(height: 70)
            }
        } else if n > 15 {
            switch n {
            case 16: Image(systemName: "star.fill").font(.largeTitle)
            case 17: HStack { Image(systemName: "person").symbolVariant(.circle.fill).imageScale(.large); Text(long) }
            case 18: Label("Wide", systemImage: "airplane").font(.title).bold()
            case 19: HStack(alignment: .firstTextBaseline) { Image(systemName: "battery.100").font(.title); Text(long).font(.caption) }
            case 20: Button {} label: { Label("Send", systemImage: "paperplane.fill") }.buttonStyle(.bordered)
            case 21: VStack { Image(systemName: "star"); Text("a"); Image(systemName: "star"); Color.red.frame(height: 9); Image(systemName: "star") }
            case 22: VStack { Color.red.frame(height: 9); Image(systemName: "star"); HStack { Image(systemName: "star"); Text("b") }; Text("c") }
            case 24: Button {} label: { VStack(alignment: .leading) { Text("Title").font(.headline); Text(long).font(.caption); ForEach(0..<3, id: \\.self) { Text("part \\($0)") } } }
            case 25: Button {} label: { Image(systemName: "star"); Text(long) }.buttonStyle(.borderedProminent)
            case 26: VStack { Text("above"); HStack { Text("a"); Spacer(); Text("b") }; Text(long) }.onTapGesture {}
            case 23: Text("Heavy " + long).font(.system(size: 20, weight: .heavy)).bold()
            default: Image(systemName: "no.such.symbol").font(.system(size: 60, weight: .light))
            }
        } else {
            switch n {
            case 8: HStack(alignment: .firstTextBaseline) { Text("Big").font(.largeTitle); Text(long).font(.caption) }
            case 9: HStack(alignment: .lastTextBaseline) { Text(long).padding(4); VStack { Text("a"); Text("b") }; Color.red.frame(width: 9, height: 50) }
            case 10: ProgressView("Loading")
            case 11: ProgressView(value: 0.3) { Text("Copying") } currentValueLabel: { Text("30%") }
            case 12: ProgressView().controlSize(.large)
            case 13: ProgressView("Bar", value: 1, total: 4).progressViewStyle(.circular)
            case 14: VStack { Text(long); Text(long).lineLimit(nil) }.lineLimit(1)
            default: HStack(alignment: .firstTextBaseline) { Toggle("On", isOn: .constant(true)); ZStack { Text(long).font(.footnote) } }
            }
        }
    }
}
"""

PICKERS = """import SwiftUI
struct Root: View {
    @State private var pick = 1
    @State private var long = "A long note that takes more than one line in a field that grows with its text, or in an editor."
    @State private var empty = ""
    var body: some View {
        NavigationStack { List {
            Text("Short")
            ForEach(0..<60, id: \\.self) { n in
                VStack { Text("Row \\(n)"); sample(n % 13) }
            }
        } }
    }
    @ViewBuilder func sample(_ n: Int) -> some View {
        switch n {
        case 0: Picker("Kind", selection: $pick) { options }
        case 1: Picker("Kind", selection: $pick) { options }.pickerStyle(.segmented)
        case 2: Picker("Kind", selection: $pick) { options }.pickerStyle(.wheel)
        case 3: Picker("Kind", selection: $pick) { options }.pickerStyle(.navigationLink).font(.title)
        case 4: TabView { Text("one").tag(1); Text("two").tag(2) }.tabViewStyle(.page).frame(height: 90)
        case 5: HStack { Picker("Kind", selection: $pick) { options }.pickerStyle(.menu); Text("a") }
        case 6: SecureField("Password", text: $long)
        case 7: SecureField("Password", text: $empty)
        case 8: SecureField("Password", text: $empty).textFieldStyle(.roundedBorder)
        case 9: TextField("Note", text: $long, axis: .vertical)
        case 10: TextEditor(text: $long)
        case 11: TextEditor(text: $long).frame(height: 70)
        default: HStack { Menu("More") { Button("One") {} }; Link("Site", destination: URL(string: "https://example.com")!) }
        }
    }
    @ViewBuilder var options: some View { Text("First").tag(1); Text("Second one").tag(2) }
}
"""

EDGES = """import SwiftUI
struct Root: View {
    @State private var name = ""
    var body: some View {
        ScrollView { LazyVStack {
            Text("Short")
            ForEach(0..<90, id: \\.self) { n in
                VStack { sample(n % 15); Text("Row \\(n)"); sample(n % 15); Color.red.frame(height: 9); sample(n % 15) }
                sample(n % 15)
            }
        } }
    }
    @ViewBuilder func sample(_ n: Int) -> some View {
        if n < 8 {
            switch n {
            case 0: Text("a").padding()
            case 1: Text("a").padding(.horizontal)
            case 2: Text("a").padding(.bottom)
            case 3: HStack { Text("a"); Color.red.frame(width: 9, height: 30) }
            case 4: ZStack { Image(systemName: "star"); Text("a") }
            case 5: VStack { Text("a"); Spacer(minLength: 0) }
            case 6: HStack { Image(systemName: "star"); Color.red.frame(width: 9, height: 30) }
            default: Button("a") {}.buttonStyle(.bordered)
            }
        } else {
            switch n {
            case 8: Button("a") {}
            case 9: Toggle("a", isOn: .constant(true))
            case 10: TextField("a", text: $name)
            case 11: Text("a").frame(height: 40)
            case 12: Text("a").frame(minHeight: 40)
            case 13: VStack { Image(systemName: "star"); Text("a").padding(.top, 5) }
            default: Button {} label: { Label("a", systemImage: "star") }
            }
        }
    }
}
"""

CONTROLS = """import SwiftUI
let long = "A long paragraph that takes several lines, to see that both sides count the same lines."
struct Root: View {
    @State private var share = 0.5
    @State private var count = 2
    @State private var day = Date(timeIntervalSince1970: 0)
    @State private var color = Color.red
    var body: some View {
        List {
            Text("Short")
            ForEach(0..<72, id: \\.self) { n in
                sample(n % 14)
                Text("Row \\(n)")
            }
        }
    }
    @ViewBuilder func sample(_ n: Int) -> some View {
        if n < 6 {
            switch n {
            case 0: Slider(value: $share)
            case 1: Slider(value: $share) { Text("Volume") } minimumValueLabel: { Text("0") } maximumValueLabel: { Text(long) }
            case 2: VStack { Text("above"); Slider(value: $share, in: 0...10, step: 1); Text("under") }
            case 3: Stepper("Guests \\(count)", value: $count)
            case 4: Stepper(long, value: $count)
            default: HStack { Slider(value: $share); Text("beside") }
            }
        } else {
            switch n {
            case 6: DatePicker("Due", selection: $day)
            case 7: DatePicker(long, selection: $day, displayedComponents: .date)
            case 8: DatePicker("Due", selection: $day).datePickerStyle(.graphical)
            case 9: DatePicker("Due", selection: $day).datePickerStyle(.wheel)
            case 10: DatePicker("Due", selection: $day, displayedComponents: .hourAndMinute).labelsHidden()
            case 11: ColorPicker("Tint", selection: $color)
            case 12: Button("Go") {}.buttonStyle(.bordered).buttonBorderShape(.circle)
            default: HStack { Button("Round") {}.buttonBorderShape(.circle); Button("Flat") {} }.buttonStyle(.borderedProminent)
            }
        }
    }
}
"""

GAUGES = """import SwiftUI
let long = "A long paragraph that takes several lines, to see that both sides count the same lines."
struct Told: GaugeStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
        configuration.currentValueLabel
        Text(long)
    }
}
struct Root: View {
    var body: some View {
        List {
            Text("Short")
            ForEach(0..<72, id: \\.self) { n in
                VStack {
                    sample(n % 3, n / 3 % 6)
                    Text("Row \\(n)")
                }
            }
        }
    }
    @ViewBuilder func sample(_ form: Int, _ style: Int) -> some View {
        switch style {
        case 0: gauge(form)
        case 1: gauge(form).gaugeStyle(.accessoryLinear)
        case 2: gauge(form).gaugeStyle(.accessoryLinearCapacity)
        case 3: gauge(form).gaugeStyle(.accessoryCircular)
        case 4: gauge(form).gaugeStyle(.accessoryCircularCapacity)
        default: gauge(form).gaugeStyle(Told())
        }
    }
    @ViewBuilder func gauge(_ form: Int) -> some View {
        switch form {
        case 0: Gauge(value: 0.5) { Text("Plain") }
        case 1: Gauge(value: 0.5) { Text(long) } currentValueLabel: { Text("5") }
        default: Gauge(value: 0.5) { Text("All") } currentValueLabel: { Text(long) } minimumValueLabel: { Text("0") } maximumValueLabel: { Text("10") }
        }
    }
}
"""

SIZED = """import SwiftUI
let long = "A long paragraph that takes several lines, to see that both sides count the same lines."
struct Root: View {
    @State private var name = "Name"
    @State private var isOn = true
    var body: some View {
        List {
            Text("Short")
            ForEach(0..<12, id: \\.self) { part in
                Section {
                    ForEach(part * 7..<part * 7 + 7, id: \\.self) { n in
                        VStack(alignment: .leading) {
                            Text("Row \\(n)").font(.headline)
                            switch n % 7 {
                            case 0: Text(long)
                            case 1: Text(long).font(.caption).lineLimit(2)
                            case 2: Text(long).font(.system(size: 15))
                            case 3: Text(long).font(.custom("Missing", size: 15, relativeTo: .title))
                            case 4: TextField("Name", text: $name)
                            case 5: Toggle("On", isOn: $isOn).font(.title2.weight(.light))
                            default: HStack { Image(systemName: "star.fill"); Text("small").dynamicTypeSize(.xSmall) }
                            }
                        }
                    }
                    Text("Row 9\\(part + 100)")
                } header: { Text("Head \\(part)") } footer: { Text(long) }
            }
        }.listStyle(STYLE).dynamicTypeSize(SIZE)
    }
}
"""

PLAIN = """import SwiftUI
struct Root: View {
    var body: some View {
        List {
            Section("Short") { Text("Row 0") }
            ForEach(1..<40, id: \\.self) { n in
                Section { Text("Row a\\(n)"); Text("Row b\\(n)") } header: { Text("Head \\(n)") } footer: { if n % 2 == 0 { Text("Foot") } }
                Section { Text("Row c\\(n)") } footer: { Text("Foot") }
            }
        }.listStyle(.plain).listRowSpacing(9)
    }
}
"""

MIXED = """import SwiftUI
import UIKit
let long = "A long paragraph that takes several lines, to see that both sides count the same lines."
struct Tag: UIViewRepresentable {
    let text: String
    func makeUIView(context: Context) -> UILabel { let label = UILabel(); label.numberOfLines = 0; return label }
    func updateUIView(_ label: UILabel, context: Context) { label.text = text }
}
struct Root: View {
    @State private var name = ""
    @State private var pick = 1
    @State private var isOpen = true
    var body: some View {
        NavigationStack { List {
            Text("Short")
            DisclosureGroup("Group", isExpanded: $isOpen) {
                ForEach(0..<10, id: \\.self) { n in Text("Row 9\\(n)") }
                DisclosureGroup("Inner", isExpanded: $isOpen) { Text(long); Text(long).padding(.trailing, 25) }
            }
            ForEach(0..<72, id: \\.self) { n in
                sample(n % 12)
                Text("Row \\(n)")
            }
        }.navigationTitle("Title").searchable(text: $name, placement: .navigationBarDrawer) }
    }
    @ViewBuilder func sample(_ n: Int) -> some View {
        if n < 6 {
            switch n {
            case 0: LabeledContent("Name", value: long)
            case 1: LabeledContent { Text(long) } label: { Text("Title"); Text("Below") }
            case 2: Toggle("On", isOn: .constant(true)).labelsHidden()
            case 3: VStack { Toggle("On", isOn: .constant(true)); Text("under") }
            case 4: Text(long).badge(3)
            default: Label("Mail", systemImage: "envelope").font(.title).badge("Many new")
            }
        } else {
            switch n {
            case 6: Button(long) {}.badge(12)
            case 7: NavigationLink(long) { Text("There") }.badge(7)
            case 8: Picker("Kind", selection: $pick) { Text("First").tag(1) }.labelsHidden()
            case 9: VStack { Text("above"); Tag(text: long); Text("under") }
            case 10: HStack { Tag(text: "Side"); Text(long).redacted(reason: .placeholder) }
            default: VStack { DisclosureGroup("Inner", isExpanded: $isOpen) { Text(long) }; Text("under") }
            }
        }
    }
}
"""

EDITED = """import SwiftUI
let long = "A long paragraph that takes several lines, to see that both sides count the same lines."
struct Root: View {
    @State private var rows = Array(0..<60)
    @State private var picked = Set<Int>()
    var body: some View {
        List(selection: $picked) {
            Text("Short")
            ForEach(rows, id: \\.self) { n in
                VStack(alignment: .leading) { Text("Row \\(n)"); Text(long) }.badge(n % 3).deleteDisabled(n % 4 == 0).moveDisabled(n % 5 == 0)
            }.onDelete { rows.remove(atOffsets: $0) }.onMove { rows.move(fromOffsets: $0, toOffset: $1) }
        }.environment(\\.editMode, .constant(.active))
    }
}
"""

TEXTS = [
    "Short", "Notifications are off, so you will not hear about new messages.", "Kjøkken og bad", "12:45 to 18:30 on 24/12/2026",
    "A long paragraph that takes several lines, to see that both sides break it at the same words and count the same lines.",
    "Well-known hyphen-words and http://example.com/a/path?query=1", "WWWWW iiiii 11111", "First line\nSecond line\n\nFourth line",
    "日本語の文章は、どこでも改行できます。それでも同じ行数になるはずです。",
]


@unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
class Windows(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.base = Path(temp.name)
        cls.env = dict(os.environ, XDG_CACHE_HOME=str(cls.base / "cache"))

    def run_app(self, source, cases):
        work = Path(tempfile.mkdtemp(dir=self.base))
        (work / "Root.swift").write_text(source)
        (work / "checks.json").write_text(json.dumps(cases))
        result = subprocess.run(
            [ROOT / "vphone", "swift", "Root.swift", "--view", "Root", "--checks", "checks.json", "--output", "out"],
            cwd=work, env=self.env, capture_output=True, text=True, timeout=120,
        )
        self.assertIn(result.returncode, (0, 1), result.stdout + result.stderr)
        host = work / "out/swift-host"
        results = json.loads((host / "report.json").read_text())["results"]
        for item in results:
            item["trees"] = [frame["tree"] for frame in json.loads((host / item["directory"] / "trace.json").read_text())["frames"]]
            item["log"] = (host / item["directory"] / "app.log").read_text().split("\n")
            for tree in item["trees"]:
                if tree[0].get("ordered"):
                    list(layout.checked(tree))
        return dict(zip(cases, results, strict=True))

    def rows(self, content, cases):
        results = self.run_app(ROW.replace("CONTENT", content), cases)
        for name, result in results.items():
            self.assertTrue(result["ok"], (name, result.get("error")))
        return results

    @staticmethod
    def names(tree):
        return [item["title"].split()[0] for item in layout.positions(tree) if item["title"][0] in "rsn" and item["title"][1].isdigit()]

    def test_a_list_builds_the_rows_in_view(self):
        run = self.rows(LONG, {"all": [
            ["expect", "r0 0"], ["absent", "r8 0"], ["tap", "r1 0"], ["scroll", "518"], ["absent", "r1 1"], ["expect", "r10 0"],
            ["scroll", "r90 0"], ["scroll", "r1 1"], ["expect", "r1 1"], ["tap", "Fewer"], ["scroll", "500"], ["expect", "r1 1"],
            ["absent", "r2 0"],
        ]})["all"]
        names = [self.names(tree) for tree in run["trees"]]
        self.assertEqual(names[0], [f"r{n}" for n in range(6)])
        self.assertEqual(names[2], [f"r{n}" for n in range(7, 13)])
        log = run["log"]
        self.assertEqual(sorted(log[:6]), [f"in r{n}" for n in range(6)])
        self.assertEqual(log.count("in r1"), 2)
        self.assertEqual(log.count("out r1"), 1)
        self.assertNotIn("in r40", log[: log.index("out r1")])

    def test_a_list_makes_only_the_rows_in_view(self):
        """The closures of a long list and of the links in it cost nothing for rows out of view, and what they read still counts."""
        run = self.run_app("""import SwiftUI
import Observation
@Observable final class Store { var word = "old" }
struct Root: View {
    @State private var count = 0
    @State private var store = Store()
    var body: some View {
        let _ = print("body")
        NavigationStack {
            List {
                Button("Add") { count += 1 }
                Button("Rename") { store.word = "new" }
                ForEach(0..<1000) { n in
                    let _ = print("row \\(n)")
                    NavigationLink("Row \\(n), \\(count), \\(store.word)") {
                        let _ = print("screen \\(n)")
                        Text("Page \\(n)")
                    }
                }
            }
        }
    }
}
""".replace("\\\\(", "\\("), {"all": [
            ["expect", "Row 2, 0, old"], ["tap", "Add"], ["expect", "Row 2, 1, old"], ["tap", "Rename"], ["expect", "Row 2, 1, new"],
            ["scroll", "20000"], ["scroll", "Row 2, 1, new"], ["tap", "Row 2, 1, new"], ["expect", "Page 2"],
        ]})["all"]
        self.assertTrue(run["ok"], run.get("error"))
        # State of the view runs its body again, and a model that only the rows read runs only the rows.
        self.assertEqual(run["log"].count("body"), 2)
        before = run["log"][:next(n for n, line in enumerate(run["log"]) if line.startswith("row ") and int(line[4:]) >= 100)]
        self.assertEqual((before.count("row 2"), before.count("screen 2")), (3, 3))
        self.assertLess(len(before), 100)

    def test_a_row_leaves_before_the_one_inserted_above_is_built(self):
        """As recorded in ListRows. Rows out of view follow in one run, which must not hide that all rows are equally long."""
        run = self.run_app("""import SwiftUI
struct Row: View {
    let number: Int
    var body: some View {
        let _ = print("body \\(number)")
        Text("Row \\(number)").onDisappear { print("out \\(number)") }
    }
}
struct Root: View {
    @State private var numbers = Array(1...200)
    var body: some View {
        VStack(spacing: 0) {
            Button("Insert") { numbers.insert(0, at: 0) }.frame(height: 40)
            List(numbers, id: \\.self) { Row(number: $0) }.listStyle(.plain).frame(height: 440)
        }
    }
}
""", {"all": [["tap", "Insert"], ["expect", "Row 0"]]})["all"]
        self.assertTrue(run["ok"], run.get("error"))
        self.assertLess(run["log"].index("out 9"), run["log"].index("body 0"))

    def test_a_lazy_stack_also_builds_a_screenful_on_each_side(self):
        run = self.rows("ScrollView { LazyVStack(spacing: 0) { ForEach(0..<count, id: \\.self) { Row(name: \"r\\($0)\", height: 50) } } }.frame(height: 400)",
                        {"all": [["scroll", "2000"], ["expect", "r40 0"]]})["all"]
        self.assertEqual(self.names(run["trees"][1]), [f"r{n}" for n in range(32, 56)])

    def test_a_check_scrolls_by_text(self):
        source = ROW.replace("CONTENT", LONG)
        results = self.run_app(source, {
            "missing": [["expect", "r0 0"], ["scroll", "r500 0"]], "back": [["scroll", "r99 0"], ["tap", "r99 0"], ["scroll", "r0 0"], ["scroll", "r99 1"], ["expect", "r99 1"]],
        })
        self.assertIn("does not show anywhere", results["missing"]["error"])
        self.assertTrue(results["back"]["ok"], results["back"].get("error"))
        plain = self.run_app(source.replace(LONG, 'Text("x")'), {"all": [["expect", "x"], ["scroll", "10"]]})["all"]
        self.assertIn("Nothing to scroll", plain["error"])

    def test_rows_may_be_empty_for_a_while(self):
        content = "List(0..<count, id: \\.self) { n in if count == 100 || n != 1 { Row(name: \"r\\(n)\") } }.frame(height: 400)"
        run = self.rows(content, {"all": [["tap", "r1 0"], ["scroll", "r60 0"], ["scroll", "r0 0"], ["tap", "Fewer"], ["absent", "r1 1"], ["expect", "r0 0"]]})
        self.assertEqual(self.names(run["all"]["trees"][-1]), ["r0"])

    def test_a_list_in_a_sheet_scrolls_and_the_one_behind_stays(self):
        content = """List(0..<count, id: \\.self) { Row(name: "r\\($0)") }.sheet(isPresented: .constant(true)) {
            List(0..<50, id: \\.self) { Row(name: "s\\($0)") } }"""
        run = self.rows(content, {"all": [["expect", "s0 0"], ["absent", "r0 0"], ["scroll", "s40 0"], ["tap", "s40 0"], ["expect", "s40 1"]]})["all"]
        self.assertNotIn("out r0", run["log"])
        self.assertIn("out s0", run["log"])
        behind = [node["title"] for node in self.nodes(run["trees"][-1][0]["backdrop"]) if node.get("title", "").startswith("r")]
        self.assertEqual(behind[0], "r0 0")
        self.assertLess(len(behind), 20)

    def test_a_reader_scrolls_to_rows_that_are_not_built(self):
        run = self.run_app(READER, {"all": [
            ["tap", "Middle"], ["tap", "r50"], ["expect", "Log 50"], ["tap", "End"], ["expect", "The end"], ["absent", "r50"],
            ["tap", "Nowhere"], ["expect", "The end"],
        ]})["all"]
        self.assertTrue(run["ok"], run.get("error"))
        boxes = {item["title"]: item["rect"] for item in layout.positions(run["trees"][1])}
        ends = [boxes[name][1] + boxes[name][3] / 2 for name in ("r45", "r50", "r55")]
        self.assertAlmostEqual(ends[1] - ends[0], 200, delta=0.1)
        scroll = next(item for item in self.nodes(run["trees"][1]) if item["kind"] == "scroll")
        self.assertAlmostEqual(scroll["offset"][1], 50 * 40 + 20 - 200, delta=0.1)

    def nodes(self, nodes):
        for node in nodes:
            yield node
            yield from self.nodes(node.get("children", ()))

    def test_a_scroll_view_starts_and_stays_at_its_anchor(self):
        """The places before the first scroll and those of short content are those of Apple's recording ScrollAnchors."""
        source = """import SwiftUI
struct Root: View {
    @State private var count = 40
    var body: some View {
        VStack(spacing: 0) {
            HStack { Button("More") { count += 5 }; Button("Few") { count = 2 } }
            ScrollView { STACK(spacing: 0) { ForEach(0..<count, id: \\.self) { Text("r\\($0)").frame(height: 40) } } }
                .frame(height: 400).ANCHOR
        }
    }
}
"""
        steps = [["expect", "More"], ["tap", "More"], ["scroll", "-300"], ["tap", "More"], ["scroll", "5000"], ["tap", "More"], ["tap", "Few"]]
        for stack in ("LazyVStack", "VStack"):
            for anchor, expected in (
                ("defaultScrollAnchor(.bottom)", [1200, 1400, 1100, 1100, 1600, 1800, -320]),
                ("defaultScrollAnchor(.bottom).defaultScrollAnchor(.top, for: .alignment)", [1200, 1400, 1100, 1100, 1600, 1800, 0]),
                ("defaultScrollAnchor(.center, for: .initialOffset)", [600, 700, 400, 400, 1600, 1600, 0]),
                ("defaultScrollAnchor(.bottom, for: .sizeChanges)", [0, 0, 0, 0, 1600, 1800, 0]),
            ):
                with self.subTest(stack=stack, anchor=anchor):
                    run = self.run_app(source.replace("STACK", stack).replace("ANCHOR", anchor), {"all": steps})["all"]
                    self.assertTrue(run["ok"], run.get("error"))
                    found = [next(node for node in self.nodes(tree) if node["kind"] == "scroll").get("offset", [0, 0])[1] for tree in run["trees"]]
                    self.assertEqual(len(found), len(expected))
                    for ours, theirs in zip(found, expected):
                        self.assertAlmostEqual(ours, theirs, delta=0.5)

    def test_rows_in_grids_and_sections_keep_their_state(self):
        grid = """ScrollView { LazyVGrid(columns: [GridItem(.adaptive(minimum: 100)), GridItem(.fixed(50))], spacing: 10) {
            ForEach(0..<count, id: \\.self) { Row(name: "r\\($0)", height: 90) } } }.frame(height: 400)"""
        sections = """List { ForEach(0..<20, id: \\.self) { part in Section("s\\(part)") {
            ForEach(0..<3, id: \\.self) { Row(name: "r\\(part * 3 + $0)") } } } }.frame(height: 400)"""
        for name, content in (("grid", grid), ("sections", sections)):
            with self.subTest(name):
                run = self.rows(content, {"all": [["tap", "r1 0"], ["scroll", "r50 0"], ["tap", "r50 0"], ["scroll", "r1 1"], ["scroll", "r50 1"], ["expect", "r50 1"]]})["all"]
                self.assertNotIn("r1", self.names(run["trees"][2]))

    def test_repeated_ids_show_the_first_row_with_that_id(self):
        """As recorded on iOS 27.2 in the case RepeatedIDs."""
        source = """import SwiftUI
struct Item: Identifiable { let id: Int?; let name: String }
struct Root: View {
    @State private var items = [Item(id: nil, name: "Salt"), Item(id: nil, name: "Oil"), Item(id: 3, name: "Rice"), Item(id: nil, name: "Egg"), Item(id: 3, name: "Peas")]
    @State private var kind = 0
    var body: some View {
        VStack {
            HStack { ForEach(0..<3, id: \\.self) { n in Button("Kind \\(n)") { kind = n } }; Button("Remove first") { items.removeFirst() } }
            switch kind {
            case 0: VStack { rows }
            case 1: List { rows }
            default: ScrollView { LazyVStack { rows } }
            }
        }
    }
    var rows: some View { ForEach(items) { item in Text(item.name).onAppear { print("appear \\(item.name)") } } }
}
"""
        run = self.run_app(source, {"all": [["expect", "Rice"], ["tap", "Kind 1"], ["tap", "Kind 2"], ["tap", "Remove first"], ["tap", "Kind 1"], ["tap", "Kind 0"]]})["all"]
        self.assertTrue(run["ok"], run.get("error"))
        shown = [[item["title"] for item in layout.positions(tree) if item["kind"] == "text"] for tree in run["trees"]]
        first, later = ["Salt", "Salt", "Rice", "Salt", "Rice"], ["Oil", "Rice", "Oil", "Rice"]
        self.assertEqual(shown, [first, first, ["Salt", "Rice"], ["Oil", "Rice"], later, later])
        self.assertEqual([run["log"].count(f"appear {name}") for name in ("Salt", "Rice", "Oil", "Egg", "Peas")], [3, 5, 2, 0, 0])

    def test_a_grid_settles_when_its_rows_share_lines(self):
        source = """import SwiftUI
struct Trio: View { let n: Int; var body: some View { Text("a\\(n)"); Text("b\\(n)"); Color.red.frame(width: 90, height: 60) } }
struct Root: View {
    var body: some View {
        ScrollView { LazyVGrid(columns: [GridItem(.adaptive(minimum: 90)), GridItem(.fixed(60))]) {
            Text("first"); ForEach(0..<25, id: \\.self) { Trio(n: $0) } } }.frame(height: 300)
    }
}
"""
        steps = [["expect", "first"], *(["scroll", step] for step in ("-150", "2000", "300", "-400", "300"))]
        run = self.run_app(source, {"all": steps})["all"]
        self.assertTrue(run["ok"], run.get("error"))

    def test_an_adaptive_grid_beside_a_view_in_a_row(self):
        content = """HStack { Text("a"); ScrollView { LazyVGrid(columns: [GridItem(.adaptive(minimum: 90))]) {
            ForEach(0..<40, id: \\.self) { Text("r\\($0)") } } } }"""
        run = self.run_app("import SwiftUI\nstruct Root: View { var body: some View { " + content + " } }\n", {"all": [["expect", "r0"], ["scroll", "50"]]})["all"]
        self.assertTrue(run["ok"], run.get("error"))

    def test_the_app_has_the_frames_of_every_symbol(self):
        table = runpy.run_path(str(ROOT / "swift-host/icons/swift_sizes.py"))["table"]()
        self.assertEqual((ROOT / "swift-host/SymbolTable.swift").read_text(), table)

    def test_a_list_ends_above_the_bars(self):
        rows = "List(0..<60, id: \\.self) { Text(\"r\\($0)\") }.listStyle(.plain)"
        bottom = '.toolbar { ToolbarItem(placement: .bottomBar) { Button("Below") {} } }'
        for name, end, content in (
            ("free", 792, rows + bottom),
            ("title", 840, f'NavigationStack {{ {rows}.navigationTitle("Title") }}'),
            ("item", 788, f'NavigationStack {{ {rows}.toolbar {{ Button("Item") {{}} }}{bottom} }}'),
            ("tabs", 791, f'TabView {{ {rows}.tabItem {{ Text("One") }}; Text("two").tabItem {{ Text("Two") }} }}'),
            ("both", 743, f'TabView {{ NavigationStack {{ {rows}.navigationTitle("Title"){bottom} }}.tabItem {{ Text("One") }} }}'),
            ("search", 840, f'NavigationStack {{ {rows}.navigationTitle("Title").searchable(text: .constant(""), placement: .navigationBarDrawer) }}'),
            ("searching", 840, f'NavigationStack {{ {rows}.navigationTitle("Title").searchable(text: .constant(""), isPresented: .constant(true), placement: .navigationBarDrawer) }}'),
            ("low", 788, f'NavigationStack {{ {rows}.navigationTitle("Title").searchable(text: .constant("")) }}'),
            ("lower", 840, f'VStack {{ Button("Top") {{}}; NavigationStack {{ {rows}.navigationTitle("Title") }} }}'),
            ("lower sheet", 840, f'Text("Behind").sheet(isPresented: .constant(true)) {{ VStack {{ Button("Top") {{}}; NavigationStack {{ {rows}.navigationTitle("Title") }} }} }}'),
            ("sheet", 840, f'Text("Behind").sheet(isPresented: .constant(true)) {{ NavigationStack {{ {rows}.navigationTitle("Title") }} }}'),
        ):
            with self.subTest(name):
                source = "import SwiftUI\nstruct Root: View { var body: some View { " + content + " } }\n"
                run = self.run_app(source, {"all": [["expect", "r0"], ["scroll", "9000"], ["expect", "r59"]]})["all"]
                self.assertTrue(run["ok"], run.get("error"))
                last = next(item["rect"] for item in layout.positions(run["trees"][-1]) if item["title"] == "r59")
                self.assertAlmostEqual(last[1] + last[3], end, delta=1)

    def test_a_bar_below_other_views_has_apples_place(self):
        """As recorded on iOS 27.2 in the case NavInTabs. At the top of the screen or a sheet, a bar has another place."""
        source = """import SwiftUI
struct Root: View {
    @State private var path: [Int] = []
    @State private var sheet = false
    var body: some View {
        TabView {
            VStack {
                Button("Sheet") { sheet = true }
                NavigationStack(path: $path) {
                    VStack { Text("First root"); Button("Go 1") { path = [1] } }.navigationTitle("First")
                        .navigationDestination(for: Int.self) { VStack { Text("leaf"); Button("Add") {} }.navigationTitle("Leaf \\($0)") }
                }
            }.tabItem { Label("One", systemImage: "star") }
        }
        .sheet(isPresented: $sheet) { VStack { Button("Close") {}; NavigationStack { Text("Inner root").navigationTitle("Inner") } } }
    }
}
"""
        run = self.run_app(source, {"all": [["expect", "First root"], ["tap", "Go 1"], ["expect", "leaf"], ["tap", "Sheet"], ["expect", "Inner root"]]})["all"]
        self.assertTrue(run["ok"], run.get("error"))
        leaf = next(index for index, tree in enumerate(run["trees"]) if "leaf" in json.dumps(tree))
        first, second, sheet = ({item["title"]: item["rect"][1] for item in layout.positions(run["trees"][index])} for index in (0, leaf, -1))
        for boxes, name, apple in ((first, "First", 160.67), (first, "First root", 478.67), (first, "Go 1", 501),
                                   (second, "Back", 103), (second, "Leaf 1", 160.67), (second, "leaf", 478.67), (second, "Add", 501), (sheet, "Inner", 166.67)):
            self.assertAlmostEqual(boxes[name], apple, delta=0.7, msg=name)

    def test_widths_match_those_that_are_drawn(self):
        """The app measures without kerning, so its widths differ a little."""
        lines = [line for line in TEXTS if "\n" not in line and line.isascii()]
        source = LINES.replace("TEXTS", json.dumps(lines)).split("struct Root")[0] + """struct Root: View {
            var body: some View { ScrollView(.horizontal) { LazyHStack(spacing: 0) {
                ForEach(0..<texts.count, id: \\.self) { Text(texts[$0]); Text(texts[$0]).font(.title2).bold() } } } }
        }"""
        run = self.run_app(source, {"all": [["expect", "Short"], *[["scroll", "300"]] * 20]})["all"]
        self.assertTrue(run["ok"], run.get("error"))
        ours = next(node["offset"][0] for node in self.nodes(run["trees"][-1]) if "offset" in node) + 402
        drawn = sum(text.width(line, font) for line in lines for font in (text.Font(17), text.Font(22, 700)))
        self.assertAlmostEqual(ours / drawn, 1, delta=0.01)

    def test_places_match_those_that_are_drawn(self):
        """The app measures the rows it leaves out, and layout.py the ones it shows. A row must not move by a scroll."""
        self.places_match(LINES.replace("TEXTS", json.dumps(TEXTS, ensure_ascii=False)))

    def test_places_of_styled_texts_match_those_that_are_drawn(self):
        self.places_match(STYLED)

    def test_gaps_between_mixed_views_match_those_that_are_drawn(self):
        self.places_match(EDGES)

    def test_places_of_pickers_pages_and_fields_match_those_that_are_drawn(self):
        self.places_match(PICKERS)

    def test_places_of_badges_uikit_views_and_open_groups_match_those_that_are_drawn(self):
        self.places_match(MIXED)

    def test_places_of_rows_being_edited_match_those_that_are_drawn(self):
        self.places_match(EDITED)

    def test_places_of_sliders_steppers_and_pickers_match_those_that_are_drawn(self):
        self.places_match(CONTROLS)

    def test_places_in_a_plain_list_with_sections_match_those_that_are_drawn(self):
        self.places_match(PLAIN)

    def test_places_of_gauges_match_those_that_are_drawn(self):
        self.places_match(GAUGES)

    def test_places_at_other_text_sizes_match_those_that_are_drawn(self):
        for size, style in ((".xSmall", ".insetGrouped"), (".xxxLarge", ".insetGrouped"), (".accessibility2", ".insetGrouped"), (".xxLarge", ".plain")):
            with self.subTest(size, style=style):
                self.places_match(SIZED.replace("SIZE", size).replace("STYLE", style))

    def test_places_under_margins_and_minimum_heights_match_those_that_are_drawn(self):
        modifiers = ".contentMargins(.vertical, 30).contentMargins(.leading, 60, for: .scrollContent)"
        content = """ForEach(0..<20, id: \\.self) { part in Section {
            ForEach(0..<3, id: \\.self) { n in VStack { Text("Row \\(part * 3 + n)"); if n == 1 { Text(long) } } }
        } header: { Text("Short") } footer: { Text(long) } }"""
        long = "let long = \"A long note that takes more than one line in a row that is narrower than the screen by its margins.\"\n"
        for name, view in (
            ("grouped", f"List {{ {content} }}"), ("plain", f"List {{ {content} }}.listStyle(.plain)"),
            ("stack", f"ScrollView {{ LazyVStack {{ {content} }} }}"),
        ):
            with self.subTest(name):
                heights = ".environment(\\.defaultMinListRowHeight, 90).environment(\\.defaultMinListHeaderHeight, 60)"
                self.places_match(f"import SwiftUI\n{long}struct Root: View {{ var body: some View {{ {view}{modifiers}{heights} }} }}\n")

    def test_cards_keep_off_the_edges_of_the_screen_as_recorded(self):
        """As recorded on iOS 27.2 in the case ListSides: 16 points off the screen's edge, and at least 8 off the list's."""
        for view, sides in (
            ("LIST", (16, 386)), ("LIST.padding(.leading, 30)", (38, 386)), ("LIST.padding(.horizontal, 1)", (16, 386)),
            ("LIST.padding(.horizontal, 10)", (18, 384)), ("LIST.padding(.horizontal, 20)", (28, 374)), ("LIST.frame(width: 300)", (59, 343)),
            ("LIST.contentMargins(.leading, 60, for: .scrollContent).padding(.horizontal, 20)", (80, 374)),
        ):
            with self.subTest(view):
                rows = "List { ForEach(0..<40, id: \\.self) { n in Color.gray.frame(height: 30).accessibilityLabel(\"r\\(n)\") } }"
                source = "import SwiftUI\nstruct Root: View { var body: some View { " + view.replace("LIST", rows) + " } }\n"
                run = self.run_app(source, {"all": [["expect", "r0"], ["scroll", "300"]]})["all"]
                self.assertTrue(run["ok"], run.get("error"))
                for tree in run["trees"]:
                    boxes = [item["rect"] for item in layout.positions(tree) if item.get("label", "").startswith("r")]
                    self.assertGreater(len(boxes), 5)
                    for box in boxes:
                        # The recording has a row's whole cell.
                        self.assertAlmostEqual(box[0], sides[0], delta=0.5)
                        self.assertAlmostEqual(box[0] + box[2], sides[1], delta=0.5)

    def test_places_in_a_list_off_the_edge_match_those_that_are_drawn(self):
        self.places_match("""import SwiftUI
let long = "A long note that takes more than one line in a row that is narrower than the screen by its margins."
struct Root: View {
    var body: some View {
        List { Text("Short"); ForEach(0..<60, id: \\.self) { n in VStack { Text("Row \\(n)"); if n % 3 == 1 { Text(long) } } } }.padding(.leading, 12)
    }
}
""")

    def test_margins_of_scroll_views_have_apples_numbers(self):
        """As recorded on iOS 27.2 in the case ScrollNumbers: a row scrolled to the top stops below the margin, and the end above it."""
        source = """import SwiftUI
struct Root: View {
    var body: some View {
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                Button("To 10") { proxy.scrollTo(10, anchor: .top) }
                Button("To end") { proxy.scrollTo(29, anchor: .bottom) }
                ScrollView {
                    VStack(spacing: 0) { ForEach(0..<30, id: \\.self) { Text("r \\($0)").frame(height: 30).frame(maxWidth: .infinity) } }
                }
                .contentMargins(.vertical, 20, for: .scrollContent)
                .contentMargins(.vertical, 70)
                .contentMargins(90, for: .scrollIndicators)
                .frame(height: 200)
            }
        }
    }
}
"""
        run = self.run_app(source, {"all": [["expect", "r 0"], ["tap", "To 10"], ["tap", "To end"], ["scroll", "-100"], ["scroll", "-9000"]]})["all"]
        self.assertTrue(run["ok"], run.get("error"))
        tops = []
        for tree in run["trees"]:
            offset = next((node["offset"][1] for node in self.nodes(tree) if "offset" in node), 0)
            boxes = {item["title"]: item["rect"] for item in layout.positions(tree)}
            start = boxes["To end"][1] + boxes["To end"][3]
            tops.append((round(offset - 20), round(boxes["r 0"][1] - 4.83 - start)))
        self.assertEqual(tops, [(-20, 20), (280, -280), (720, -720), (620, -620), (-20, 20)])

    def test_margins_beside_the_content_narrow_it(self):
        source = """import SwiftUI
struct Root: View {
    var body: some View {
        VStack {
            ScrollView { Button("wide") {}.frame(maxWidth: .infinity).background(Color.red.accessibilityElement().accessibilityLabel("back")) }
                .contentMargins([.leading, .trailing], 50).frame(height: 100)
            ScrollView(.horizontal) { Text("side") }.contentMargins(.all, EdgeInsets(top: 1, leading: 30, bottom: 2, trailing: 4))
            ScrollView { Text("usual") }.contentMargins(.leading, nil).frame(height: 50)
        }
    }
}
"""
        run = self.run_app(source, {"all": [["expect", "side"]]})["all"]
        self.assertTrue(run["ok"], run.get("error"))
        boxes = {item.get("label") or item["title"]: item["rect"] for item in layout.positions(run["trees"][0])}
        self.assertEqual([boxes["back"][0], boxes["back"][2]], [50, 302])
        self.assertAlmostEqual(boxes["side"][0], 30, delta=0.1)
        self.assertAlmostEqual(boxes["usual"][0] * 2 + boxes["usual"][2], 402, delta=0.1)

    def test_the_refresh_action_of_the_environment(self):
        """As recorded on iOS 27.2 in the case ListRefresh."""
        source = """import SwiftUI
struct RefreshButton: View {
    let name: String
    @Environment(\\.refresh) private var refresh
    var body: some View {
        let _ = print("body \\(name)")
        Button(name) { Task { await refresh?(); print("code returned") } }
        Text(verbatim: "\\(name) \\(refresh != nil)")
    }
}
struct Root: View {
    @State private var count = 3
    var body: some View {
        VStack {
            VStack {
                RefreshButton(name: "Outer")
                List { RefreshButton(name: "Inner") }.refreshable { print("inner refresh"); count += 1 }
            }
            .refreshable { print("outer refresh \\(count)"); count = 9 }
            Text("Count \\(count)")
            RefreshButton(name: "None")
        }
    }
}
"""
        run = self.run_app(source, {"all": [
            ["expect", "Outer true"], ["expect", "Inner true"], ["expect", "None false"], ["tap", "Inner"], ["eventually", "Count 4", "2000"], ["tap", "Outer"], ["eventually", "Count 9", "2000"],
        ]})["all"]
        self.assertTrue(run["ok"], run.get("error"))
        lines = run["log"]
        self.assertEqual([line for line in lines if not line.startswith("body")][:3], ["inner refresh", "code returned", "outer refresh 4"])
        # The last change of the count makes new closures, which run none of the views inside again.
        self.assertFalse([line for line in lines[lines.index("outer refresh 4"):] if line.startswith("body")], lines)

    def test_a_new_stack_does_not_take_over_the_lengths_of_one_that_is_gone(self):
        """It did when it got the same place in memory, so the same checks sometimes gave other screens."""
        source = """import SwiftUI
struct Root: View {
    @State private var page = 0
    var body: some View {
        Button("Next") { page += 1 }
        ScrollView {
            LazyVStack(spacing: 0) { ForEach(0..<100, id: \\.self) { Text("r\\($0)").frame(height: page % 2 == 0 ? 20 : 90) } }
        }.frame(height: 300).id(page)
    }
}
"""
        run = self.run_app(source, {"all": [["expect", "r0"], *[["tap", "Next"]] * 60]})["all"]
        self.assertTrue(run["ok"], run.get("error"))
        self.assertEqual(len(run["trees"]), 61)
        for index, tree in enumerate(run["trees"][2:]):
            self.assertEqual(tree, run["trees"][index % 2], f"page {index + 2}")

    def places_match(self, source):
        run = self.run_app(source, {"all": [["expect", "Short"], *[["scroll", "300"]] * 20]})["all"]
        self.assertTrue(run["ok"], run.get("error"))
        known = {}
        for tree in run["trees"]:
            offset = next((node["offset"][1] for node in self.nodes(tree) if "offset" in node), 0)
            for item in layout.positions(tree):
                if item.get("title", "").startswith("Row "):
                    known.setdefault(item["title"], []).append(item["rect"][1] + offset)
        self.assertTrue(any(len(places) > 1 for places in known.values()))
        for title, places in known.items():
            with self.subTest(title, places=places):
                self.assertLess(max(places) - min(places), 1)


if __name__ == "__main__":
    unittest.main()
