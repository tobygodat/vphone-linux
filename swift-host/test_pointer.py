"""Use the same mouse on the open grid app, a live recording and a replayed preview."""

import json
import platform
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
SOURCE = r"""import SwiftUI
import Glibc

@main struct Desk: App {
    var body: some Scene { WindowGroup { Card() } }
}

struct Card: View {
    @State var taps = 0
    @State var holds = 0
    @State var pressing = false
    @State var drops = 0
    @State var finished = false
    @GestureState var delta = 0
    var body: some View {
        VStack(spacing: 12) {
            Text("Taps \(taps) holds \(holds) drops \(drops)")
            Text(pressing ? "Pressing" : "Hold")
                .frame(width: 180, height: 44).background(.yellow)
                .onTapGesture { taps += 1 }
                .onLongPressGesture(minimumDuration: 0.35) { holds += 1 }
                    onPressingChanged: { pressing = $0 }
            Text("Distance \(delta)").frame(width: 180, height: 44).background(.mint)
                .offset(x: CGFloat(delta))
                .gesture(DragGesture().updating($delta) { value, state, _ in
                    state = Int(value.translation.width.rounded())
                }.onEnded { _ in drops += 1 })
            Color.blue.frame(width: 180, height: 44)
                .gesture(DragGesture().onEnded { _ in drops += 1 })
            Text("Locked").gesture(DragGesture().onEnded { _ in drops += 10 }).disabled(true)
            Text("Pass through").onLongPressGesture { holds += 10 }.allowsHitTesting(false)
            VStack {
                Button("Nested") { taps += 1 }
                Text("Card")
            }.gesture(DragGesture().onEnded { _ in drops += 1 })
            Button("Add") { taps += 1 }
            Text("Process \(getpid())")
            Text(finished ? "Both held" : "Sequence")
                .gesture(LongPressGesture(minimumDuration: 0.15)
                    .sequenced(before: LongPressGesture(minimumDuration: 0.2))
                    .onEnded { _ in finished = true })
        }
    }
}
"""


@unittest.skipUnless(sync_playwright and shutil.which("swiftc") and platform.system() == "Linux", "needs Swift and Playwright on Linux")
class PointerTests(unittest.TestCase):
    SOURCE, READY = SOURCE, "Distance 0"

    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.source = Path(temp.name) / "Desk.swift"
        cls.source.write_text(cls.SOURCE)
        api = sync_playwright().start()
        cls.addClassCleanup(api.stop)
        cls.browser = api.chromium.launch(executable_path=shutil.which("chromium"), chromium_sandbox=True)
        cls.addClassCleanup(cls.browser.close)

    def open_page(self, mode):
        command = [HERE / "preview"]
        if mode == "grid":
            command = [HERE.parent / "vphone", "swift", "grid", "--sessions", "1"]
        if mode == "live":
            command.append("--live")
        server = subprocess.Popen([*command, self.source], stdout=subprocess.PIPE, text=True)
        self.addCleanup(server.stdout.close)
        self.addCleanup(server.wait, 10)
        self.addCleanup(server.terminate)
        origin = server.stdout.readline().strip().rstrip("/")
        self.assertRegex(origin, r"^http://127\.0\.0\.1:\d+$")
        page = self.browser.new_page(viewport={"width": 1280, "height": 1000})
        self.addCleanup(page.close)
        problems = []
        page.on("pageerror", lambda error: problems.append(str(error)))
        self.addCleanup(self.assertEqual, problems, [])
        page.goto(origin + ("/#1" if mode == "grid" else ""))
        self.page = page
        self.picture = page.locator("#picture")
        self.mouse = page.mouse
        expect(self.picture).to_contain_text(self.READY)

    def exercise(self, mode):
        self.open_page(mode)
        pad = self.picture.locator("text").filter(has_text="Distance")
        pad.hover()
        start = pad.bounding_box()
        scale = self.picture.locator("svg").evaluate("svg => svg.getScreenCTM().a")
        x, y = start["x"] + 6, start["y"] + 6
        self.mouse.move(x, y)
        self.mouse.down()
        for move in [32, 68, -50]:
            self.mouse.move(x + move * scale, y + 68)
            expect(self.picture).to_contain_text(f"Distance {move}")
            self.assertAlmostEqual(pad.bounding_box()["x"] - start["x"], move * scale, delta=9)
            expect(self.picture).to_contain_text("drops 0")
        self.mouse.up()
        expect(self.picture).to_contain_text("drops 1")
        expect(self.picture).to_contain_text("Distance 0")
        hold = self.page.locator("#screen").get_by_role("button", name="Hold", exact=True)
        hold.hover()
        self.mouse.down()
        expect(self.picture).to_contain_text("Pressing")
        expect(self.picture).to_contain_text("Taps 0 holds 1 drops 1")
        self.mouse.up()
        hold.click()
        expect(self.picture).to_contain_text("Taps 1 holds 1 drops 1")
        pad.hover()
        self.mouse.down()
        self.mouse.move(x + 90 * scale, y)
        expect(self.picture).not_to_contain_text("Distance 0")
        self.page.evaluate("window.dispatchEvent(new Event('blur'))")
        self.mouse.up()
        expect(self.picture).to_contain_text("Distance 0")
        self.page.locator("#screen").get_by_role("button", name="Add").click()
        expect(self.picture).to_contain_text("Taps 2 holds 1 drops 1")
        if mode == "grid":
            steps = self.page.request.get(self.page.url.split("#")[0] + "steps/1").json()
        else:
            steps, = json.loads(self.page.locator("#json").text_content()).values()
        self.assertEqual(steps[-1], ["tap", "Add"])
        if mode == "preview":
            with self.page.expect_response("**/frame") as result:
                self.page.locator("#replay").click()
            self.assertTrue(result.value.ok)
            expect(self.picture).to_contain_text("Taps 2 holds 1 drops 1")
        for name in ["Locked", "Pass through"]:
            label = self.picture.locator("text").filter(has_text=name)
            self.assertFalse(label.evaluate("""node => {
                const rect = node.getBoundingClientRect();
                return [...node.ownerSVGElement.querySelectorAll("[data-pointer]")].some(zone => {
                    const box = zone.getBoundingClientRect();
                    return box.top <= rect.y + rect.height/2 && box.bottom >= rect.y + rect.height/2;
                });
            }"""))
        color = self.picture.locator("[data-pointer]").nth(2).bounding_box()
        self.mouse.move(color["x"] + 10, color["y"] + 10)
        self.mouse.down()
        self.mouse.move(color["x"] + 200, color["y"], steps=10)
        self.mouse.up()
        expect(self.picture).to_contain_text("Taps 2 holds 1 drops 2")
        nested = self.page.locator("#screen").get_by_role("button", name="Nested")
        nested.click()
        expect(self.picture).to_contain_text("Taps 3 holds 1 drops 2")
        nested.hover()
        self.mouse.down()
        self.mouse.move(x + 72, y)
        self.mouse.up()
        expect(self.picture).to_contain_text("Taps 3 holds 1 drops 3")

    def test_live(self):
        self.exercise("live")

    def test_both_holds_finish_before_release(self):
        self.open_page("live")
        self.picture.locator("text").filter(has_text="Sequence").hover()
        self.mouse.down()
        expect(self.picture).to_contain_text("Both held")
        self.mouse.up()

    def test_preview(self):
        self.exercise("preview")

    def test_undo_release_keeps_the_recording_in_sync_with_the_screen(self):
        self.open_page("preview")
        pad = self.picture.locator("text").filter(has_text="Distance").bounding_box()
        self.mouse.move(pad["x"] + 8, pad["y"] + 8)
        self.mouse.down()
        self.mouse.move(pad["x"] + 40, pad["y"] + 8)
        expect(self.picture).to_contain_text("Distance 32")
        self.mouse.up()
        expect(self.picture).to_contain_text("drops 1")
        recording = self.page.locator("#json")
        before, = json.loads(recording.text_content()).values()
        self.assertTrue(before[-1][2].startswith("end "))
        self.page.locator("#undo").click()
        expect(self.picture).to_contain_text("Distance 32")
        after, = json.loads(recording.text_content()).values()
        self.assertEqual(after, before[:-1])
        expect(self.page.locator("#phone")).to_be_enabled()
        with self.page.expect_response("**/frame") as result:
            self.page.locator("#replay").click()
        self.assertTrue(result.value.ok)
        expect(self.picture).to_contain_text("drops 0")
        expect(self.page.locator("#count")).to_have_text(str(len(after)))

    def test_replay_uses_one_app_during_a_drag_then_starts_fresh(self):
        self.open_page("preview")
        self.page.locator("#screen").get_by_role("button", name="Add").click()
        expect(self.picture).to_contain_text("Taps 1")
        process = self.picture.locator("text").filter(has_text="Process")
        before = process.text_content()
        pad = self.picture.locator("text").filter(has_text="Distance").bounding_box()
        x, y = pad["x"] + 8, pad["y"] + 8
        self.mouse.move(x, y)
        self.mouse.down()
        self.mouse.move(x + 20, y)
        expect(self.picture).to_contain_text("Distance 20")
        during = process.text_content()
        self.assertNotEqual(before, during)
        self.mouse.move(x + 36, y)
        expect(self.picture).to_contain_text("Distance 36")
        self.assertEqual(process.text_content(), during)
        self.mouse.up()
        expect(self.picture).to_contain_text("Taps 1 holds 0 drops 1")
        self.assertNotEqual(process.text_content(), during)

    def test_grid(self):
        self.exercise("grid")

    def test_grid_draws_the_covered_tile_when_the_drag_finishes(self):
        self.open_page("grid")
        tile = self.page.locator(".tile")
        pad = self.picture.locator("text").filter(has_text="Distance")
        scale = self.picture.locator("svg").evaluate("svg => svg.getScreenCTM().a")
        for close in (False, True):
            start = pad.bounding_box()
            self.mouse.move(start["x"] + 8, start["y"] + 8)
            self.mouse.down()
            self.mouse.move(start["x"] + 8 + 32 * scale, start["y"] + 8)
            expect(self.picture).to_contain_text("Distance 32")
            expect(tile).to_contain_text("Distance 0")
            if close:
                self.page.evaluate("location.hash = ''")
                expect(self.page.locator("#open")).not_to_be_visible()
            self.mouse.up()
            expect(tile).to_contain_text("drops 1")
            expect(tile).to_contain_text("Distance 0")
            if close:
                tile.click()
                expect(self.picture).to_contain_text("Distance 0")
                expect(self.picture).to_contain_text("drops 1")
