"""Check colors, fonts, model bindings and Foundation names that apps reach through `import SwiftUI`."""

import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
import xml.etree.ElementTree as ET
from argparse import Namespace
from contextlib import redirect_stderr
from importlib.machinery import SourceFileLoader
from importlib.util import module_from_spec, spec_from_loader
from io import StringIO
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
with patch.object(sys, "path", [str(ROOT / "swift-host"), *sys.path]):
    import layout  # noqa: F401
    from render import COLORS, PHONE_COLORS, PHONE_TYPE, SIZES, is_dark, render


@unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
class SwiftValues(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.base = Path(temp.name)
        cls.env = dict(os.environ, XDG_CACHE_HOME=str(cls.base / "cache"))

    def exercise(self, source, steps, error=None):
        work = Path(tempfile.mkdtemp(dir=self.base))
        (work / "Root.swift").write_text("import SwiftUI\n" + source)
        (work / "check.json").write_text(json.dumps({"check": steps}))
        result = subprocess.run(
            [ROOT / "vphone", "swift", "Root.swift", "--view", "Root", "--checks", "check.json", "--output", "out"],
            cwd=work, env=self.env, capture_output=True, text=True, timeout=120,
        )
        self.assertEqual(result.returncode, int(error is not None), result.stdout + result.stderr)
        host = work / "out/swift-host"
        if error:
            self.assertIn(error, json.loads((host / "report.json").read_text())["results"][0]["error"])
        return json.loads((host / "0001/trace.json").read_text())["frames"]

    def labels(self, body, count):
        tree = self.exercise("struct Root: View { var body: some View { VStack {\n" + body + "\n} } }", [["expect", "0"]])[0]["tree"]
        labels = tree[0]["children"]
        self.assertEqual(len(labels), count)
        return labels, [ET.fromstring(render(tree, phone=phone)).findall(".//{*}text") for phone in (False, True)]

    def test_custom_and_faded_colors_reach_both_drawings(self):
        cases = [
            ("Color(red: 0.2, green: 0.4, blue: 0.6)", "#336699"),
            ("Color(red: 52 / 255, green: 1.4, blue: -1, opacity: 0.5)", "#34ff0080"),
            ("Color(.displayP3, red: 0.5, green: 0.5, blue: 0.5)", "#808080"),
            ("Color(.sRGBLinear, white: 0.5)", "#bcbcbc"),
            ("Color(white: 0.3, opacity: 0.4)", "#4d4d4d66"),
            ("Color(hue: 0.6, saturation: 0.5, brightness: 0.8)", "#668fcc"),
            ("Color(hue: 1, saturation: 1, brightness: 1)", "#ff0000"),
            ("Color.red.opacity(0.5)", "red@80"),
            ("Color.red.opacity(0.5).opacity(0.5)", "red@40"),
            ("Color(white: 1).opacity(0.5)", "#ffffff80"),
            ("Color.red.opacity(0.5).opacity(2)", "red@80"),
            ("Color.red.opacity(1)", "red"),
            ("Color(.secondarySystemBackground)", "#f2f2f7|#1c1c1e"),
            ("Color(uiColor: .systemRed).opacity(0.5)", "red@80"),
            *((f"Color.{name}", name) for name in ("gray", "clear", "pink", "teal", "cyan", "brown", "accentColor")),
        ]
        body = "\n".join(f'Text("{i}").foregroundColor({code})' for i, (code, _) in enumerate(cases))
        labels, drawings = self.labels(f"Group {{ {body} }}", len(cases))
        self.assertEqual([label["foreground"] for label in labels], [value for _, value in cases])
        for texts, palette in zip(drawings, (COLORS, PHONE_COLORS), strict=True):
            self.assertEqual([text.get("fill") for text in texts], [palette[value] for _, value in cases])
        self.assertEqual((PHONE_COLORS["red@80"], PHONE_COLORS["white@80"]), ("#ff383c80", "#ffffff80"))
        for bad in ("mauve", "red@", "red@8", "@80", "mauve@80", "red@80@80", '"><script>'):
            self.assertNotIn(bad, COLORS)
        self.assertEqual([is_dark(c) for c in ("black", "black@ff", "black@20", "clear", "#00000010", "#000000")],
                         [True, True, False, False, False, True])

    def test_mixed_and_resolved_colors(self):
        """The mixes and the resolved values are those of the recordings MotionValues and ColorValues."""
        frames = self.exercise("""
            struct Root: View {
                @Environment(\\.colorScheme) private var scheme
                private let red = Color(red: 1, green: 0, blue: 0), blue = Color(red: 0, green: 0, blue: 1)
                private func text(_ color: Color, _ scheme: ColorScheme = .light) -> String {
                    var values = EnvironmentValues()
                    values.colorScheme = scheme
                    let c = color.resolve(in: values)
                    return [c.red, c.green, c.blue, c.opacity].map { "\\(Int(($0 * 255).rounded()))" }.joined(separator: " ")
                }
                var body: some View {
                    VStack {
                        Text(text(red.mix(with: blue, by: 0.5)))
                        Text(text(red.mix(with: blue, by: 0.5, in: .device)))
                        Text(text(.secondary, .dark))
                        Text(text(.green.opacity(0.5)))
                        Text(text(Color(Color.red)))
                        Text("mixed").foregroundStyle(Color.primary.mix(with: .red, by: 0))
                        Text("resolved").foregroundStyle(Color.Resolved(red: 0.2, green: 0.4, blue: 0.6))
                    }
                }
            }
        """, [["expect", "140 83 162 255"], ["expect", "128 0 128 255"], ["expect", "235 235 245 153"], ["expect", "52 199 89 128"],
              ["expect", "255 56 60 255"]])
        shown = {node["title"]: node.get("foreground") for node in frames[-1]["tree"][0]["children"]}
        self.assertEqual((shown["mixed"], shown["resolved"]), ("#000000|#ffffff", "#336699"))

    def test_a_style_of_the_apps_own_follows_the_environment(self):
        frames = self.exercise("""
            private struct ThemedKey: EnvironmentKey { static let defaultValue = false }
            extension EnvironmentValues { var isThemed: Bool { get { self[ThemedKey.self] } set { self[ThemedKey.self] = newValue } } }
            struct Tone: ShapeStyle {
                func resolve(in environment: EnvironmentValues) -> Color { environment.colorScheme == .dark ? .white : .red }
            }
            struct Themed: ShapeStyle {
                func resolve(in environment: EnvironmentValues) -> AnyShapeStyle {
                    environment.isThemed ? AnyShapeStyle(.green) : AnyShapeStyle(.tertiary)
                }
            }
            extension ShapeStyle where Self == Tone { static var tone: Tone { Tone() } }
            struct Inside: View { var body: some View { Text("themed").foregroundStyle(Themed()) } }
            struct Root: View {
                @State private var isThemed = false
                var body: some View {
                    VStack {
                        Text("tone").foregroundStyle(.tone)
                        Inside()
                        Button("Turn") { isThemed.toggle() }
                    }.environment(\\.isThemed, isThemed)
                }
            }
        """, [["tap", "Turn"], ["expect", "tone"]])
        before, after = ({node["title"]: node for node in frame["tree"][0]["children"]} for frame in (frames[0], frames[-1]))
        self.assertEqual(before["tone"]["foreground"], "red|white")
        self.assertEqual(before["themed"].get("foreground"), None)
        self.assertEqual(before["themed"]["paint"]["level"], 3)
        self.assertEqual(after["themed"]["foreground"], "green")

    def test_font_sizes_weights_and_designs(self):
        cases = [
            (".title3", 20, 400), (".callout", 16, 400), (".footnote", 13, 400), (".caption2", 11, 400),
            (".system(size: 21)", 21, 400), (".system(size: 18.5, weight: .light)", 18.5, 300),
            (".system(.title2, design: .rounded, weight: .heavy)", 22, 800), (".headline.weight(.regular)", 17, 400),
            (".body.bold()", 17, 700), (".system(size: 40, weight: .thin, design: .serif)", 40, 200),
            (".custom(\"Missing\", size: 23)", 23, 400), (".system(.body, design: .monospaced).italic()", 17, 400),
        ]
        body = "\n".join(f'Text("{i}").font({code})' for i, (code, _, _) in enumerate(cases))
        labels, (plain, phone) = self.labels(f"Group {{ {body} }}", len(cases))
        self.assertEqual([(float(t.get("font-size")), int(t.get("font-weight"))) for t in phone], [case[1:] for case in cases])
        self.assertEqual([float(t.get("font-size")) for t in plain[4:6]], [21, 18.5])
        self.assertEqual([label.get("fontDesign") for label in labels][-6:], ["rounded", None, None, "serif", None, "monospaced"])
        for texts in (plain, phone):
            self.assertIn("Serif", texts[9].get("font-family"))
            self.assertIn("Mono", texts[11].get("font-family"))
            self.assertEqual(texts[11].get("font-style"), "italic")
        self.assertEqual(SIZES.keys(), PHONE_TYPE.keys())

    def test_inner_font_and_color_win_and_containers_pass_theirs_down(self):
        _, drawings = self.labels("""
            Text("0").font(.caption2).foregroundColor(.gray).font(.largeTitle).foregroundStyle(.red)
            VStack { Text("1"); Text("2").font(.body).foregroundColor(.gray) }.font(.system(size: 30, design: .serif)).foregroundStyle(.red)
            Text("3").foregroundColor(nil).foregroundColor(.gray)
        """, 3)
        phone = drawings[1]
        self.assertEqual([float(t.get("font-size")) for t in phone], [11, 30, 17, 17])
        self.assertEqual([t.get("fill") for t in phone], [PHONE_COLORS[c] for c in ("gray", "red", "gray", "gray")])
        self.assertEqual(["Serif" in t.get("font-family", "") for t in phone], [False, True, False, False])

    def test_child_reads_and_binds_its_parents_model(self):
        frames = self.exercise("""
final class Player: ObservableObject {
    @Published var name = "Ada"
    @Published var ready = false
    @Published var score = 0
}
struct Card: View {
    @ObservedObject var player: Player
    var body: some View {
        TextField("Name", text: $player.name)
        Toggle("Ready", isOn: $player.ready)
        Button("Score") { player.score += 1 }
        Text("\\(player.name) \\(player.score) \\(player.ready ? "ready" : "waiting")")
    }
}
struct Root: View {
    @StateObject private var first = Player()
    @StateObject private var second = Player()
    @State private var swapped = false
    var body: some View {
        Card(player: swapped ? second : first)
        Toggle("Swap", isOn: $swapped)
        Toggle("Parent", isOn: $first.ready)
    }
}
""", [
            ["expect", "Ada 0 waiting"], ["tap", "Score"], ["enter", "Name", "Lin"], ["tap", "Ready"],
            ["expect", "Lin 1 ready"], ["value", "Parent", "on"], ["tap", "Parent"], ["expect", "Lin 1 waiting"],
            ["tap", "Swap"], ["expect", "Ada 0 waiting"], ["tap", "Score"], ["expect", "Ada 1 waiting"],
            ["tap", "Swap"], ["expect", "Lin 1 waiting"],
        ])
        self.assertEqual(len(frames), 8)

    def test_foundation_names_need_no_import_and_cost_other_apps_nothing(self):
        def libraries(source, steps):
            cache = self.base / "cache/vphone-swift-host"
            previous = set(cache.glob("*/app"))
            self.exercise(source, steps)
            app, = set(cache.glob("*/app")) - previous
            listing = subprocess.check_output(["readelf", "-Wd", app], text=True)
            return set(re.findall(r"\[(lib\w+)\.so", listing))

        formatted = libraries("""
struct Root: View {
    let id = UUID(uuidString: "E621E1F8-C36C-495A-93FC-0C247A3E6E5F")!
    let width: CGFloat = 40
    var body: some View {
        let formatter = NumberFormatter()
        let _ = formatter.minimumFractionDigits = 2
        Text(formatter.string(from: 1.5) ?? "none").frame(width: width)
        Text(String(format: "%03d", 7))
        Text(id.uuidString.prefix(4).lowercased())
        Text(Calendar(identifier: .gregorian).isDate(Date(timeIntervalSince1970: 0), inSameDayAs: Date(timeIntervalSince1970: 60)) ? "same" : "other")
    }
}
""", [["expect", "1.50"], ["expect", "007"], ["expect", "e621"], ["expect", "same"]])
        plain = libraries('struct Root: View { var body: some View { Text("plain") } }', [["expect", "plain"]])
        self.assertIn("libFoundation", formatted)
        self.assertNotIn("libFoundation", plain)

    def test_shapes_do_not_load_foundation_for_their_paths(self):
        self.exercise("""
struct Root: View {
    var body: some View { Text("only shapes and no paths").clipShape(Capsule()).background(Circle().stroke(.red)) }
}
""", [["expect", "only shapes and no paths"]])
        app = next(app for app in self.base.glob("cache/vphone-swift-host/*/app") if b"only shapes and no paths" in app.read_bytes())
        self.assertNotIn("libFoundation.so", subprocess.check_output(["readelf", "-Wd", app], text=True))

    def test_an_equatable_view_keeps_its_first_value_until_another_one_differs(self):
        self.exercise("""
struct Card: View, Equatable {
    let number: Int
    let extra: String
    var action: () -> Void = {}
    @State private var taps = 0
    nonisolated static func == (a: Card, b: Card) -> Bool { a.number == b.number }
    var body: some View {
        Text("\\(extra) \\(number), taps \\(taps)")
        Button("Tap \\(extra)") { taps += 1; action() }
    }
}
struct Root: View {
    @State private var count = 0
    @State private var told = "nothing"
    var body: some View {
        VStack {
            Text("count \\(count) \\(told)")
            Card(number: count / 2, extra: "kept \\(count)", action: { [count] in told = "from \\(count)" }).equatable()
            Card(number: count / 2, extra: "also \\(count)").equatable()
            Button("Add") { count += 1 }
        }
    }
}
""", [["expect", "kept 0 0, taps 0"], ["tap", "Tap kept 0"], ["expect", "kept 0 0, taps 1"], ["expect", "also 0 0, taps 0"],
      ["tap", "Add"], ["expect", "count 1 from 0"], ["expect", "kept 0 0, taps 1"], ["expect", "also 0 0, taps 0"],
      ["tap", "Tap kept 0"], ["expect", "count 1 from 0"], ["tap", "Add"], ["expect", "kept 2 1, taps 2"], ["expect", "also 2 1, taps 0"],
      ["tap", "Tap kept 2"], ["expect", "count 2 from 2"]])

    def test_a_field_tells_where_its_insertion_point_is(self):
        self.exercise("""
struct Root: View {
    @State private var text = "a [who] b"
    @State private var selection: TextSelection?
    @Namespace private var space
    private var chosen: String {
        guard case .selection(let range)? = selection?.indices else { return "none" }
        return selection!.isInsertion ? "at \\(text.distance(from: text.startIndex, to: range.lowerBound))" : String(text[range])
    }
    var body: some View {
        VStack {
            TextField("Task", text: $text, selection: $selection, axis: .vertical)
            Text("chosen \\(chosen)")
            NavigationStack { Text("Zoomed").matchedTransitionSource(id: 1, in: space).navigationTransition(.zoom(sourceID: 1, in: space)) }
            Button("Select") { selection = TextSelection(range: text.firstIndex(of: "[")!..<text.firstIndex(of: "b")!) }
        }
    }
}
""", [["expect", "chosen none"], ["tap", "Select"], ["expect", "chosen [who] "], ["enter", "Task", "Hello"], ["expect", "chosen at 5"]])

    def test_names_that_apps_set_or_only_mention(self):
        trees = self.exercise("""
struct Reader: View {
    @Environment(\\.multilineTextAlignment) var alignment
    @Environment(\\.isScrollEnabled) var scrolls
    @Environment(\\.accessibilityReduceMotion) var still
    var body: some View { Text("\\(alignment) \\(scrolls) \\(still)") }
}
struct Root: View {
    @State private var on = false
    @State private var animated = true
    var body: some View {
        VStack {
            Reader()
            Reader().environment(\\.multilineTextAlignment, .center).environment(\\.isScrollEnabled, false)
                .environment(\\._accessibilityReduceMotion, true)
            Text("fill").background(.fill.tertiary, in: Capsule())
            Text("shadow").background(.shadow(.drop(color: .red, radius: 4, y: 2)))
            Button("go") { withTransaction(\\.disablesAnimations, true) { on = true } }
            if on { Text("gone") }
        }
        .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in animated = activity.webpageURL == nil }
        .userActivity("reading") { $0.title = "b"; $0.addUserInfoEntries(from: ["page": 1]) }
    }
}
""", [["expect", "leading true false"], ["expect", "center false true"], ["tap", "go"], ["expect", "gone"]])
        text = json.dumps(trees)
        self.assertIn("#7676801f", text)
        # The fill is the foreground's, as in Apple's recording LevelPixels.
        self.assertIn('{"kind": "level", "level": 1, "shadow": ["red", 4.0, 0.0, 2.0]}', text)

    def test_only_apps_that_may_ask_icu_link_it(self):
        root = 'struct Root: View {{ @State private var done = false; var body: some View {{ {}; Button("Go") {{ Task {{ done = true }} }}; Text(done ? "Done" : "Idle") }} }}'
        steps = [["tap", "Go"], ["eventually", "Done", "2000"]]
        needs = []
        for text, shown in (
            ('Text("plain")', "plain"),
            ('Text(1.5, format: .currency(code: "USD").locale(Locale(identifier: "en_US")))', "$1.50"),
            ('Text(Locale(identifier: "fr_FR").identifier)', "fr_FR"),
            ('Text("\\(Calendar(identifier: .hebrew).identifier)")', "hebrew"),
            ('Text("TITLE".lowercased(with: .current))', "title"),
        ):
            before = set(self.base.glob("cache/vphone-swift-host/*/app"))
            self.exercise(root.format(text), [["expect", shown], *steps])
            app, = set(self.base.glob("cache/vphone-swift-host/*/app")) - before
            listing = subprocess.check_output(["readelf", "-Wd", app], text=True)
            needs.append(set(re.findall(r"\[(lib\w+)\.so", listing)))
        self.assertTrue(needs[0].isdisjoint({"libFoundation", "libFoundationInternationalization"}), needs[0])
        for names in needs[1:]:
            self.assertIn("libFoundationInternationalization", names)

    def runner(self):
        self.enterContext(patch.object(sys, "path", [str(ROOT / "swift-host"), *sys.path]))
        loader = SourceFileLoader("host_run", str(ROOT / "swift-host/run"))
        run = module_from_spec(spec_from_loader("host_run", loader))
        loader.exec_module(run)
        return run

    def test_a_packed_app_has_icu_only_if_it_asks(self):
        run = self.runner()
        shown = 'Locale(identifier: "de_DE").localizedString(forLanguageCode: "en") ?? "plain locale"'
        words = run.needs_icu
        for text, expected, finds in (('"plain"', "plain", words), (shown, "Englisch", words), (shown, "Englisch", lambda text: False)):
            with self.subTest(text=text, by_words=finds is words):
                work = Path(tempfile.mkdtemp(dir=self.base))
                (work / "Root.swift").write_text(
                    "import SwiftUI\nstruct Root: View { var body: some View { Text(" + text + ") } }\n// " + str(finds is words))
                options = Namespace(sources=[work / "Root.swift"], view="Root", swift_version="6", default_isolation="nonisolated")
                with patch.dict(os.environ, self.env), patch.object(run, "needs_icu", finds), redirect_stderr(StringIO()):
                    app, _ = run.build(options, portable=True)
                self.assertEqual(b"icudt" in app.read_bytes(), expected != "plain")
                _, error = run.launch(app, work, [["expect", expected]], 20)
                self.assertIsNone(error)
                self.assertNotIn("failure", json.loads((work / "trace.json").read_text()))

    def test_the_linker_finds_what_the_words_miss(self):
        run = self.runner()
        source = """import SwiftUI
import Foundation
@main struct Root: App { var body: some Scene { WindowGroup { Shown() } } }
struct Shown: View { var body: some View { Text(%s) } }
"""
        for sources in (1, 2):
            for text, expected, linked in (
                ('"plain"', "plain", False),
                ('"\\(Decimal(string: "1,5", locale: Locale(identifier: "de_DE"))!)"', "1.5", True),
                ('TimeZone(identifier: "Asia/Tokyo")!.identifier', "Asia/Tokyo", True),
                ('"\\(Calendar.current.firstWeekday > 0)"', "true", True),
            ):
                with self.subTest(text=text, sources=sources):
                    work = Path(tempfile.mkdtemp(dir=self.base))
                    files = [work / "Root.swift", work / "Other.swift"][:sources]
                    files[0].write_text(source % text)
                    if sources == 2:
                        files[1].write_text("struct Other {}\n")
                    options = Namespace(sources=files, view=None, swift_version="6", default_isolation="nonisolated")
                    with patch.dict(os.environ, self.env), patch.object(run, "needs_icu", lambda text: False), redirect_stderr(StringIO()) as printed:
                        app, _ = run.build(options)
                    self.assertNotIn("reference to", printed.getvalue())
                    listing = subprocess.check_output(["readelf", "-Wd", app], text=True)
                    self.assertEqual("libFoundationInternationalization" in listing, linked, listing)
                    _, error = run.launch(app, work, [["expect", expected]], 20)
                    self.assertIsNone(error)
                    self.assertNotIn("failure", json.loads((work / "trace.json").read_text()))

    def test_a_single_view_keeps_its_type_in_a_builder(self):
        self.exercise("""
struct Card<Title: View, Content: View, Footer: View>: View {
    let title: Title
    let content: Content
    let footer: Footer
    init(@ViewBuilder title: () -> Title, @ViewBuilder content: () -> Content, @ViewBuilder footer: () -> Footer) {
        (self.title, self.content, self.footer) = (title(), content(), footer())
    }
    var body: some View {
        VStack { title.bold(); content; footer; Text(Footer.self == EmptyView.self ? "no footer" : "footer") }
    }
}
extension Card where Title == Text, Footer == EmptyView {
    init(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) {
        self.init(title: { Text(title) }, content: content, footer: { EmptyView() })
    }
}
struct Later<Content: View>: View {
    let build: () -> Content
    init(_ build: @autoclosure @escaping () -> Content) { self.build = build }
    var body: Content { build() }
}
struct Root: View {
    @State private var count = 0
    var body: some View {
        VStack {
            Card("short") {
                Text("count \\(count)")
                if count > 0 { Button("less") { count -= 1 } } else { Text("none") }
            }
            Card { Text("long") } content: { Text("one") } footer: { if count > 0 { Text("some") } }
            Later(Button("more") { count += 1 })
        }
    }
}
""", [["expect", "short"], ["expect", "no footer"], ["expect", "footer"], ["expect", "none"], ["absent", "some"], ["tap", "more"],
      ["expect", "count 1"], ["expect", "some"], ["tap", "less"], ["expect", "none"]])

    def test_apps_without_shapes_do_not_carry_them(self):
        self.exercise("""
struct Root: View {
    @State private var name = "Ada"
    var body: some View { TextField("a field and no shapes", text: $name) }
}
""", [["submit", "a field and no shapes"], ["value", "a field and no shapes", "Ada"]])
        app = next(app for app in self.base.glob("cache/vphone-swift-host/*/app") if b"a field and no shapes" in app.read_bytes())
        for name in (b"RoundedRectangle", b"SubmitTriggers"):
            self.assertNotIn(name, app.read_bytes())

    def test_apps_without_navigation_do_not_carry_it(self):
        self.exercise("""
struct Root: View {
    @State private var count = 0
    var body: some View { Button("a button and no screens \\(count)") { count += 1 } }
}
""", [["tap", "a button and no screens 0"], ["expect", "a button and no screens 1"]])
        app = next(app for app in self.base.glob("cache/vphone-swift-host/*/app") if b"a button and no screens" in app.read_bytes())
        for name in (b"NavigationMemory", b"NavigationPath"):
            self.assertNotIn(name, app.read_bytes())


if __name__ == "__main__":
    unittest.main()
