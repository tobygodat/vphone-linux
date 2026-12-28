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

import support


class RunnerFiles(unittest.TestCase):
    def test_every_module_has_its_sources(self):
        with tempfile.TemporaryDirectory() as temp:
            archive = Path(temp) / "runner.tar.gz"
            subprocess.run([ROOT / "tools/package-runner.sh", "--linux-only", archive], check=True)
            with tarfile.open(archive) as packed:
                names = set(packed.getnames())
        for module, pattern in support.SOURCES.items():
            for file in HOST.glob(pattern):
                with self.subTest(module=module):
                    self.assertIn(str(file.relative_to(ROOT)), names)


if __name__ == "__main__":
    unittest.main()
