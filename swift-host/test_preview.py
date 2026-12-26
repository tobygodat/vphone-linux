"""Test the loopback API and, with Playwright and Chromium, the browser-to-runner workflow."""

import http.client
import json
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

try:
    from playwright.sync_api import expect, sync_playwright
except ImportError:
    sync_playwright = None


HERE = Path(__file__).resolve().parent
MARKET = HERE / "examples" / "Market.swift"
NOTEBOOK = [HERE / "examples" / "Notebook.swift", "--view", "Notebook"]


class PreviewTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.base = Path(temp.name)
        cls.env = dict(os.environ, XDG_CACHE_HOME=str(cls.base / "cache"))
        cls.origin = cls.serve()

    @classmethod
    def serve(cls, *args):
        server = subprocess.Popen([HERE / "preview", *args], env=cls.env, text=True, stdout=subprocess.PIPE)
        cls.addClassCleanup(server.stdout.close)
        cls.addClassCleanup(server.wait, 10)
        cls.addClassCleanup(server.terminate)
        url = server.stdout.readline().strip()
        if not url.startswith("http://127.0.0.1:"):
            raise RuntimeError("Expected a private preview URL")
        return url.rstrip("/")

    def request(self, status, steps=None, path="/frame", **headers):
        conn = http.client.HTTPConnection(self.origin.removeprefix("http://"), timeout=10)
        self.addCleanup(conn.close)
        if steps is None:
            conn.request("GET", path, headers=headers)
        else:
            fields = {"Origin": self.origin, "Content-Type": "application/json", **headers}
            conn.request("POST", path, body=json.dumps(steps), headers=fields)
        response = conn.getresponse()
        self.assertEqual(response.status, status)
        self.assertIsNone(response.getheader("Access-Control-Allow-Origin"))
        return response.read()

    def test_private_routes(self):
        self.request(200, path="/")
        self.request(404, path="/../Host.swift")
        self.request(403, path="/", Host="example.org")
        self.request(403, [], Host="example.org")
        self.request(403, [], Origin="null")
        self.request(403, [], Origin="https://example.org")
        self.request(403, [], **{"Sec-Fetch-Site": "cross-site"})
        self.request(403, [], **{"Content-Type": "text/plain"})
        self.request(404, [], path="/run")

    def test_only_bounded_step_arrays(self):
        for steps in [
            {"sources": ["other.swift"]},
            [["tap"]],
            [["enter", "First name", 1]],
            [["exec", "anything"]],
            [["expect", "\ud800"]],
            [["tap", "delivery"]] * 129,
        ]:
            self.request(400, steps)
        self.request(413, [["enter", "First name", "x" * 32768]])

    def test_swift_frames_are_independent(self):
        first = json.loads(self.request(200, path="/initial"))
        self.assertIn("$24", first["svg"])
        self.assertIn(b"disabled", self.request(422, [["tap", "less"]]))
        steps = [["tap", "more"], ["tap", "delivery"], ["expect", "$54"]]
        self.assertIn("$54", json.loads(self.request(200, steps))["svg"])
        self.assertIn(b"Step 1", self.request(422, [["expect", "$54"]]))
        self.assertEqual(first, json.loads(self.request(200, [])))

    def replay(self, page, name, *sources, failed=False):
        path = self.base / f"{name}.json"
        with page.expect_download() as download:
            page.locator("#export").click()
        download.value.save_as(path)
        self.assertEqual(path.read_text(), page.locator("#json").text_content())
        result = subprocess.run(
            [HERE / "run", *sources, "--checks", path, "--output", self.base / name],
            check=False,
            env=self.env,
            capture_output=True,
            text=True,
        )
        self.assertEqual(result.returncode, int(failed), result.stderr + result.stdout)
        return json.loads(result.stdout)

    @unittest.skipUnless(sync_playwright and shutil.which("chromium"), "Needs Playwright and chromium")
    def test_record_export_replay(self):
        with sync_playwright() as api:
            browser = api.chromium.launch(executable_path=shutil.which("chromium"), chromium_sandbox=True)
            page = browser.new_page()
            page.goto(self.origin)
            expect(page.locator("#export")).to_be_disabled()
            page.get_by_role("button", name="+", exact=True).click()
            page.get_by_role("switch").click()
            page.get_by_role("textbox").press_sequentially("Mara")
            page.locator(".label").filter(has_text="$54").click()
            expect(page.locator("#count")).to_have_text("4")
            page.get_by_role("button", name="Inspect").click()
            page.get_by_role("button", name='toggle delivery = "on"').click()
            expect(page.locator("#message")).to_have_text("2 checks passed.")
            page.get_by_role("button", name="Place order", exact=True).click()
            page.locator(".label").filter(has_text="For Mara").click()
            expect(page.locator("#message")).to_have_text("3 checks passed.")
            page.locator("#replay").click()
            expect(page.locator("#message")).to_contain_text("Replayed.")
            self.replay(page, "delivery", MARKET)
            changed = self.base / "Changed.swift"
            changed.write_text(MARKET.read_text().replace("delivery ? 6", "delivery ? 9"))
            failure = self.replay(page, "regression", changed, failed=True)["first_failure"]
            self.assertEqual(failure["failed_step"], 4)
            self.assertIn("$57", failure["error"])
            page.locator("#undo").click()
            expect(page.locator("#count")).to_have_text("6")
            page.locator("#reset").click()
            expect(page.locator("#count")).to_have_text("0")
            expect(page.locator("#export")).to_be_disabled()
            page = browser.new_page(viewport={"width": 360, "height": 800}, has_touch=True, is_mobile=True)
            page.goto(self.serve(*NOTEBOOK))
            note = "Fir & pine <svg> 🌲"
            page.get_by_role("textbox").fill(note)
            page.get_by_role("button", name="Save note").tap()
            page.locator(".label").filter(has_text=note).tap()
            expect(page.locator("#message")).to_have_text("1 check passed.")
            self.assertTrue(page.evaluate("document.documentElement.scrollWidth <= innerWidth"))
            self.replay(page, "notes", *NOTEBOOK)
            browser.close()


if __name__ == "__main__":
    unittest.main()
