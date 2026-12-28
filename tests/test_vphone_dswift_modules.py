"""Apps that import different modules share the compiled ones that they have in common."""

import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


@unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
class Checkouts(unittest.TestCase):
    def test_only_checkouts_with_the_same_files_share_a_host(self):
        def host(checkout):
            code = ("import argparse, runpy, sys; sys.path.insert(0, sys.argv[1]); "
                    "args = argparse.Namespace(sources=[], view=None, swift_version='6', default_isolation='nonisolated'); "
                    "print(runpy.run_path(sys.argv[1] + '/run')['build'](args, host_only='locate').name)")
            return subprocess.run([sys.executable, "-B", "-c", code, checkout], check=True, capture_output=True, text=True).stdout

        with tempfile.TemporaryDirectory() as temp:
            copy = Path(temp) / "another/checkout"
            shutil.copytree(ROOT / "swift-host", copy, ignore=shutil.ignore_patterns("__pycache__"))
            self.assertEqual(host(copy), host(ROOT / "swift-host"))
            for name in ("Badge.swift", "Combine/Core.swift", "Batch.c", "preview_macro.py"):
                with self.subTest(name):
                    before = (copy / name).read_bytes()
                    (copy / name).write_bytes(before + b"\n")
                    same = host(copy) == host(ROOT / "swift-host")
                    (copy / name).write_bytes(before)
                    self.assertFalse(same)

    def test_a_module_edited_while_it_compiles_is_not_kept(self):
        with tempfile.TemporaryDirectory() as temp:
            work = Path(temp)
            shutil.copytree(ROOT / "swift-host", work / "checkout", ignore=shutil.ignore_patterns("__pycache__"))
            edited = work / "checkout/frameworks/Compression/Compression.swift"
            tools = work / "tools"
            tools.mkdir()
            wrapper = tools / "swiftc"
            wrapper.write_text(f"#!/bin/sh\ncase \"$*\" in *'-module-name Compression '*) echo '// edited' >> '{edited}';; esac\n"
                               f"exec '{shutil.which('swiftc')}' \"$@\"\n")
            wrapper.chmod(0o755)
            source, checks, store = work / "App.swift", work / "checks.json", work / "store"
            source.write_text("import SwiftUI\nimport Compression\nstruct Root: View { var body: some View { Text(\"works\") } }\n")
            checks.write_text(json.dumps({"check": [["expect", "works"]]}))
            env = dict(os.environ, XDG_CACHE_HOME=str(work / "cache"), VPHONE_HOST_STORE=str(store), PATH=f"{tools}:{os.environ['PATH']}")
            result = subprocess.run([sys.executable, "-B", work / "checkout/run", source, "--view", "Root", "--checks", checks, "--output", work / "run"],
                                    env=env, capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("Host changed during compilation", result.stdout + result.stderr)
            self.assertEqual([folder for folder in store.glob("support-*") if folder.is_dir()], [])

    def test_a_shared_module_names_no_checkout(self):
        """A compiler message must not quote the files of another checkout, which may have changed since."""
        with tempfile.TemporaryDirectory() as temp:
            work = Path(temp)
            source, checks = work / "App.swift", work / "checks.json"
            source.write_text("import SwiftUI\nimport UIKit\nstruct Root: View { var body: some View { Text(UIColor.red == .red ? \"same\" : \"\") } }\n")
            checks.write_text(json.dumps({"check": [["expect", "same"]]}))
            env = dict(os.environ, XDG_CACHE_HOME=str(work / "cache"))
            result = subprocess.run([ROOT / "vphone", "swift", source, "--view", "Root", "--checks", checks, "--output", work / "run"],
                                    env=env, capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            source.write_text("import SwiftUI\nimport UIKit\nstruct Root: View { var body: some View { Text(\"a\").badge(1.5, 2) } }\nlet color = UIColor(shade: 1)\n")
            result = subprocess.run([ROOT / "vphone", "swift", source, "--view", "Root", "--checks", checks, "--output", work / "next"],
                                    env=env, capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("App.swift:3:", result.stdout + result.stderr)
        self.assertNotIn(str(ROOT / "swift-host"), result.stdout + result.stderr)


@unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
class Modules(unittest.TestCase):
    def test_a_module_is_compiled_once_for_all_apps(self):
        apps = {
            "Plain": ("import UIKit", "UIColor.red == .red"),
            "Web": ("import SafariServices\nimport UIKit", "SFSafariViewController(url: URL(string: \"https://example.com\")!) is UIViewController"),
        }
        with tempfile.TemporaryDirectory() as temp:
            work = Path(temp)
            store = work / "store"
            store.mkdir()
            env = dict(os.environ, XDG_CACHE_HOME=str(work / "cache"), VPHONE_HOST_STORE=str(store))
            # The runner's hosts are fine here, but not the modules that other tests have compiled.
            for host in Path(os.getenv("VPHONE_HOST_STORE") or store).glob("[!s]*"):
                if (host / "include").is_dir():
                    (store / host.name).symlink_to(host.resolve())
            for name, (imports, use) in apps.items():
                source, checks = work / f"{name}.swift", work / f"{name}.json"
                source.write_text(f"import Foundation\n{imports}\nimport SwiftUI\n"
                                  f"struct Root: View {{ var body: some View {{ Text({use} ? \"{name} works\" : \"broken\") }} }}\n")
                checks.write_text(json.dumps({"check": [["expect", f"{name} works"]]}))
                result = subprocess.run([ROOT / "vphone", "swift", source, "--view", "Root", "--checks", checks, "--output", work / name],
                                        env=env, capture_output=True, text=True)
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            made = [path.stem for path in store.glob("support-*/*.swiftmodule")]
        self.assertEqual(sorted(made), sorted(set(made)))
        self.assertLessEqual({"CoreGraphics", "SafariServices", "UIKit"}, set(made))


if __name__ == "__main__":
    unittest.main()
