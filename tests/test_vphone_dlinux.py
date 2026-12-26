"""The offline Linux backend and the intentionally breakable example."""
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


CLI = Path(__file__).resolve().parents[1] / "vphone"


class LinuxApp(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.out = self.root / "out"
        self.app = self.root / "my program"
        self.checks = self.root / "check"
        self.env = dict(os.environ, QEMU="/no/such/binary", VPHONE_GOLDEN="/no/phone", SPLIT_DEMO_BUG="0")

    def invoke(self, *args):
        r = subprocess.run([CLI, "test", *args, "--output", self.out], cwd=self.root, env=self.env,
                           capture_output=True, text=True, timeout=8)
        self.assertTrue((self.out / "summary.json").is_file(), r.stdout + r.stderr)
        self.summary = json.loads((self.out / "summary.json").read_bytes())
        self.assertEqual(self.summary["backend"], "linux")
        for i, phone in enumerate(self.summary["phones"], 1):
            self.assertEqual(phone["index"], i)
            self.assertEqual(phone, json.loads((self.out / str(i) / "result.json").read_bytes()))
        return r.returncode

    def run_app(self, app, checks, *opts):
        for path, script in ((self.app, app), (self.checks, checks)):
            path.write_text(f"#!/bin/sh\nset -eu\n{script}\n")
            path.chmod(0o700)
        return self.invoke("--backend", "linux", self.app, self.checks, *opts)

    def test_local_parallel(self):
        self.assertEqual(self.run_app(
            'test "$PWD" = "$VPHONE_ARTIFACTS"\necho "$VPHONE_BACKEND $VPHONE_INDEX $VPHONE_COUNT"\n'
            'echo "$VPHONE_INDEX" > answer',
            'test "$PWD" = "$VPHONE_ARTIFACTS"\ngrep -Fx "linux $VPHONE_INDEX 2" app.log\n'
            'test "$(cat answer)" = "$VPHONE_INDEX"',
            "--parallel", "2"), 0)
        self.assertEqual(len(self.summary["phones"]), 2)
        self.assertFalse(self.summary["demo"])
        self.assertEqual((self.out / "2/checks.log").read_text(), "linux 2 2\n")

    def test_app_failure_skips_checks(self):
        self.assertNotEqual(self.run_app("echo stopped >&2; exit 13", "touch ran"), 0)
        self.assertEqual(self.summary["phones"][0]["exit_code"], 13)
        self.assertFalse((self.out / "1/ran").exists())
        self.assertIn("stopped", (self.out / "1/app.log").read_text())

    def test_app_timeout(self):
        self.assertNotEqual(self.run_app("sleep 30", "exit 0", "--timeout", "1"), 0)
        self.assertEqual(self.summary["phones"][0]["exit_code"], 124)

    def test_demo(self):
        self.assertEqual(self.invoke("--demo", "--parallel", "2"), 0)
        self.assertTrue(self.summary["demo"])
        self.assertEqual([r["exit_code"] for r in self.summary["phones"]], [0, 0])

    def test_demo_catches_wrong_total(self):
        self.env["SPLIT_DEMO_BUG"] = "1"
        self.assertNotEqual(self.invoke("--demo", "--parallel", "2"), 0)
        self.assertTrue(self.summary["demo"])
        self.assertEqual([r["exit_code"] for r in self.summary["phones"]], [0, 1])
        diagnostic = (self.out / "2/checks.log").read_text()
        self.assertIn("1000", diagnostic)
        self.assertIn("999", diagnostic)
