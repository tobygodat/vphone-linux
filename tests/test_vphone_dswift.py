"""Exercise the root Swift command and its Linux-only archive."""

import json
import os
import shutil
import subprocess
import tempfile
import unittest
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
TOOLCHAIN = ["--docker"] if os.environ.get("VPHONE_TEST_SWIFT_DOCKER") == "1" else []
HAS_SWIFT = TOOLCHAIN or shutil.which("swiftc")


class SwiftCommand(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.work = Path(tmp.name) / "a clean, local worker"
        self.work.mkdir()
        self.env = dict(os.environ, XDG_CACHE_HOME=str(self.work / "cache"), VPHONE_GOLDEN="/missing")
        self.cli = ROOT / "vphone"

    def invoke(self, *arguments, status=0):
        result = subprocess.run([self.cli, "swift", *arguments], cwd=self.work, env=self.env,
                                capture_output=True, text=True, check=False)
        self.assertEqual(result.returncode, status, result.stdout + result.stderr)
        return result

    def test_opt_in(self):
        for tool in ("bash", "dirname", "python3"):
            (self.work / tool).symlink_to(shutil.which(tool))
        self.env["PATH"] = str(self.work)
        self.assertIn("--docker", self.invoke("--help").stdout)
        for args in ([], ["--docker"]):
            failure = self.invoke("--demo", "--json", *args, status=2)
            self.assertIn("--docker", json.loads(failure.stdout)["error"])
        self.assertIn("--demo", self.invoke("--demo", "Wrong.swift", status=2).stderr)
        self.assertFalse((self.work / "runs").exists())

    def test_native_check_starts_python_once(self):
        python = self.work / "python3"
        python.write_text(f'#!/bin/sh\necho "${{1##*/}}" >> starts\nexec "{shutil.which("python3")}" "$@"\n')
        python.chmod(0o755)
        (self.work / "swiftc").symlink_to(shutil.which("false"))
        self.env["PATH"] = str(self.work) + os.pathsep + self.env["PATH"]
        failure = self.invoke("--demo", "--jobs", "0", "--output", "bad jobs", "--json", status=2)
        summary = json.loads(failure.stdout)
        self.assertIn("1–64 jobs", summary["error"])
        self.assertEqual(summary, json.loads((self.work / "bad jobs/summary.json").read_text()))
        self.assertEqual((self.work / "starts").read_text().splitlines(), ["vphone_swift.py"])

    def test_invalid_host_argument_still_returns_json(self):
        (self.work / "swiftc").symlink_to(shutil.which("false"))
        self.env["PATH"] = str(self.work) + os.pathsep + self.env["PATH"]
        examples = ROOT / "swift-host/examples"
        failure = self.invoke(examples / "Market.swift", "--checks", examples / "market.json",
                              "--view=-Name", "--json", status=2)
        self.assertIn("without a Swift host result", json.loads(failure.stdout)["error"])

    def test_linux_archive(self):
        archive = self.work / "runner.tar.gz"
        subprocess.run([ROOT / "tools/package-runner.sh", "--linux-only", archive], check=True)
        subprocess.run(["tar", "xf", archive], cwd=self.work, check=True)
        self.cli = self.work / "vphone"
        self.assertIn("swift-host", self.invoke("--help").stdout)
        self.assertTrue(os.access(self.work / "swift-host/run", os.X_OK))
        if HAS_SWIFT:
            result = self.invoke("--demo", "--repeat", "3", "--json", *TOOLCHAIN)
            summary = json.loads(result.stdout)
            host = Path(summary["output"])
            self.assertEqual(summary, json.loads((host.parent / "summary.json").read_bytes()))
            self.assertEqual((summary["scenarios"], summary["jobs"], summary["failed"]), (6, 2, 0))
            cases = json.loads((host / "report.json").read_bytes())["results"]
            self.assertEqual(len({case["pid"] for case in cases}), 6)
            for case in cases:
                self.assertEqual(case["completed"], len(case["steps"]))
                for frame in case["frames"]:
                    ET.parse(host / case["directory"] / frame)

    @unittest.skipUnless(HAS_SWIFT, "needs Swift or VPHONE_TEST_SWIFT_DOCKER=1")
    def test_export_and_fee_change(self):
        examples = ROOT / "swift-host/examples"
        copy = self.work / "My Shop.swift"
        source = (examples / "Market.swift").read_text()
        copy.write_text(source)
        suite = self.work / "checkout.json"
        suite.write_text((examples / "market.json").read_text())
        args = [copy.name, "--checks", suite.name, "--parallel", "1", *TOOLCHAIN]
        self.assertIn("2/2 passed", self.invoke(*args).stdout)
        cached = self.invoke(*args, "--json")
        self.assertEqual(json.loads(cached.stdout)["build"], "hit")
        copy.write_text(source.replace("delivery ? 6", "delivery ? 9"))
        failure = self.invoke(*args, "--output", "bad fee", status=1)
        self.assertIn("delivery step 6", failure.stdout)
        self.assertIn("$54", failure.stdout)
        self.assertIn("$57", failure.stdout)
        host = self.work / "bad fee/swift-host"
        failed, passed = json.loads((host / "report.json").read_bytes())["results"]
        self.assertTrue(passed["ok"])
        frame = host / failed["directory"] / failed["frames"][-1]
        self.assertIn(str(frame), failure.stdout)
        self.assertIn("$57", frame.read_text())
        self.invoke(*args, "--output", "bad fee", status=2)
        self.assertIn("$57", frame.read_text())

    @unittest.skipUnless(HAS_SWIFT, "needs Swift or VPHONE_TEST_SWIFT_DOCKER=1")
    def test_view_and_invalid_export(self):
        examples = ROOT / "swift-host/examples"
        args = [*TOOLCHAIN, examples / "Notebook.swift", "--view", "Notebook", "--checks"]
        self.assertIn("1/1 passed", self.invoke(*args, examples / "notes.json").stdout)
        checks = self.work / "actions.json"
        checks.write_text('{"recording":[["tap","Clear"]]}')
        failure = self.invoke(*args, checks, "--json", status=2)
        self.assertIn("assertion", json.loads(failure.stdout)["error"])
