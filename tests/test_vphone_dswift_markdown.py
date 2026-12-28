"""Markdown in string literals, compared with Apple's MarkdownText recording and the rules of CommonMark."""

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
try:
    import layout
    from render import leaves
    from support import needed
finally:
    sys.path.pop(0)

WRITTEN = ["55&deg;", "a &amp; b", "**bold** and *slanted*", "`code`", "~~gone~~", "[link](https://example.com)",
           "1. one\n2. two", "2 * 3 * 4", "snake_case_name"]
READ = ["55°", "a & b", "bold and slanted", "code", "gone", "link", "1. one\n2. two", "2 * 3 * 4", "snake_case_name"]
RULES = {
    "***both***": [("both", "bold slanted")],
    "**a *b* c**": [("a ", "bold"), ("b", "bold slanted"), (" c", "bold")],
    "*a **b***": [("a ", "slanted"), ("b", "bold slanted")],
    "a**b**c": [("a", ""), ("b", "bold"), ("c", "")],
    "a_b_c and _d_": [("a_b_c and ", ""), ("d", "slanted")],
    "**open": [("**open", "")],
    "** no **": [("** no **", "")],
    "**a*": [("*", ""), ("a", "slanted")],
    "*a_b*c_": [("a_b", "slanted"), ("c_", "")],
    "~a~ ~~~b~~~": [("a", "gone"), (" ~~~b~~~", "")],
    "\\*a\\* \\a": [("*a* \\a", "")],
    "`a*b*` ``c`d`` `e": [("a*b*", "code"), (" ", ""), ("c`d", "code"), (" `e", "")],
    "[a **b**](x \"t\") c": [("a ", "link"), ("b", "bold link"), (" c", "")],
    "[a](b c) [d] (e)": [("[a](b c) [d] (e)", "")],
    "[a*](x)*": [("a*", "link"), ("*", "")],
    "<https://a.b> <b>": [("https://a.b", "link"), (" <b>", "")],
    "&copy; &#169; &#xA9; &mdash; &nope; &deg &#0;": [("© © © — &nope; &deg \ufffd", "")],
    "\\&deg; `&deg;`": [("&deg; ", ""), ("&deg;", "code")],
    "# a\n- **b**\n> c": [("# a\n- ", ""), ("b", "bold"), ("\n> c", "")],
}
CONTROLS = """
    Button("*a*") {}
    Button("*b*", role: .cancel) {}
    Button("*c*", systemImage: "star") {}
    Label("*d*", systemImage: "star")
    Toggle("*e*", isOn: $on)
    TextField("*f*", text: $note)
    TextField("*g*", value: $price, format: .currency(code: "USD"))
    NavigationLink("*h*") { Text("x") }
    NavigationLink("*i*", destination: Text("x"))
    Section("*j*") { ProgressView("*k*"); ProgressView("*l*", value: 0.5) }
    Picker("*m*", selection: $choice) { ForEach(["one"], id: \\.self) { Text($0) } }
"""


def look(node):
    env = {"bold": node.get("bold"), "slanted": node.get("slanted"), "code": node.get("design") == "monospaced",
           "gone": node.get("strikethrough"), "link": node.get("foreground") == "accentColor"}
    return " ".join(name for name, on in env.items() if on)


def literal(text):
    return '"' + text.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n") + '"'


@unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
class SwiftMarkdown(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.base = Path(temp.name)
        cls.env = dict(os.environ, XDG_CACHE_HOME=str(cls.base / "cache"))

    def frames(self, source, view, steps, strings=None):
        work = Path(tempfile.mkdtemp(dir=self.base))
        (work / "Root.swift").write_text(source)
        (work / "check.json").write_text(json.dumps({"check": steps}))
        more = []
        if strings:
            (work / "Localizable.xcstrings").write_text(json.dumps({"sourceLanguage": "en", "version": "1.0", "strings": {
                key: {"localizations": {"fr": {"stringUnit": {"state": "translated", "value": value}}}} for key, value in strings.items()}}))
            more = ["--resources", "Localizable.xcstrings", "--language", "fr"]
        result = subprocess.run(
            [ROOT / "vphone", "swift", "Root.swift", "--view", view, "--checks", "check.json", "--output", "out", *more],
            cwd=work, env=self.env, capture_output=True, text=True, timeout=180,
        )
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        trace, = (work / "out/swift-host").glob("*/trace.json")
        return [frame["tree"] for frame in json.loads(trace.read_text())["frames"]]

    def view(self, body, steps, strings=None):
        source = f"""
            import SwiftUI
            struct Root: View {{
                @State private var on = false
                @State private var note = ""
                @State private var price = 1.0
                @State private var choice = "one"
                private let name = "a*b* &deg;"
                var body: some View {{ {body} }}
            }}
        """
        return self.frames(source, "Root", steps, strings)

    def test_the_recording_of_apple(self):
        source = (ROOT / "tests/fixtures/drawing/MarkdownText.swift").read_text()
        pages = self.frames(source, "MarkdownText", [["expect", "55°"], *[["tap", "Next"]] * 3])
        titles = [[node["title"] for node, _ in leaves(tree) if not node.get("isSymbol")] for tree in pages]
        others = ["a*b* °", "Save °", "Save", "Save", "Save"]
        self.assertEqual(titles, [["Next", *page] for page in (READ, WRITTEN, WRITTEN, others)])
        texts = [node for node, _ in leaves(pages[0])][3:7]
        self.assertEqual([[look(run) for run in node.get("parts", [[node]])[0]] for node in texts],
                         [["bold", "", "slanted"], ["code"], ["gone"], ["link"]])

    def test_styles_follow_the_rules_of_commonmark(self):
        texts = "\n".join(f"Text({literal(text)})" for text in RULES)
        tree = self.view(f"ScrollView {{ VStack {{ {texts} }} }}", [["expect", "both"]])[0]
        for (text, expected), (node, _) in zip(RULES.items(), leaves(tree), strict=True):
            with self.subTest(text):
                self.assertEqual([(run["title"], look(run)) for run in node.get("parts", [[node]])[0]], expected)

    def test_titles_of_controls(self):
        trees = self.view(f"NavigationStack {{ List {{ {CONTROLS} }}.navigationTitle(\"*n*\") }}", [["expect", "a"], ["scroll", "m"]])
        shown = json.dumps(trees)
        self.assertNotIn("*", shown)
        for letter in "abcdefghijklmn":
            self.assertRegex(shown, f'"(title|navigationTitle)": "{letter}"')

    def test_alerts(self):
        body = 'Button("Open") { on = true }.alert("Leave **now**?", isPresented: $on) { Button("*Go*", role: .destructive) {} }'
        self.view(body, [["tap", "Open"], ["expect", "Leave now?"], ["tap", "Go"], ["absent", "Leave now?"]])

    def test_values_and_translations(self):
        strings = {"Save": "**Garder**", "Hi *%@*": "*Salut* %@ &amp; co", "Plain": "Uni"}
        body = """
            VStack {
                Button("Save") {}
                Label("Plain", systemImage: "star")
                Text("Hi *\\(name)*")
                Text(String(localized: "Save"))
                Text(name)
            }
        """
        tree = self.view(body, [["expect", "Garder"]], strings)[0]
        self.assertEqual([node["title"] for node, _ in leaves(tree) if not node.get("isSymbol")],
                         ["Garder", "Uni", "Salut a*b* &deg; & co", "**Garder**", "a*b* &deg;"])

    def test_attributed_strings(self):
        source = r"""
import SwiftUI
struct Root: View {
    private var styled: AttributedString {
        var text = AttributedString("Call 555 now")
        text.font = .title3
        if let range = text.range(of: "555") {
            text[range].foregroundColor = .red
            text[range].font = .system(size: 30).bold()
            text[range].underlineStyle = .single
            text[range].kern = 2
        }
        var end = AttributedString(" or not")
        end.strikethroughStyle = Text.LineStyle(pattern: .dash, color: .blue)
        text += end
        return text
    }
    private func read(_ source: String, _ syntax: AttributedString.MarkdownParsingOptions.InterpretedSyntax) -> AttributedString {
        (try? AttributedString(markdown: source, options: .init(interpretedSyntax: syntax))) ?? AttributedString(source)
    }
    var body: some View {
        VStack(spacing: 12) {
            Text(styled)
            Text(try! AttributedString(markdown: "Earn **\("5%")** or _less_, `code`, ~~gone~~, [site](https://example.com \"T\")")).font(.callout)
            Text(read("# Head\nOne\ntwo\n\n- item\n- next", .full))
            Text(read("One\n  *two*", .inlineOnly))
            Text(read("One\n  *two*", .inlineOnlyPreservingWhitespace))
            Text(AttributedString())
            Text(read("[a](https://example.com/x)", .full).runs.first?.link?.absoluteString ?? "none")
        }
    }
}
"""
        tree = self.frames(source, "Root", [
            ["expect", "Call 555 now or not"], ["expect", "Earn 5% or less, code, gone, site"], ["expect", "HeadOne twoitemnext"],
            ["absent", "One two"], ["expect", "One\n  two"], ["expect", "https://example.com/x"]])[0]
        # Where Apple has them in the AttributedRuns recording. The empty text between the last two shows only by its height.
        tops = [item["rect"][1] for item in layout.positions(tree) if item["title"]]
        for top, expected in zip(tops, [317.67, 365.67, 397, 429.33, 483.67, 564], strict=True):
            self.assertAlmostEqual(top - tops[0], expected - 317.67, delta=1)
        # Both ways to read only inline marks keep the line break.
        self.assertEqual([node.get("title") for node, _ in leaves(tree)].count("One\n  two"), 2)
        first, second = [node["parts"][0] for node, _ in list(leaves(tree))[:2]]
        self.assertEqual(first[0], {"kind": "text", "title": "Call ", "font": "title3"})
        self.assertEqual({key: first[1].get(key) for key in ("title", "fontSize", "fontWeight", "foreground", "underline", "kerning")},
                         {"title": "555", "fontSize": 30, "fontWeight": 700, "foreground": "red", "underline": ["solid", None], "kerning": 2.0})
        self.assertEqual(first[3], {"kind": "text", "title": " or not", "strikethrough": ["dash", "blue"]})
        self.assertEqual([(run["title"], look(run)) for run in second if look(run)],
                         [("5%", "bold"), ("less", "slanted"), ("code", "code"), ("gone", "gone"), ("site", "link")])

    def test_only_literals_with_markdown_need_the_module(self):
        for text in ('Text("2 * 3 * 4")', 'Text("snake_case_name")', "// **x**", 'let a = b * c * d', 'Text("R & D; more")', '"https://a.b/c_d_e"'):
            with self.subTest(text):
                self.assertEqual(needed(text), [])
        for text in WRITTEN[:6]:
            with self.subTest(text):
                self.assertEqual(needed(f"Text({literal(text)})"), ["VPhoneStrings"])
        self.assertEqual(needed("let a: AttributedString"), ["VPhoneStrings"])
        self.assertEqual(needed("let a: NSAttributedString"), [])
        self.assertEqual(needed('Text("""\n    **x**\n    """)'), ["VPhoneStrings"])


if __name__ == "__main__":
    unittest.main()
