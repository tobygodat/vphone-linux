"""Test many live apps in one page: through its server, and with genuine browser input."""

import http.client
import json
import os
import platform
import shutil
import signal
import subprocess
import tempfile
import time
import unittest
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

try:
    from playwright.sync_api import expect, sync_playwright
except ImportError:
    sync_playwright = None

HERE = Path(__file__).resolve().parent
SOURCE = r"""import Glibc
import SwiftUI

@main struct Kiosk: App {
    init() {
        let file = fopen(getenv("LEDGER"), "a")!
        fputs("\(getpid())\n", file)
        fclose(file)
    }
    var body: some Scene { WindowGroup { Panel() } }
}

struct Panel: View {
    @State var count = 0
    @State var note = ""
    @State var late = false
    var body: some View {
        Text("Count \(count)")
        LinearGradient(colors: [count == 0 ? .red : .blue, .white], startPoint: .top, endPoint: .bottom).frame(height: 20)
        TextField("Note", text: $note)
        Text("Reads \(note)")
        Toggle("Late", isOn: $late)
        Button("Add") { count += 1 }
        Button("Crash") { fatalError("Paper jam") }
        Button("Leave") { exit(3) }
        Button("Block") { sleep(60) }
    }
}
"""


@unittest.skipUnless(shutil.which("swiftc") and platform.machine() == "x86_64", "needs Linux x86-64 Swift")
class GridTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.root = Path(temp.name)
        cls.source = cls.root / "Kiosk.swift"
        cls.source.write_text(SOURCE)
        cls.folder = cls.root / "Pair"
        cls.folder.mkdir()
        (cls.folder / "Main.swift").write_text(
            "import SwiftUI\n@main struct Pair: App { var body: some Scene { WindowGroup { Other() } } }\n")
        (cls.folder / "Other.swift").write_text('import SwiftUI\nstruct Other: View { var body: some View { Text("Second file") } }\n')
        cls.broken = cls.root / "Broken.swift"
        cls.broken.write_text("import SwiftUI\nlet x: Int = missing\n")

    def serve(self, *args):
        self.work = self.root / self._testMethodName
        self.work.mkdir()
        self.ledger = self.work / "ledger"
        self.ledger.touch()
        env = dict(os.environ, XDG_CACHE_HOME=str(self.root / "cache"), TMPDIR=str(self.work), LEDGER=str(self.ledger))
        self.server = subprocess.Popen([HERE.parent / "vphone", "swift", "grid", *args], env=env, text=True,
                                       stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        self.addCleanup(self.server.stdout.close)
        self.addCleanup(self.server.stderr.close)
        self.addCleanup(self.server.wait, 10)
        self.addCleanup(self.server.terminate)
        self.origin = self.server.stdout.readline().strip().rstrip("/")
        self.assertRegex(self.origin, r"^http://127\.0\.0\.1:\d+$")

    def request(self, path, body=None, status=200, **headers):
        connection = http.client.HTTPConnection(self.origin[7:], timeout=20)
        fields = {"Origin": self.origin, "Content-Type": "application/json", **headers}
        try:
            connection.request("GET" if body is None else "POST", path, body and json.dumps(body), fields)
            response = connection.getresponse()
            result = json.load(response)
            self.assertEqual(response.status, status, result)
            return result
        finally:
            connection.close()

    def until(self, check):
        deadline = time.monotonic() + 20
        while not (result := check()):
            self.assertLess(time.monotonic(), deadline)
            time.sleep(0.02)
        return result

    def settled(self):
        def ready():
            rows = self.request("/sessions")
            return rows if all(row["state"] != "starting" for row in rows) else None
        return self.until(ready)

    def step(self, number, *step, revision=1, status=200):
        return self.request("/step", {"session": number, "revision": revision, "step": step}, status)

    def titles(self, reply):
        (state,) = reply["sessions"]
        return [item["title"] for item in reply["drawings"][state["drawing"]]["items"]]

    def finish(self):
        self.server.send_signal(signal.SIGINT)
        self.assertEqual(self.server.wait(10), 0, self.server.stderr.read())
        for pid in self.ledger.read_text().split():
            self.assertFalse(Path("/proc", pid).exists(), pid)
        self.assertFalse(list(self.work.glob("swift-explore-*")))

    def test_sessions_are_independent(self):
        self.serve(self.source, "--sessions", "6", "--timeout", "3")
        self.assertEqual([row["state"] for row in self.settled()], ["running"] * 6)
        same = self.request("/screens/1,2,3,4,5,6")
        self.assertEqual(len(same["drawings"]), 1)
        self.assertEqual(len({state["drawing"] for state in same["sessions"]}), 1)

        self.assertIn("Count 1", self.titles(self.step(1, "tap", "Add")))
        self.assertIn("Count 0", self.titles(self.request("/screens/2")))
        self.assertIn("changed", self.step(1, "tap", "Add", status=409)["error"])
        self.assertIn("Reads é", self.titles(self.step(1, "enter", "Note", "é", revision=2)))

        crashed = self.step(2, "tap", "Crash")["sessions"][0]
        self.assertEqual(crashed["state"], "failed")
        self.assertRegex(crashed["error"], r"crashed \(SIG\w+\)[\s\S]*Paper jam")
        self.assertIn("Count 0", self.titles(self.request("/screens/2")))
        self.assertIn("not running", self.step(2, "tap", "Add", status=409)["error"])
        self.assertIn("status 3", self.step(3, "tap", "Leave")["sessions"][0]["error"])
        self.assertRegex(self.step(4, "expect", "Count 7")["sessions"][0]["error"], "^Step 1: .*Count 7")

        with ThreadPoolExecutor(2) as pool:
            blocked = pool.submit(self.step, 5, "tap", "Block")
            time.sleep(0.5)
            self.assertIn("Count 2", self.titles(self.step(1, "tap", "Add", revision=3)))
            self.assertEqual(self.request("/stop", {"session": 5})["sessions"][0]["state"], "stopped")
            self.assertEqual(blocked.result()["sessions"][0]["state"], "stopped")
        self.assertIn("Timed out after 3s", self.step(6, "tap", "Block")["sessions"][0]["error"])

        memory = self.request("/memory")
        self.assertEqual({number for number, kib in memory["sessions"].items() if kib}, {"1"})
        self.assertGreater(memory["launchers"], 100)
        self.assertGreater(memory["server"], 1000)
        self.finish()

    def test_app_that_dies_between_steps(self):
        self.serve(self.source, "--sessions", "2")
        self.settled()
        os.kill(int(self.ledger.read_text().split()[0]), signal.SIGTERM)

        def noticed():
            self.request("/memory")
            return [row["error"] for row in self.request("/sessions") if row["state"] == "failed"]
        self.assertIn("SIGTERM", self.until(noticed)[0])
        self.finish()

    def test_only_this_page_can_ask(self):
        self.serve(self.source, "--sessions", "1")
        self.settled()
        step = {"session": 1, "revision": 1, "step": ["tap", "Add"]}
        for fields in [{"Origin": "null"}, {"Host": "bad"}, {"Sec-Fetch-Site": "cross-site"}]:
            self.request("/step", step, 403, **fields)
            self.request("/screens/1", None, 403, **fields)
        for bad in [dict(step, session=2), dict(step, session=True), dict(step, step=["tap"]), dict(step, step="tap"), [], 1]:
            self.request("/step", bad, 400)
        self.request("/step", dict(step, revision=None), 409)
        self.request("/screens/1,2", status=404)
        self.request("/live/step", [], 404)
        self.assertIn("Count 0", self.titles(self.request("/screens/1")))
        self.finish()

    def test_several_apps_and_one_that_does_not_compile(self):
        self.serve(self.source, self.broken, self.folder, "--sessions", "5")
        rows = self.settled()
        self.assertEqual([row["app"] for row in rows], ["Kiosk", "Kiosk", "Broken", "Broken", "Pair"])
        self.assertEqual([row["state"] for row in rows], ["running", "running", "failed", "failed", "running"])
        self.assertIn("Broken.swift", rows[2]["error"])
        self.assertIn("missing", rows[2]["error"])
        self.assertEqual(self.titles(self.request("/screens/5")), ["Second file"])
        self.finish()

    def test_input_errors(self):
        for args, message in [
            ([], "one source per app"), ([self.source, "--sessions", "0"], "--sessions"),
            ([self.source, "--sessions", "257"], "--sessions"), ([self.source, self.broken, "--sessions", "1"], "one per app"),
            ([self.broken], "No app compiled"),
        ]:
            with self.subTest(args=args):
                env = dict(os.environ, XDG_CACHE_HOME=str(self.root / "cache"))
                result = subprocess.run([HERE.parent / "vphone", "swift", "grid", *args], env=env, capture_output=True,
                                        text=True, timeout=180, check=False)
                self.assertEqual((result.returncode, result.stdout), (2, ""), result.stderr)
                self.assertIn(message, result.stderr)

    @unittest.skipUnless(sync_playwright and shutil.which("chromium"), "Needs Playwright and chromium")
    def test_watch_and_drive_in_a_browser(self):
        self.serve(self.source, "--sessions", "40")
        with sync_playwright() as api:
            browser = api.chromium.launch(executable_path=shutil.which("chromium"), chromium_sandbox=True)
            page = browser.new_page(viewport={"width": 900, "height": 700})
            problems, asked = [], []
            page.on("pageerror", lambda error: problems.append(str(error)))
            page.on("request", lambda request: asked.append(request.url) if "/screens/" in request.url else None)
            page.goto(self.origin)
            expect(page.locator("#states")).to_have_text("40 running")
            tiles = page.locator(".tile")
            expect(tiles.nth(0)).to_contain_text("Count 0")
            expect(tiles.nth(0)).to_contain_text("KiB")
            drawn = {int(n) for url in asked for n in url.rsplit("/", 1)[1].split(",")}
            self.assertNotIn(40, drawn)
            tiles.nth(39).scroll_into_view_if_needed()
            expect(tiles.nth(39)).to_contain_text("Count 0")

            tiles.nth(1).click()
            screen = page.locator("#screen")
            expect(page.locator("#name")).to_have_text("2 · Kiosk")
            screen.get_by_role("button", name="Add").click()
            expect(screen).to_contain_text("Count 1")
            field = screen.get_by_role("textbox", name="Note")
            field.click()
            page.keyboard.type("Night ferry", delay=5)
            expect(screen).to_contain_text("Reads Night ferry")
            expect(field).to_be_focused()
            screen.get_by_role("switch", name="Late").click()
            expect(screen.get_by_role("switch", name="Late")).to_have_attribute("aria-checked", "true")
            page.keyboard.press("Escape")
            expect(page.locator("dialog")).to_be_hidden()
            page.evaluate("location.hash = 1; document.querySelector('#close').click(); location.hash = 2")
            expect(page.locator("#name")).to_have_text("2 · Kiosk")
            expect(screen).to_contain_text("Reads Night ferry")
            page.keyboard.press("Escape")
            expect(page.locator("dialog")).to_be_hidden()
            expect(tiles.nth(1)).to_contain_text("Count 1")
            expect(tiles.nth(0)).to_contain_text("Count 0")

            # An answer that a later step overtakes must not leave the tile on the older screen.
            overtaken = []

            def overtake(route):
                if overtaken:
                    return route.continue_()
                overtaken.append(route)
                answer = route.fetch()
                self.step(3, "tap", "Add", revision=2)
                time.sleep(0.5)
                route.fulfill(response=answer)
            page.route("**/screens/*", overtake)
            self.step(3, "tap", "Add")
            expect(tiles.nth(2)).to_contain_text("Count 2")

            other = browser.new_page()
            other.goto(self.origin + "/#2")
            expect(other.locator("#screen")).to_contain_text("Reads Night ferry")
            other.get_by_role("button", name="Add").click()
            expect(tiles.nth(1)).to_contain_text("Count 2")
            other.get_by_role("button", name="Crash").click()
            expect(other.locator("#error")).to_contain_text("Paper jam")
            expect(page.locator("#states")).to_have_text("39 running · 1 failed")
            expect(tiles.nth(1)).to_contain_text("Paper jam")
            other.goto(self.origin + "/#30")
            other.reload()
            other.get_by_role("button", name="Stop app").click()
            expect(page.locator("#states")).to_have_text("38 running · 1 stopped · 1 failed")
            self.assertEqual(problems, [])
            browser.close()
        self.finish()


if __name__ == "__main__":
    unittest.main()
