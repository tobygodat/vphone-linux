"""A transferred host must build a new app after its original checkout goes away."""

import json
import os
import shutil
import subprocess
import tempfile
import unittest
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


@unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
class HostTransfer(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.work = Path(temp.name)
        cls.file = cls.work / "hosts.zip"
        with tempfile.TemporaryDirectory(dir=cls.work) as donor:
            bundle = Path(donor) / "runner.tar.gz"
            subprocess.run([ROOT / "tools/package-runner.sh", "--linux-only", bundle], check=True)
            subprocess.run(["tar", "xf", bundle], cwd=donor, check=True)
            subprocess.run([Path(donor) / "swift-host/cache", "export", cls.file], check=True, capture_output=True,
                           env=dict(os.environ, HOME=donor, XDG_CACHE_HOME=donor))

    def setUp(self):
        self.folder = self.work / self._testMethodName
        self.folder.mkdir()
        self.env = dict(os.environ, XDG_CACHE_HOME=str(self.folder))
        self.env.pop("VPHONE_HOST_STORE", None)

    def invoke(self, action, path, success=True):
        result = subprocess.run([ROOT / "swift-host/cache", action, path], capture_output=True, env=self.env, text=True)
        self.assertEqual(result.returncode == 0, success, result.stdout + result.stderr)
        return result.stderr

    def test_only_host_modules_are_shared(self):
        self.assertEqual(self.file.stat().st_mode & 0o777, 0o600)
        with zipfile.ZipFile(self.file) as archive:
            for name in archive.namelist():
                self.assertTrue(name == "manifest.json" or name.endswith((".o", ".a", ".swiftmodule")), name)
            self.assertNotIn(str(self.work), archive.read("manifest.json").decode())
        self.assertIn("choose a new file", self.invoke("export", self.file, False))

    def test_apps_use_the_import_without_recompiling_either_host(self):
        self.invoke("import", self.file)
        cache = self.folder / "vphone-swift-host"
        before = {p: p.stat().st_ino for p in cache.glob("*/Batch.o")}
        self.assertEqual(len(before), 2)
        self.invoke("import", self.file)
        for name, step in (("first", ["expect", "first"]), ("next", ["eventually", "next", "1000"])):
            source = self.folder / "Screen.swift"
            source.write_text(f'import SwiftUI\nstruct Screen: View {{ var body: some View {{ Text("{name}") }} }}\n')
            checks = self.folder / "steps.json"
            checks.write_text(json.dumps({name: [step]}))
            output = self.folder / name
            result = subprocess.run([ROOT / "swift-host/run", source, "--view", "Screen", "--checks", checks,
                                     "--output", output], env=self.env, text=True, capture_output=True)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertEqual(json.loads(result.stdout)["build"], "built")
            self.assertIn(name, (output / "0001/000.svg").read_text())
        self.assertEqual({p: p.stat().st_ino for p in cache.glob("*/Batch.o")}, before)

    def test_mismatch_and_incomplete_files_publish_nothing(self):
        for problem in ("compiler", "target", "parallel", "inputs", "missing", "extra", "corrupt"):
            with self.subTest(problem=problem):
                bad = self.folder / f"{problem}.zip"
                with zipfile.ZipFile(self.file) as src, zipfile.ZipFile(bad, "w") as dest:
                    manifest = json.loads(src.read("manifest.json"))
                    if problem in manifest:
                        manifest[problem] = "other"
                    dest.writestr("manifest.json", json.dumps(manifest))
                    for name in src.namelist():
                        if name == "manifest.json" or (problem == "missing" and name == "waits/Batch.o"):
                            continue
                        data = src.read(name)
                        dest.writestr(name, data[:-1] if problem == "corrupt" and name == "waits/Batch.o" else data)
                    if problem == "extra":
                        dest.writestr("../unexpected", "extra")
                self.invoke("import", bad, False)
                self.assertFalse(list(self.folder.glob("vphone-swift-host/*/Batch.o")))


COUNTER = """import SwiftUI
import UIKit

struct Screen: View {
    @State private var count = 1
    var body: some View {
        VStack {
            Text(Model().title(count)).foregroundStyle(Color(uiColor: .systemTeal))
            Text(1234.5, format: .number)
            Text(#fileID)
            Button("More") { withAnimation { count += 1 } }
        }
    }
}
"""
MODEL = """import Foundation

struct Model {
    let old = "unused".capitalized
    func title(_ count: Int) -> String { "Boxes: \\(count)" }
}
"""
CLOCK = """import SwiftUI

struct Screen: View {
    @State private var late = false
    var body: some View {
        Text(late ? "late" : "early").onAppear { Timer.scheduledTimer(withTimeInterval: 5, repeats: false) { _ in late = true } }
    }
}
"""


@unittest.skipUnless(shutil.which("swiftc") and shutil.which("ld.lld"), "needs Swift and lld on PATH")
class LibraryTransfer(unittest.TestCase):
    """An archive with the shared library serves every ordinary check, whatever the app uses."""

    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.work = Path(temp.name)
        cls.file = cls.work / "grid.zip"
        env = dict(os.environ, XDG_CACHE_HOME=str(cls.work / "donor"), VPHONE_HOST_DOWNLOAD="0")
        env.pop("VPHONE_HOST_STORE", None)
        subprocess.run([ROOT / "swift-host/cache", "export", "--grid", cls.file], check=True, capture_output=True, env=env)
        cls.env = dict(env, XDG_CACHE_HOME=str(cls.work / "cache"))
        subprocess.run([ROOT / "swift-host/cache", "import", "--grid", cls.file], check=True, capture_output=True, env=cls.env)
        cls.cache = cls.work / "cache/vphone-swift-host"

    def check(self, files, steps, env=None, view="Screen", status=0):
        folder = self.work / "app"
        shutil.rmtree(folder, ignore_errors=True)
        folder.mkdir()
        sources = [folder / name for name in files]
        for source, text in zip(sources, files.values()):
            source.write_text(text)
        (folder / "checks.json").write_text(json.dumps({"screen": steps}))
        result = subprocess.run([ROOT / "swift-host/run", *sources, *(["--view", view] if view else []), "--checks",
                                 folder / "checks.json", "--output", folder / "out"], env=env or self.env, text=True, capture_output=True)
        self.assertEqual(result.returncode, status, result.stdout + result.stderr)
        if status:
            return json.loads(result.stdout)["error"]
        screens = {path.name: path.read_text() for path in (folder / "out/0001").iterdir()}
        return json.loads(result.stdout)["build"], screens, result.stderr

    def compiled(self):
        """The hosts and support modules in the cache."""
        return {path.parent.name for pattern in ("*/include", "support-*/*.swiftmodule") for path in self.cache.glob(pattern)}

    def test_checks_and_edits_compile_no_host_and_show_the_same(self):
        before = self.compiled()
        local = dict(os.environ, XDG_CACHE_HOME=str(self.work / "local"))
        steps = [["expect", "1,234.5"], ["tap", "More"]]
        for title in ("Boxes", "Crates"):
            files = {"Screen.swift": COUNTER, "Model.swift": MODEL.replace("Boxes", title)}
            build, screens, diagnostics = self.check(files, [*steps, ["expect", f"{title}: 2"]])
            self.assertEqual(build, "built")
            self.assertEqual(self.check(files, [*steps, ["expect", f"{title}: 2"]])[0], "hit")
            _, expected, _ = self.check(files, [*steps, ["expect", f"{title}: 2"]], local)
            self.assertEqual(screens, expected)
            self.assertEqual(diagnostics, "")
        self.assertEqual(self.compiled(), before)

    def test_a_check_that_jumps_to_a_timer_keeps_its_own_host(self):
        before = self.compiled()
        _, screens, _ = self.check({"Screen.swift": CLOCK}, [["eventually", "late", "6000"]])
        self.assertIn("late", screens["001.svg"])
        self.assertGreater(len(self.compiled() - before), 0)
        self.assertFalse(list(self.cache.glob("alone-*")))

    def test_an_app_without_a_start_is_refused(self):
        for files in ({"Screen.swift": CLOCK}, {"Screen.swift": COUNTER, "Model.swift": MODEL}):
            self.assertIn("undefined symbol: main", self.check(files, [["expect", "early"]], view=None, status=2))


if __name__ == "__main__":
    unittest.main()
