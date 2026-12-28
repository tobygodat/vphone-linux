"""Compile whole Swift files with preview declarations through the Linux CLI."""

import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "swift-host"))
import broken_previews  # noqa: E402

TOOLCHAIN = ["--docker"] if os.environ.get("VPHONE_TEST_SWIFT_DOCKER") == "1" else []
SCREEN = r'''
import SwiftUI

// #Preview { never closes
struct Screen: View {
    @State private var count = 0
    var body: some View {
        Text(#"#Preview { literal }"#)
        Button("Next") { count += 1 }
        Text("Page \(count)")
    }
}

@MainActor func previewOnly() -> Screen { fatalError("Ran the preview") }

#Preview {
    previewOnly()
}

/* #Preview { /* nested */ missing() } */
#Preview("Second") {
    VStack {
        Text("}")
        Screen()
    }
}

#Preview("With a type of its own") {
    struct Holder: View {
        @State var page = 1
        var body: some View { Screen() }
    }
    return Holder()
}
'''


class LeftOut(unittest.TestCase):
    def test_a_crash_after_the_errors_of_a_preview(self):
        with tempfile.TemporaryDirectory() as temp:
            self.check(Path(temp) / "Crash.swift")

    def check(self, source):
        source.write_text("#Preview { Missing() }\n")
        crash = "error: compile command failed due to signal 11 (use -v to see invocation)\n"
        with mock.patch.object(broken_previews, "blocks", return_value=[(0, 22, [0, 23])]):
            texts, notes = broken_previews.without(None, f"{source}:1:12: error: cannot find 'Missing' in scope\n{crash}", [source], {}, source.parent)
            self.assertEqual((texts, notes), ({source: " " * 22 + "\n"}, [f"#Preview left out: {source}:1: cannot find 'Missing' in scope"]))
            self.assertEqual(broken_previews.without(None, crash, [source], {}, source.parent), ({}, []))


@unittest.skipUnless(TOOLCHAIN or shutil.which("swiftc"), "needs Swift or VPHONE_TEST_SWIFT_DOCKER=1")
class SwiftDeclarations(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.base = Path(temp.name)
        archive = cls.base / "runner.tar.gz"
        subprocess.run([ROOT / "tools/package-runner.sh", "--linux-only", archive], check=True)
        subprocess.run(["tar", "xzf", archive], cwd=cls.base, check=True)

    def compile_screen(self, source, steps, status=0, *, view="Screen"):
        work = self.base / self._testMethodName
        work.mkdir(exist_ok=True)
        file = work / "Screen.swift"
        file.write_text(source)
        (work / "checks.json").write_text(json.dumps({"screen": steps}))
        entry = ["--view", view] if view else []
        result = subprocess.run(
            [self.base / "vphone", "swift", *TOOLCHAIN, file, *entry, "--checks", "checks.json", "--json"],
            cwd=work, env=dict(os.environ, XDG_CACHE_HOME=str(self.base / "cache")),
            capture_output=True, text=True, check=False,
        )
        self.assertEqual(result.returncode, status, result.stdout + result.stderr)
        self.assertEqual(file.read_bytes(), source.encode())
        return json.loads(result.stdout)

    def test_previews_do_not_run(self):
        steps = [["expect", "#Preview { literal }"], ["tap", "Next"], ["expect", "Page 1"]]
        self.assertEqual(self.compile_screen(SCREEN, steps)["build"], "built")
        self.assertEqual(self.compile_screen(SCREEN, steps)["build"], "hit")
        changed = SCREEN.replace("count += 1", "count += 2")
        failed = self.compile_screen(changed, steps, status=1)
        self.assertEqual(failed["build"], "built")
        self.assertEqual(failed["first_failure"]["failed_step"], 3)
        self.assertIn("Page 2", failed["first_failure"]["error"])

    def test_a_preview_may_have_state(self):
        source = SCREEN + """
#Preview("State") {
    @Previewable @State var name = "Ada"
    @Previewable @State var isOn: Bool = false
    @Previewable @FocusState var isFocused: Bool
    @Previewable let size: CGFloat = 20
    let range = 0.0...2
    VStack(spacing: size) {
        TextField("Name", text: $name).focused($isFocused)
        Toggle("On", isOn: $isOn)
        Button("Turn") { isOn.toggle() }
        Text("\\(range.upperBound)")
    }
}
#Preview {
    @Previewable @State var name = previewOnly()
    return name
}
"""
        self.compile_screen(source, [["expect", "Page 0"]])
        for wrong, message in ((source.replace("Bool = false", "Bool = 3"), "cannot convert value of type 'Int' to specified type 'Bool'"),
                               (source.replace("$isOn", "$isOff"), "cannot find '$isOff' in scope")):
            with self.subTest(message=message):
                warning, = self.compile_screen(wrong, [["expect", "Page 0"]])["warnings"]
                self.assertIn(message, warning)

    def test_plugin_change_invalidates_cache(self):
        steps = [["expect", "Page 0"]]
        self.assertEqual(self.compile_screen(SCREEN, steps)["build"], "built")
        plugin = self.base / "swift-host/preview_macro.py"
        self.addCleanup(plugin.write_bytes, plugin.read_bytes())
        with plugin.open("a") as stream:
            stream.write("\n")
        self.assertEqual(self.compile_screen(SCREEN, steps)["build"], "built")

    def test_a_broken_preview_is_left_out_and_named(self):
        self.assertNotIn("warnings", self.compile_screen(SCREEN, [["expect", "Page 0"]]))
        two = SCREEN + """
#Preview("é") { Text("}"); MissingPreview(); MissingToo() }; struct After: View { var body: some View { Text("After") } }
#if DEBUG || os(iOS)
#Preview {
    Text(7)
}
#endif
"""
        line = SCREEN.count("\n") + 2
        for build in ("built", "hit"):
            result = self.compile_screen(two, [["expect", "After"]], view="After")
            self.assertEqual(result["build"], build)
            first, second = result["warnings"]
            self.assertRegex(first, rf"^#Preview left out: \S+/Screen\.swift:{line}: cannot find 'MissingPreview' in scope$")
            self.assertRegex(second, rf"^#Preview left out: \S+/Screen\.swift:{line + 3}: .*cannot convert value")
        self.assertNotIn("warnings", self.compile_screen(two.replace("MissingPreview(); MissingToo()", "").replace("Text(7)", 'Text("7")'),
                                                         [["expect", "After"]], view="After"))

    def test_broken_previews_in_several_files(self):
        """The files are compiled side by side, and an edit keeps the objects of the others."""
        work = self.base / self._testMethodName
        work.mkdir()
        (work / "checks.json").write_text(json.dumps({"screen": [["expect", "Page 0"]]}))
        (work / "Screen.swift").write_text(SCREEN + "\n#Preview { MissingPreview() }\n")
        for n in range(3):
            (work / f"Part{n}.swift").write_text(f"import SwiftUI\nstruct Part{n}: View {{ var body: some View {{ Text(\"{n}\") }} }}\n#Preview {{ Missing{n}() }}\n")
        def built(status=0):
            result = subprocess.run([self.base / "vphone", "swift", *TOOLCHAIN, *sorted(work.glob("*.swift")), "--view", "Screen", "--checks", "checks.json", "--json"],
                                    cwd=work, env=dict(os.environ, XDG_CACHE_HOME=str(self.base / "cache")), capture_output=True, text=True, check=False)
            self.assertEqual(result.returncode, status, result.stdout + result.stderr)
            return json.loads(result.stdout)
        self.assertEqual(sorted(w.split("'")[1] for w in built()["warnings"]), ["Missing0", "Missing1", "Missing2", "MissingPreview"])
        part = work / "Part1.swift"
        good = part.read_text().replace("Missing1", "Part1")
        part.write_text(good)
        self.assertEqual(len(built()["warnings"]), 3)
        part.write_text(good + "func broken() { missingAppCode() }\n")
        self.assertIn("cannot find 'missingAppCode'", built(status=2)["error"])

    def test_preview_and_app_errors_still_fail_compilation(self):
        self.compile_screen(SCREEN, [["expect", "Page 0"]])
        for source, message in (
            (SCREEN + "\n#Preview {", "to match this opening '{'"),
            (SCREEN + "\n#Preview { MissingPreview() }\nfunc broken() { missingAppCode() }", "cannot find 'missingAppCode'"),
            (SCREEN + "\nfunc nested() { #Preview { Screen() } }", "file scope"),
            (SCREEN + "\n#OtherMacro { Screen() }", "no macro named 'OtherMacro'"),
            (SCREEN + "\nfunc broken() { missingAppCode() }", "cannot find 'missingAppCode'"),
        ):
            with self.subTest(message=message):
                result = self.compile_screen(source, [["expect", "Page 0"]], status=2)
                self.assertIn(message, result["error"])

    def test_hints_preserve_actions_and_input(self):
        source = r"""
import SwiftUI

struct Screen: View {
    @State private var draft = ""
    @State private var submitted = ""
    var body: some View {
        TextField("Code", text: $draft)
            .textFieldStyle(RoundedBorderTextFieldStyle())
            .autocapitalization(.none)
            .frame(maxWidth: 240)
        Button(action: { submitted = draft }) {
            Text("Send").frame(maxWidth: .infinity)
        }
        Text("Sent: \(submitted)")
    }
}

#Preview { Screen() }

@main struct FormApp: App {
    var body: some Scene { WindowGroup { Screen() } }
}
"""
        steps = [["enter", "Code", "mIxEd"], ["tap", "Send"], ["expect", "Sent: mIxEd"]]
        summary = self.compile_screen(source, steps, view=None)
        trace = json.loads((Path(summary["output"]) / "0001/trace.json").read_text())
        field, button, _ = trace["frames"][-1]["tree"]
        self.assertEqual(field["textFieldStyle"], "roundedBorder")
        self.assertEqual(field["autocapitalization"], "none")
        self.assertEqual([step[3] for step in field["steps"] if step[0] == "limits"], [240])
        self.assertEqual([step[3] for step in button["steps"] if step[0] == "limits"], ["infinity"])

    def test_only_the_rounded_text_field_style_draws_a_border(self):
        source = """import SwiftUI
struct Screen: View {
    @State private var text = ""
    var body: some View {
        NavigationStack {
            VStack {
                TextField("Rounded", text: $text).textFieldStyle(.roundedBorder)
                TextField("Plain", text: $text).textFieldStyle(.plain)
                TextField("Automatic", text: $text).textFieldStyle(.automatic)
                TextField("Named", text: $text).textFieldStyle(PlainTextFieldStyle())
            }
            .toolbar { ToolbarItem(placement: .topBarPinnedTrailing) { Button("Pinned") {} }.sharedBackgroundVisibility(.hidden) }
        }
    }
}
@main struct FormApp: App { var body: some Scene { WindowGroup { Screen() } } }
"""
        summary = self.compile_screen(source, [["expect", "Plain"], ["tap", "Pinned"]], view=None)
        trace = json.loads((Path(summary["output"]) / "0001/trace.json").read_text())
        def fields(nodes):
            for node in nodes:
                if node["kind"] == "field":
                    yield node["title"], node.get("textFieldStyle")
                yield from fields(node.get("children", ()))
        self.assertEqual(dict(fields(trace["frames"][-1]["tree"])), {
            "Rounded": "roundedBorder", "Plain": None, "Automatic": None, "Named": None,
        })


if __name__ == "__main__":
    unittest.main()
