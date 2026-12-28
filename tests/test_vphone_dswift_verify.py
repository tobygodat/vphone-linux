"""Verify a live recording in a fresh app, with external state that can change the result."""

import json
import os
import platform
import shutil
import signal
import subprocess
import tempfile
import time
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SWIFT = [ROOT / "vphone", "swift"]
# Each launch logs its PID, whether the recording exists, and whether the previous app is still alive.
SOURCE = r'''import Glibc
import SwiftUI

@MainActor func log(_ event: String) {
    let file = fopen(getenv("LEDGER"), "a+")!
    fputs("\(getpid()) \(event)\n", file)
    fclose(file)
}

@main struct Meter: App {
    init() {
        let recorded = access(getenv("RECORD"), F_OK) == 0
        var previous: Int32 = 0
        if let file = fopen(getenv("LAST"), "r") {
            withUnsafeMutablePointer(to: &previous) { p in _ = withVaList([p]) { vfscanf(file, "%d", $0) } }
            fclose(file)
        }
        let alive = previous != 0 && kill(previous, 0) == 0
        let file = fopen(getenv("LAST"), "w")!
        fputs("\(getpid())", file)
        fclose(file)
        log("launch recorded=\(recorded) alive=\(alive)")
        if recorded, let fault = getenv("FAULT") {
            if fault[0] == 67 { raise(SIGKILL) }
            sleep(60)
        }
    }
    var body: some Scene { WindowGroup { Counter() } }
}

struct Counter: View {
    @State private var n = access(getenv("MARKER"), F_OK) == 0 ? 10 : 0
    var body: some View {
        Text("Count \(n)")
        Button("Add") { log("add"); n += 1 }
        Button("Save") { log("save"); fclose(fopen(getenv("MARKER"), "w")) }
    }
}
'''
LINES = b'["tap","Add"]\n["expect","Count 1"]\n'


@unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
class VerifyTests(unittest.TestCase):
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
        self.record, self.results = self.work / "checks.json", self.work / "results"
        self.ledger = self.work / "ledger"
        self.env = dict(os.environ, LEDGER=str(self.ledger), MARKER=str(self.work / "marker"),
                        LAST=str(self.work / "last"), RECORD=str(self.record), TMPDIR=str(self.work),
                        XDG_CACHE_HOME=str(self.base / "cache"))
        self.command = [*SWIFT, "explore", "--live", self.source, "--record", self.record, "--verify", self.results]

    def events(self):
        return [line.split(maxsplit=1) for line in self.ledger.read_text().splitlines()]

    def invoke(self, command, data, status):
        result = subprocess.run(command, env=self.env, cwd=self.work, input=data, capture_output=True,
                                timeout=90, check=False)
        self.assertEqual(result.returncode, status, (result.stderr, result.stdout[-1000:]))
        return [json.loads(line) for line in result.stdout.splitlines()]

    def test_fresh_process_after_recording(self):
        rows = self.invoke(self.command, LINES, 0)
        self.assertEqual([row.get("step") for row in rows], [0, 1, 2, 2, 2])
        self.assertEqual(rows[3], {"ok": True, "recorded": str(self.record), "step": 2})
        self.assertGreaterEqual(rows[4].pop("elapsed_ms"), 0)
        self.assertEqual(rows[4], {"ok": True, "verification": str(self.results), "step": 2})
        (live, first), add, (fresh, second), again = self.events()
        self.assertEqual([first, second], ["launch recorded=false alive=false", "launch recorded=true alive=false"])
        self.assertNotEqual(live, fresh)
        self.assertEqual([add, again], [[live, "add"], [fresh, "add"]])

        self.invoke([*SWIFT, self.source, "--checks", self.record, "--output", "ordinary", "--json"], b"", 0)
        def files(root):
            return {str(p.relative_to(root)) for p in root.rglob("*")}
        self.assertEqual(files(self.results), files(self.work / "ordinary"))
        for name in ("trace.json", "app.log", "000.svg", "001.svg"):
            self.assertEqual((self.results / "swift-host/0001" / name).read_bytes(),
                             (self.work / "ordinary/swift-host/0001" / name).read_bytes(), name)
        report = json.loads((self.results / "swift-host/report.json").read_text())
        self.assertEqual(report["results"][0]["steps"], json.loads(self.record.read_text())["Recording"])
        self.assertEqual(report["results"][0]["pid"], int(fresh))
        self.assertTrue(json.loads((self.results / "summary.json").read_text())["ok"])

    def test_divergence_keeps_the_recording(self):
        rows = self.invoke(self.command, b'["tap","Save"]\n["tap","Add"]\n["expect","Count 1"]\n', 1)
        self.assertEqual(rows[-2]["recorded"], str(self.record))
        self.assertEqual((rows[-1]["ok"], rows[-1]["step"]), (False, 3))
        self.assertIn("Count 11", rows[-1]["error"])
        self.assertIn("Count 11", Path(rows[-1]["evidence"]).read_text())
        self.assertEqual([event for _, event in self.events()].count("add"), 2)
        ordinary, = self.invoke([*SWIFT, self.source, "--checks", self.record, "--json"], b"", 1)
        self.assertEqual(ordinary["first_failure"]["error"], rows[-1]["error"])

    def test_fresh_crash_and_timeout(self):
        for fault, error in (("Crash", "App exited -9"), ("Block", "Timed out after 1s")):
            with self.subTest(fault):
                self.env["FAULT"] = fault
                self.ledger.unlink(missing_ok=True)
                row = self.invoke([*self.command, "--timeout", "1"], LINES, 1)[-1]
                self.assertEqual((row["ok"], row["step"], row["verification"]), (False, None, str(self.results)))
                self.assertIn(error, row["error"])
                self.assertTrue(row["evidence"].endswith("app.log"))
                self.assertEqual([event.split()[0] for _, event in self.events()], ["launch", "add", "launch"])
                self.assertFalse(Path("/proc", self.events()[-1][0]).exists())
                self.assertFalse(json.loads((self.results / "summary.json").read_text())["ok"])
                shutil.rmtree(self.results)
                self.record.unlink()

    def test_cancel_during_verification(self):
        self.env["FAULT"] = "Block"
        for sig in (signal.SIGTERM, signal.SIGINT, signal.SIGHUP):
            with self.subTest(sig), subprocess.Popen(self.command, env=self.env, stdin=subprocess.PIPE,
                                                     stdout=subprocess.PIPE) as proc:
                self.addCleanup(proc.kill)
                proc.stdin.write(LINES)
                proc.stdin.close()
                deadline = time.monotonic() + 60
                while not self.ledger.exists() or len(self.events()) < 3:
                    self.assertLess(time.monotonic(), deadline)
                    time.sleep(0.02)
                proc.send_signal(sig)
                self.assertEqual(proc.wait(5), 128 + sig)
                self.assertIn("recorded", json.loads(proc.stdout.read().splitlines()[-1]))
                self.assertFalse(Path("/proc", self.events()[-1][0]).exists())
            self.assertTrue(self.record.exists())
            self.assertFalse((self.results / "summary.json").exists())
            shutil.rmtree(self.results)
            self.record.unlink()
            self.ledger.unlink()

    def test_no_verification_without_a_recording(self):
        for data, status in ((b'["expect","Missing"]\n', 1), (b'["expect","Count 0"]\n["tap",', 2),
                             (b'["tap","Add"]\n', 2), (b"", 2)):
            self.ledger.unlink(missing_ok=True)
            row = self.invoke(self.command, data, status)[-1]
            self.assertNotIn("verification", row)
            self.assertFalse(self.record.exists() or self.results.exists())
            self.assertEqual([event.split()[0] for _, event in self.events()].count("launch"), 1)

    def test_bad_paths_never_start_the_app(self):
        taken = self.work / "taken"
        taken.mkdir()
        (self.work / "dangling").symlink_to("nowhere")
        live = [*SWIFT, "explore", self.source, "--live"]
        for command, error in (
            ([*live, "--verify", "new"], "--record"),
            ([*SWIFT, "explore", self.source, "--record", "r", "--verify", "new"], "--live"),
            ([*live, "--sessions", "1", "--record", "r", "--verify", "new"], "--sessions"),
            ([*live, "--record", "r", "--verify", taken], "Already exists"),
            ([*live, "--record", "r", "--verify", "dangling"], "Already exists"),
            ([*live, "--record", "same", "--verify", "same"], "separate"),
            ([*live, "--record", "new/r", "--verify", "new"], "separate"),
            ([*live, "--record", "r", "--verify", "r/new"], "separate"),
        ):
            row, = self.invoke(command, LINES, 2)
            self.assertIn(error, row["error"])
            self.assertEqual(sorted(p.name for p in self.work.iterdir()), ["dangling", "taken"])

    @unittest.skipUnless(platform.machine() in ("x86_64", "aarch64"), "packing needs x86-64 or Arm64 Linux")
    def test_offline_worker(self):
        self.invoke([*SWIFT, "--demo", "--pack", "app.tar.xz", "--json"], b"", 0)
        subprocess.run(["tar", "xf", "app.tar.xz"], cwd=self.work, check=True)
        (self.work / "python3").symlink_to(shutil.which("python3"))
        self.env = {"PATH": str(self.work), "TMPDIR": str(self.work)}
        command = [self.work / "vphone-check/run", "explore", "--live", "--record", "a.json", "--verify", "out"]
        rows = self.invoke(command, b'["tap","more"]\n["expect","$48"]\n', 0)
        self.assertEqual(rows[-1]["verification"], "out")
        subprocess.run([self.work / "vphone-check/replay", "out"], cwd=self.work, env=self.env, check=True,
                       stdout=subprocess.DEVNULL)
        self.assertTrue((self.work / "out/replay.html").is_file())
