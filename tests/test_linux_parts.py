"""How the GitHub workflow for the Linux tests splits the files and counts what the machines report."""

import importlib.util
import json
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parent.parent
SPEC = importlib.util.spec_from_file_location("linux_parts", ROOT / ".github/linux-tests/parts.py")
parts = importlib.util.module_from_spec(SPEC)
with mock.patch.object(sys, "dont_write_bytecode", True):
    SPEC.loader.exec_module(parts)


class LinuxParts(unittest.TestCase):
    def test_every_file_runs_on_one_machine(self):
        plan = parts.plan(ROOT, "full", [])
        files = [file for part in plan for file in part["files"]]
        self.assertEqual(len(files), len(set(files)))
        self.assertEqual(set(files), parts.find(ROOT, parts.runner(ROOT).FILES))
        self.assertLessEqual(len(plan), parts.MACHINES)

    def test_long_files_are_spread_out(self):
        plan = parts.split({"a", "b", "c", "d"}, {"a": {"A": 1200}, "b": {"B": 1000}, "c": {"C": 60, "D": 40}})
        self.assertEqual([part["files"] for part in plan], [["a"], ["b"], ["c", "d"]])

    def test_only_files_of_the_suite(self):
        for pattern in ("tests/nothing.py", "tools/*.py", "/etc/hosts", "../x.py"):
            with self.subTest(pattern=pattern), self.assertRaises(SystemExit):
                parts.plan(ROOT, "files", [pattern])

    def test_docker_files_run_apart(self):
        self.assertEqual([part["files"] for part in parts.plan(ROOT, "docker", [])], [[file] for file in parts.DOCKER])

    def count(self, *reports):
        with tempfile.TemporaryDirectory() as folder:
            for number, outcomes in enumerate(reports, 1):
                if outcomes is not None:
                    path = Path(folder, f"part-{number}")
                    path.mkdir()
                    (path / "outcomes.json").write_text(json.dumps({"outcomes": outcomes}))
            return parts.summary([{"part": 1, "files": ["a.py"]}, {"part": 2, "files": ["b.py"]}], folder)

    def test_counts_and_what_is_missing(self):
        good = {"a.py": {"A": {"A.x": ["ok", ""], "A.y": ["skipped", "needs Docker"]}}}
        text, passed = self.count(good, {"b.py": {"B": {"B.x": ["ok", ""]}}})
        self.assertTrue(passed)
        self.assertEqual(text, "OK: 3 tests in 2 files on 2 machines\n2 ok, 1 skipped\n1 skipped: needs Docker\n")
        for other, line in ((None, "did not run: b.py (machine 2)"), ({"b.py": {"B": {}}}, "did not run: b.py (machine 2)"),
                            ({"b.py": {"B": {"B.x": ["did not run", ""]}}}, "did not run: b.py B.x"),
                            ({"b.py": {"B": {"B.x": ["failed", "why"]}}}, "failed: b.py B.x why")):
            with self.subTest(line=line):
                text, passed = self.count(good, other)
                self.assertFalse(passed)
                self.assertIn(line, text.splitlines())


if __name__ == "__main__":
    unittest.main()
