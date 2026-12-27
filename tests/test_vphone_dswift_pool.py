"""Drive several independent live processes through the public shell."""

import json
import os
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

@MainActor var count = 0

func log(_ key: String) {
    let file = fopen(getenv("LEDGER"), "a")!
    fputs("\(getpid()) \(key)\n", file)
    fclose(file)
    print(#"{"session":2,"ok":true,"step":99}"#)
    print(String(repeating: "!", count: 100000))
    _ = write(2, "done\n", 5)
}

@main struct Office: App {
    init() {
        let directory = getcwd(nil, 0)!
        defer { free(directory) }
        for key in ["HOME", "TMPDIR", "XDG_CACHE_HOME"] {
            precondition(strcmp(getenv(key), directory) == 0)
        }
        log("start \(String(cString: directory))")
        if getenv("FREEZE") != nil { sleep(60) }
        if getenv("STALL") != nil { atexit { sleep(60) } }
        if getenv("FAIL") != nil { atexit { _exit(37) } }
    }
    var body: some Scene { WindowGroup { Desk() } }
}

struct Desk: View {
    @State private var note = ""
    @State private var receipt = ""

    var body: some View {
        Text("Saved \(count)")
        TextField("Note", text: $note)
        Button(access(getenv("MARKER"), F_OK) == 0 ? "Changed" : "Save") {
            log("save \(note)")
            count += 1
            if count == 1 {
                let file = fopen("note", "wx")!
                fputs(note, file)
                fclose(file)
            }
            let file = fopen("note", "r")!
            var bytes = [CChar](repeating: 0, count: 256)
            _ = fgets(&bytes, 256, file)
            fclose(file)
            receipt = "\(count): " + bytes.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
        }.accessibilityIdentifier("save")
        Text(receipt)
        Button("Block") { log("blocked"); sleep(60) }
        Button("Crash") { raise(SIGKILL) }
    }
}
'''


@unittest.skipUnless(shutil.which("swiftc") and hasattr(os, "pidfd_open"), "needs Linux Swift and pidfd")
class SessionPool(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        tmp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(tmp.cleanup)
        cls.base = Path(tmp.name)
        cls.source = cls.base / "Office.swift"
        cls.source.write_text(SOURCE)

    def setUp(self):
        self.work = self.base / self._testMethodName
        self.work.mkdir()
        self.record = self.work / "checks.json"
        self.ledger = self.work / "ledger"
        self.marker = self.work / "marker"
        self.env = dict(os.environ, LEDGER=str(self.ledger), MARKER=str(self.marker), VPHONE_REBUILD="1",
                        TMPDIR=str(self.work), XDG_CACHE_HOME=str(self.base / "cache"))

    def start(self, n=2, timeout=3, source=None, **env):
        proc = subprocess.Popen(
            [*SWIFT, "explore", "--live", source or self.source, "--sessions", str(n),
             "--timeout", str(timeout), "--record", self.record],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, bufsize=0, env={**self.env, **env},
        )
        self.addCleanup(proc.stdout.close)
        self.addCleanup(proc.stdin.close)
        self.addCleanup(proc.wait, 5)
        self.addCleanup(proc.terminate)
        initial = [self.read(proc) for _ in range(n)]
        self.assertEqual(sorted(row["session"] for row in initial), list(range(1, n + 1)), initial)
        self.assertTrue(all(row["step"] == 0 for row in initial))
        if not env.get("FREEZE"):
            self.assertTrue(all(row["ok"] for row in initial))
        return proc

    def read(self, proc):
        self.assertTrue(select.select([proc.stdout], [], [], 60)[0])
        return json.loads(proc.stdout.readline())

    def send(self, proc, i, number, *step):
        proc.stdin.write(json.dumps([i, number, step], ensure_ascii=False).encode() + b"\n")

    def act(self, proc, i, number, *step):
        self.send(proc, i, number, *step)
        row = self.read(proc)
        self.assertEqual((row.get("session"), row["step"], row["ok"]), (i, number, True), row)
        return row["items"]

    def finish(self, proc, code):
        if not proc.stdin.closed:
            proc.stdin.close()
        self.assertEqual(proc.wait(5), code)
        if not proc.stdout.closed:
            self.assertEqual(proc.stdout.read(), b"")
        self.assertFalse(list(self.work.glob("swift-explore-*")))
        self.assertEqual(self.record.exists(), code == 0)

    def test_independent_lifetimes_and_fresh_checks(self):
        proc = self.start(4)
        starts = dict(line.split(" start ") for line in self.ledger.read_text().splitlines())
        self.assertEqual(len(starts), 4)
        self.assertEqual(len(set(starts.values())), 4)
        for pid, folder in starts.items():
            self.assertEqual(os.getsid(int(pid)), int(pid))
            self.assertEqual(os.readlink(f"/proc/{pid}/cwd"), folder)
        steps = {}
        for i in [3, 1, 4, 2]:
            name = f"Note {i} 雪"
            self.act(proc, i, 1, "enter", "Note", name)
            steps[f"Session {i}"] = [["enter", "Note", name]]
        for number in range(1, 3):
            for i in [2, 4, 1, 3]:
                if number == 2 and i % 2:
                    continue
                history = steps[f"Session {i}"]
                for step in [["tap", "save"], ["expect", f"{number}: Note {i} 雪"]]:
                    history.append(step)
                    self.act(proc, i, len(history), *step)
        self.assertFalse(self.record.exists())
        proc.stdin.close()
        self.assertEqual(self.read(proc), {"ok": True, "sessions": 4, "recorded": str(self.record)})
        self.finish(proc, 0)
        self.assertEqual(json.loads(self.record.read_text()), steps)
        seen = {}
        for line in self.ledger.read_text().splitlines()[4:]:
            pid, name = line.split(" save ")
            seen.setdefault(pid, []).append(name)
        self.assertEqual(set(seen), set(starts))
        self.assertCountEqual(seen.values(), [[f"Note {i} 雪"] * (2 - i % 2) for i in range(1, 5)])
        self.assertTrue(all(not Path("/proc", pid).exists() for pid in starts))
        raw = subprocess.check_output([*SWIFT, self.source, "--checks", self.record, "--json"],
                                      cwd=self.work, env=self.env, timeout=90)
        self.assertEqual(json.loads(raw)["scenarios"], 4)
        self.assertEqual(len({s.split()[0] for s in self.ledger.read_text().splitlines()}), 8)

    def test_partial_input_does_not_stop_peer_or_deadline(self):
        proc = self.start(timeout=1)
        self.send(proc, 1, 1, "tap", "Block")
        self.act(proc, 2, 1, "enter", "Note", "ok")
        self.act(proc, 2, 2, "tap", "save")
        proc.stdin.write(b'[2,3,["expect",')
        failed = self.read(proc)
        self.assertIn("Timed out", failed["error"])
        self.assertEqual(failed["session"], 1)
        proc.stdin.write(b'"1: ok"]]\n')
        self.assertTrue(self.read(proc)["ok"])
        self.act(proc, 2, 4, "expect", "Saved 1")
        self.finish(proc, 2)

    def test_wait_and_assertion_failure_do_not_cross_sessions(self):
        proc = self.start(source=PRESS)
        for i in (1, 2):
            self.act(proc, i, 1, "enterEnabled", "Title", f"Book {i}")
            self.act(proc, i, 2, "tap", "Print proof")
        self.send(proc, 1, 3, "eventually", "Printed", "2000")
        self.act(proc, 2, 3, "expect", "Queued")
        self.send(proc, 2, 4, "expect", "Printed")
        error = self.read(proc)
        self.assertEqual(error["session"], 2)
        self.assertIn("Queued", error["error"])
        done = self.read(proc)
        self.assertEqual(done["session"], 1)
        self.assertGreaterEqual(done["waited_ms"], 400)
        fields = [x for x in done["items"] if x["kind"] == "field"]
        self.assertEqual([x["value"] for x in fields], ["Book 1", "Book 1"])
        self.finish(proc, 1)

    def test_process_failures_and_shutdown(self):
        proc = self.start()
        self.send(proc, 2, 1, "tap", "Crash")
        self.assertEqual(self.read(proc)["session"], 2)
        self.act(proc, 1, 1, "expect", "Saved 0")
        self.finish(proc, 2)
        for key in ("FREEZE", "STALL", "FAIL"):
            proc = self.start(timeout=1, **{key: "1"})
            if key != "FREEZE":
                for i in (1, 2):
                    self.act(proc, i, 1, "expect", "Saved 0")
                proc.stdin.close()
                errors = [self.read(proc), self.read(proc)]
                self.assertEqual({row["session"] for row in errors}, {1, 2})
                for row in errors:
                    self.assertIn("37" if key == "FAIL" else "Timed out", row["error"])
            self.finish(proc, 2)

    def test_stale_and_invalid_commands_never_call_save(self):
        proc = self.start()
        self.marker.touch()
        self.send(proc, 2, 1, "tap", "save")
        error = self.read(proc)
        self.assertEqual(error["session"], 2)
        self.assertIn("Stale", error["error"])
        self.act(proc, 1, 1, "expect", "Changed")
        self.finish(proc, 1)
        self.marker.unlink()
        for bad in [b'[true,2,["tap","save"]]\n', b'[0,2,["tap","save"]]\n', b'[1,1,["tap","save"]]\n',
                    b'[1,3,["tap","save"]]\n', b'[1,2,["tap","save"]]', b' ' * 32768, b'["tap","save"]\n']:
            proc = self.start()
            self.act(proc, 1, 1, "expect", "Saved 0")
            proc.stdin.write(bad)
            proc.stdin.close()
            self.assertFalse(self.read(proc)["ok"])
            self.finish(proc, 2)
        self.assertNotIn(" save ", self.ledger.read_text())

    def test_recording_requires_every_session_and_unchanged_inputs(self):
        proc = self.start()
        self.act(proc, 1, 1, "expect", "Saved 0")
        self.act(proc, 2, 1, "enter", "Note", "unfinished")
        proc.stdin.close()
        self.assertIn("Session 2", self.read(proc)["error"])
        self.finish(proc, 2)
        proc = self.start()
        for i in (1, 2):
            self.act(proc, i, 1, "expect", "Saved 0")
        os.utime(self.source)
        proc.stdin.close()
        self.assertIn("Stale", self.read(proc)["error"])
        self.finish(proc, 2)

    def test_large_command_and_step_limits(self):
        proc = self.start()
        note = "雪" * 9000
        self.act(proc, 1, 1, "enter", "Note", note)
        self.act(proc, 2, 1, "expect", "Saved 0")
        self.send(proc, 1, 2, "enter", "Note", note)
        self.assertIn("32 KiB", self.read(proc)["error"])
        self.finish(proc, 2)
        proc = self.start()
        for number in range(1, 129):
            self.act(proc, 2, number, "expect", "Saved 0")
        self.act(proc, 1, 1, "expect", "Saved 0")
        self.send(proc, 2, 129, "tap", "save")
        self.assertIn("128", self.read(proc)["error"])
        self.finish(proc, 2)
        self.assertNotIn(" save ", self.ledger.read_text())

    def test_sessions_are_explicit_and_bounded(self):
        for args in (["--sessions", "1"], ["--live", "--sessions", "0"], ["--live", "--sessions", "65"]):
            result = subprocess.run([*SWIFT, "explore", self.source, *args], env=self.env, input=b"",
                                    capture_output=True, timeout=10, check=False)
            self.assertEqual(result.returncode, 2)
            self.assertIn("--sessions", json.loads(result.stdout)["error"])
        self.assertFalse(self.ledger.exists())

    def test_broken_client_and_forced_exit(self):
        for reason in ("reader", "terminate", "kill"):
            proc = self.start()
            self.send(proc, 1, 1, "tap", "Block")
            self.act(proc, 2, 1, "expect", "Saved 0")
            if reason == "reader":
                proc.stdout.close()
                self.finish(proc, 2)
            elif reason == "terminate":
                proc.terminate()
                self.finish(proc, 128 + signal.SIGTERM)
            else:
                pids = Path(f"/proc/{proc.pid}/task/{proc.pid}/children").read_text().split()
                self.assertEqual(len(pids), 2)
                fds = [os.pidfd_open(int(pid)) for pid in pids]
                for fd in fds:
                    self.addCleanup(os.close, fd)
                for pid in pids:
                    os.kill(int(pid), signal.SIGSTOP)
                proc.kill()
                proc.wait(5)
                for fd in fds:
                    self.assertTrue(select.select([fd], [], [], 5)[0])
                self.assertFalse(self.record.exists())
