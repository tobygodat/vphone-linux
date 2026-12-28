"""Exercise the packed-only launcher with real Swift processes."""

import json
import os
import platform
import select
import shutil
import signal
import socket
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SOURCE = r'''import Glibc
import SwiftUI

@MainActor var saved = 0
enum Slow { static let value: Int = { usleep(50_000); return 7 }() }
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
        Button("Race") {
            let group = DispatchGroup()
            for _ in 0..<2 { DispatchQueue.global().async(group: group) { _ = Slow.value } }
            saved = Slow.value
            group.wait()
        }
    }
}
'''

PRIVATE = r'''import Glibc
import SwiftUI

@main struct Private: App {
    var body: some Scene { WindowGroup { Panel() } }
}

struct Panel: View {
    @State private var id = UUID()
    @State private var draw = Int.random(in: 0...Int.max)
    @State private var waited = "Idle"

    private var facts: [String] {
        let home = String(cString: getenv("HOME"))
        let files = FileManager.default
        func count(_ folder: String) -> Int { ((try? files.contentsOfDirectory(atPath: folder)) ?? []).count }
        return [
            "home \(NSHomeDirectory() == home) \(files.homeDirectoryForCurrentUser.path == home)",
            "temporary \(files.temporaryDirectory.path == home) \(NSTemporaryDirectory().hasPrefix(home))",
            "environment \(ProcessInfo.processInfo.environment["HOME"] == home) \(getenv("LD_BIND_NOW") == nil)",
            "process \(ProcessInfo.processInfo.processIdentifier == getpid())",
            "arguments \(CommandLine.arguments[1]) \(ProcessInfo.processInfo.arguments == CommandLine.arguments)",
            "threads \(count("/proc/self/task"))",
            "visits \(UserDefaults.standard.integer(forKey: "visits"))",
        ]
    }

    var body: some View {
        Text("files \(((try? FileManager.default.contentsOfDirectory(atPath: "/proc/self/fd")) ?? []).count)")
        ForEach(facts, id: \.self) { Text($0) }
        Text("id \(id)")
        Text("draw \(draw)")
        Text("order \(Array(Set(0..<40)))")
        Text(waited)
        Button("Visit") {
            UserDefaults.standard.set(7, forKey: "visits")
            UserDefaults.standard.synchronize()
        }
        Button("Wait") {
            Task {
                try? await Task.sleep(nanoseconds: 1_000_000)
                waited = await Task.detached { "Done" }.value
            }
        }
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

    def test_threads_can_wait_for_the_same_lazy_value(self):
        p, _ = self.start()
        p.stdin.write(b'[1,1,["tap","Race"]]\n[2,1,["tap","Race"]]\n')
        for row in (self.read(p), self.read(p)):
            self.assertTrue(row["ok"], row)
            self.assertIn({"kind": "text", "title": "Saved 7"}, row["items"])

    def test_sessions_share_nothing_of_their_own(self):
        work = self.base / "private"
        work.mkdir()
        (work / "Private.swift").write_text(PRIVATE)
        subprocess.run([ROOT / "vphone", "swift", "Private.swift", "--checks", ROOT / "swift-host/examples/market.json",
                        "--pack", "worker.tar.xz"], cwd=work, check=True, stdout=subprocess.DEVNULL)
        subprocess.run(["tar", "xf", "worker.tar.xz"], cwd=work, check=True)

        def screens(*mode):
            p = subprocess.Popen([work / "vphone-check/run", "explore", "--live", "--sessions", "2", *mode], cwd=work,
                                 stdin=subprocess.PIPE, stdout=subprocess.PIPE, bufsize=0)
            self.addCleanup(p.stdout.close)
            self.addCleanup(p.wait, 5)
            self.addCleanup(p.kill)

            def texts(*rows):
                return {row["session"]: [i["title"] for i in row["items"] if i["kind"] == "text"] for row in rows}

            first = texts(self.read(p), self.read(p))
            p.stdin.write(b'[1,1,["tap","Visit"]]\n')
            self.assertTrue(self.read(p)["ok"])
            p.stdin.write(b'[1,2,["tap","Wait"]]\n[2,1,["tap","Wait"]]\n')
            self.assertTrue(all(self.read(p)["ok"] for _ in range(2)))
            p.stdin.write(b'[1,3,["eventually","Done","5000"]]\n[2,2,["eventually","Done","5000"]]\n')
            last = texts(self.read(p), self.read(p))
            p.stdin.close()
            self.assertEqual(p.wait(10), 0)
            return first, last

        alone, together = screens(), screens("--compact")
        for first, last in (alone, together):
            self.assertIn("visits 0", first[1])
            self.assertIn("visits 7", last[1])
            self.assertIn("visits 0", last[2])
            for kind in ("id ", "draw "):
                self.assertEqual(len({t for texts in first.values() for t in texts if t.startswith(kind)}), 2)
        # Sessions of one command may list a Set in the same order. Two commands don't.
        orders = [next(t for t in screens("--compact")[0][1] if t.startswith("order ")) for _ in range(2)]
        self.assertEqual(len({*orders, next(t for t in together[0][1] if t.startswith("order "))}), 3)
        same = [t for t in alone[0][1] if not t.startswith(("id ", "draw ", "order "))]
        for texts in together[0].values():
            self.assertEqual([t for t in texts if not t.startswith(("id ", "draw ", "order "))], same)

    def test_launcher_starts_at_any_stack_address(self):
        app = self.base / "vphone-check/app"
        for _ in range(150):
            control, peer = socket.socketpair(type=socket.SOCK_SEQPACKET)
            with control, peer:
                p = subprocess.Popen([app, "--swift-host-fork", f"{peer.fileno():010}", "0000000001", f"{os.getpid():010}"],
                                     env={**os.environ, "LD_BIND_NOW": "1"}, pass_fds=(peer.fileno(),), stdin=subprocess.DEVNULL)
                control.shutdown(socket.SHUT_WR)
                self.assertEqual(p.wait(10), 0)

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
        for args in (["--sessions", "65"], ["--compact", "--sessions", "1025"], ["--compact"]):
            proc = subprocess.run([*self.run_live[:3], *args], input=b"", capture_output=True, check=False, timeout=10)
            self.assertEqual(proc.returncode, 2)
            self.assertIn("--sessions", json.loads(proc.stdout)["error"])
