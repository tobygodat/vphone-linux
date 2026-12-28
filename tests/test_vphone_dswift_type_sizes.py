"""Dynamic Type: which size views read, and how large it draws text, scaled numbers and rows. Expected values come from the TypeSizes
and TypeLimits recordings of Apple's simulator."""

import json
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "swift-host"))

import layout
import text


@unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
class TypeSizes(unittest.TestCase):
    def frames(self, source, steps):
        steps = steps + [["expect", "Next"]] if "Next\")" in source else steps
        with tempfile.TemporaryDirectory() as directory:
            work = Path(directory)
            (work / "Root.swift").write_text("import SwiftUI\n" + source)
            (work / "checks.json").write_text(json.dumps({"steps": steps}))
            proc = subprocess.run([ROOT / "vphone", "swift", "Root.swift", "--view", "Root", "--checks", "checks.json", "--output", "out"],
                                  cwd=work, capture_output=True, text=True, timeout=120)
            self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
            trace = json.loads((work / "out/swift-host/0001/trace.json").read_text())
            return [{item["title"]: item["rect"] for item in layout.positions(frame["tree"])} for frame in trace["frames"]]

    def test_the_older_names_of_the_sizes(self):
        """`sizeCategory` is `dynamicTypeSize` under its name from the first SwiftUI."""
        frame = self.frames(r"""
struct Size: View {
    let name: String
    @Environment(\.sizeCategory) private var category
    @Environment(\.dynamicTypeSize) private var size
    var body: some View { Text(verbatim: "\(name) \(category) \(size) \(category > .extraLarge) \(category.isAccessibilityCategory)") }
}
struct Root: View {
    var body: some View {
        VStack {
            Size(name: "plain")
            Size(name: "small").environment(\.sizeCategory, .extraSmall)
            Size(name: "large").environment(\.sizeCategory, .accessibilityLarge)
            Size(name: "newer").dynamicTypeSize(.xxxLarge)
        }
    }
}
""", [["expect", "plain large large false false"]])[0]
        self.assertEqual(list(frame), ["plain large large false false", "small extraSmall xSmall false false",
                                       "large accessibilityLarge accessibility2 true true", "newer extraExtraExtraLarge xxxLarge true false"])
        self.assertLess(frame["small extraSmall xSmall false false"][3], frame["plain large large false false"][3])

    def test_limits_and_scaled_numbers(self):
        self.frames(r"""
struct Size: View {
    let name: String
    @Environment(\.dynamicTypeSize) private var size
    var body: some View { Text(verbatim: "\(name) \(size)") }
}
struct Metrics: View {
    @ScaledMetric private var body100 = 100.0
    @ScaledMetric(relativeTo: .caption2) private var caption = 100.0
    @ScaledMetric(relativeTo: .largeTitle) private var side: CGFloat = 10
    var body: some View { Text(verbatim: "scaled \(body100) \(caption) \(side)") }
}
struct Root: View {
    @State private var at = 0
    private let sizes: [DynamicTypeSize] = [.large, .xSmall, .accessibility5]
    var body: some View {
        VStack {
            Button("Next") { at += 1 }
            VStack {
                Size(name: "plain")
                Size(name: "most").dynamicTypeSize(...DynamicTypeSize.xLarge)
                Size(name: "least").dynamicTypeSize(DynamicTypeSize.xLarge...)
                Size(name: "between").dynamicTypeSize(.medium ... .accessibility1)
                Size(name: "fixed").dynamicTypeSize(.small)
                Size(name: "inner").dynamicTypeSize(.small).dynamicTypeSize(...DynamicTypeSize.xLarge)
                Size(name: "changed").transformEnvironment(\.dynamicTypeSize) { if $0 == .xSmall { $0 = .medium } }
                Metrics()
            }.environment(\.dynamicTypeSize, sizes[at])
        }
    }
}
""", [["expect", line] for line in ("plain large", "most large", "least xLarge", "between large", "fixed small", "inner small", "changed large",
                                    "scaled 100.0 100.0 10.0")]
            + [["tap", "Next"]] + [["expect", line] for line in ("plain xSmall", "most xSmall", "least xLarge", "between medium", "fixed small",
                                                                 "changed medium", "scaled 86.33333333333333 100.0 9.333333333333332")]
            + [["tap", "Next"]] + [["expect", line] for line in ("plain accessibility5", "most xLarge", "least accessibility5",
                                                                 "between accessibility1", "scaled 281.66666666666663 369.3333333333333 17.0")])

    def test_text_grows_and_fixed_text_does_not(self):
        usual, large, fixed = (self.frames(r"""
struct Root: View {
    var body: some View {
        VStack(spacing: 0) {
            Text("Body")
            Text("Bold").font(.body.weight(.bold))
            Text("Title").font(.title)
            Text("Fixed").font(.system(size: 17))
            Text("Own").font(.custom("Missing", size: 17))
            Text("Own title").font(.custom("Missing", size: 17, relativeTo: .largeTitle))
            Text("Own fixed").font(.custom("Missing", fixedSize: 17))
            Text("Kept").dynamicTypeSize(.large)
        }%s
    }
}
""" % after, [["expect", "Body"]])[0] for after in ("", ".dynamicTypeSize(.accessibility5)", ".environment(\\.dynamicTypeSize, .large)"))
        self.assertEqual(usual, fixed)
        for name, size in (("Body", 53), ("Bold", 53), ("Title", 58), ("Fixed", 17), ("Own", 48), ("Own title", 29), ("Own fixed", 17), ("Kept", 17)):
            self.assertAlmostEqual(large[name][3], text.up(size * text.RATIO), places=1, msg=name)
        self.assertAlmostEqual(usual["Title"][3], 33.67, places=1)

    def test_rows_fields_and_titles(self):
        steps = [["tap", "Next"]] * 4
        heights = [{name: rect[3] for name, rect in frame.items()} for frame in self.frames(r"""
struct Root: View {
    @State private var at = 0
    @State private var on = true
    @State private var name = ""
    private let sizes: [DynamicTypeSize] = [.large, .xSmall, .xxxLarge, .accessibility1, .accessibility5]
    var body: some View {
        VStack(spacing: 0) {
            Button("Next") { at += 1 }.dynamicTypeSize(.large)
            NavigationStack {
                List {
                    Text("Row")
                    Toggle("Toggle", isOn: $on)
                    TextField("Field", text: $name)
                    Button("Bordered") {}.buttonStyle(.bordered)
                    Section("Header") { Text("Last") }
                }.navigationTitle("Title")
            }.dynamicTypeSize(sizes[at])
        }
    }
}
""", steps)]
        # The recorder counts a field and a button apart from their rows. Here, a field stands for its row.
        for frame, *expected in zip(heights, (40.67, 37, 48, 52.67, 71.67), (52, 49, 59, 63.67, 93.33), (52, 52, 59, 64, 94),
                                    (34.33, 31, 41.67, 47.67, None), (40.33, 37, 47.67, 53.67, None)):
            for name, height in zip(("Title", "Row", "Field", "Bordered", "Header"), expected):
                if height:
                    self.assertAlmostEqual(frame[name], height, delta=0.4, msg=(name, frame))

    def test_a_sheet_has_the_size_of_the_view_that_opens_it(self):
        opened = self.frames(r"""
struct Inside: View {
    @Environment(\.dynamicTypeSize) private var size
    var body: some View { Text(verbatim: "\(size)") }
}
struct Root: View {
    @State private var open = false
    var body: some View {
        Button("Open") { open = true }.sheet(isPresented: $open) { Inside() }.dynamicTypeSize(.accessibility5)
    }
}
""", [["tap", "Open"], ["expect", "accessibility5"]])[-1]
        self.assertAlmostEqual(opened["accessibility5"][3], 63.33, places=1)


if __name__ == "__main__":
    unittest.main()
