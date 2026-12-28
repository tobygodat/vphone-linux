"""Check the SwiftUI coverage probes, ranking and pinned sample without fetching any app."""

import hashlib
import json
import re
import runpy
import shutil
import subprocess
import sys
import tempfile
import unittest
from collections import Counter
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
COVERAGE = ROOT / "swift-host/coverage"
with patch.object(sys, "path", [str(COVERAGE), *sys.path]):
    import needs
    import outside
    import probes
    import sample
    import scan


def record(kind, name, file="a", **more):
    return {"k": kind, "n": name, "f": file, "l": 1, **more}


def call(name, *labels, base=None, trailing=(), root=("name", "Text")):
    made = record("call", name, a=[{"n": label} for label in labels], t=[{"n": n, "p": p, "b": []} for n, p in trailing], stmt=False)
    return made if base is None else {**made, "base": base, "r": list(root)}


class SampleRule(unittest.TestCase):
    def test_committed_sample_follows_its_rule(self):
        data = json.loads((COVERAGE / "usage.json").read_text())
        self.assertEqual(data["rule_sha256"], hashlib.sha256((COVERAGE / "RULE.md").read_bytes()).hexdigest())
        projects = data["projects"]
        self.assertGreaterEqual(len(projects), 100)
        self.assertEqual(len({p["repo"].partition("/")[0].lower() for p in projects}), len(projects))
        for project in projects:
            self.assertRegex(project["commit"], "^[0-9a-f]{40}$")
            self.assertIn(project["license"], sample.LICENSES)
            self.assertNotIn(project["repo"].partition("/")[0].lower(), sample.EARLIER)
            self.assertGreaterEqual(project["files"], 3)
        held = sorted(projects, key=lambda p: sample.draw("vphone-holdout-v1", p["repo"]))[: len(projects) // 3]
        self.assertEqual({p["repo"] for p in held}, {p["repo"] for p in projects if p["holdout"]})

    def test_every_form_has_a_probe_and_no_bridge_is_a_swiftui_gap(self):
        data = json.loads((COVERAGE / "usage.json").read_text())
        spread = Counter(data["forms"][i] for p in data["projects"] for i, _ in p["uses"])
        self.assertEqual(set(spread), set(data["forms"]))
        for form in data["forms"]:
            self.assertTrue(probes.source(form, spread).strip(), form)
            self.assertFalse(any(re.match(pattern, form) for pattern, _ in scan.BRIDGES), form)

    def test_membership_ignores_other_targets_and_exceptions(self):
        text = """// !$*UTF8*$!
        { objects = {
          P = { isa = PBXProject; mainGroup = G; targets = (T, W); buildConfigurationList = L; };
          L = { buildConfigurations = (C); }; C = { buildSettings = { SDKROOT = iphoneos; SWIFT_VERSION = 5.0; }; };
          G = { isa = PBXGroup; children = (A, S); }; A = { isa = PBXFileReference; path = "My App.swift"; sourceTree = "<group>"; };
          S = { isa = PBXFileSystemSynchronizedRootGroup; path = Sync; sourceTree = "<group>"; exceptions = (X); };
          X = { target = T; membershipExceptions = (Skip.swift); };
          T = { name = App; productType = "com.apple.product-type.application"; buildPhases = (B);
                fileSystemSynchronizedGroups = (S); };
          B = { isa = PBXSourcesBuildPhase; files = (F); }; F = { fileRef = A; };
          W = { name = Watch; productType = "com.apple.product-type.application.watchapp2"; };
        }; }"""
        files = ["App/My App.swift", "App/Sync/In.swift", "App/Sync/Skip.swift", "App/Other.swift"]
        ref, sources = sample.Xcode("App/App.xcodeproj", text, files).app()
        self.assertEqual(ref, "T")
        self.assertEqual(sources, ["App/My App.swift", "App/Sync/In.swift"])

    def test_package_names_ignore_scheme_case_and_suffix(self):
        for url in ("https://github.com/Owner/Kit.git", "git@github.com:Owner/Kit.git", "https://github.com/owner/kit/"):
            self.assertEqual(needs.package_name(url), "owner/kit")


class Scanner(unittest.TestCase):
    def uses(self, *records):
        def node(kind, title, path):
            return {"type": kind, "title": title, "path": f"/documentation/swiftui/{path}"}

        index = [
            node("struct", "Text", "text"), node("struct", "Color", "color"), node("struct", "Image", "image"),
            node("init", "init(red:green:blue:)", "color/init(red:green:blue:)"),
            node("property", "static let gray: Color", "color/gray"),
            node("method", "func padding(CGFloat) -> some View", "view/padding(_:)"),
            node("method", "func foregroundColor(Color?) -> some View", "view/foregroundcolor(_:)"),
        ]
        vocabulary = scan.Vocabulary({"interfaceLanguages": {"swift": index}})
        names = {"foundation": {"UUID"}, "uikit": {"UIImage"}, "combine": set()}
        return scan.Project(vocabulary, [record("import", "SwiftUI"), *records], names)

    def test_app_names_do_not_count_as_swiftui(self):
        found = self.uses(
            call("Text", "_"), call("padding", "_", base="?"), call("padding", "_", base="?", root=("name", "Budget")),
            call("Color", "hex"), call("Color", "red", "green", "blue"),
        ).scan()
        self.assertEqual(found, {"Text(_:)": 1, ".padding(_:)": 1, "Color(red:, green:, blue:)": 1})
        shadowed = self.uses(record("type", "Text", i=["View"]), call("Text", "_"),
                             record("func", "padding", a=["_"], on="View"), call("padding", "_", base="?")).scan()
        self.assertEqual(shadowed, {})
        nested = record("type", "Text", "b", i=[], **{"in": True})
        self.assertEqual(self.uses(nested, call("Text", "_")).scan(), {"Text(_:)": 1})
        labelled = self.uses(record("init", "Image", a=["shade"]), record("implicit", "gray", slot=["Image", "shade", "0"]))
        self.assertEqual(labelled.scan(), {})
        observed = record("attribute", "Observable")
        self.assertEqual(self.uses(observed).scan(), {"@Observable": 1})
        self.assertEqual(self.uses(record("import", "Observation"), observed).scan(), {})

    def test_values_foundation_and_bridges(self):
        project = self.uses(
            record("implicit", "gray", slot=["foregroundColor", "_", "0"]), record("implicit", "mine", slot=["foregroundColor", "_", "0"]),
            record("name", "UUID"), record("name", "UUID"), record("name", "UIImage"), call("Image", "uiImage"),
        )
        self.assertEqual(project.scan(), {"Color.gray": 1, "Foundation names through SwiftUI": 1})
        self.assertEqual(dict(project.bridges), {"UIKit": {"Image(uiImage:)": 1}})
        self.assertEqual(project.outside(), {"uikit": ["UIImage"]})
        model = self.uses(record("import", "Foundation", "b"), record("conform", "ObservableObject", "b"), record("conform", "ObservableObject"))
        self.assertEqual(model.scan(), {": ObservableObject": 1})
        self.assertEqual(dict(model.bridges), {"Combine": {"ObservableObject": 1}})


class Ranking(unittest.TestCase):
    def test_form_units(self):
        for form, unit in {
            ".frame(maxWidth: .infinity)": ".frame", "Button {} label: {}": "Button", "$StateObject.member": "@StateObject",
            "Font.title3": "Font", "Font.Weight.bold": "Font.Weight", "Color().opacity(_:)": "Color.opacity",
            "@Environment(\\.dismiss)": "@Environment(\\.dismiss)", "Circle as a view": "Circle", "Rectangle()": "Rectangle",
        }.items():
            self.assertEqual(probes.unit(form), unit)

    def test_order_finishes_apps_before_chasing_popularity(self):
        self.assertEqual(outside.order([{"a"}, {"b", "c", "d"}, {"b", "e", "f"}], 2), ["a", "b"])
        self.assertEqual(outside.done([{"a"}, {"a", "b"}, set()], ["a"]), 2)

    def test_value_probe_borrows_real_arguments(self):
        spread = Counter({".navigationBarTitle(_:, displayMode:)": 9, ".navigationBarTitle(_:)": 20})
        code = probes.source(".navigationBarTitle(displayMode: .inline)", spread)
        self.assertIn('.navigationBarTitle("b", displayMode: .inline)', code)


@unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
class Measured(unittest.TestCase):
    FORMS = [
        ".bold()", ".fontWeight(_:)", ".frame(maxWidth: .infinity)", ".resizable()", ".menuStyle(_:)", "Button(_:) {}",
        "Image(systemName:)", "Text(_:)", "Foundation names through SwiftUI", "ZStack {}",
    ]

    def measure(self, host):
        project = {
            "holdout": False, "outside": {"import": ["Combine"]}, "bridges": {}, "frameworks": {"combine": {"Just": 2}},
            "uses": [[i, 1] for i in range(len(self.FORMS))],
        }
        held = {**project, "holdout": True, "outside": {}, "uses": [[self.FORMS.index("Text(_:)"), 3]]}
        with tempfile.TemporaryDirectory() as temp:
            usage = Path(temp) / "usage.json"
            usage.write_text(json.dumps({"forms": self.FORMS, "projects": [{**project, "repo": "a/a"}, {**held, "repo": "b/b"}]}))
            result = subprocess.run([host / "coverage/run", "--json", "--usage", usage], capture_output=True, text=True, timeout=600)
            self.assertEqual(result.returncode, 0, result.stderr)
            again = Path(temp) / "before.json"
            again.write_text(result.stdout)
            return json.loads(result.stdout), again.read_text()

    def test_presenting_probes_open_read_and_close_the_screen(self):
        data = json.loads((COVERAGE / "usage.json").read_text())
        spread = Counter(data["forms"][i] for p in data["projects"] for i, _ in p["uses"])
        openers = [form for form in data["forms"] if probes.unit(form) in probes.OPENERS]
        self.assertGreaterEqual(len(openers), 40)
        for form in openers:
            with self.subTest(form):
                view, steps = probes.opened(form, spread)
                self.assertNotIn("hole()", view)
                seen = next(step[1] for step in steps if step[0] == "expect")
                self.assertIn(f'"{seen}"', view)
                self.assertIn(["absent", "b"], steps[steps.index(["expect", seen]):])
                if ".constant(" not in form:
                    self.assertEqual(steps[:3], [["absent", seen], ["tap", "b"], ["expect", seen]])
                    self.assertEqual(steps[4:6], [["tap", "close"], ["absent", seen]])

    def test_only_a_changed_drawing_counts_as_an_effect(self):
        text, fill = {"kind": "text", "title": "a"}, {"kind": "fill", "foreground": "red"}
        with patch.object(sys, "path", [str(COVERAGE), *sys.path]):
            same = runpy.run_path(str(COVERAGE / "run"), run_name="coverage")["same_drawing"]
            for ordered in (False, True):
                self.assertTrue(same([text], [{**text, "identifier": "b"}], ordered))
                self.assertFalse(same([text], [{**text, "title": "b"}], ordered))
            self.assertFalse(same([text, fill], [text], True))

    def test_status_ranking_and_a_new_api(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        # A host from before it had menuStyle.
        host = Path(temp.name) / "swift-host"
        shutil.copytree(ROOT / "swift-host", host, ignore=shutil.ignore_patterns("__pycache__"))
        (host / "MenuStyles.swift").unlink()
        before, saved = self.measure(host)
        status = {form: verdict[0] for form, verdict in before["status"].items()}
        self.assertEqual({form for form, verdict in status.items() if verdict == "works"},
                         {".bold()", ".fontWeight(_:)", "Button(_:) {}", "Text(_:)", "Foundation names through SwiftUI", "ZStack {}",
                          ".resizable()"})
        self.assertEqual(status[".frame(maxWidth: .infinity)"], "partial")
        self.assertEqual(before["status"][".menuStyle(_:)"], ["missing", "not declared"])
        self.assertEqual(before["groups"]["held out"]["works"]["projects covered"], 1)
        self.assertIn(".menuStyle", [row["api"] for row in before["ranking"]])
        self.assertEqual(before["outside"]["frameworks"]["Combine"]["apps"], 1)
        views = host / "Views.swift"
        views.write_text(views.read_text() + "\npublic enum MenuStyle { case automatic }\n"
                         "extension View { public func menuStyle(_ mode: MenuStyle) -> some View { self } }\n")
        after, _ = self.measure(host)
        self.assertEqual(after["status"][".menuStyle(_:)"], ["partial", "compiles with no effect"])
        self.assertNotIn(".menuStyle", [row["api"] for row in after["ranking"]])

    def test_probes_use_the_app_around_them(self):
        """Tool bars need a navigation stack, named colors and images an asset catalog."""
        self.FORMS = ["Text(_:)", ".toolbar {}", "ToolbarItem(placement:) {}", "ToolbarItem(placement: .topBarTrailing)",
                      ".toolbar(_:, for:)", ".toolbar(for: .navigationBar)",
                      "Color(_:)", "Color().opacity(_:)", ".rotationEffect(.degrees(_:))", "Image(_:)"]
        status = self.measure(ROOT / "swift-host")[0]["status"]
        self.assertEqual({form: verdict[0] for form, verdict in status.items()},
                         {**dict.fromkeys(self.FORMS, "works"), "Image(_:)": "partial"})

    def test_probes_have_values_to_run_with(self):
        self.FORMS = ["LazyVGrid(columns:, spacing:) {}", ".strikethrough(_:, color:)", ".redacted(reason:)", ".clipShape(.rect(cornerRadius:))",
                      ".environment(_: \\.layoutDirection, _:)", "TimelineView(_:) {1}", "TimelineView(.periodic(from:, by:))", "Text(_:)"]
        for form, verdict in self.measure(ROOT / "swift-host")[0]["status"].items():
            self.assertNotEqual(verdict[0], "missing", (form, verdict))

    def test_a_batch_the_compiler_abandons_is_finished(self):
        with tempfile.TemporaryDirectory() as temp:
            folder = Path(temp)
            abandoned = '@MainActor enum A { @ViewBuilder var b: some View { Text("a").background(.blur(hole())) } }'
            (folder / "shared.swift").write_text(probes.PRELUDE)
            (folder / "p0000v0.swift").write_text("import SwiftUI\n" + abandoned)
            for number in range(1, 9):
                (folder / f"p{number:04d}v0.swift").write_text(f'import SwiftUI\n@MainActor let v{number} = Text("a").notThere{number}()\n')
            subprocess.run([sys.executable, "-B", COVERAGE / "compile.py", folder], check=True)
            errors = json.loads((folder / "errors.json").read_text())
        self.assertEqual({f"p{n:04d}v0" for n in range(9)} | {"zlast"}, set(errors))


if __name__ == "__main__":
    unittest.main()
