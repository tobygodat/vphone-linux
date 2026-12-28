"""Compile whole Swift files with preview declarations through the Linux CLI."""

import json
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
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
'''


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

    def test_a_builder_with_only_an_empty_view_keeps_its_type(self):
        source = """import SwiftUI
struct Card<Content: View, Footer: View>: View {
    let title: String
    let content: Content
    let footer: Footer
    init(_ title: String, @ViewBuilder content: () -> Content, @ViewBuilder footer: () -> Footer) {
        self.title = title
        self.content = content()
        self.footer = footer()
    }
    var body: some View {
        VStack {
            Text(title)
            content
            if Footer.self == EmptyView.self { Text("\\(title) has no footer") } else { footer }
        }
    }
}
extension Card where Footer == EmptyView {
    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.init(title, content: content) { EmptyView() }
    }
}
extension Card where Content == EmptyView, Footer == EmptyView {
    init(_ title: String) {
        self.init(title, content: { EmptyView() }, footer: { EmptyView() })
    }
}
struct Screen: View {
    @State private var on = false
    var body: some View {
        VStack {
            Card("Bare")
            Card("Middle") { Text("Inside") }
            Card("Full") { if on { Text("On") } else { EmptyView() } } footer: { Text("End"); EmptyView() }
            Button("Switch") { on.toggle() }
        }
    }
}
"""
        self.compile_screen(source, [
            ["expect", "Bare has no footer"], ["expect", "Middle has no footer"], ["expect", "Inside"], ["expect", "End"],
            ["absent", "Full has no footer"], ["absent", "On"], ["tap", "Switch"], ["expect", "On"]])

    def test_previews_do_not_run(self):
        steps = [["expect", "#Preview { literal }"], ["tap", "Next"], ["expect", "Page 1"]]
        self.assertEqual(self.compile_screen(SCREEN, steps)["build"], "built")
        self.assertEqual(self.compile_screen(SCREEN, steps)["build"], "hit")
        changed = SCREEN.replace("count += 1", "count += 2")
        failed = self.compile_screen(changed, steps, status=1)
        self.assertEqual(failed["build"], "built")
        self.assertEqual(failed["first_failure"]["failed_step"], 3)
        self.assertIn("Page 2", failed["first_failure"]["error"])

    def test_plugin_change_invalidates_cache(self):
        steps = [["expect", "Page 0"]]
        self.assertEqual(self.compile_screen(SCREEN, steps)["build"], "built")
        plugin = self.base / "swift-host/preview_macro.py"
        self.addCleanup(plugin.write_bytes, plugin.read_bytes())
        with plugin.open("a") as stream:
            stream.write("\n")
        self.assertEqual(self.compile_screen(SCREEN, steps)["build"], "built")

    def test_preview_and_app_errors_still_fail_compilation(self):
        self.compile_screen(SCREEN, [["expect", "Page 0"]])
        for source, message in (
            (SCREEN + "\n#Preview {", "to match this opening '{'"),
            (SCREEN + "\n#Preview { MissingPreview() }", "cannot find 'MissingPreview'"),
            (SCREEN + "\n#Preview { Text(7) }", "cannot convert value"),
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


if __name__ == "__main__":
    unittest.main()
