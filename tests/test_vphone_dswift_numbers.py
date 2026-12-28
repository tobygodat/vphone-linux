"""Numbers in string literals. The forms are those of Apple's NumberText recording."""

import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "swift-host"))
from support import needed  # noqa: E402

SOURCE = """
import SwiftUI
struct Root: View {
    @State private var on = false
    @State private var note = ""
    private let slider = 0.25, date = 1_790_000_000.0, count = 1_234_567, below = -98_765
    private let maybe: Int? = 1_500
    var body: some View {
        NavigationStack {
            VStack {
                EXTRA
                Text("\\(slider)")
                Text("\\(date)")
                Text("\\(count) \\(below) \\(999)")
                Text("\\(slider, specifier: "%.1f") \\(count, specifier: "%05d") \\(42, specifier: "%05d") \\(count, format: .number) \\(-Double.infinity)")
                Text("\\(maybe)")
                Text(verbatim: "\\(count) \\(slider)")
                Text("\\(count) \\(slider)" as String)
                Button("button \\(count)") {}
                Toggle("toggle \\(slider)", isOn: $on)
                TextField("field \\(count)", text: $note)
                TextField("tall \\(count)", text: $note, axis: .vertical)
                SecureField("secure \\(count)", text: $note)
                Button("delete \\(count)", role: .destructive) {}
                Menu("menu \\(count)") {}
                Link("link \\(count)", destination: URL(string: "https://example.com")!)
            }
            .navigationTitle("title \\(count)")
        }
    }
}
"""
SHOWN = ["title 1,234,567", "0.250000", "1,790,000,000.000000", "1,234,567 -98,765 999", "0.2 1,234,567 00,042 1,234,567 -∞", "Optional(1500)", "1234567 0.25",
         "1234567 0.25", "button 1,234,567", "toggle 0.250000", "field 1,234,567",
         "tall 1,234,567", "secure 1,234,567", "delete 1,234,567", "menu 1,234,567", "link 1,234,567"]


def titles(nodes):
    for node in nodes:
        if "title" in node:
            yield node["title"]
        yield from titles(node.get("children", []))


@unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
class SwiftNumbers(unittest.TestCase):
    def shown(self, extra=""):
        with tempfile.TemporaryDirectory() as temp:
            work = Path(temp)
            (work / "Root.swift").write_text(SOURCE.replace("EXTRA", extra))
            (work / "check.json").write_text(json.dumps({"check": [["expect", "0.250000"]]}))
            result = subprocess.run(
                [ROOT / "vphone", "swift", "Root.swift", "--view", "Root", "--checks", "check.json", "--output", "out"],
                cwd=work, env=dict(os.environ, XDG_CACHE_HOME=str(work / "cache")), capture_output=True, text=True, timeout=180,
            )
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            trace, = (work / "out/swift-host").glob("*/trace.json")
            tree = json.loads(trace.read_text())["frames"][-1]["tree"]
            return list(titles(tree))

    def test_texts_and_titles(self):
        self.assertEqual(self.shown(), SHOWN)

    def libraries(self, content, labels):
        with tempfile.TemporaryDirectory() as temp:
            work = Path(temp)
            (work / "Root.swift").write_text("import SwiftUI\nstruct Root: View {\n" + content + "\n}\n")
            (work / "check.json").write_text(json.dumps({"check": [["expect", label] for label in labels]}))
            result = subprocess.run(
                [ROOT / "vphone", "swift", "Root.swift", "--view", "Root", "--checks", "check.json", "--output", "out"],
                cwd=work, env=dict(os.environ, XDG_CACHE_HOME=str(work / "cache")), capture_output=True, text=True, timeout=180,
            )
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            app, = (work / "cache/vphone-swift-host").glob("*/app")
            return subprocess.check_output(["readelf", "-d", app], text=True)

    def test_interpolating_a_name_does_not_link_icu(self):
        source = r'''
            let guest = "Mara"
            var body: some View { Text("Hello \(guest)") }
        '''
        needed = self.libraries(source, ["Hello Mara"])
        self.assertNotIn("libFoundation.so", needed)
        self.assertNotIn("libFoundationInternationalization.so", needed)

    def test_default_numeric_literals_do_not_link_icu(self):
        source = r'''
            var body: some View { Text("Count \(1234), rate \(0.5)") }
        '''
        needed = self.libraries(source, ["Count 1,234, rate 0.500000"])
        self.assertNotIn("libFoundation.so", needed)
        self.assertNotIn("libFoundationInternationalization.so", needed)

    def test_numeric_literals_do_not_link_full_foundation(self):
        source = r'''
            var body: some View {
                Text("count \(1234)")
                Text("percent \(0.5, format: .percent)")
                Text("price \(1234.5, format: .currency(code: "EUR"))")
                Text("fixed \(1234.5, specifier: "%.2f")")
                TextField("name \(1234)", text: .constant(""))
            }
        '''
        labels = ["count 1,234", "percent 50%", "price €1,234.50", "fixed 1,234.50", "name 1,234"]
        self.assertNotIn("libFoundation.so", self.libraries(source, labels))

    def test_a_size_prints_as_on_ios_also_without_its_name(self):
        """As in Apple's recording SceneStart. The linker finds the size of a proxy, which no source names."""
        source = r'''
            @State private var said = ""
            var body: some View {
                GeometryReader { proxy in Text("room \(proxy.size)").onAppear { said = "\([proxy.size])" } }.frame(width: 40, height: 20)
                Text(said)
            }
        '''
        self.assertIn("libFoundation.so", self.libraries(source, ["room (40.0, 20.0)", "[(40.0, 20.0)]"]))
        self.libraries('var body: some View { Text("\\(CGPoint(x: 1, y: 2)) \\(CGRect(x: 1, y: 2, width: 3, height: 4))") }', ["(1.0, 2.0) (1.0, 2.0, 3.0, 4.0)"])

    def test_the_module_for_translations_writes_the_same(self):
        self.assertEqual(self.shown('Text("**bold**")'), [SHOWN[0], "bold", *SHOWN[1:]])

    def test_number_literals_follow_the_view_locale(self):
        extra = r'''
            VStack {
                Text("price \(1234.50, format: .currency(code: "EUR"))")
                Text("fixed \(1234.5, specifier: "%.2f")")
                Text("count \(count) rate \(0.5, format: .percent)")
                Text("exp \(1234567.891, specifier: "%g") \(1234567.891, specifier: "%e")")
                Text("wide \(0.5, specifier: "%8.2f") \(1234567.891, specifier: "%012.1f") \(0.5, specifier: "%+.1f")")
                Text(count, format: .number)
                Text(1234.5, format: .number.precision(.fractionLength(2)))
                Text(1234.5, format: .currency(code: "EUR"))
                Text(40, format: .percent)
                Text("left \(count)").bold() + Text(" right \(slider)")
                Button("buy \(count)") {}
                Text(verbatim: "literal \(count) \(slider)")
                Text("string \(count) \(slider)" as String)
            }.environment(\.locale, Locale(identifier: "de_DE"))
        '''
        german = ["price 1.234,50\u00a0€", "fixed 1.234,50", "count 1.234.567 rate 50\u00a0%", "exp 1,23457E+06 1,234568E+06",
                  "wide     0,50  1.234.567,9 +0,5", "1.234.567", "1.234,50",
                  "1.234,50\u00a0€", "40\u00a0%", "left 1.234.567 right 0,250000", "buy 1.234.567", "literal 1234567 0.25", "string 1234567 0.25"]
        self.assertEqual(self.shown(extra), [SHOWN[0], *german, *SHOWN[1:]])
        self.assertEqual(self.shown('Text("**bold**")' + extra), [SHOWN[0], "bold", *german, *SHOWN[1:]])

    def test_specifiers_take_one_numeric_value_of_the_right_type(self):
        extra = r'''
            Text("\(42, specifier: "%x") \(42, specifier: "%+d")")
            Text("\(slider, specifier: "%'.2f") \(count, specifier: "%'d")")
            Text("\(count, specifier: "%s") \(count, specifier: "%d %d")")
            Text("\(slider, specifier: "%d") \(slider, specifier: "%.129f")")
            Text("\(count, specifier: "%513d") \(count, specifier: "%n")")
        '''
        expected = ["2a +42", "'.2f 'd", "1,234,567 1,234,567", "0.250000 0.250000", "1,234,567 1,234,567"]
        self.assertEqual(self.shown(extra), [SHOWN[0], *expected, *SHOWN[1:]])
        self.assertEqual(self.shown('Text("**bold**")' + extra), [SHOWN[0], "bold", *expected, *SHOWN[1:]])
        self.assertEqual(self.shown(r'Text("\(slider, specifier: "%.999999999f")")'), [SHOWN[0], "0.250000", *SHOWN[1:]])

    def test_only_values_in_literals_need_the_module(self):
        self.assertEqual(needed('Text("plain")'), [])
        self.assertEqual(needed('Text("\\(count)")'), ["VPhoneNumbers"])
        self.assertEqual(needed('Text("**\\(count)**")'), ["VPhoneStrings"])


if __name__ == "__main__":
    unittest.main()
