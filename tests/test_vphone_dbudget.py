"""The test runner should size TCG for the workers, not the machine hosting a container."""
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
import vphone_test as runner


class Budget(unittest.TestCase):
    @mock.patch.dict(os.environ, {"TB_SIZE": ""})
    def test_each_worker_leaves_room_for_graphics(self):
        self.assertEqual(runner.cache_mib(8 << 30, 16 << 30, 1), 2048)
        self.assertEqual(runner.cache_mib(4 << 30, 10 << 30, 2), 512)
        with self.assertRaises(runner.GuestError):
            runner.cache_mib(8 << 30, 15 << 30, 2)

    @mock.patch.dict(os.environ, {"TB_SIZE": "1024"})
    def test_explicit_cache_must_fit(self):
        self.assertEqual(runner.cache_mib(8 << 30, 16 << 30, 1), 1024)
        with self.assertRaises(runner.GuestError):
            runner.cache_mib(4 << 30, 10 << 30, 2)

    @mock.patch.object(runner.snap, "available_memory", return_value=64 << 30)
    def test_nested_cgroup_and_reclaimable_cache(self, _):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            parent = root / "scope"
            leaf = parent / "runner"
            leaf.mkdir(parents=True)
            (leaf / "memory.max").write_text("max\n")
            (parent / "memory.max").write_text(str(12 << 30))
            (parent / "memory.current").write_text(str(3 << 30))
            (parent / "memory.stat").write_text(f"inactive_file {1 << 30}\n")
            self.assertEqual(runner.memory_budget(root, "0::/scope/runner\n"), 10 << 30)
            self.assertEqual(runner.memory_budget(parent, "0::/\n"), 10 << 30)
