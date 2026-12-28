"""Small gaps that apps need: `AnyView`, modifiers of previews, formatted texts, lines of sections and more."""

import json
import os
import re
import subprocess
import sys
import tempfile
import unittest
import xml.etree.ElementTree as xml
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "swift-host"))

from render import render


class AnyViews(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory(prefix="vphone-any-")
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
        for picture in (work / "out/swift-host/0001").glob("*.svg"):
            xml.parse(picture)
        return trace.get("failure"), {frame["step"]: frame["tree"] for frame in trace["frames"]}

    def test_state_starts_over_when_the_type_changes(self):
        self.exercise("""
            struct First: View { @State private var n = 0; var body: some View { Button("Count \\(n)") { n += 1 } } }
            struct Second: View { @State private var n = 5; var body: some View { Button("Count \\(n)") { n += 1 } } }
            struct Root: View {
                @State private var isSecond = false
                @State private var redraws = 0
                private let views = [AnyView(Text("One")), AnyView(erasing: Image(systemName: "star"))]
                private var shown: AnyView { isSecond ? AnyView(Second()) : AnyView(First()) }
                var body: some View {
                    VStack {
                        shown
                        ForEach(0..<2) { views[$0] }
                        Text("Redraws \\(redraws)")
                        Button("Redraw") { redraws += 1 }
                        Button("Switch") { isSecond.toggle() }
                    }
                }
            }
        """, [["expect", "One"], ["expect", "star"], ["tap", "Count 0"], ["tap", "Redraw"], ["expect", "Count 1"],
              ["tap", "Switch"], ["expect", "Count 5"], ["tap", "Switch"], ["expect", "Count 0"]])

    def test_modifiers_of_previews_compile(self):
        self.exercise("""
            struct Root: View { var body: some View { Text("App") } }
            struct Previews: PreviewProvider {
                static var previews: some View {
                    Root().previewDevice(PreviewDevice(rawValue: "iPhone 8")).previewDisplayName("Small").previewInterfaceOrientation(.landscapeLeft)
                    Root().previewDevice("iPhone 11").previewDevice(.init(stringLiteral: "iPhone X")).previewDevice(nil)
                }
            }
        """, [["expect", "App"]])

    def test_fields_take_every_keyboard(self):
        self.exercise("""
            struct Root: View {
                @State private var text = ""
                var body: some View {
                    VStack {
                        TextField("Amount", text: $text).keyboardType(.numbersAndPunctuation)
                        TextField("Site", text: $text).keyboardType(.URL)
                        TextField("Mail", text: $text).keyboardType(.emailAddress)
                        TextField("Code", text: $text).keyboardType(.alphabet)
                    }
                }
            }
        """, [["enter", "Mail", "a@b.c"], ["value", "Site", "a@b.c"]])

    def test_a_color_name_alone_is_the_one_of_uikit(self):
        self.exercise("""
            struct Root: View {
                var body: some View {
                    Text(Color(.clear) == Color(uiColor: .clear) && Color(.cyan) == Color(uiColor: .cyan) ? "Same" : "Other")
                        .background(Color(CGColor(gray: 1, alpha: 1)))
                }
            }
        """, [["expect", "Same"]])

    def test_texts_take_any_format_and_parts_of_strings(self):
        self.exercise("""
            struct Root: View {
                private let half: Float = 0.5
                private let english = Locale(identifier: "en_US")
                var body: some View {
                    VStack {
                        Text(1234567, format: .number.locale(english))
                        Text(0.256, format: .number.precision(.fractionLength(1)).locale(english))
                        Text(half, format: .percent.locale(english))
                        Text(3, format: .currency(code: "USD").locale(english))
                        Text(["a", "b", "c"], format: .list(type: .and).locale(english))
                        Text(Date(timeIntervalSince1970: 0), format: .iso8601)
                        ForEach("x,y".split(separator: ","), id: \\.self) { Text($0) }
                    }
                }
            }
        """, [["expect", text] for text in ("1,234,567", "0.3", "50%", "$3.00", "a, b, and c", "1970-01-01T00:00:00Z", "x", "y")])

    def test_sections_hide_their_lines_and_headers_set_their_insets(self):
        def lines(modifier, header=""):
            _, trees = self.exercise(f"""
                struct Root: View {{
                    var body: some View {{
                        List {{
                            Section {{ Text("One"){modifier}; Text("Two") }} header: {{ Text("Title"){header} }}
                        }}.listStyle(.plain)
                    }}
                }}
            """, [["expect", "One"]])
            picture = render(trees[0], phone=True)
            return picture.count('height="0.333'), float(re.search(r'<tspan x="([\d.]+)"[^>]*>Title<', picture)[1])

        everywhere, margin = lines("")
        self.assertEqual(everywhere, 3)
        self.assertEqual([lines(f".listSectionSeparator(.hidden{edges})")[0] for edges in ("", ", edges: .top")], [1, 2])
        self.assertEqual((margin, lines("", ".listRowInsets(EdgeInsets())")[1]), (16, 0))

    def test_a_session_can_wait_for_a_network(self):
        self.exercise("""
            struct Root: View {
                private var kept: Int {
                    let configuration = URLSessionConfiguration.default
                    configuration.waitsForConnectivity = true
                    configuration.urlCache = URLCache(memoryCapacity: 1024, diskCapacity: 0)
                    return configuration.urlCache?.memoryCapacity ?? 0
                }
                var body: some View { Text("Room \\(kept)") }
            }
        """, [["expect", "Room 1,024"]])


if __name__ == "__main__":
    unittest.main()
