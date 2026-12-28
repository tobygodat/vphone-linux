"""`AnyView`, the modifiers of previews, and colors that UIKit names too."""

import json
import os
import subprocess
import tempfile
import unittest
import xml.etree.ElementTree as xml
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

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


if __name__ == "__main__":
    unittest.main()
