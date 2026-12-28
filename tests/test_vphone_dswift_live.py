"""Observe real callbacks, replies and child lifetimes through the public shell interface."""

import json
import os
import platform
import select
import shutil
import signal
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SWIFT = [ROOT / "vphone", "swift"]
PRESS = ROOT / "swift-host/fixtures/Press.swift"
SOURCE = r'''import Glibc
import SwiftUI

func log(_ event: String) {
    let file = fopen(getenv("LEDGER"), "a")!
    fputs("\(getpid()) \(event)\n", file)
    fclose(file)
    print(#"{"step":0,"ok":true}"#)
    print(String(repeating: "!", count: 100000))
    _ = write(2, "done\n", 5)
}

@main struct Meter: App {
    init() {
        log("launch")
        if getenv("BLOCK_START") != nil { sleep(60) }
        if getenv("FAIL_EXIT") != nil { atexit { _exit(17) } }
        if getenv("BLOCK_EXIT") != nil { atexit { sleep(60) } }
    }
    var body: some Scene { WindowGroup { Counter() } }
}

struct Counter: View {
    @State var n = 0
    var body: some View {
        Text("Count \(n)")
        Button(access(getenv("MARKER"), F_OK) == 0 ? "Changed" : "Add") {
            log("add")
            n += 1
        }.accessibilityIdentifier("plus")
        Button("Crash") { raise(SIGKILL) }
        Button("Block") { log("blocked"); sleep(60) }
    }
}
'''


@unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
class LiveTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.base = Path(temp.name)
        cls.source = cls.base / "Meter.swift"
        cls.source.write_text(SOURCE)

    def setUp(self):
        self.work = self.base / self._testMethodName
        self.work.mkdir()
        self.record = self.work / "checks.json"
        self.ledger = self.work / "ledger"
        self.marker = self.work / "marker"
        self.env = dict(os.environ, LEDGER=str(self.ledger), MARKER=str(self.marker), VPHONE_REBUILD="1",
                        XDG_CACHE_HOME=str(self.base / "cache"), TMPDIR=str(self.work))
        self.command = [*SWIFT, "explore", "--live", self.source]

    def tearDown(self):
        if self.ledger.exists():
            for line in self.ledger.read_text().splitlines():
                self.assertFalse(Path("/proc", line.split()[0]).exists(), line)
        self.assertFalse(list(self.work.glob("swift-explore-*")))

    def run_lines(self, command, data, status):
        result = subprocess.run(command, env=self.env, cwd=self.work, input=data, capture_output=True,
                                timeout=90, check=False)
        self.assertEqual(result.returncode, status, (result.stderr, result.stdout[-1000:]))
        return [json.loads(line) for line in result.stdout.splitlines()]

    def start(self, *options):
        proc = subprocess.Popen([*self.command, *options], env=self.env, cwd=self.work, stdin=subprocess.PIPE,
                                stdout=subprocess.PIPE, bufsize=0)
        self.addCleanup(proc.stdout.close)
        self.addCleanup(proc.stdin.close)
        self.addCleanup(proc.wait, 10)
        self.addCleanup(proc.terminate)
        return proc

    def screen(self, proc, *step):
        if step:
            proc.stdin.write(json.dumps(step).encode() + b"\n")
        self.assertTrue(select.select([proc.stdout], [], [], 60)[0])
        return json.loads(proc.stdout.readline())

    def test_two_sessions_once_each_and_fresh_replay(self):
        a = self.start("--record", self.record)
        initial = self.screen(a)
        b = self.start()
        self.assertEqual(initial, self.screen(b))
        first, second = [line.split()[0] for line in self.ledger.read_text().splitlines()]
        self.assertNotEqual(first, second)
        for proc, count in ((a, 1), (a, 2), (b, 1)):
            reply = self.screen(proc, "tap", "plus")
            self.assertEqual(reply["items"][0]["title"], f"Count {count}")
            self.assertEqual(reply["step"], count)
        self.assertTrue(self.screen(a, "expect", "Count 2")["ok"])
        self.assertFalse(self.record.exists())
        a.stdin.close()
        self.assertEqual(self.screen(a)["recorded"], str(self.record))
        self.assertEqual(a.wait(5), 0)
        self.assertTrue(self.screen(b, "expect", "Count 1")["ok"])
        b.stdin.close()
        self.assertEqual(b.wait(5), 0)
        self.assertEqual(self.ledger.read_text().splitlines(),
                         [f"{first} launch", f"{second} launch", f"{first} add", f"{first} add", f"{second} add"])
        result, = self.run_lines([*SWIFT, self.source, "--checks", self.record, "--repeat", "4", "--json"], b"", 0)
        self.assertEqual(result["scenarios"], 4)
        self.assertEqual(len({s.split()[0] for s in self.ledger.read_text().splitlines()}), 6)

    @unittest.skipUnless(platform.machine() in ("x86_64", "aarch64"), "packing needs x86-64 or Arm64 Linux")
    def test_offline_record_and_replay(self):
        self.run_lines([*SWIFT, "--demo", "--pack", "app.tar.xz", "--json"], b"", 0)
        subprocess.run(["tar", "xf", "app.tar.xz"], cwd=self.work, check=True)
        (self.work / "python3").symlink_to(shutil.which("python3"))
        self.env = {"PATH": str(self.work), "TMPDIR": str(self.work)}
        worker = self.work / "vphone-check/run"
        data = b'["tap","more"]\n["expect","$48"]\n'
        prefix = self.run_lines([worker, "explore"], data, 0)
        live = self.run_lines([worker, "explore", "--live", "--record", self.record], data, 0)
        self.assertEqual(prefix, live[:-1])
        result, = self.run_lines([worker, "--checks", self.record, "--json"], b"", 0)
        self.assertTrue(result["ok"])

    def test_changed_screen_never_dispatches_old_control(self):
        app = self.start("--record", self.record)
        button = self.screen(app)["items"][1]
        self.marker.touch()
        failed = self.screen(app, button["action"], button["target"])
        self.assertIn("Stale", failed["error"])
        self.assertEqual(failed["items"][1]["title"], "Changed")
        self.assertEqual(app.wait(5), 1)
        self.assertNotIn("add", self.ledger.read_text())
        self.assertFalse(self.record.exists())

    def test_timeout_crash_and_bad_exit(self):
        command = [*self.command, "--timeout", "1", "--record", self.record]
        for data, error in [(b'["tap","Block"]', "Timed out"), (b'["tap","Crash"]', "App exited -9")]:
            rows = self.run_lines(command, b'["expect","Count 0"]\n' + data + b"\n", 2)
            self.assertIn(error, rows[-1]["error"])
            self.assertEqual(rows[-1]["step"], 2)
            self.assertFalse(self.record.exists())
        for key, step, error in [("BLOCK_START", 0, "Timed out"), ("BLOCK_EXIT", 1, "Timed out"),
                                 ("FAIL_EXIT", 1, "App exited 17")]:
            self.env[key] = "1"
            rows = self.run_lines(command, b'["expect","Count 0"]\n', 2)
            self.assertIn(error, rows[-1]["error"])
            self.assertEqual(rows[-1]["step"], step)
            self.assertFalse(self.record.exists())
            del self.env[key]

    def test_failure_is_terminal_even_if_app_shutdown_would_fail(self):
        self.env["FAIL_EXIT"] = "1"
        _, failed = self.run_lines([*self.command, "--record", self.record], b'["expect","Missing"]\n', 1)
        self.assertIn("Missing", failed["error"])
        self.assertEqual(failed["step"], 1)
        self.assertFalse(self.record.exists())

    def test_cancel_and_stale_input_on_eof(self):
        for cancel in (True, False):
            proc = self.start("--record", self.record)
            self.screen(proc)
            self.assertTrue(self.screen(proc, "expect", "Count 0")["ok"])
            if cancel:
                proc.terminate()
                self.assertNotEqual(proc.wait(5), 0)
            else:
                os.utime(self.source)
                proc.stdin.close()
                self.assertIn("Stale", self.screen(proc)["error"])
                self.assertEqual(proc.wait(5), 2)
            self.assertFalse(self.record.exists())

    @unittest.skipUnless(hasattr(os, "pidfd_open"), "needs Linux pidfd support")
    def test_forced_exit_cannot_orphan_a_stopped_app(self):
        ledger = self.base / "forced-exit"
        self.env.update(LEDGER=str(ledger), TMPDIR=str(self.base))
        proc = self.start("--record", self.record)
        self.screen(proc)
        pid = int(ledger.read_text().split()[0])
        fd = os.pidfd_open(pid)
        self.addCleanup(os.close, fd)
        os.kill(pid, signal.SIGSTOP)
        proc.kill()
        proc.wait(5)
        if not select.select([fd], [], [], 5)[0]:
            os.kill(pid, signal.SIGKILL)
            self.fail("Swift app outlived its shell")
        self.assertFalse(self.record.exists())

    def test_wait_errors_and_bounds(self):
        command = [*SWIFT, "explore", "--live", PRESS, "--record", self.record]
        start = b'["enterEnabled","Title","A"]\n["tap","Print proof"]\n'
        for data, status, reason in [
            (b'["tap","Reset press"]', 1, "disabled"),
            (b'["enter","Title","A"]', 1, "found 2"),
            (start, 2, "assertion"),
            (start + b'["expect","Printed"]', 1, "Queued"),
            (start + b'["eventually","Printed","20"]', 1, "timed out"),
            (b'["expect","Draft"]\n["tap",', 2, "Expecting"),
            (b'["expect","Draft"]\n' * 129, 2, "128"),
            (b'["expect","Draft"]\n' + b" " * 32769, 2, "32 KiB"),
            ((b'["absent","' + b"a" * 17000 + b'"]\n') * 2, 2, "32 KiB"),
        ]:
            reply = self.run_lines(command, data, status)[-1]
            self.assertIn(reason, reply["error"])
            self.assertFalse(self.record.exists())
        steps = start + b'["eventually","Printed","2000"]\n["tap","Reset press"]\n["expect","Draft"]\n'
        rows = self.run_lines(command, steps, 0)
        self.assertEqual([row["step"] for row in rows], [0, 1, 2, 3, 4, 5, 5])
        self.assertGreaterEqual(rows[3]["waited_ms"], 400)
        self.assertEqual(json.loads(self.record.read_text()), {"Recording": list(map(json.loads, steps.splitlines()))})
