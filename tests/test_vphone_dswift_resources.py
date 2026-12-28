"""Load asset catalogs, strings, data files and URLSession imports in real Swift apps on Linux."""

import csv
import http.client
import json
import os
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
import time
import unittest
import xml.etree.ElementTree as ET
from pathlib import Path
from unittest.mock import patch

from test_vphone_dswift_edits import DRIVER

ROOT = Path(__file__).resolve().parents[1]
FIXTURE = ROOT / "tests/fixtures/ResourceApp"
PROJECT = "Bird Log.xcodeproj"
APP = "Bird Log"
CATALOG = Path(APP) / "Assets.xcassets"
with patch.object(sys, "path", [str(ROOT / "swift-host"), str(ROOT / "tools"), *sys.path]):
    import layout
    import resources
    import support
    from render import render
HAS_SWIFT = shutil.which("swiftc")
SVG = "{http://www.w3.org/2000/svg}"


def titles(tree):
    for node in tree:
        if "children" in node:
            yield from titles(node["children"])
        elif "title" in node:
            yield node


class Case(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.base = Path(temp.name)
        cls.env = dict(os.environ, XDG_CACHE_HOME=str(cls.base / "cache"))

    def setUp(self):
        self.work = Path(tempfile.mkdtemp(dir=self.base))
        self.root = shutil.copytree(FIXTURE, self.work / "bird, log")

    def swift(self, *args, status=0, cwd=None, checks="checks.json"):
        result = subprocess.run([ROOT / "vphone", "swift", *args, "--checks", checks, "--json"], cwd=cwd or self.root,
                                env=self.env, capture_output=True, text=True, timeout=180, check=False)
        self.assertEqual(result.returncode, status, result.stdout + result.stderr)
        return json.loads(result.stdout)

    def trace(self, summary, index=1):
        return json.loads((Path(summary["output"]) / f"{index:04d}/trace.json").read_bytes())

    def view(self, body, steps, *, files=None, extra=(), status=0, helpers="", state=""):
        """Run one small view with its own resource folder."""
        (self.work / "Root.swift").write_text(
            f"import SwiftUI\n{helpers}\nstruct Root: View {{\n{state}\n var body: some View {{ VStack {{\n{body}\n}} }}\n}}\n"
        )
        (self.work / "steps.json").write_text(json.dumps({"check": steps}))
        args = ["Root.swift", "--view", "Root", *extra]
        if files:
            args += ["--resources", files]
        return self.swift(*args, status=status, cwd=self.work, checks="steps.json")


@unittest.skipUnless(HAS_SWIFT, "needs Swift on PATH")
class SwiftResources(Case):
    def test_local_names_do_not_hide_asset_colors_but_static_colors_do(self):
        (self.root / "palette.json").write_text(json.dumps({"check": [["expect", "Marsh"], ["expect", "Paper"]]}))
        report = self.swift("CatalogNames.swift", "--view", "CatalogNames", "--resources", CATALOG, checks="palette.json")
        first = self.trace(report)["frames"][0]["tree"]
        colors = {node["title"]: node["foreground"] for node in titles(first)}
        self.assertEqual(colors, {"Marsh": "#2f6b4f|#9ae0b8", "Paper": "#f4efe1", "Reed": "orange", "Signal": "purple"})

    def test_every_file_kind_in_an_unedited_project(self):
        summary = self.swift(PROJECT, "--repeat", "3")
        self.assertEqual(summary["resources"], {"files": 2, "images": 3, "colors": 5, "strings": 5, "skipped": []})
        host = Path(summary["output"])
        first = self.trace(summary)["frames"][0]["tree"]
        nodes = {node["title"]: node for node in titles(first)}
        self.assertEqual(first[0]["children"][0]["foreground"], "#f4efe1")
        self.assertEqual(nodes["Bird log"]["foreground"], "#2f6b4f|#9ae0b8")
        self.assertEqual(nodes["Share \"log\""]["foreground"], "orange")
        self.assertEqual(nodes["Add one"]["foreground"], "#f57900")
        heron = nodes["HeronImage"]["symbol"]
        self.assertEqual((heron["width"], heron["height"]), (24, 24))
        for file, name in zip(heron["file"].split("|"), ("heron@3x.png", "heron-dark.png"), strict=True):
            self.assertEqual((host / "assets" / file).read_bytes(), (self.root / CATALOG / "HeronImage.imageset" / name).read_bytes())
        self.assertEqual(nodes["marsh-photo"]["symbol"]["fit"], "fill")
        self.assertIs(nodes["Add one"]["symbol"]["template"], True)
        picture = ET.parse(host / "0002/000.svg")
        links = {node.get("href") for node in picture.iter(SVG + "image")}
        self.assertEqual(len(links), 3)
        for link in links:
            self.assertTrue((host / "0002" / link).is_file(), link)
        self.assertEqual(len(list((host / "assets").iterdir())), 4)

        page = self.work / "replay.html"
        subprocess.run([ROOT / "swift-host/replay", host, "--output", page], check=True, capture_output=True)
        data = json.loads(re.search(r'type="application/json"[^>]*>(.*?)</script>', page.read_text(), re.S)[1])
        self.assertEqual(set(data["assets"]), {link.rpartition("/")[2] for link in links})
        self.assertTrue(data["phone"])

    def test_language_and_dark_variants(self):
        (self.root / "checks.json").write_text(json.dumps({"es": [
            ["expect", "Diario de aves"], ["expect", "4 aves"], ["expect", "Ana vio Grey heron"], ["expect", "Compartir"],
            ["expect", "4 birds in 2 places"], ["tap", "Sumar uno"], ["expect", "5 aves"],
        ]}))
        light, dark = (self.swift(PROJECT, "--language", "es-MX", *extra) for extra in ((), ("--dark",)))
        nodes = {node["title"]: node for node in titles(self.trace(dark)["frames"][0]["tree"])}
        file = nodes["HeronImage"]["symbol"]["file"].split("|")[1]
        self.assertEqual((Path(dark["output"]) / "assets" / file).read_bytes(),
                         (self.root / CATALOG / "HeronImage.imageset/heron-dark.png").read_bytes())
        for summary, shown in ((light, 0), (dark, 1)):
            with patch.object(sys, "path", [str(ROOT / "swift-host"), *sys.path]):
                page = render(self.trace(summary)["frames"][0]["tree"], phone=True)
            for pair in (["#2f6b4f", "#9ae0b8"], nodes["HeronImage"]["symbol"]["file"].split("|")):
                self.assertIn(pair[shown], page)
                self.assertNotIn(pair[1 - shown], page)

    def test_project_language_settings_apply_with_resources(self):
        project = self.root / PROJECT / "project.pbxproj"
        text = project.read_text()
        for version, isolation in (("5.0", "MainActor"), ("6.0", "MainActor"), ("4.2", "nonisolated")):
            with self.subTest(version=version, isolation=isolation):
                project.write_text(text.replace("buildSettings = {", "buildSettings = {"
                                                f"SWIFT_VERSION = {version}; SWIFT_DEFAULT_ACTOR_ISOLATION = {isolation}; "))
                summary = self.swift(PROJECT)
                self.assertEqual(summary["project"]["default_isolation"], isolation)
                self.assertEqual(summary["resources"]["images"], 3)

    def test_edited_resources_recompile_only_what_names_them(self):
        log = self.work / "driver.log"
        compiler = self.work / "bin/swiftc"
        compiler.parent.mkdir()
        compiler.write_text(DRIVER.format(swiftc=HAS_SWIFT, log=log))
        compiler.chmod(0o700)
        self.env = dict(self.env, PATH=f"{compiler.parent}:{os.environ['PATH']}")

        def build(status=0):
            log.unlink(missing_ok=True)
            result = self.swift(PROJECT, status=status)
            text = log.read_text() if log.exists() else ""
            return result, {name for line in text.splitlines() if "Queuing" in line
                            for name in re.findall(r"<= (\w+\.swift)", line)}

        build()
        table = self.root / APP / "Data/birds.json"
        table.write_text(table.read_text().replace("Grey heron", "Gray heron"))
        checks = self.root / "checks.json"
        checks.write_text(checks.read_text().replace("Grey heron", "Gray heron"))
        self.assertEqual(build()[1], set())
        paper = self.root / CATALOG / "field-paper.colorset"
        paper.rename(self.work / "kept")
        result, names = build(2)
        self.assertIn("fieldPaper", result["error"])
        self.assertNotIn("Weather.swift", names)
        (self.work / "kept").rename(paper)
        build()
        shutil.copytree(paper, paper.with_name("sky.colorset"))
        self.assertIn("AssetSymbols.swift", build()[1])

    def test_packed_app_moves_with_its_files(self):
        self.swift(PROJECT, "--pack", "bird.tar.xz")
        subprocess.run(["tar", "xf", self.root / "bird.tar.xz"], cwd=self.work, check=True)
        bundle = (self.work / "vphone-check").rename(self.work / "moved elsewhere")
        shutil.rmtree(self.root / APP)
        manifest = json.loads((bundle / "manifest.json").read_bytes())
        packed = {str(p.relative_to(bundle)) for p in bundle.rglob("*") if p.is_file() and not p.is_symlink()}
        self.assertEqual(packed, set(manifest["files_sha256"]) | {"manifest.json"})
        self.assertIn("App.app/birds.json", packed)
        self.assertNotIn(os.fsencode(self.work), (bundle / "App.app/app").read_bytes())
        env = dict(os.environ, PATH=f"{Path(sys.executable).parent}:/usr/bin:/bin")
        done = subprocess.run([bundle / "run", "--repeat", "4", "--output", "out", "--json"], cwd=self.work, env=env,
                              capture_output=True, text=True, timeout=60, check=False)
        self.assertEqual(done.returncode, 0, done.stdout + done.stderr)
        self.assertEqual(len(list((self.work / "out/swift-host/assets").iterdir())), 4)
        steps = '["tap","Add one"]\n["expect","5 birds"]\n'
        live = subprocess.run([bundle / "run", "explore", "--live", "--record", "r.json", "--verify", "v"],
                              cwd=self.work, env=env, input=steps, capture_output=True, text=True, timeout=60, check=False)
        self.assertEqual(live.returncode, 0, live.stdout + live.stderr)
        self.assertEqual(len(list((self.work / "v/swift-host/assets").iterdir())), 4)
        with subprocess.Popen([bundle / "run", "explore", "--live", "--sessions", "2", "--compact"], cwd=self.work,
                              env=env, text=True, stdin=subprocess.PIPE, stdout=subprocess.PIPE) as many:
            for _ in range(2):
                self.assertIn("4 birds", many.stdout.readline())
            output, _ = many.communicate("".join(f'[{i},1,["expect","4 birds"]]\n' for i in (1, 2)), timeout=60)
            self.assertEqual(many.returncode, 0, output)

    def test_controls_use_the_accent_color_of_the_project(self):
        shades = [{"idiom": "universal", **look, "color": {"color-space": "srgb", "components": dict(zip(("red", "green", "blue"), rgb), alpha="1")}}
                  for look, rgb in (({}, ("0x99", "0x22", "0x11")), ({"appearances": [{"appearance": "luminosity", "value": "dark"}]},
                                                                    ("0xff", "0x88", "0x77")))]
        color = self.root / CATALOG / "AccentColor.colorset/Contents.json"
        empty = color.read_text()
        (self.root / APP / "BirdLog.swift").write_text("""import SwiftUI
@main struct BirdLog: App {
    @State private var isOpen = false
    var body: some Scene { WindowGroup { VStack {
        Button("own") { isOpen = true }
        Text("text").foregroundColor(.accentColor)
        Button("tint") {}.tint(.green)
        VStack { Button("inner") {}; Button("reset") {}.accentColor(nil) }.accentColor(.orange)
    }.sheet(isPresented: $isOpen) { Button("sheet") {} } } }
}
""")
        (self.root / "accent.json").write_text(json.dumps({"check": [["expect", "own"], ["tap", "own"], ["expect", "sheet"]]}))
        path = self.root / PROJECT / "project.pbxproj"
        plain, setting = path.read_text(), "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME = AccentColor;"
        named = plain.replace("buildSettings = {", "buildSettings = { " + setting)
        filled = json.dumps({"colors": shades})
        for project, colors, extra, own, green, orange in (
            (named, filled, (), "#992211", "#34c759", "#ff8d28"), (named, filled, ("--dark",), "#ff8877", "#30d158", "#ff9230"),
            (plain, filled, (), "#0088ff", "#34c759", "#ff8d28"), (named, empty, (), "#0088ff", "#34c759", "#ff8d28"),
        ):
            with self.subTest(own=own, named=project == named, extra=extra):
                path.write_text(project)
                color.write_text(colors)
                frames = self.trace(self.swift(PROJECT, *extra, checks="accent.json"))["frames"]
                drawn = [{text: fill for fill, text in re.findall(r'<text fill="([^"]+)"[^>]*><tspan[^>]*>(\w+)</tspan>', layout.draw(frame["tree"], phone=True))}
                         for frame in (frames[0], frames[-1])]
                self.assertEqual(drawn[0], {"own": own, "text": own, "tint": green, "inner": orange, "reset": own})
                self.assertEqual(drawn[1]["sheet"], own)

    def test_uikit_has_the_names_of_the_assets(self):
        summary = self.view('Image(uiImage: bird).accessibilityLabel("Bird"); Text("Paper").foregroundStyle(Color(UIColor.fieldPaper))',
                            [["expect", "Bird"], ["expect", "Paper"]], files=self.root / CATALOG, state="var bird: UIImage = .heron")
        nodes = {node["title"]: node for node in titles(self.trace(summary)["frames"][0]["tree"])}
        self.assertIn("HeronImage", nodes)

    def test_missing_names_fail_with_the_name(self):
        for body, message in [
            ('Text("Hi").foregroundStyle(Color("marsh"))', 'No color named "marsh" in the app\'s assets. Did you mean "Marsh"?'),
            ('Image("otter")', 'No image named "otter" in the app\'s assets.'),
            ('Image("feather")', 'No image named "feather" in the app\'s assets.'),
        ]:
            with self.subTest(body=body):
                summary = self.view(body, [["expect", "x"]], files=self.root / CATALOG, status=1)
                self.assertEqual(summary["first_failure"]["error"], message)
        summary = self.view('Image("otter")', [["expect", "x"]], status=1)
        self.assertIn('No image named "otter"', summary["first_failure"]["error"])

    def test_an_empty_image_name_shows_nothing_and_keeps_its_place(self):
        """As Apple recorded: no size of its own, the space it is given once resizable, and a gap on both sides."""
        read = """
            struct Read: View {
                let name: String
                var body: some View { GeometryReader { p in Color.clear.onAppear { print(name, p.size.width, p.size.height) } } }
            }
            """
        summary = self.view("""
            HStack { Text("a"); Image(name); Text("b") }.fixedSize()
            Image(name).background(Read(name: "bare"))
            Image(name).resizable().background(Read(name: "given")).frame(width: 200, height: 120)
            Image(name).resizable().fixedSize().background(Read(name: "free"))
            Image(name).resizable().frame(width: 100, height: 100).background(Read(name: "framed"))
            """, [["expect", "a"], ["expect", "b"], ["absent", ""]], helpers=read, state='let name = ""')
        log = (Path(summary["output"]) / "0001/app.log").read_text().split("\n")
        self.assertEqual(set(filter(None, log)), {"bare 0.0 0.0", "given 200.0 120.0", "free 0.0 0.0", "framed 100.0 100.0"})

    def test_damaged_asset_stops_only_the_app_that_draws_it(self):
        catalog = self.root / CATALOG
        (catalog / "Marsh.colorset/Contents.json").write_text('{"colors": [')
        heron = catalog / "HeronImage.imageset/heron@3x.png"
        heron.write_bytes(heron.read_bytes()[:200])
        (catalog / "marsh-photo.imageset/marsh.jpg").unlink()
        with (catalog / "Icons/feather.imageset/feather.svg").open("r+b") as file:
            file.truncate(65 * 1024 * 1024)
        body = 'Text("Hi").foregroundStyle(Color("ReedColor"))'
        summary = self.view(body, [["expect", "Hi"]], files=catalog)
        self.assertEqual(len(summary["resources"]["skipped"]), 4)
        for body, message in [
            ('Text("Hi").foregroundStyle(Color(.marsh))', 'Cannot load color "Marsh": Contents.json is not usable'),
            ("Image(.heron)", 'Cannot load image "HeronImage": the PNG file is damaged or incomplete'),
            ('Image("marsh-photo")', 'Cannot load image "marsh-photo": missing file marsh.jpg'),
            ("Image(.Icons.feather)", 'Cannot load image "Icons/feather": larger than 64 MiB'),
        ]:
            with self.subTest(body=body):
                error = self.view(body, [["expect", "Hi"]], files=catalog, status=1)["first_failure"]["error"]
                self.assertTrue(error.startswith(message), error)

    def test_format_arguments_and_plural_rules(self):
        unit = lambda text: {"stringUnit": {"state": "translated", "value": text}}  # noqa: E731
        forms = {"one": "%lld файл", "few": "%lld файла", "many": "%lld файлов", "other": "%lld файла"}
        table = {"sourceLanguage": "en", "version": "1.0", "strings": {
            "%lld files": {"localizations": {"ru": {"variations": {"plural": {k: unit(v) for k, v in forms.items()}}}}},
            "%@ is %lf%% done": {"localizations": {"ru": unit("%2$.1lf%% — %1$@")}},
        }}
        (self.work / "Localizable.xcstrings").write_text(json.dumps(table))
        body = """
        ForEach([1, 2, 5, 11, 21, 1234]) { n in Text("\\(n) files") }
        Text("\\("Копия") is \\(12.5)% done")
        Text("Left \\(3)% \\(true)")
        Text(String(localized: "none", defaultValue: "Default \\(2)"))
        Text(plain)
        Button("Go \\(7)") {}
        """.replace("1234])", "1234], id: \\.self)")
        steps = [["expect", text] for text in (
            "1 файл", "2 файла", "5 файлов", "11 файлов", "21 файл", "1\u00a0234 файла", "12,5% — Копия",
            "Left 3% true", "Default 2", "%lld files", "Go 7",
        )]
        self.view(body, steps, files="Localizable.xcstrings", extra=["--language", "ru"],
                  helpers='let plain = "%lld files"')

    def test_titles_of_alerts_dialogs_tabs_and_pickers(self):
        words = {"Really?": "Wirklich?", "Delete": "Entfernen", "Choose": "Auswahl", "Keep": "Behalten", "Home": "Start",
                 "Inbox": "Eingang", "Size": "Maß"}
        table = {"sourceLanguage": "en", "version": "1.0", "strings": {
            key: {"localizations": {"de": {"stringUnit": {"state": "translated", "value": value}}}} for key, value in words.items()}}
        (self.work / "Localizable.xcstrings").write_text(json.dumps(table))
        body = """
        TabView {
            VStack {
                Asks()
                Picker("Size", selection: .constant(1)) { Text("One").tag(1); Text("Two").tag(2) }
            }.tabItem { Text("Home") }
            Tab("Inbox", systemImage: "tray") { Text("Mail") }
        }
        """
        helpers = """
        struct Asks: View {
            @State private var alert = false
            @State private var dialog = false
            var body: some View {
                Button("Alert") { alert = true }
                    .alert("Really?", isPresented: $alert) { Button("Delete", role: .destructive) {} }
                Button("Dialog") { dialog = true }
                    .confirmationDialog("Choose", isPresented: $dialog, titleVisibility: .visible) { Button("Keep", role: .cancel) {}; Button("Delete") {} }
            }
        }
        """
        steps = [["value", "Maß", "One"], ["expect", "Start"], ["tap", "Alert"], ["expect", "Wirklich?"], ["tap", "Entfernen"],
                 ["tap", "Dialog"], ["expect", "Auswahl"], ["tap", "Entfernen"], ["tap", "Eingang"], ["expect", "Mail"]]
        self.view(body, steps, files="Localizable.xcstrings", extra=["--language", "de"], helpers=helpers)

    def test_titles_of_controls(self):
        # Swift prefers a String over a LocalizedStringKey for a literal when every argument has the exact type.
        (self.work / "de.lproj").mkdir()
        (self.work / "de.lproj/Localizable.strings").write_text('"Go" = "Los";\n')
        controls = ['Button("Go") {}', 'Button("Go", action: {})', 'Button("Go", role: .destructive) {}',
                    'Button("Go", systemImage: "x") {}', 'Label("Go", systemImage: "x")', 'Toggle("Go", isOn: .constant(true))',
                    'TextField("Go", text: .constant(""))', 'NavigationLink("Go") { Text("a") }',
                    'Picker("Go", selection: .constant(1)) { Text("a").tag(1) }', 'Section("Go") { Text("a") }',
                    'ProgressView("Go")', 'ProgressView("Go", value: 0.5)']
        for control in controls:
            with self.subTest(control=control):
                summary = self.view("NavigationStack { " + control + " }", [["expect", "Los"]], files="de.lproj", extra=["--language", "de"])
                self.assertNotIn('"Go"', json.dumps(self.trace(summary)))
        self.view("Button(plain) {}; Button(plain.prefix(1)) {}", [["expect", "Go"], ["expect", "G"]], files="de.lproj",
                  extra=["--language", "de"], helpers='let plain = "Go"')

    def test_stringsdict_and_foundation_lookup(self):
        folder = self.work / "res/fr.lproj"
        folder.mkdir(parents=True)
        (folder / "Localizable.strings").write_bytes('"Hello" = "Bonjour";\n'.encode("utf-16"))
        (folder / "Localizable.stringsdict").write_bytes(plistlib.dumps({"%lld days": {
            "NSStringLocalizedFormatKey": "%#@days@", "days": {
                "NSStringFormatSpecTypeKey": "NSStringPluralRuleType", "NSStringFormatValueTypeKey": "lld",
                "zero": "aucun jour", "one": "%lld jour", "other": "%lld jours"}}}))
        body = """
        Text("Hello")
        Text(NSLocalizedString("Hello", comment: ""))
        Text(Bundle.main.localizedString(forKey: "Nope", value: "fallback", table: nil))
        ForEach([0, 1, 2], id: \\.self) { n in Text("\\(n) days") }
        """
        steps = [["expect", text] for text in ("Bonjour", "fallback", "aucun jour", "1 jour", "2 jours")]
        self.view(body, steps, files="res", extra=["--language", "fr"])

    def test_an_app_may_list_its_languages_and_open_ones_folder(self):
        words = {"Go": {"localizations": {"sv": {"stringUnit": {"state": "translated", "value": "Kör"}}}}, "Stay": {}}
        (self.work / "res/fr.lproj").mkdir(parents=True)
        (self.work / "res/fr.lproj/Old.strings").write_text('"Go" = "Aller";\n')
        (self.work / "res/Localizable.xcstrings").write_text(json.dumps({"sourceLanguage": "en", "version": "1.0", "strings": words}))
        helpers = """
        func folder(_ code: String) -> Bundle { Bundle(path: Bundle.main.path(forResource: code, ofType: "lproj")!)! }
        """
        body = """
        Text(verbatim: Bundle.main.localizations.sorted().joined(separator: " "))
        Text(verbatim: "sv " + NSLocalizedString("Go", bundle: folder("sv"), comment: ""))
        Text(verbatim: "en " + folder("en").localizedString(forKey: "Go", value: nil, table: nil))
        Text(verbatim: "none " + folder("sv").localizedString(forKey: "Stay", value: "no text", table: nil))
        Text(verbatim: "fr " + folder("fr").localizedString(forKey: "Go", value: nil, table: "Old"))
        Text(verbatim: "app " + NSLocalizedString("Go", comment: ""))
        Text("Go", bundle: folder("sv"))
        """
        for language, own in (("en", "Go"), ("sv", "Kör")):
            steps = [["expect", text] for text in ("en fr sv", "sv Kör", "en Go", "none no text", "fr Aller", f"app {own}", "Kör")]
            self.view(body, steps, files="res", extra=["--language", language], helpers=helpers)

    def test_requests_fail_promptly_offline(self):
        helpers = """
        import Foundation
        enum Net {
            static func ask(_ session: URLSession, _ address: String) async -> String {
                do { _ = try await session.data(from: URL(string: address)!); return "answered" }
                catch { return error is URLError ? "\\(address) URLError" : "other" }
            }
        }
        """
        body = """
        Text(note)
        Button("Ask") { Task {
            let own = URLSession(configuration: .ephemeral)
            note = await Net.ask(.shared, "https://example.com/a") + ", " + Net.ask(own, "http://127.0.0.1:9/b")
                + ", " + Net.ask(own, "http://[::1]:9/c")
        } }
        """
        start = time.monotonic()
        self.view(body, [["tap", "Ask"], ["eventually", "https://example.com/a URLError, http://127.0.0.1:9/b URLError, "
                                          "http://[::1]:9/c URLError", "5000"]],
                  helpers=helpers, state='@State private var note = ""')
        self.assertLess(time.monotonic() - start, 120)

    def test_exploration_notices_a_changed_resource(self):
        command = [ROOT / "vphone", "swift", "explore", PROJECT]
        for change in (lambda: (self.root / APP / "Data/birds.json").write_text("[]"),
                       lambda: (self.root / APP / "Data/new.json").write_text("[]")):
            with subprocess.Popen(command, cwd=self.root, env=self.env, text=True, stdin=subprocess.PIPE,
                                  stdout=subprocess.PIPE, stderr=subprocess.PIPE) as session:
                self.assertIn("Grey heron", session.stdout.readline())
                change()
                output, _ = session.communicate('["expect","4 birds"]\n', timeout=20)
                self.assertEqual(session.returncode, 2, output)
                self.assertIn("Stale", json.loads(output)["error"])
            shutil.rmtree(self.root)
            shutil.copytree(FIXTURE, self.root)

    def test_preview_serves_images_and_watches_resources(self):
        with subprocess.Popen([ROOT / "swift-host/preview", PROJECT, "--watch"], cwd=self.root, env=self.env, text=True,
                              stdout=subprocess.PIPE, stderr=subprocess.DEVNULL) as server:
            try:
                host = server.stdout.readline().strip().removeprefix("http://").rstrip("/")

                def ask(method, path, **options):
                    link = http.client.HTTPConnection(host, timeout=120)
                    link.request(method, path, **options)
                    reply = link.getresponse()
                    return reply.status, reply.read(), reply.headers

                def frame():
                    revision = json.loads(ask("GET", "/initial")[1])["revision"]
                    headers = {"Origin": f"http://{host}", "Content-Type": "application/json", "X-Revision": revision}
                    status, data, _ = ask("POST", "/frame", body="[]", headers=headers)
                    self.assertEqual(status, 200, data)
                    return json.loads(data)

                first = frame()
                self.assertIn("4 birds", [item["title"] for item in first["items"]])
                names = set(re.findall(r'href="\.\.(/assets/[^"]+)"', first["phone"]))
                self.assertEqual(len(names), 3)
                for name in names:
                    status, data, headers = ask("GET", name)
                    self.assertEqual((status, headers["X-Content-Type-Options"]), (200, "nosniff"))
                    self.assertIn(headers["Content-Type"].split(";")[0], ("image/png", "image/jpeg", "image/svg+xml"))
                    self.assertTrue(data)
                for name in ("/assets/../vphone-assets.json", "/assets/%2e%2e/app", "/assets/" + "0" * 24 + ".png"):
                    self.assertEqual(ask("GET", name)[0], 404)
                birds = self.root / APP / "Data/birds.json"
                birds.write_text(birds.read_text().replace('"count": 3', '"count": 8'))
                self.assertIn("9 birds", [item["title"] for item in frame()["items"]])
            finally:
                server.terminate()

    def test_app_without_resources_builds_as_before(self):
        (self.work / "steps.json").write_text((ROOT / "swift-host/examples/market.json").read_text())
        source = shutil.copy(ROOT / "swift-host/examples/Market.swift", self.work)
        summary = self.swift(source, cwd=self.work, checks="steps.json")
        self.assertNotIn("resources", summary)
        self.assertFalse((Path(summary["output"]) / "assets").exists())
        self.assertEqual(support.Support([Path(source)]).modules, ["VPhoneNumbers"])  # Market has numbers in its texts.
        Path(source).write_text(re.sub(r"\\\([^()\n]*\)", "", Path(source).read_text()))
        needs = support.Support([Path(source)])
        self.assertFalse(needs)
        self.assertEqual((needs.flags, needs.identity(), needs.inputs()), ([], [], []))


class ProjectFiles(Case):
    """Untrusted project files, without a compiler."""

    def compile(self, *paths, **options):
        out = Path(tempfile.mkdtemp(dir=self.work)) / "out"
        return resources.compile_resources(resources.collect(paths or [self.root / APP]), out, **options), out

    def failing(self, *args, cwd=None):
        """Read a project with a stand-in compiler that must not run."""
        fake = self.work / "bin"
        fake.mkdir(exist_ok=True)
        (fake / "swiftc").write_text("#!/bin/sh\ntouch ran\nexit 1\n")
        (fake / "swiftc").chmod(0o700)
        env = dict(self.env, PATH=f"{fake}:{os.environ['PATH']}")
        result = subprocess.run([ROOT / "vphone", "swift", *args, "--checks", "checks.json", "--json"],
                                cwd=self.root, env=env, capture_output=True, text=True, timeout=60, check=False)
        self.assertEqual(result.returncode, 2, result.stdout + result.stderr)
        self.assertFalse((self.root / "ran").exists())
        return json.loads(result.stdout)["error"]

    def test_links_never_leave_the_project(self):
        secret = self.work / "secret.json"
        secret.write_text('{"private": true}')
        for name in (f"{APP}/Data/link.json", f"{CATALOG}/link.colorset", f"{CATALOG}/Marsh.colorset/link.json",
                     f"{APP}/linked"):
            with self.subTest(name=name):
                link = self.root / name
                link.symlink_to(secret if link.suffix == ".json" else self.work)
                if "Marsh" in name:
                    (link.parent / "Contents.json").unlink()
                    link.rename(link.parent / "Contents.json")
                    report, _ = self.compile()
                    self.assertEqual([s.partition(":")[0] for s in report["skipped"]], ["color Marsh"])
                    shutil.rmtree(link.parent)
                    continue
                with self.assertRaisesRegex(ValueError, "symlink"):
                    self.compile()
                self.assertIn("symlink", self.failing(PROJECT))
                link.unlink()
        with self.assertRaisesRegex(ValueError, "symlink"):
            (self.root / "alias").symlink_to(secret)
            resources.collect([self.root / "alias"])

    def test_catalog_file_names_stay_in_their_folder(self):
        entry = self.root / CATALOG / "HeronImage.imageset/Contents.json"
        for name in ("../Marsh.colorset/Contents.json", "/etc/passwd", "..", "a\nb", 7, {}):
            entry.write_text(json.dumps({"images": [{"idiom": "universal", "filename": name}]}))
            report, out = self.compile()
            self.assertRegex(report["skipped"][0], "^image HeronImage: unsafe file name")
        entry.write_text(json.dumps({"images": 3}))
        self.assertIn("unexpected value", self.compile()[0]["skipped"][0])
        entry.write_text("[" * 100000)
        self.assertIn("not usable", self.compile()[0]["skipped"][0])
        with entry.open("r+b") as file:
            file.truncate(2 << 20)
        self.assertIn("larger than 1 MiB", self.compile()[0]["skipped"][0])

    def test_limits_and_clashes(self):
        big = self.root / APP / "Data/huge.json"
        with big.open("wb") as file:
            file.truncate(65 << 20)
        report, out = self.compile()
        self.assertEqual(report["skipped"], ["huge.json: larger than 64 MiB"])
        self.assertFalse((out / "bundle/huge.json").exists())
        big.unlink()
        os.mkfifo(big)
        self.assertEqual(self.compile()[0]["skipped"], ["huge.json: expected a regular file"])
        big.unlink()
        for target, message in (("TOTAL_LIMIT", "exceed"), ("COUNT_LIMIT", "More than")):
            with patch.object(resources, target, 1), self.assertRaisesRegex(ValueError, message):
                self.compile()
        (self.root / APP / "birds.json").write_text("[]")
        with self.assertRaisesRegex(ValueError, "Two resources are named birds.json"):
            self.compile()
        (self.root / APP / "birds.json").rename(self.root / APP / "vphone-assets.json")
        with self.assertRaisesRegex(ValueError, "Rename the resource"):
            self.compile()

    def test_only_apps_that_ask_get_language_folders(self):
        code = self.work / "Code.swift"
        for text, folders in (("Text(a.localizedName)", []), ("Bundle.main.localizations", ["en.lproj", "es.lproj"]),
                              ('path(forResource: code, ofType: "lproj")', ["en.lproj", "es.lproj"])):
            code.write_text(text)
            self.assertEqual(sorted(path.name for path in (self.compile(sources=[code])[1] / "bundle").glob("*.lproj")), folders)

    def test_malformed_strings_name_the_file_and_line(self):
        file = self.root / APP / "en.lproj/Legacy.strings"
        for text, message in (('"a" = "b";\n"c" = d e;', "en.lproj/Legacy.strings: syntax error on line 2"),
                              ('"a" = "b"', "line 1"), ('"a" = "b";\n\n"open', "line 3")):
            file.write_text(text)
            with self.assertRaisesRegex(ValueError, re.escape(message)):
                self.compile()
        file.unlink()
        for text in ("{", "[]", '{"sourceLanguage": "en"}', '{"sourceLanguage": "en", "strings": {"a": 1}}'):
            (self.root / APP / "Localizable.xcstrings").write_text(text)
            with self.assertRaisesRegex(ValueError, "Cannot read Localizable.xcstrings"):
                self.compile()

    def test_formats(self):
        value = resources.color_value
        rgb = {"red": "1.000", "green": "0x80", "blue": "0", "alpha": "0.500"}
        self.assertEqual(value({"color-space": "srgb", "components": rgb}, False), "#ff800080")
        p3 = {"red": "1.000", "green": "0.000", "blue": "0.000", "alpha": "1.000"}
        self.assertEqual(value({"color-space": "display-p3", "components": p3}, False), "#ff0000")
        self.assertEqual(value({"color-space": "extended-gray", "components": {"white": "0.5", "alpha": "1"}}, False), "#808080")
        self.assertEqual(value({"reference": "labelColor"}, True), "white")
        for bad in ({"color-space": "lab", "components": rgb}, {"reference": "nopeColor"},
                    {"components": dict(rgb, red="nan")}):
            with self.assertRaises(ValueError):
                value(bad, False)
        names = {"brand-primary": "brandPrimary", "Brand": "brand", "HeroImage": "hero", "AccentColor": "accent",
                 "URLIcon": "urlIcon", "2x4": "_2x4", "ic_home_24": "icHome24", "Color": "color", "ABC": "abc", "--": None}
        self.assertEqual({name: resources.symbol(name) for name in names}, names)
        parse = resources.parse_strings
        self.assertEqual(parse(b'/* x */ key = "v"; "q\\"" = "l\\n\\U00e9"; // end'), {"key": "v", 'q"': "l\né"})
        self.assertEqual(parse(plistlib.dumps({"a": "b"}, fmt=plistlib.FMT_BINARY)), {"a": "b"})
        for data, message in ((b"%PDF-1.7", "PDF"), (b"GIF89a", "expected a PNG"), (b"<svg>", "damaged"),
                              (b"<svg></svg>", "no size"), (b"\xff\xd8\xff\xe0", "damaged")):
            with self.assertRaisesRegex(ValueError, message):
                resources.image_info(data)

    def test_explicit_resources_phase(self):
        path = self.root / PROJECT / "project.pbxproj"
        text = path.read_text().replace("fileSystemSynchronizedGroups = (log,);", "")
        old = text[text.index("        log = {"):text.index("        app = {")]
        text = text.replace(old, """
        log = {isa = PBXGroup; path = "Bird Log"; sourceTree = "<group>";
               children = (one, two, three, assets, strings, plist, legacy, data, gone, sdk); };
        one = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = Bird.swift; sourceTree = "<group>"; };
        two = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = BirdLog.swift; sourceTree = "<group>"; };
        three = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = Weather.swift; sourceTree = "<group>"; };
        assets = {isa = PBXFileReference; lastKnownFileType = folder.assetcatalog; path = Assets.xcassets; sourceTree = "<group>"; };
        strings = {isa = PBXFileReference; path = Localizable.xcstrings; sourceTree = "<group>"; };
        plist = {isa = PBXFileReference; path = "Bird Log/tips.txt"; sourceTree = SOURCE_ROOT; };
        legacy = {isa = PBXVariantGroup; name = Legacy.strings; children = (en, es); sourceTree = "<group>"; };
        en = {isa = PBXFileReference; name = en; path = en.lproj/Legacy.strings; sourceTree = "<group>"; };
        es = {isa = PBXFileReference; name = es; path = es.lproj/Legacy.strings; sourceTree = "<group>"; };
        data = {isa = PBXFileReference; lastKnownFileType = folder; path = Data; sourceTree = "<group>"; };
        gone = {isa = PBXFileReference; path = gone.json; sourceTree = "<group>"; };
        sdk = {isa = PBXFileReference; path = usr/lib/x.json; sourceTree = SDKROOT; };
        b1 = {isa = PBXBuildFile; fileRef = one; }; b2 = {isa = PBXBuildFile; fileRef = two; };
        b3 = {isa = PBXBuildFile; fileRef = three; };
        r1 = {isa = PBXBuildFile; fileRef = assets; }; r2 = {isa = PBXBuildFile; fileRef = strings; };
        r3 = {isa = PBXBuildFile; fileRef = plist; }; r4 = {isa = PBXBuildFile; fileRef = legacy; };
        r5 = {isa = PBXBuildFile; fileRef = data; }; r6 = {isa = PBXBuildFile; fileRef = gone; };
        r7 = {isa = PBXBuildFile; fileRef = sdk; };
""")
        text = text.replace("PBXSourcesBuildPhase; files = ()", "PBXSourcesBuildPhase; files = (b1, b2, b3)")
        text = text.replace("PBXResourcesBuildPhase; files = ()", "PBXResourcesBuildPhase; files = (r1, r2, r3, r4, r5, r6, r7)")
        path.write_text(text)
        selection = self.select()
        self.assertEqual(sorted(name for _, name in selection.entries), [
            "Assets.xcassets", "Data/birds.json", "Localizable.xcstrings", "en.lproj/Legacy.strings",
            "es.lproj/Legacy.strings", "tips.txt",
        ])
        self.assertEqual(selection.missing, ["gone.json: missing file", "usr/lib/x.json: outside the project"])
        for bad in ("../../secret.json", "/etc/passwd", "$(HOME)/x.json"):
            path.write_text(text.replace("path = gone.json", f'path = "{bad}"'))
            selection = self.select()
            self.assertIn("unsafe project path", selection.missing[0])
            self.assertFalse([p for p, _ in selection.entries if not p.is_relative_to(self.root)])
        (self.root / APP / "gone.json").symlink_to("/etc/passwd")
        path.write_text(text)
        self.assertIn("symlink", self.select().missing[0])

    def select(self):
        with patch.object(sys, "path", [str(ROOT / "tools"), *sys.path]):
            import argparse

            from app_resources import Selection
            from xcode_sources import resolve
        selection = Selection(argparse.Namespace(resource_paths=[], language=None, dark=False))
        sources, _ = resolve(self.root / PROJECT, visit=selection.visit)
        selection.finish(sources)
        return selection

    def test_info_values_only_when_read(self):
        self.assertIsNone(self.select().info)
        source = self.root / APP / "Weather.swift"
        source.write_text(source.read_text() + "\nlet id = Bundle.main.bundleIdentifier\n")
        self.assertEqual(self.select().info, {
            "CFBundleIdentifier": "org.example.bird-log", "CFBundleName": "Bird Log", "CFBundleShortVersionString": "2.1",
        })

    def test_docker_gets_one_compiled_folder(self):
        docker = self.work / "docker"
        docker.write_text('#!/usr/bin/env python3\nimport json, sys\nprint(json.dumps({"args": sys.argv}))\nsys.exit(2)\n')
        docker.chmod(0o700)
        env = dict(self.env, PATH=f"{self.work}:{os.environ['PATH']}")
        result = subprocess.run([ROOT / "vphone", "swift", PROJECT, "--docker", "--checks", "checks.json", "--json"],
                                cwd=self.root, env=env, capture_output=True, text=True, check=False)
        args = json.loads(result.stdout)["args"]
        mounts = [next(csv.reader([a])) for a in args if a.startswith("type=bind,")]
        compiled = args[args.index("--resources") + 1]
        self.assertFalse(Path(compiled).exists())
        self.assertEqual([m for m in mounts if m[1] == f"src={compiled}"],
                         [["type=bind", f"src={compiled}", f"dst={compiled}", "readonly"]])
        self.assertFalse([m for m in mounts if "xcassets" in m[1] or "birds.json" in m[1]])

    def test_resources_flag_is_for_plain_swift_files(self):
        self.assertIn("lists its own", self.failing(PROJECT, "--resources", APP))


if __name__ == "__main__":
    unittest.main()
