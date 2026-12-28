"""Drive the public JSON-lines interface using only Swift screen replies."""

import json
import os
import platform
import select
import shutil
import subprocess
import tempfile
import unittest
from contextlib import contextmanager
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SWIFT = [ROOT / "vphone", "swift"]
KIT = sorted((ROOT / "swift-host/examples/TrailKit").glob("*.swift"))
PRESS = ROOT / "swift-host/fixtures/Press.swift"


@unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
class SwiftExplore(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        tmp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(tmp.cleanup)
        cls.base = Path(tmp.name)
        cls.env = dict(os.environ, XDG_CACHE_HOME=str(cls.base / "cache"))

    def setUp(self):
        self.work = self.base / self._testMethodName
        self.work.mkdir()
        self.record = self.work / "my checks.json"

    def invoke(self, *args, data=b"", status=0):
        run = subprocess.run(args, cwd=self.work, env=self.env, input=data, capture_output=True, timeout=120)
        self.assertEqual(run.returncode, status, run.stdout + run.stderr)
        return [json.loads(line) for line in run.stdout.splitlines()]

    @contextmanager
    def session(self, *args):
        with subprocess.Popen(args, cwd=self.work, env=self.env, stdin=subprocess.PIPE,
                              stdout=subprocess.PIPE, bufsize=0) as app:
            def read(*step):
                if step:
                    app.stdin.write(json.dumps(step).encode() + b"\n")
                self.assertTrue(select.select([app.stdout], [], [], 90)[0], "no screen reply")
                return json.loads(app.stdout.readline())

            try:
                yield read
            finally:
                app.stdin.close()
            app.wait(timeout=10)

    def test_discover_rows_and_record(self):
        command = [*SWIFT, "explore", *KIT]
        note = '"\\\t\n<&>\u2028\u0000雪'
        with self.session(*command, "--record", self.record) as act, self.session(*command) as other:
            start = act()
            self.assertEqual(start, other())
            fields = [i for i in start["items"] if i["kind"] == "field"]
            self.assertEqual(len({i["target"] for i in fields}), 3)
            self.assertEqual(len({i["title"] for i in fields}), 1)
            field = fields[0]
            updated = act(field["action"], field["target"], note)
            reverse, = [i for i in updated["items"] if i["title"] == "Reverse order"]
            moved = act(reverse["action"], reverse["target"])
            last = [i for i in moved["items"] if i["kind"] == "field"][-1]
            self.assertEqual((last["target"], last["value"]), (field["target"], note))
            self.assertTrue(act("value", last["target"], note)["ok"])
            log, = [i for i in moved["items"] if i["title"] == "Log" and not i["disabled"]]
            logged = act(log["action"], log["target"])
            receipt, = [i for i in logged["items"] if note in i["title"]]
            self.assertTrue(act("expect", receipt["title"])["ok"])
            self.assertTrue(other("value", field["target"], "")["ok"])
            self.assertFalse(self.record.exists())
        summary, = self.invoke(*SWIFT, *KIT, "--checks", self.record, "--json")
        self.assertTrue(summary["ok"])
        self.assertEqual(json.loads(self.record.read_bytes())["Recording"][0], ["enter", field["target"], note])

    def test_enabled_field_and_explicit_wait(self):
        start, = self.invoke(*SWIFT, "explore", PRESS)
        entry, result = [i for i in start["items"] if i["kind"] == "field"]
        self.assertEqual(entry["action"], "enterEnabled")
        self.assertTrue(result["disabled"])
        self.assertIsNone(result["target"])
        self.assertNotIn("action", result)
        steps = [[entry["action"], entry["target"], "A"], ["tap", "Print proof"], ["expect", "Queued"]]
        for check, status in [(["expect", "Printed"], 1), (["eventually", "Printed", "20"], 1),
                              (["eventually", "Printed", "2000"], 0)]:
            data = b"".join(json.dumps(s).encode() + b"\n" for s in [*steps, check])
            replies = self.invoke(*SWIFT, "explore", PRESS, "--record", self.record, data=data, status=status)
            last = replies[4]
            self.assertEqual((last["step"], last["ok"]), (4, not status))
            self.assertEqual("waited_ms" in last, check[0] == "eventually")
            self.assertEqual(self.record.exists(), not status)
            if status:
                self.assertIn("Queued", last["error"])
        self.assertEqual(json.loads(self.record.read_bytes()), {"Recording": [*steps, check]})

    def test_first_error_stops_and_never_exports(self):
        for step, status, reason in [
            (b'["enter","Title","A"]', 1, "found 2"),
            (b'["tap","Reset press"]', 1, "disabled"),
            (b'["tap","Missing"]', 1, "found 0"),
            (b'["absent","Draft"]', 1, "absent"),
            (b'["eventually","Draft","60001"]', 2, "60000"),
            (b'["swipe","Draft"]', 2, "invalid operation"),
            (b'["tap","\\ud800"]', 2, "surrogates"),
            (b" " * 32769, 2, "32 KiB"),
        ]:
            data = b'["expect","Draft"]\n' + step + b'\n["expect","Draft"]\n'
            start, passed, failed = self.invoke(*SWIFT, "explore", PRESS, "--record", self.record,
                                                 data=data, status=status)
            self.assertEqual((start["step"], passed["step"]), (0, 1))
            self.assertIn(reason, failed["error"])
            self.assertFalse(self.record.exists())
        self.invoke(*SWIFT, "explore", PRESS, "--record", self.record, data=b'["absent","A"]\n', status=2)
        self.assertFalse(self.record.exists())
        self.record.write_bytes(b"existing")
        self.invoke(*SWIFT, "explore", PRESS, "--record", self.record, status=2)
        self.assertEqual(self.record.read_bytes(), b"existing")

    def test_title_id_collisions_and_stale_source(self):
        source = self.work / "Screen.swift"
        source.write_text(r'''import SwiftUI
struct Screen: View {
    @State var open = false
    var body: some View {
        Button("é") {}
        Button(open ? "Close" : "Open") { open.toggle() }.accessibilityIdentifier("e\u{301}")
        Text("Open")
    }
}
''')
        command = [*SWIFT, "explore", source, "--view", "Screen", "--record", self.record]
        with self.session(*command) as act:
            first, second, _ = act()["items"]
            self.assertIsNone(first["target"])
            self.assertEqual(second["target"], "Open")
            updated = act(second["action"], second["target"])
            self.assertEqual(updated["items"][1]["target"], "Close")
            self.assertIn("found 0", act("tap", second["target"])["error"])
        with self.session(*command) as act:
            act()
            source.write_text(source.read_text() + "\n")
            self.assertIn("Stale", act("expect", "Open")["error"])
        self.assertFalse(self.record.exists())

    def test_changing_prefix_is_not_a_recording(self):
        source = self.work / "Changing.swift"
        source.write_text(r'''import Glibc
import SwiftUI
struct Changing: View {
    var body: some View {
        Text("Process \(getpid())")
        Text("Ready")
    }
}
''')
        _, error = self.invoke(*SWIFT, "explore", source, "--view", "Changing", "--record", self.record,
                               data=b'["expect","Ready"]\n', status=2)
        self.assertIn("Stale screen", error["error"])
        self.assertFalse(self.record.exists())

    @unittest.skipUnless(platform.machine() in ("x86_64", "aarch64"), "packing needs x86-64 or Arm64 Linux")
    def test_worker_discovers_and_replays_without_toolchain(self):
        self.invoke(*SWIFT, "--demo", "--pack", "app.tar.xz", "--json")
        subprocess.run(["tar", "xf", "app.tar.xz"], cwd=self.work, check=True)
        (self.work / "python3").symlink_to(shutil.which("python3"))
        self.env = {"PATH": str(self.work), "TMPDIR": str(self.work)}
        worker = self.work / "vphone-check/run"
        with self.session(worker, "explore", "--record", self.record) as act:
            items = act()["items"]
            field, = [i for i in items if i.get("action") == "enter"]
            checkout, = [i for i in items if i["title"] == "Place order"]
            self.assertTrue(checkout["disabled"])
            screen = act(field["action"], field["target"], "Robin")
            enabled, = [i for i in screen["items"] if i.get("target") == checkout["target"]]
            self.assertFalse(enabled["disabled"])
            act(enabled["action"], enabled["target"])
            self.assertTrue(act("expect", "For Robin")["ok"])
        result, = self.invoke(worker, "--checks", self.record, "--json")
        self.assertTrue(result["ok"])
