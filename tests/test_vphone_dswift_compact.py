"""Exercise the packed-only launcher with real Swift processes."""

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
SOURCE = r'''import Glibc
import SwiftUI

@MainActor var saved = 0
@main struct Counter: App {
    init() {
        let file = fopen(getenv("LEDGER"), "a")!
        fputs("\(getpid()) \(getppid()) \(String(cString: getenv("HOME")))\n", file)
        fclose(file)
        let cwd = getcwd(nil, 0)!
        precondition(strcmp(cwd, getenv("HOME")) == 0)
        free(cwd)
        fclose(fopen("private", "wx")!)
        if getenv("FAIL") != nil { atexit { _exit(37) } }
    }
    var body: some Scene { WindowGroup { Panel() } }
}

struct Panel: View {
    var body: some View {
        Text("Saved \(saved)")
        Button("Save") { saved += 1 }
        Button("Block") { sleep(60) }
    }
}
'''


@unittest.skipUnless(platform.machine() in ("x86_64", "aarch64") and shutil.which("swiftc") and hasattr(os, "pidfd_open"),
                     "needs Linux x86-64 or Arm64 Swift and pidfd")
class CompactPool(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        tmp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(tmp.cleanup)
        cls.base = Path(tmp.name)
        (cls.base / "Counter.swift").write_text(SOURCE)
        subprocess.run([ROOT / "vphone", "swift", "Counter.swift", "--checks", ROOT / "swift-host/examples/market.json",
                        "--pack", "worker.tar.xz"], cwd=cls.base, check=True)
        subprocess.run(["tar", "xf", "worker.tar.xz"], cwd=cls.base, check=True)
        cls.run_live = [cls.base / "vphone-check/run", "explore", "--live", "--compact", "--sessions"]

    def start(self, **extra):
        work = self.base / self._testMethodName
        work.mkdir()
        ledger = work / "ledger"
        env = dict(os.environ, LEDGER=str(ledger), TMPDIR=str(work), VPHONE_REBUILD="1", **extra)
        p = subprocess.Popen([*self.run_live, "2", "--timeout", "2"], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                             bufsize=0, env=env)
        self.addCleanup(p.stdout.close)
        self.addCleanup(p.stdin.close)
        self.addCleanup(p.wait, 5)
        self.addCleanup(p.kill)
        initial = [self.read(p) for _ in range(2)]
        self.assertTrue(all(row["ok"] and row["step"] == 0 for row in initial), initial)
        self.assertEqual({row["session"] for row in initial}, {1, 2})
        starts = [line.split(" ", 2) for line in ledger.read_text().splitlines()]
        self.assertEqual(len(starts), 2)
        self.assertEqual(len({s[2] for s in starts}), 2)
        self.assertEqual(len({s[0] for s in starts}), 2)
        self.assertEqual(len({s[1] for s in starts}), 1)
        self.assertNotEqual(int(starts[0][1]), p.pid)
        return p, starts

    def read(self, p):
        self.assertTrue(select.select([p.stdout], [], [], 10)[0])
        return json.loads(p.stdout.readline())

    def test_state_and_timeout_are_private(self):
        p, starts = self.start()
        p.stdin.write(b'[1,1,["tap","Save"]]\n')
        self.assertIn({"kind": "text", "title": "Saved 1"}, self.read(p)["items"])
        p.stdin.write(b'[1,2,["tap","Block"]]\n[2,1,["expect","Saved 0"]]\n')
        self.assertTrue(self.read(p)["ok"])
        self.assertIn("Timed out", self.read(p)["error"])
        p.stdin.write(b'[2,2,["tap","Save"]]\n')
        self.assertIn({"kind": "text", "title": "Saved 1"}, self.read(p)["items"])
        p.stdin.close()
        self.assertEqual(p.wait(5), 2)
        self.assertFalse(any(Path(s[2]).exists() for s in starts))

    def test_bad_exit(self):
        p, _ = self.start(FAIL="1")
        p.stdin.close()
        for _ in range(2):
            self.assertIn("37", self.read(p)["error"])
        self.assertEqual(p.wait(5), 2)

    def test_parent_death(self):
        p, starts = self.start()
        fds = []
        for pid in (starts[0][1], starts[0][0], starts[1][0]):
            fd = os.pidfd_open(int(pid))
            self.addCleanup(os.close, fd)
            fds.append(fd)
            os.kill(int(pid), signal.SIGSTOP)
        p.kill()
        self.assertEqual(p.wait(5), -signal.SIGKILL)
        for fd in fds:
            self.assertTrue(select.select([fd], [], [], 5)[0])

    def test_limit_requires_opt_in(self):
        for args in (["--sessions", "65"], ["--compact", "--sessions", "257"], ["--compact"]):
            proc = subprocess.run([*self.run_live[:3], *args], input=b"", capture_output=True, check=False, timeout=10)
            self.assertEqual(proc.returncode, 2)
            self.assertIn("--sessions", json.loads(proc.stdout)["error"])
