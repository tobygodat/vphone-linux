import base64
import json
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

from render import render

try:
    from playwright.sync_api import sync_playwright
except ImportError:
    sync_playwright = None

REPLAY = Path(__file__).with_name("replay")
ATTACK = '</script><img src="https://example.invalid/x" onerror="alert(1)"><script>'


def frame(step, title):
    return {"step": step, "tree": [{"kind": "text", "title": title}]}


class ReplayTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.host = self.root / "swift-host"
        self.output = self.root / "replay.html"
        self.results = []

    def record(self, error=None, *, crash=False):
        number = f"{len(self.results) + 1:04d}"
        worker = self.host / number
        worker.mkdir(parents=True)
        result = {
            "name": "same name",
            "directory": number,
            "ok": error is None,
            "steps": [["tap", "Save"], ["expect", "Saved"], ["absent", "Draft"]],
        }
        self.results.append(result)
        if error:
            result["error"] = error
        if not crash:
            result.update(completed=1 if error else 3, frames=["000.svg", "001.svg"])
            trace = {
                "completed": result["completed"],
                "frames": [frame(0, "Draft"), frame(1, "Still pending" if error else "Saved")],
            }
            if error:
                result["failed_step"] = 2
                trace["failure"] = error
            (worker / "trace.json").write_text(json.dumps(trace))
        return worker

    def generate(self, *, status=0, direct=False):
        failed = sum(not x["ok"] for x in self.results)
        report = {
            "ok": not failed,
            "failed": failed,
            "scenarios": len(self.results),
            "results": self.results,
            "output": "/unrelated/private",
        }
        (self.host / "report.json").write_text(json.dumps(report))
        args = [self.host, "--output", self.output] if direct else [self.root]
        result = subprocess.run([REPLAY, *args], check=False, capture_output=True, text=True, timeout=10)
        self.assertEqual(result.returncode, status, result.stderr)
        if status:
            self.assertNotIn("Traceback", result.stderr)
            return None
        self.assertEqual(self.output.stat().st_mode & 0o777, 0o600)
        page = self.output.read_text()
        self.assertNotIn("/unrelated/private", page)
        self.assertNotIn(ATTACK, page)
        return json.loads(page.split('type="application/json">')[1].split("</script>")[0])

    def test_unique_evidence_per_repeat_and_shared_images(self):
        for _ in range(64):
            self.record()
            self.record("Expected Saved")
        payload = self.generate(direct=True)
        self.assertEqual(payload["runs"], [0, 1] * 64)
        self.assertEqual(len(payload["cases"]), 2)
        self.assertEqual(len(payload["images"]), 3)
        self.assertEqual(payload["cases"][1]["text"], ["Still pending"])
        self.assertLess(self.output.stat().st_size, 32 * 1024)
        self.generate(status=2)

    def test_markup_is_data_and_only_known_evidence_is_read(self):
        worker = self.record(ATTACK)
        self.results[0]["name"] = ATTACK
        trace = json.loads((worker / "trace.json").read_text())
        trace["frames"][1] = frame(1, ATTACK)
        (worker / "trace.json").write_text(json.dumps(trace))
        (worker / "001.svg").write_text("<svg onload='evil()'/>")
        (worker / "app.log").write_text("unrelated")
        (worker / "source.swift").write_text("unrelated")
        payload = self.generate()
        self.assertNotIn("unrelated", self.output.read_text())
        self.assertEqual(payload["cases"][0]["name"], ATTACK)
        svg = base64.b64decode(payload["images"][1]).decode()
        self.assertEqual(svg, render(frame(1, ATTACK)["tree"]))
        self.assertNotIn("<script", svg)

    def test_partial_and_invalid_trace(self):
        for value in ("{", "[]", '{"frames":null}', '{"completed":3,"frames":[{"step":0,"tree":[{}]}]}'):
            (self.record() / "trace.json").write_text(value)
        worker = self.record("Expected Saved")
        trace = json.loads((worker / "trace.json").read_text())
        trace["frames"].pop()
        (worker / "trace.json").write_text(json.dumps(trace))
        cases = self.generate()["cases"]
        self.assertTrue(all("warning" in case for case in cases))
        self.assertNotIn("text", cases[-1])
        self.assertEqual([f["step"] for f in cases[-1]["frames"]], [0])

    def test_no_symlinks_hardlinks_or_special_files(self):
        target = self.root / "private"
        target.write_text("unrelated")
        worker = self.record("exit", crash=True)
        (worker / "app.log").symlink_to(target)
        os.link(target, self.record("exit", crash=True) / "app.log")
        os.mkfifo(self.record("exit", crash=True) / "app.log")
        worker = self.record("exit", crash=True)
        worker.rmdir()
        worker.symlink_to(self.root)
        (self.root / "app.log").write_text("unrelated")
        cases = self.generate()["cases"]
        self.assertEqual([case["log"] for case in cases], [""])

    def test_oversized_or_missing_trace_and_bounded_log(self):
        with (self.record() / "trace.json").open("wb") as file:
            file.truncate(2**24)
        (self.record() / "trace.json").unlink()
        (self.record("exit", crash=True) / "app.log").write_bytes(b"ignore" + b"." * 4096 + ATTACK.encode())
        missing, crash = self.generate()["cases"]
        self.assertIn("warning", missing)
        self.assertTrue(crash["log"].endswith(ATTACK))
        self.assertEqual(len(crash["log"]), 4096)

    def test_bad_index_and_outcome_fail_closed(self):
        self.record()
        for key, value in (("directory", "../private"), ("steps", [[]]), ("ok", "yes"), ("completed", 0)):
            original = self.results[0][key]
            self.results[0][key] = value
            self.generate(status=2)
            self.results[0][key] = original
        self.assertFalse(self.output.exists())

    @unittest.skipUnless(sync_playwright and shutil.which("chromium"), "requires Playwright and Chromium")
    def test_offline_navigation(self):
        self.record()
        self.record(ATTACK)
        (self.record("exit", crash=True) / "app.log").write_text(ATTACK)
        self.generate()
        with sync_playwright() as playwright:
            browser = playwright.chromium.launch(executable_path=shutil.which("chromium"))
            page = browser.new_page(offline=True)
            requests = []
            page.on("request", lambda req: requests.append(req.url))
            page.on("pageerror", lambda error: self.fail(str(error)))
            page.goto(self.output.as_uri())
            self.assertEqual(page.locator("h2").inner_text(), "Step 2 failed")
            self.assertIn("Still pending", page.locator("#message").inner_text())
            self.assertGreater(page.locator("img").evaluate("img => img.naturalWidth"), 0)
            page.click("#before")
            self.assertEqual(page.locator("#caption").inner_text(), "Launch screen")
            page.click("#after")
            self.assertIn("step 1", page.locator("#caption").inner_text())
            page.click("#previous")
            self.assertEqual(page.locator("#position").inner_text(), "Step 1 of 3")
            page.select_option("#run", index=0)
            self.assertEqual(page.locator("h2").inner_text(), "All 3 steps passed")
            page.select_option("#run", index=2)
            self.assertTrue(page.locator("img").is_hidden())
            self.assertIn(ATTACK, page.locator("#message").inner_text())
            self.assertEqual(requests, [self.output.as_uri()])
            browser.close()


if __name__ == "__main__":
    unittest.main()
