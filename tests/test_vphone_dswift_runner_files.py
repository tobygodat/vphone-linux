"""The archive for another computer has the source of every module that an app can need."""

import subprocess
import sys
import tarfile
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
HOST = ROOT / "swift-host"
sys.path.insert(0, str(HOST))

import one_library
import support


class RunnerFiles(unittest.TestCase):
    def test_every_module_has_its_sources(self):
        with tempfile.TemporaryDirectory() as temp:
            archive = Path(temp) / "runner.tar.gz"
            subprocess.run([ROOT / "tools/package-runner.sh", "--linux-only", archive], check=True)
            with tarfile.open(archive) as packed:
                names = set(packed.getnames())
        for module in support.SOURCES:
            needed = {str(file.relative_to(ROOT)) for file in support.module_files(module)}
            self.assertTrue(needed, module)
            self.assertEqual(needed - names, set(), module)
        self.assertEqual({str(file.relative_to(ROOT)) for file in one_library.SOURCES} - names, set())


if __name__ == "__main__":
    unittest.main()
