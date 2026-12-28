"""Test --live through the loopback recorder and genuine browser input."""

import http.client
import json
import os
import shutil
import signal
import subprocess
import sys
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
PREVIEW = HERE / "preview"
PRESS = HERE / "fixtures/Press.swift"
SOURCE = r"""import Glibc
import SwiftUI

func log(_ event: String) {
    let file = fopen(getenv("LEDGER"), "a")!
    fputs("\(getpid()) \(event)\n", file)
    fclose(file)
}

@main struct Meter: App {
    init() {
        log("launch")
        if getenv("BLOCK") != nil { sleep(60) }
    }
    var body: some Scene { WindowGroup { Counter() } }
}

struct Counter: View {
    @State var count = 0
    @State var note = ""
    @State var reviewing = false
    var body: some View {
        Text("Count \(count)")
        if note.count % 2 == 1 { Button("Clear") { note = "" } }
        TextField("Note", text: $note)
        Button(access(getenv("MARKER"), F_OK) == 0 ? "Changed" : "Add") {
            log("add")
            count += 1
        }.accessibilityIdentifier("plus")
        Button("Crash") { raise(SIGKILL) }
        Button("Block") { log("blocked"); sleep(60) }
        if reviewing {
            Button("Dispatch") { log("dispatch") }.accessibilityIdentifier("action")
        } else {
            Button("Review") { usleep(300000); reviewing = true }.accessibilityIdentifier("action")
        }
    }
}
"""


MOVES = """import SwiftUI
@main struct Moves: App { var body: some Scene { WindowGroup { Root() } } }
struct Root: View {
    @State var on = false
    @State var beats = false
    var body: some View {
        VStack(alignment: .leading) {
            Button("Go") { withAnimation(.linear(duration: 0.5)) { on.toggle() } }
            Button("Beat") { beats = true }
            Button("Nothing") {}
            Color.red.frame(width: on ? 200 : 100, height: 20)
            Circle().fill(.blue).frame(width: 20, height: 20).scaleEffect(beats ? 2 : 1)
                .animation(.linear(duration: 0.2).repeatForever(), value: beats)
        }.frame(width: 300, alignment: .leading)
    }
}
"""


class LivePreviewTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.root = Path(temp.name)
        cls.source = cls.root / "Meter.swift"
        cls.source.write_text(SOURCE)

    def setUp(self):
        self.work = self.root / self._testMethodName
        self.work.mkdir()
        self.ledger = self.work / "ledger"
        self.marker = self.work / "marker"
        self.env = dict(
            os.environ,
            XDG_CACHE_HOME=str(self.root / "cache"),
            TMPDIR=str(self.work),
            MARKER=str(self.marker), VPHONE_REBUILD="1",
            LEDGER=str(self.ledger),
        )

    def serve(self, *args, idle=False):
        command = [PREVIEW]
        if idle:
            command = [
                sys.executable,
                "-c",
                "import runpy; f=runpy.run_path('preview')['main']; f.__globals__['LIVE_IDLE']=0.3; f()",
            ]
        server = subprocess.Popen(
            [*command, "--live", *(args or [self.source])],
            cwd=HERE,
            env=self.env,
            text=True,
            stdout=subprocess.PIPE,
        )
        self.addCleanup(server.stdout.close)
        self.addCleanup(server.wait, 5)
        self.addCleanup(server.terminate)
        self.origin = server.stdout.readline().strip().rstrip("/")
        self.assertTrue(self.origin.startswith("http://127.0.0.1:"))
        return server

    def request(self, path, steps=None, revision=None, status=200, **headers):
        connection = http.client.HTTPConnection(self.origin[7:], timeout=10)
        fields = {"Origin": self.origin, "Content-Type": "application/json", **headers}
        if revision:
            fields["X-Revision"] = revision
        try:
            if steps is None:
                connection.request("GET", path, headers=fields)
            else:
                connection.request("POST", path, json.dumps(steps), fields)
            response = connection.getresponse()
            result = json.load(response)
            self.assertEqual(response.status, status, result)
            return result
        finally:
            connection.close()

    def launch(self, status=200):
        return self.request("/live/start", [], self.request("/initial")["live"], status)

    def stopped(self):
        for line in self.ledger.read_text().splitlines():
            self.assertFalse(Path("/proc", line.split()[0]).exists(), line)
        self.assertFalse(list(self.work.glob("swift-explore-*")))

    def test_private_once_only_and_terminal_failure(self):
        self.serve()
        for fields in [{"Origin": "null"}, {"Host": "bad"}, {"Sec-Fetch-Site": "cross-site"}]:
            self.request("/live/start", [], status=403, **fields)
        self.request("/frame", [], status=404)
        self.request("/live/start", [], status=409)
        self.assertFalse(self.ledger.exists())
        start = self.launch()
        self.launch(409)
        rev = start["revision"]
        self.request("/live/stop", [], rev, 409)
        self.request("/live/step", [], rev, 400)
        tap = [["tap", "plus"]]
        self.request("/live/step", tap * 2, rev, 400)
        self.request("/live/step", [["eventually", "Count 0", "00"]], rev, 400)
        self.request("/live/step", tap, self.request("/initial")["live"], 409)
        result = self.request("/live/step", tap, rev)
        self.request("/live/step", tap, rev, 409)
        self.assertIn("Count 1", result["phone"])
        failure = self.request("/live/step", [["expect", "Count 2"]], result["revision"], 422)
        self.assertEqual(failure["failed"], 2)
        self.assertIn("Count 1", failure["svg"])
        self.request("/live/step", tap, result["revision"], 409)
        pid = self.ledger.read_text().split()[0]
        self.assertEqual(self.ledger.read_text().splitlines(), [f"{pid} launch", f"{pid} add"])
        self.stopped()
        fresh = self.launch()
        self.assertIn("Count 0", fresh["svg"])
        self.request("/live/stop", [], start["owner"], 409)
        self.marker.touch()
        stale = self.request("/live/step", tap, fresh["revision"], 422)
        self.assertIn("Stale", stale["error"])
        self.assertEqual(self.ledger.read_text().count("add"), 1)
        self.stopped()

    def test_cancel_blocked_step_and_shutdown(self):
        server = self.serve()
        for stop in ("owner", "server"):
            start = self.launch()
            with ThreadPoolExecutor() as pool:
                task = pool.submit(self.request, "/live/step", [["tap", "Block"]], start["revision"], 422)
                limit = time.monotonic() + 2
                while not self.ledger.read_text().endswith("blocked\n"):
                    self.assertLess(time.monotonic(), limit)
                    time.sleep(0.01)
                self.request("/live/step", [["tap", "plus"]], start["revision"], 409)
                self.assertNotIn("add", self.ledger.read_text())
                if stop == "owner":
                    self.request("/live/stop", [], start["owner"])
                else:
                    server.terminate()
                    server.wait(3)
                self.assertIn("cancelled", task.result(timeout=2)["error"])
            self.stopped()

    def test_missing_tab_and_process_errors(self):
        self.serve(self.source, "--timeout", "1", idle=True)
        for action, message in [("Crash", "exited"), ("Block", "timed out")]:
            revision = self.launch()["revision"]
            failure = self.request("/live/step", [["tap", action]], revision, 422)
            self.assertIn(message, failure["error"])
            self.stopped()
        revision = self.launch()["revision"]
        time.sleep(1)
        self.stopped()
        self.request("/live/step", [["tap", "plus"]], revision, 409)
        self.env["BLOCK"] = "1"
        self.serve(self.source, "--timeout", "1")
        self.assertIn("timed out", self.launch(422)["error"])
        self.stopped()

    def test_partial_write_to_stopped_app_times_out(self):
        self.serve(self.source, "--timeout", "1")
        revision = self.launch()["revision"]
        pid = int(self.ledger.read_text().split()[0])
        os.kill(pid, signal.SIGSTOP)
        failure = self.request("/live/step", [["enter", "Note", "x" * 32000]], revision, 422)
        self.assertIn("timed out", failure["error"])
        self.stopped()

    def test_shutdown_during_request_thread_start(self):
        interrupt = """
import runpy, signal, threading
start = threading.Thread.start
def interrupt(thread):
    signal.raise_signal(signal.SIGINT)
    start(thread)
threading.Thread.start = interrupt
runpy.run_path('preview')['main']()
"""
        with subprocess.Popen(
            [sys.executable, "-c", interrupt, "--live", self.source],
            cwd=HERE,
            env=self.env,
            text=True,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
        ) as server:
            origin = server.stdout.readline().strip().rstrip("/")
            connection = http.client.HTTPConnection(origin[7:], timeout=5)
            try:
                connection.request("GET", "/")
                _, err = server.communicate(timeout=5)
            finally:
                connection.close()
                server.kill()
            self.assertEqual(server.returncode, 0, err)
            self.assertNotIn("Traceback", err)

    def test_limits_and_disabled_controls(self):
        for flags in [["--watch"], ["--checks", "unused.json"]]:
            command = subprocess.run([PREVIEW, "--live", *flags], capture_output=True, timeout=5, check=False)
            self.assertEqual(command.returncode, 2)
        self.serve(PRESS)
        revision = self.launch()["revision"]
        result = self.request("/live/step", [["tap", "Print proof"]], revision, 422)
        self.assertIn("disabled", result["error"])
        start = self.launch()
        revision = start["revision"]
        for _ in range(128):
            revision = self.request("/live/step", [["expect", "Draft"]], revision)["revision"]
        self.request("/live/step", [["expect", "Draft"]], revision, 413)
        self.request("/live/stop", [], start["owner"])
        revision = self.launch()["revision"]
        large = [["absent", "A" * 16400]]
        revision = self.request("/live/step", large, revision)["revision"]
        self.request("/live/step", large, revision, 413)

    @unittest.skipUnless(sync_playwright and shutil.which("chromium"), "Needs Playwright and chromium")
    def test_edit_survives_controls_appearing_and_disappearing_before_field(self):
        self.serve()
        with sync_playwright() as api:
            browser = api.chromium.launch(executable_path=shutil.which("chromium"), chromium_sandbox=True)
            page = browser.new_page()
            page.goto(self.origin)
            field = page.locator("#controls input")
            field.focus()
            original = field.element_handle()
            for position, letter in enumerate("note", 1):
                page.keyboard.type(letter)
                expect(page.locator("#count")).to_have_text(str(position))
                self.assertTrue(original.evaluate("e => e === document.activeElement"))
                self.assertEqual(original.evaluate("e => e.selectionStart"), position)
            expect(field).to_have_value("note")
            page.get_by_role("button", name="Review").dblclick()
            expect(page.locator("#timing")).to_have_text("Screen changed")
            expect(page.locator("#count")).to_have_text("5")
            expect(page.get_by_role("button", name="Dispatch")).to_be_focused()
            self.assertNotIn("dispatch", self.ledger.read_text())
            page.get_by_role("button", name="Dispatch").click()
            expect(page.locator("#count")).to_have_text("6")
            self.assertEqual(self.ledger.read_text().count("dispatch"), 1)
            page.locator("#stop").click()
            page.locator("#reset").click()
            page.get_by_role("button", name="Review").click()
            page.mouse.down()
            expect(page.get_by_role("button", name="Dispatch")).to_be_visible()
            page.mouse.up()
            page.locator("#stop").click()
            expect(page.locator("#reset")).to_be_enabled()
            self.assertEqual(self.ledger.read_text().count("dispatch"), 1)
            browser.close()

    @unittest.skipUnless(sync_playwright and shutil.which("chromium"), "Needs Playwright and chromium")
    def test_two_tabs_entries_wait_export_and_fresh_checks(self):
        self.serve(PRESS)
        with sync_playwright() as api:
            browser = api.chromium.launch(executable_path=shutil.which("chromium"), chromium_sandbox=True)
            page = browser.new_context().new_page()
            requests = []
            page.on(
                "request",
                lambda request: (
                    requests.append(request.post_data_json) if request.url.endswith("/live/step") else None
                ),
            )
            page.goto(self.origin)
            field = page.locator("#controls input:enabled")
            field.press_sequentially("Dune")
            expect(page.locator("#count")).to_have_text("4")
            expect(field).to_be_focused()
            self.assertEqual(field.evaluate("e => e.selectionStart"), 4)
            expect(page.locator("#controls input:disabled")).to_have_value("")
            page.get_by_role("button", name="Print proof").click()
            page.locator(".label").filter(has_text="Queued").click()
            expect(page.locator("#count")).to_have_text("6")
            other = page.context.new_page()
            other.goto(self.origin)
            expect(other.locator("#problem")).to_contain_text("in use")
            expect(other.locator("#count")).to_have_text("0")
            page.bring_to_front()
            page.get_by_role("button", name="Inspect").click()
            page.get_by_label("Exact text").fill("Printed")
            page.locator("#wait").click()
            expect(page.locator("#message")).to_contain_text("Waiting for")
            expect(page.locator("#controls input:disabled")).to_have_value("Dune")
            page.locator("#phone").check()
            page.get_by_role("button", name="Reset press").click()
            expect(page.locator("#picture")).to_contain_text("Draft")
            expected = [["enterEnabled", "Title", "Dune"[:i]] for i in range(1, 5)]
            expected += [
                ["tap", "Print proof"],
                ["expect", "Queued"],
                ["eventually", "Printed", "2000"],
                ["tap", "Reset press"],
            ]
            for wrong in (False, True):
                if wrong:
                    page.get_by_role("button", name="Inspect").click()
                    page.get_by_label("Exact text").fill("Missing")
                    page.locator("#now").click()
                    expect(page.locator("#timing")).to_have_text("Step 9 failed")
                    expected.append(["expect", "Missing"])
                with page.expect_download() as download:
                    page.locator("#export").click()
                checks = self.work / "checks.json"
                download.value.save_as(checks)
                self.assertEqual(json.loads(checks.read_text()), {"Press.swift": expected})
                self.assertEqual(requests, [[step] for step in expected])
                replay = subprocess.run(
                    [HERE / "run", PRESS, "--checks", checks, "--output", self.work / str(wrong)],
                    env=self.env,
                    check=False,
                    capture_output=True,
                )
                self.assertEqual(replay.returncode, int(wrong), replay.stderr)
            other.locator("#reset").click()
            expect(other.locator("#picture")).to_contain_text("Draft")
            other.close()
            page.locator("#reset").click()
            expect(page.locator("#count")).to_have_text("0")
            expect(page.locator("#picture")).to_contain_text("Draft")
            browser.close()

    def moves(self):
        source = self.work / "Moves.swift"
        source.write_text(MOVES)
        self.serve(source)

    def test_a_movement_comes_once_with_what_changes(self):
        self.moves()
        initial = self.request("/initial")
        start = self.request("/live/start", [], initial["live"], **{"X-Layout": "plain"})
        self.assertNotIn("film", start)
        same = self.request("/live/step", [["tap", "Nothing"]], start["revision"], **{"X-Layout": "plain"})
        self.assertNotIn("film", same)
        moved = self.request("/live/step", [["tap", "Go"]], same["revision"], **{"X-Layout": "plain"})
        first, *later = moved["film"]["shots"]
        self.assertAlmostEqual(len(later), 30, delta=1)
        self.assertIsNone(moved["film"]["loop"])
        self.assertLess(sum(map(len, later)), 2 * len(later))
        for shot in later:
            for index, line in shot.items():
                first[int(index)] = line
        self.assertEqual("\n".join(first), moved["svg"])
        beating = self.request("/live/step", [["tap", "Beat"]], moved["revision"], **{"X-Layout": "phone"})
        self.assertAlmostEqual(len(beating["film"]["shots"]) - beating["film"]["loop"], 25, delta=1)

    def test_what_moves_by_itself_plays_from_the_start_and_repeats(self):
        """Three phases of 0.4 seconds, a keyframe round of a second, and a clock, of which the preview gets four seconds."""
        views = {
            "phases": ('Color.red.frame(height: 20).phaseAnimator([50.0, 100, 150]) { view, width in view.frame(width: width) } '
                       'animation: { _ in .linear(duration: 0.4) }', 72),
            "keyframes": ('Color.red.frame(height: 20).keyframeAnimator(initialValue: 50.0) { view, width in view.frame(width: width) } '
                          'keyframes: { _ in LinearKeyframe(150.0, duration: 1) }', 60),
            "timeline": ('TimelineView(.animation) { context in Color.red.frame(width: 50 + context.date.timeIntervalSince(start) * 10, height: 20) }', 240),
        }
        for name, (view, length) in views.items():
            with self.subTest(name):
                source = self.work / f"{name}.swift"
                source.write_text("import SwiftUI\n@main struct Moves: App { var body: some Scene { WindowGroup { Root() } } }\n"
                                  "struct Root: View {\n    @State var start = Date()\n    var body: some View { VStack { " + view + ' }; Text("on") }\n}\n')
                self.serve(source)
                film = self.request("/live/start", [], self.request("/initial")["live"], **{"X-Layout": "phone"})["film"]
                self.assertAlmostEqual(len(film["shots"]) - film["loop"], length, delta=2)
                self.assertTrue(all(film["shots"][-length // 2:]))

    def test_a_timeline_that_shows_the_same_screen_is_not_filmed(self):
        """As the canvas of a game does while it waits. One that stops after half a second is filmed until then."""
        for name, width, length in (("still", "50", None), ("stops", "50 + 100 * min(0.5, context.date.timeIntervalSince(start))", 31)):
            with self.subTest(name):
                source = self.work / f"{name}.swift"
                source.write_text("import SwiftUI\n@main struct Moves: App { var body: some Scene { WindowGroup { Root() } } }\n"
                                  "struct Root: View {\n    @State var start = Date()\n    var body: some View { TimelineView(.animation) { context in Color.red.frame(width: "
                                  + width + ", height: 20) } }\n}\n")
                self.serve(source)
                reply = self.request("/live/start", [], self.request("/initial")["live"], **{"X-Layout": "phone"})
                if length is None:
                    self.assertNotIn("film", reply)
                else:
                    self.assertAlmostEqual(len(reply["film"]["shots"]), length, delta=2)
                    self.assertIsNone(reply["film"]["loop"])

    def test_a_timeline_that_shows_whole_seconds_is_filmed(self):
        """It builds the same screen about 60 times between two changes."""
        source = self.work / "seconds.swift"
        source.write_text("import SwiftUI\n@main struct Clock: App { var body: some Scene { WindowGroup { Root() } } }\n"
                          "struct Root: View {\n    @State var start = Date()\n    var body: some View { TimelineView(.animation) { context in "
                          "Color.red.frame(width: 50 + 10 * context.date.timeIntervalSince(start).rounded(.down), height: 20) } }\n}\n")
        self.serve(source)
        film = self.request("/live/start", [], self.request("/initial")["live"], **{"X-Layout": "phone"})["film"]
        changes = [index for index, shot in enumerate(film["shots"]) if shot][1:]
        self.assertGreaterEqual(len(changes), 3)
        self.assertGreaterEqual(len(film["shots"]), 240)
        for before, after in zip(changes, changes[1:]):
            self.assertAlmostEqual(after - before, 60, delta=2)
        self.assertIsNotNone(film["loop"])

    @unittest.skipUnless(sync_playwright, "needs playwright")
    def test_the_page_plays_it_and_ends_on_the_screen(self):
        self.moves()
        with sync_playwright() as driver:
            browser = driver.chromium.launch(executable_path=shutil.which("chromium"))
            page = browser.new_page()
            page.goto(self.origin)
            bar = "() => +[...document.querySelectorAll('#picture rect')].find(r => r.getAttribute('fill') === '#ff3b30' || r.getAttribute('height') === '20').getAttribute('width')"
            page.get_by_role("button", name="Go", exact=True).click()
            page.wait_for_function(f"() => {{ const w = ({bar})(); return w > 110 && w < 190; }}")
            page.wait_for_function(f"() => ({bar})() === 200")
            page.get_by_role("button", name="Beat", exact=True).click()
            page.wait_for_timeout(1500)
            looks = {page.evaluate("document.querySelector('#picture').innerHTML") for _ in range(5) if page.wait_for_timeout(40) is None}
            self.assertGreater(len(looks), 1)
            page.get_by_role("button", name="Go", exact=True).click()
            page.wait_for_function(f"() => ({bar})() === 100")
            browser.close()


if __name__ == "__main__":
    unittest.main()
