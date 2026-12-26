"""Build a real private recording, relocate it and compare with the source runner."""

import hashlib
import json
import os
import platform
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
EXAMPLES = ROOT / "swift-host/examples"
DOCKER = ["--docker"] if os.getenv("VPHONE_TEST_SWIFT_DOCKER") == "1" else []
HAS_TOOLCHAIN = platform.machine() == "x86_64" and (DOCKER or shutil.which("swiftc"))


class SwiftBundle(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.work = Path(tmp.name) / "private, local"
        self.work.mkdir()
        self.builder = [ROOT / "vphone", "swift", *DOCKER]
        self.env = dict(os.environ, XDG_CACHE_HOME=str(self.work / "cache"))

    def invoke(self, *args, status=0, env=None):
        result = subprocess.run([*args, "--json"], cwd=self.work, env=env or self.env,
                                capture_output=True, text=True, timeout=120, check=False)
        self.assertEqual(result.returncode, status, result.stdout + result.stderr)
        return json.loads(result.stdout)

    def test_no_clobber(self):
        target = self.work / "existing.tar.xz"
        target.write_bytes(b"untouched")
        self.invoke(*self.builder, "--demo", "--pack", target, status=2)
        self.assertEqual(target.read_bytes(), b"untouched")
        self.invoke(*self.builder, "--demo", "--pack", "bad.zip", status=2)
        self.assertFalse((self.work / "bad.zip").exists())

    def unpack(self, summary):
        archive = self.work / summary["archive"]
        self.assertEqual(archive.stat().st_mode & 0o777, 0o600)
        self.assertEqual(archive.stat().st_size, summary["bytes"])
        self.assertEqual(hashlib.sha256(archive.read_bytes()).hexdigest(), summary["sha256"])
        subprocess.run(["tar", "xf", archive], cwd=self.work, check=True)
        bundle = self.work / f"relocated {archive.stem}"
        (self.work / "vphone-check").rename(bundle)
        manifest = json.loads((bundle / "manifest.json").read_bytes())
        paths = {"app", "run", "README.txt", "LICENSE", "checks.json", "vphone_swift.py", "swift-host/run",
                 "swift-host/render.py", "notices/Swift.txt", "notices/Foundation.txt", "notices/ICU.txt"}
        self.assertEqual(set(manifest["files_sha256"]), paths)
        files = {str(p.relative_to(bundle)) for p in bundle.rglob("*") if p.is_file()}
        self.assertEqual(files, paths | {"manifest.json"})
        for name, expected in manifest["files_sha256"].items():
            data = (bundle / name).read_bytes()
            self.assertEqual(hashlib.sha256(data).hexdigest(), expected)
            self.assertNotIn(os.fsencode(self.work), data)
        self.assertIn("GLIBC", manifest["minimum_versions"])
        plugin = ROOT / "swift-host/preview_macro.py"
        self.assertEqual(manifest["inputs_sha256"]["host"][plugin.name], hashlib.sha256(plugin.read_bytes()).hexdigest())
        return bundle

    def compare(self, source, replay):
        dirs = [Path(s["output"]) for s in (source, replay)]
        results = []
        for path, summary in zip(dirs, (source, replay)):
            self.assertEqual(summary, json.loads((path.parent / "summary.json").read_bytes()))
            cases = json.loads((path / "report.json").read_bytes())["results"]
            self.assertEqual(len({case.pop("pid") for case in cases}), summary["scenarios"])
            results.append(cases)
        self.assertEqual(*results)
        for case in results[0]:
            for name in ["trace.json", "app.log", *case["frames"]]:
                self.assertEqual(*[(p / case["directory"] / name).read_bytes() for p in dirs])

    @unittest.skipUnless(HAS_TOOLCHAIN, "needs Linux x86-64 Swift or VPHONE_TEST_SWIFT_DOCKER=1")
    def test_relocate_and_rebuild(self):
        src = self.work / "Shop copy.swift"
        src.write_text((EXAMPLES / "Market.swift").read_text() + "\n#Preview { Market() }\n")
        suite = self.work / "checkout.json"
        args = [*self.builder, src, "--checks", suite]
        suite.write_text('{"invalid":[["tap","more"]]}')
        self.invoke(*args, "--pack", "invalid.tar.xz", status=2)
        self.assertFalse((self.work / "invalid.tar.xz").exists())
        suite.write_bytes((EXAMPLES / "market.json").read_bytes())
        (self.work / ".env").write_text("must stay here")
        for status in (0, 1):
            if status:
                stamp = src.stat().st_mtime_ns
                src.write_text(src.read_text().replace("delivery ? 6", "delivery ? 9"))
                os.utime(src, ns=(stamp, stamp))
            bundle = self.unpack(self.invoke(*args, "--pack", f"shop-{status}.tar.xz"))
            repeats = ["--repeat", "3", "--parallel", "2"]
            source = self.invoke(*args, *repeats, status=status)
            worker = bundle / "run"
            offline = {"PATH": "/usr/bin:/bin"}
            replay = self.invoke(worker, *repeats, status=status, env=offline)
            self.compare(source, replay)
            self.assertEqual(replay["failed"], 3 * status)
            if status:
                self.assertEqual(replay["first_failure"]["failed_step"], 6)
                self.assertIn("$57", replay["first_failure"]["error"])
        src.unlink()
        suite.write_text('{"other":[["tap","more"],["eventually","$48","500"]]}')
        replay = self.invoke(worker, "--checks", suite, env=offline)
        self.assertEqual(replay["scenarios"], 1)
        for flags in (["--repeat", "5001"], ["--jobs", "65"], ["--timeout", "0"]):
            self.assertFalse(self.invoke(worker, *flags, env=offline, status=2)["ok"])
