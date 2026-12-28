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
sys.path.insert(0, str(ROOT / "swift-host"))
import support


class Optimization(unittest.TestCase):
    def levels(self, name, optimized=False):
        with tempfile.TemporaryDirectory() as temp:
            work, commands, files = Path(temp), [], support.module_files(name)

            def run(command):
                commands.append([str(part) for part in command])
                if len(commands) == 1 and len(files) > 1:
                    for path in files:
                        (work / name / name / f"{path.stem}.o").touch()

            chosen = support.Support([])
            chosen.optimized = optimized
            chosen.build(name, files, run, [], "clang", work, work / name, dict.fromkeys(support.SOURCES, work))
            return {"-Osize", "-Onone"} & set(commands[0]), chosen.kind

    def test_only_modules_that_compute_are_optimized(self):
        for name, wanted in {"CryptoKit": "-Osize", "Compression": "-Osize", "AVFAudio": "-Osize", "simd": "-Osize",
                             "UIKit": "-Onone", "CoreData": "-Onone", "VPhoneAssets": "-Onone"}.items():
            with self.subTest(name):
                self.assertEqual(self.levels(name), ({wanted}, "quick"))
                self.assertEqual(self.levels(name, optimized=True), ({"-Osize"}, "optimized"))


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
