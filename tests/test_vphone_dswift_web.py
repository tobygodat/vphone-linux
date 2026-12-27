"""Check `vphone swift --engine web`. Set VPHONE_TEST_WEB_ENGINE=1 to build and run the real engine in Docker."""

import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[1]
EXAMPLES = ROOT / "swift-host/examples"
sys.path.insert(0, str(ROOT / "swift-host/web"))
import engine  # noqa: E402


class WebEngine(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.work = Path(tmp.name)

    def swift(self, *arguments, status=0, env=None):
        output = self.work / f"out-{len(list(self.work.iterdir()))}"
        result = subprocess.run([sys.executable, ROOT / "tools/vphone_swift.py", "--engine", "web", "--json",
                                 "--output", output, *map(str, arguments)],
                                capture_output=True, text=True, env=env, check=False)
        self.assertEqual(result.returncode, status, result.stdout + result.stderr)
        return result, output / "swift-host"

    def test_needs_its_own_container(self):
        result = subprocess.run([sys.executable, ROOT / "tools/vphone_swift.py", "--demo", "--engine", "web", "--docker"],
                                capture_output=True, text=True, check=False)
        self.assertEqual(result.returncode, 2)
        self.assertIn("own Docker image", result.stderr)
        failure, output = self.swift("--demo", status=2, env=dict(os.environ, PATH=str(self.work)))
        self.assertIn("Docker", json.loads(failure.stdout)["error"])
        self.assertFalse(output.exists())

    def test_rejects_an_engine_the_hooks_do_not_fit(self):
        entry = self.work / engine.ENTRY
        entry.parent.mkdir(parents=True)
        entry.write_text("extension App {\n}\n")
        with mock.patch.object(engine, "step"), \
                mock.patch.object(engine.subprocess, "check_output", return_value=engine.COMMIT + "\n"), \
                self.assertRaisesRegex(ValueError, "Runtime"):
            engine.fetch(self.work)
        self.assertEqual(entry.read_text(), "extension App {\n}\n")

    def test_reports_drawn_frames_and_lenient_steps(self):
        app, checks = self.work / "app", self.work / "checks.json"
        checks.write_text(json.dumps({"a": [["expect", "x"]]}))
        trace = {"completed": 1, "drawn": True, "frames": [{"step": 0, "tree": []}],
                 "lenient": [{"step": 1, "reason": "drawn only"}]}
        for draw, status in ((True, 0), (False, 1)):
            app.write_text(f"#!{sys.executable}\nfrom pathlib import Path\n"
                           f"Path('trace.json').write_text({json.dumps(trace)!r})\n"
                           + ("Path('000.svg').write_text('<svg>engine</svg>')\n" if draw else ""))
            app.chmod(0o700)
            output = self.work / f"direct-{draw}"
            result = subprocess.run([sys.executable, ROOT / "swift-host/run", "--binary", app, "--checks", checks,
                                     "--output", output], capture_output=True, text=True, check=False)
            self.assertEqual(result.returncode, status, result.stdout + result.stderr)
            report = json.loads((output / "report.json").read_text())
            if draw:
                self.assertEqual((output / "0001/000.svg").read_text(), "<svg>engine</svg>")
                self.assertEqual((report["lenient_steps"], report["results"][0]["lenient"]), (1, trace["lenient"]))
            else:
                self.assertIn("did not draw 000.svg", report["results"][0]["error"])


@unittest.skipUnless(os.environ.get("VPHONE_TEST_WEB_ENGINE") == "1", "set VPHONE_TEST_WEB_ENGINE=1 (needs Docker)")
class RealEngine(WebEngine):
    def report(self, *arguments, status=0):
        _, output = self.swift(*arguments, status=status)
        report = json.loads((output / "report.json").read_text())
        for result in report["results"]:
            for frame in result.get("frames", []):
                self.assertIn("<svg", (output / result["directory"] / frame).read_text()[:200])
        return report

    def test_controls_locale_and_tasks(self):
        fixture = ROOT / "tests/fixtures/web"
        report = self.report(fixture / "Controls.swift", "--checks", fixture / "controls.json")
        self.assertEqual(report["engine"], engine.NAME)
        self.assertNotIn("lenient_steps", report)

    def test_examples(self):
        cases = {
            "Market": ([EXAMPLES / "Market.swift", "--checks", EXAMPLES / "market.json"], None),
            "TrailKit": ([*sorted((EXAMPLES / "TrailKit").glob("*.swift")), "--checks", EXAMPLES / "TrailKit/checks.json"], None),
            "Rally": ([EXAMPLES / "Rally.swift", "--checks", EXAMPLES / "rally.json"], None),
            "Notebook": ([EXAMPLES / "Notebook.swift", "--view", "Notebook", "--checks", EXAMPLES / "notes.json"], None),
            "Darkroom": ([*sorted((EXAMPLES / "Darkroom").glob("*.swift")), "--checks", EXAMPLES / "Darkroom/checks.json"], 6),
        }
        for name, (arguments, lenient) in cases.items():
            with self.subTest(name):
                self.assertEqual(self.report(*arguments).get("lenient_steps"), lenient)

    def test_mixer_names_differ(self):
        report = self.report(EXAMPLES / "Mixer.swift", "--checks", EXAMPLES / "mixer.json", status=1)
        self.assertEqual(report["results"][0]["error"], 'Expected one control named "Vocals", found 0')

    def test_says_that_resources_are_not_loaded(self):
        data = self.work / "data.json"
        data.write_text("[]")
        report, _ = self.swift(EXAMPLES / "Market.swift", "--checks", EXAMPLES / "market.json", "--resources", data)
        self.assertIn("doesn't read them yet", json.loads(report.stdout)["resources"]["skipped"][0])

    def test_failed_step_and_build_error(self):
        checks = self.work / "wrong.json"
        checks.write_text((EXAMPLES / "market.json").read_text().replace('"$54"', '"$57"'))
        report = self.report(EXAMPLES / "Market.swift", "--checks", checks, status=1)
        self.assertEqual((report["failed"], report["results"][0]["failed_step"]), (1, 6))
        broken = self.work / "Broken.swift"
        broken.write_text("import SwiftUI\nstruct Broken: View { var body: some View { Txt() } }\n")
        result, _ = self.swift(broken, "--view", "Broken", "--checks", checks, status=2)
        self.assertIn("Broken.swift:2", json.loads(result.stdout)["error"])


if __name__ == "__main__":
    unittest.main()
