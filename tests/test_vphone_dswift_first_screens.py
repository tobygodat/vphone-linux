"""Tables, title menus, container shapes and the other small names that real apps' first screens use."""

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
from render import render


@unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
class FirstScreens(unittest.TestCase):
    def check(self, cases, source):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        work = Path(temp.name)
        (work / "Root.swift").write_text(source)
        (work / "checks.json").write_text(json.dumps(cases))
        proc = subprocess.run(
            [ROOT / "vphone", "swift", "Root.swift", "--view", "Root", "--checks", "checks.json", "--parallel", "2", "--output", "out"],
            cwd=work, env=dict(os.environ, XDG_CACHE_HOME=str(work / "cache")), capture_output=True, text=True, timeout=300, check=False)
        self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
        host = work / "out/swift-host"
        return {r["name"]: json.loads((host / r["directory"] / "trace.json").read_text())["frames"][-1]["tree"]
                for r in json.loads((host / "report.json").read_text())["results"]}

    def test_a_table_and_a_title_menu(self):
        """As recorded: only the first column shows, without headers, in rows 52 high, and a touch selects."""
        tree = self.check({
            "inline": [
                ["tap", "Table"], ["absent", "Name"], ["absent", "Second 1"], ["tap", "Kid 2"], ["expect", "picked 2 none"],
                ["tap", "Sort"], ["expect", "picked 2 sorted"],
                ["tap", "Doc, Actions Menu"], ["tap", "Rename"], ["expect", "picked 2 renamed"], ["absent", "Rename"]],
            "large": [["tap", "Large title"], ["expect", "Big"], ["absent", "Big, Actions Menu"]],
        }, r"""
import SwiftUI
struct Kid: Identifiable { let id: Int; var name: String { "Kid \(id)" }; var second: String { "Second \(id)" } }
struct Kids: View {
    @State private var picked: Int?
    @State private var order = [KeyPathComparator(\Kid.name)]
    @State private var log = "none"
    var body: some View {
        VStack {
            Text("picked \(picked ?? 0) \(log)")
            Button("Sort") { order = [KeyPathComparator(\Kid.name, order: .reverse)] }
            Table((1...3).map { Kid(id: $0) }, selection: $picked, sortOrder: $order) {
                TableColumn("Name", value: \.name) { Text($0.name) }
                TableColumn("Second", value: \.second)
            }
        }
        .onChange(of: order) { log = "sorted" }
        .navigationTitle("Doc").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarTitleMenu { Button("Rename") { log = "renamed" } } }
    }
}
struct Root: View {
    var body: some View {
        NavigationStack {
            VStack {
                NavigationLink("Table") { Kids() }
                NavigationLink("Large title") {
                    Text("Hello").navigationTitle("Big").navigationBarTitleDisplayMode(.large).toolbarTitleMenu { Button("Never") {} }
                }
            }
        }
    }
}
""")["inline"]
        svg = render(tree, phone=True)
        rows = [float(y) for y in re.findall(r'<tspan [^>]*y="([\d.]+)"[^>]*>Kid \d', svg)]
        self.assertEqual([round(b - a, 2) for a, b in zip(rows, rows[1:])], [52, 52], svg)

    def test_shapes_follow_their_container(self):
        """The radii are those of the RelativeShapes recording in swiftui-reference."""
        tree = self.check({"look": [["expect", "end"]]}, """
import SwiftUI
let round = RoundedRectangle(cornerRadius: 40)
struct Root: View {
    var body: some View {
        VStack(spacing: 4) {
            ContainerRelativeShape().fill(.red).frame(width: 200, height: 100).containerShape(round)
            ContainerRelativeShape().fill(.red).padding(10).frame(width: 200, height: 100).containerShape(round)
            ContainerRelativeShape().fill(.red).padding(.leading, 30).frame(width: 200, height: 100).containerShape(round)
            ContainerRelativeShape().fill(.red).padding(10).frame(width: 200, height: 100).containerShape(Capsule())
            Color.clear.background(.red, in: ContainerRelativeShape()).padding(10).frame(width: 120, height: 120).containerShape(Circle())
            ContainerRelativeShape().fill(.red).frame(width: 200, height: 50)
            Color.red.clipShape(ContainerRelativeShape()).padding(10).frame(width: 200, height: 100).containerShape(round)
            Text("end")
        }
    }
}
""")["look"]
        svg = render(tree, phone=True)
        red = re.findall(r'width="([\d.]+)" height="[\d.]+" rx="([\d.]+)" fill="#ff[23]', svg)
        self.assertEqual(red, [("200", "40"), ("180", "30"), ("170", "40"), ("180", "40"), ("100", "50"), ("200", "0"), ("180", "0")], svg)
        clip = re.search(r'<clipPath id="[^"]*"><path d="M([\d.]+) [\d.]+L[\d.]+ [\d.]+C[^L]*?[ ,]([\d.]+) [\d.]+L', svg)
        self.assertAlmostEqual(float(clip[1]) - float(clip[2]), 30, 1, svg)

    def test_a_style_as_background_has_the_corners_of_the_container(self):
        """Which cells are round is that of the BareBackgrounds recording in swiftui-reference."""
        tree = self.check({"look": [["expect", "end"]]}, """
import SwiftUI
struct Cell: View {
    let text: String
    var body: some View { Text(text).frame(width: 100, height: 60) }
}
struct Root: View {
    var body: some View {
        Grid(horizontalSpacing: 10, verticalSpacing: 10) {
            GridRow { Cell(text: "a").background(); Cell(text: "b").background(.red) }
            GridRow { Cell(text: "c").background(Color.red); Cell(text: "d").background { Color.red } }
            GridRow { Cell(text: "e").clipShape(ContainerRelativeShape()).background(.red.opacity(1), ignoresSafeAreaEdges: []); Color.red.frame(width: 100, height: 60) }
        }.containerShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        Cell(text: "end").background(.red)
    }
}
""")["look"]
        svg = render(tree, phone=True)
        corners = re.findall(r'width="100" height="60" rx="([\d.]+)" fill="#ff', svg)
        self.assertEqual(corners, ["24", "24", "24", "0", "24", "0", "0"], svg)

    def test_a_minimum_fills_a_view_that_gets_no_proposal(self):
        """The sizes are those of the FlexFrames recording in swiftui-reference."""
        tree = self.check({"look": [["expect", "geometry 60"], ["expect", "end"]]}, """
import SwiftUI
struct Root: View {
    var body: some View {
        ScrollView {
            VStack {
                GeometryReader { Text("geometry \\(Int($0.size.height))") }.frame(minHeight: 60)
                Color.red.frame(minHeight: 60)
                Color.red.frame(maxHeight: 60)
                Color.red.frame(minHeight: 60, maxHeight: 90)
                Color.red.frame(minHeight: 60, idealHeight: 75, maxHeight: 90)
                Color.red.frame(minHeight: 5)
                Color.red.frame(maxHeight: .infinity)
                ScrollView(.horizontal) { Color.red.frame(minWidth: 60, minHeight: 20) }
                Text("end")
            }
        }
    }
}
""")["look"]
        sizes = re.findall(r'width="([\d.]+)" height="([\d.]+)" rx="0" fill="#ff[23]', render(tree, phone=True))
        self.assertEqual([float(height) for _, height in sizes], [60, 10, 60, 75, 10, 10, 20])
        self.assertEqual(sizes[-1][0], "60")

    def test_an_alert_shows_the_first_text_of_its_message(self):
        """As the AlertViews recording in swiftui-reference."""
        messages = {"stack": 'VStack { Text("First").padding(); Text("Second").font(.caption) }', "pair": 'Text("First"); Text("Second")',
                    "label": 'Label("First", systemImage: "star")'}
        views = "\n".join(f"""
            Button("{name}") {{ {name} = true }}.alert("Error", isPresented: ${name}) {{ Button("OK") {{}} }} message: {{ {message} }}"""
                          for name, message in messages.items())
        states = "\n".join(f"    @State private var {name} = false" for name in messages)
        self.check({name: [["tap", name], ["expect", "Error"], ["expect", "First"], ["absent", "Second"]] for name in messages},
                   f"import SwiftUI\nstruct Root: View {{\n{states}\n    var body: some View {{\n        VStack {{{views}\n        }}\n    }}\n}}\n")

    def test_a_prominent_button_keeps_the_color_of_its_label(self):
        """The colors are those of the ProminentLabels recording in swiftui-reference."""
        tree = self.check({"look": [["expect", "end"]]}, """
import SwiftUI
struct Root: View {
    var body: some View {
        VStack {
            Button("a") {}.foregroundColor(.black).tint(.white)
            Button("b") {}.foregroundColor(.accentColor).tint(.white)
            Button("c") {}.foregroundStyle(.black)
            VStack { Button("d") {} }.foregroundColor(.black)
            Button {} label: { Text("e").foregroundColor(.black) }
            Button("f") {}.tint(.white)
            Button("g") {}
            Button("h") {}.tint(.yellow)
            Text("end")
        }
        .buttonStyle(.borderedProminent)
    }
}
""")["look"]
        svg = render(tree, phone=True)
        labels = dict((name, color[:7]) for color, name in re.findall(r'<text fill="(#\w+)"[^>]*><tspan[^>]*>([a-h])<', svg))
        black, blue, white = "#000000", "#0088ff", "#ffffff"
        self.assertEqual(labels, {"a": black, "b": blue, "c": black, "d": black, "e": black, "f": white, "g": white, "h": white}, svg)

    def test_picker_sections_and_darker_blending(self):
        self.check({
            "pick": [["expect", "chose none"], ["tap", "Glaze"], ["tap", "Blue"], ["expect", "chose Blue"]],
        }, """
import SwiftUI
struct Root: View {
    @State private var glaze: String?
    var body: some View {
        VStack {
            Text("chose \\(glaze ?? "none")").blendMode(.plusDarker)
            Picker("Glaze", selection: $glaze) {
                Section("Plain") { Text("None").tag(nil as String?) }
                Section { ForEach(["Blue", "Pink"], id: \\.self) { Text($0).tag($0 as String?) } }
            }
        }
    }
}
""")

    def test_memory_figures_and_thumbnails(self):
        self.check({"look": [["expect", "memory true"], ["expect", "small 10 5"]]}, """
import SwiftUI
import UIKit
func resident() -> UInt64 {
    var info = mach_task_basic_info()
    var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size) / 4
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: 1) { task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count) }
    }
    return result == KERN_SUCCESS ? info.resident_size : 0
}
struct Root: View {
    var body: some View {
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 20)).image { $0.fill(CGRect(x: 0, y: 0, width: 40, height: 20)) }
        let small = picture.preparingThumbnail(of: CGSize(width: 10, height: 5))!.size
        VStack {
            Text("memory \\(resident() > 1_000_000 && resident() < 1_000_000_000)")
            Text("small \\(Int(small.width)) \\(Int(small.height))")
        }
    }
}
""")


if __name__ == "__main__":
    unittest.main()
