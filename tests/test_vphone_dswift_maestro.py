"""Run with Linux Swift 6 and PyYAML."""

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
CLI = ROOT / "vphone"
EXAMPLES = ROOT / "swift-host/examples"
sys.path.insert(0, str(ROOT / "swift-host/maestro"))
import flow  # noqa: E402

try:
    import yaml  # noqa: F401
except ImportError:
    yaml = None

APP = """import SwiftUI

@main struct BoxApp: App { var body: some Scene { WindowGroup { Box() } } }

struct Box: View {
    @State private var status = "Draft"
    @State private var note = ""
    @State private var other = ""
    @State private var flag = false
    @State private var count = 0
    @State private var amount = 0.0
    @FocusState private var editing: Bool

    var body: some View {
        NavigationStack {
            VStack {
                Text(status)
                Button("Send") {
                    status = "Sending"
                    Task { try? await Task.sleep(for: .milliseconds(700)); status = "Sent" }
                }.accessibilityIdentifier("com.app/send")
                TextField("Note", text: $note)
                TextField("Other", text: $other)
                TextField("Amount", value: $amount, format: .currency(code: "USD").locale(Locale(identifier: "en_US")))
                    .focused($editing)
                if editing { Button("Done") { editing = false } }
                Toggle("Flag", isOn: $flag)
                Button("Add") { count += 1 }
                Text("Count \\(count)")
                Text("Two\\nlines")
                Button("Crash") { fatalError("boom") }
                Button("Locked") {}.disabled(true)
                VStack { Text("One"); Text("Last") }.accessibilityIdentifier("group")
                NavigationLink("More") { TextField("Note", text: $note) }
            }.navigationTitle("Box")
        }
    }
}
"""

GOOD = """
- launchApp
- tapOn: {id: send}
- assertNotVisible: Sending
- assertVisible: sent
- tapOn: Note
- inputText: hello
- assertVisible: {text: hello, focused: true}
- tapOn: Add
- inputText: " you"
- assertVisible: hello you
- assertVisible: Note
- eraseText: 4
- assertVisible: hello
- assertNotVisible: hell
- tapOn: Amount
- eraseText
- inputText: "12.5"
- tapOn: Done
- assertVisible: "$12.50"
- assertVisible: Two lines
- assertVisible: Two.*
- assertVisible: {text: Flag, checked: false}
- tapOn: Flag
- assertVisible: {text: Flag, checked: true}
- assertVisible: {text: Locked, enabled: false}
- tapOn: Locked
- assertVisible: {id: group, index: -1, text: Last}
- repeat: {times: 3, commands: [{tapOn: Add}]}
- repeat: {while: {notVisible: Count 7}, commands: [{tapOn: Add}]}
- tapOn: {text: Add, repeat: 2}
- tapOn: {text: Nope, optional: true}
- retry: {maxRetries: 1, commands: [{assertVisible: Count 9}]}
- runFlow: {when: {platform: Android}, commands: [{openLink: "app://x"}]}
- tapOn: More
- back
- assertVisible: Box
- launchApp
- assertVisible: Draft
"""


@unittest.skipUnless(yaml, "needs PyYAML")
class ReadTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.dir = Path(temp.name)

    def write(self, commands, name="flow.yaml", config="appId: com.example"):
        path = self.dir / name
        path.write_text(f"{config}\n---\n{commands}\n")
        return path

    def load(self, commands, **env):
        (steps,) = flow.load(self.write(commands), env).values()
        return steps

    def problems(self, commands, **env):
        with self.assertRaises(flow.FlowError) as caught:
            self.load(commands, **env)
        return str(caught.exception).splitlines()[1:]

    def test_unsupported_commands_name_the_line(self):
        for command, reason in {
            "openLink: https://example.com": "openLink is not supported",
            "assertVisble: x": "assertVisble is not supported",
            "swipe: {direction: LEFT}": "swipe LEFT is not supported",
            "tapOn: {point: '50%,50%'}": "tapOn option 'point' is not supported",
            "tapOn: {text: a, below: b}": "tapOn option 'below' is not supported",
            "tapOn: {text: a, unknown: b}": "tapOn option 'unknown' is not supported",
            "launchApp: {arguments: {a: b}}": "launchApp option 'arguments' is not supported",
            "launchApp: com.other": "names another app",
            "pressKey: Home": "pressKey Home is not supported",
            "inputText: ${1 + 1}": "inputText uses JavaScript",
            "inputText: ${WHO}": "Pass -e WHO=VALUE",
            "tapOn:": "tapOn has an empty value",
            "extendedWaitUntil: {visible: a, timeout: soon}": "needs a whole number",
            "repeat: {times: 2, commands: [{openLink: x}]}": "openLink is not supported",
            "runFlow: missing.yaml": "no such file",
            "runFlow: flow.yaml": "calls itself",
        }.items():
            with self.subTest(command):
                (problem,) = self.problems(f"- launchApp\n- {command}")
                self.assertTrue(problem.startswith("flow.yaml:4: "), problem)
                self.assertIn(reason, problem)

    def test_reports_every_problem_and_the_subflow(self):
        self.write("- back\n- travel: x", "sub.yaml")
        self.assertEqual(self.problems("- setLocation: x\n- runFlow: sub.yaml"),
                         ["flow.yaml:3: setLocation is not supported", "sub.yaml:4: travel is not supported"])

    def test_variables(self):
        self.write("- inputText: ${A} ${B}", "sub.yaml", "appId: x\nenv:\n  B: ${B || 'inner'}")
        steps = self.load("- runFlow: {file: sub.yaml, env: {A: '${A}!'}}\n- inputText: ${A} \\${A}", A="1")
        self.assertEqual([step["text"] for step in steps], ["1! inner", "1 ${A}"])
        with mock.patch.dict(os.environ, MAESTRO_WHO="shell"):
            self.assertEqual(self.load("- inputText: ${MAESTRO_WHO} ${maestro.platform}")[0]["text"], "shell ios")

    def test_conditions_known_in_advance(self):
        for condition, runs in {"platform: iOS": True, "platform: Android": False, "'true': \"${A == 'x'}\"": True,
                                "'true': \"${A != 'x'}\"": False, "'true': '0'": False}.items():
            with self.subTest(condition):
                (step,) = self.load(f"- runFlow: {{when: {{{condition}}}, commands: [{{tapOn: a}}]}}", A="x")
                self.assertEqual(step["op"], "tap" if runs else "skip")

    def test_yaml_words_stay_text(self):
        self.assertEqual([step["selector"]["text"] for step in self.load("- tapOn: No\n- tapOn: 007")], ["No", "007"])

    def test_rejects_files_that_are_not_flows(self):
        for text in ("- tapOn: a\n", "appId: x\n", "appId: x\n---\n{a: [\n", "url: https://a\n---\n- back\n"):
            path = self.dir / "flow.yaml"
            path.write_text(text)
            with self.subTest(text), self.assertRaisesRegex(flow.FlowError, "flow.yaml"):
                flow.load(path)

    def test_missing_parser_says_how_to_install(self):
        with mock.patch.dict(sys.modules, yaml=None), self.assertRaisesRegex(ValueError, "apt install python3-yaml"):
            flow.load(self.write("- back"))


@unittest.skipUnless(yaml and shutil.which("swiftc"), "needs PyYAML and Swift on PATH")
class RunTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.dir = Path(temp.name)
        cls.app = cls.dir / "Box.swift"
        cls.app.write_text(APP)

    def run_flow(self, commands, *options, code=0, app=None):
        folder = Path(tempfile.mkdtemp(dir=self.dir))
        checks = folder / "flow.yaml"
        checks.write_text(f"appId: com.example\n---\n{commands}\n")
        return self.check(app or self.app, checks, *options, code=code, output=folder / "out")

    def check(self, app, checks, *options, code, output):
        result = subprocess.run([CLI, "swift", app, "--checks", checks, "--output", output, "--json", *options],
                                capture_output=True, text=True)
        self.assertEqual(result.returncode, code, result.stdout + result.stderr)
        self.output = output / "swift-host"
        if code == 2:
            self.assertFalse(self.output.exists())
            return json.loads(result.stdout)
        report = json.loads((self.output / "report.json").read_text())
        subprocess.run([ROOT / "swift-host/replay", output], check=True, capture_output=True)
        return report["results"] if len(report["results"]) > 1 else report["results"][0]

    def test_example(self):
        for options, name in ((), "Mara"), (("-e", "BUYER=Ari"), "Ari"):
            result = self.check(EXAMPLES / "Market.swift", EXAMPLES / "market.yaml", *options, code=0,
                                output=self.dir / name)
            self.assertEqual(result["name"], "Order two boxes")
            self.assertEqual(result["steps"][1], ["maestro", "market.yaml:8", 'assertVisible "The garden box"'])
            self.assertEqual(len(result["frames"]), len(result["steps"]) + 1)
            self.assertIn(f"For {name}", (self.output / "0001" / result["frames"][-1]).read_text())

    def test_good_flow(self):
        result = self.run_flow(GOOD, "--timeout", "20")
        self.assertTrue(result["ok"])
        self.assertEqual(result["completed"], len(result["steps"]))
        notes = {note["command"]: note["note"] for note in result["notes"]}
        self.assertIn("disabled", notes['tapOn "Locked"'])
        self.assertIn("Optional", notes['tapOn "Nope"'])
        self.assertIn("does nothing", notes["back"])

    def test_enter_submits_the_field(self):
        app = self.dir / "Submit.swift"
        app.write_text("""import SwiftUI

@main struct SubmitApp: App { var body: some Scene { WindowGroup { Search() } } }

struct Search: View {
    @State private var term = ""
    @State private var notes = ""
    @State private var found = "Nothing"
    var body: some View {
        VStack {
            TextField("Term", text: $term).onSubmit { found = "Found \\(term)" }
            TextField("Notes", text: $notes, axis: .vertical).onSubmit { found = "Never" }
            Text(found)
            Text("\\(notes.count) letters")
        }
    }
}
""")
        result = self.run_flow("""- launchApp
- pressKey: Enter
- assertVisible: Nothing
- tapOn: Term
- inputText: tea
- pressKey: Enter
- assertVisible: Found tea
- tapOn: Notes
- inputText: a
- pressKey: Enter
- inputText: b
- assertVisible: 3 letters
- assertVisible: Found tea""", app=app)
        self.assertTrue(result["ok"])

    def test_wrong_flows_fail_at_their_line(self):
        for command, error in {
            "inputText: a": "tap a text field first",
            "eraseText": "tap a text field first",
            "back": "no Back button",
            "extendedWaitUntil: {visible: Nope, timeout: 100}": "no such element. Visible:",
            "extendedWaitUntil: {visible: Draf, timeout: 100}": "no such element",
            "extendedWaitUntil: {visible: {text: Draft, id: group}, timeout: 100}": "no such element",
            "extendedWaitUntil: {visible: {text: Locked, enabled: true}, timeout: 100}": "no such element",
            "extendedWaitUntil: {visible: {text: Add, index: 1}, timeout: 100}": "no such element",
            "extendedWaitUntil: {notVisible: Draft, timeout: 100}": "still visible",
            "tapOn: Crash": "the app exited with",
            "runFlow: {commands: [stopApp, {tapOn: {text: Add, optional: true}}]}": "the app is not running",
            "runFlow: {commands: [{tapOn: Note}, {tapOn: More}, {inputText: x}]}": "the screen changed",
            "runFlow: {commands: [{tapOn: Amount}, {tapOn: Done}, {inputText: x}]}": "no text field has the focus",
            "runFlow: {commands: [{tapOn: Note}, hideKeyboard, {inputText: x}]}": "tap a text field first",
            "retry: {commands: [{extendedWaitUntil: {visible: '(bad', timeout: 50}}]}": "no such element",
        }.items():
            with self.subTest(command):
                result = self.run_flow(f"- launchApp\n- {command}", code=1)
                self.assertFalse(result["ok"])
                self.assertEqual(result["failed_step"], len(result["steps"]))
                self.assertEqual(result["steps"][-1][:2], ["maestro", "flow.yaml:4"])
                self.assertTrue(result["error"].startswith("flow.yaml:4 "), result["error"])
                self.assertIn(error, result["error"])

    def test_unsupported_command_stops_before_the_build(self):
        broken = self.dir / "Broken.swift"
        broken.write_text("this is not Swift")
        summary = self.run_flow("- launchApp\n- openLink: x", code=2, app=broken)
        self.assertIn("flow.yaml:4: openLink is not supported", summary["error"])

    def test_folder_runs_every_flow(self):
        folder = self.dir / "flows"
        folder.mkdir()
        for name, command in {"a": "assertVisible: Draft", "b": "back", "config": "nonsense"}.items():
            (folder / f"{name}.yaml").write_text(f"appId: x\n---\n- {command}\n")
        results = self.check(self.app, folder, code=1, output=self.dir / "folder")
        self.assertEqual([(r["name"], r["ok"]) for r in results], [("a", True), ("b", False)])

    def test_json_checks_do_not_load_the_reader(self):
        fake = self.dir / "fake"
        fake.mkdir()
        (fake / "yaml.py").write_text("raise SystemExit('loaded')")
        (fake / "flow.py").write_text("raise SystemExit('loaded')")
        checks = self.dir / "checks.json"
        checks.write_text('{"a": [["expect", "Draft"]]}')
        with mock.patch.dict(os.environ, PYTHONPATH=str(fake)):
            self.assertTrue(self.check(self.app, checks, code=0, output=self.dir / "json")["ok"])


if __name__ == "__main__":
    unittest.main()
