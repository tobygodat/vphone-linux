"""Pinch and rotate with a mouse and a trackpad on the open grid app, a live recording and a replayed preview."""

import json
import unittest

import test_pointer
from test_pointer import expect

SOURCE = r"""import SwiftUI

@main struct Photo: App {
    var body: some Scene { WindowGroup { Page() } }
}

struct Page: View {
    @GestureState var size = 1.0
    @GestureState var turn = Angle.zero
    @State var ended = "none"
    @State var drags = 0
    var body: some View {
        VStack {
            Text("Size \(Int((size * 100).rounded())) turn \(Int(turn.degrees.rounded())) drags \(drags)")
            Text("Ended \(ended)")
            Color.mint.frame(width: 200, height: 200)
                .scaleEffect(size).rotationEffect(turn)
                .gesture(MagnifyGesture().updating($size) { value, size, _ in size = value.magnification }
                    .simultaneously(with: RotateGesture().updating($turn) { value, turn, _ in turn = value.rotation })
                    .onEnded { value in
                        ended = "\(Int(((value.first?.magnification ?? 1) * 100).rounded())) \(Int((value.second?.rotation.degrees ?? 0).rounded()))"
                    })
                .simultaneousGesture(DragGesture().onEnded { _ in drags += 1 })
            Text("Outside")
        }
    }
}
"""


class PinchingTests(test_pointer.PointerTests):
    SOURCE, READY = SOURCE, "Size 100 turn 0 drags 0"

    def ends(self, count):
        """The recording once so many pinches ended."""
        for _ in range(100):
            if self.mode == "grid":
                steps = self.page.request.get(self.page.url.split("#")[0] + "steps/1").json()
            else:
                steps, = json.loads(self.page.locator("#json").text_content()).values()
            if sum(step[0] == "spread" and step[2].startswith("end ") for step in steps) == count:
                return steps
            self.page.wait_for_timeout(50)
        self.fail(f"{count} pinches did not end: {steps}")

    def exercise(self, mode):
        self.mode = mode
        self.open_page(mode)
        if mode != "grid":
            self.page.locator("#phone").check()
            expect(self.page.locator("#screen.phone svg")).to_be_visible()
        box = self.picture.locator("[data-pinch]").bounding_box()
        x, y = box["x"] + box["width"] / 2, box["y"] + box["height"] / 2
        self.mouse.move(x + 40, y)
        self.page.keyboard.down("Alt")
        self.mouse.down()
        self.mouse.move(x + 60, y)
        expect(self.picture).to_contain_text("Size 150 turn 0")
        self.mouse.move(x, y + 80)
        expect(self.picture).to_contain_text("Size 200 turn 90")
        self.mouse.move(x - 80, y)
        expect(self.picture).to_contain_text("Size 200 turn 180")
        self.mouse.move(x, y - 80)
        expect(self.picture).to_contain_text("Size 200 turn 270")
        self.mouse.up()
        self.page.keyboard.up("Alt")
        expect(self.picture).to_contain_text("Ended 200 270")
        expect(self.picture).to_contain_text("Size 100 turn 0 drags 0")
        steps = self.ends(1)
        self.assertEqual([step[2].split()[0] for step in steps], ["begin", "move", "end"])

        client = self.page.context.new_cdp_session(self.page)
        for _ in range(4):
            client.send("Input.dispatchMouseEvent", {"type": "mouseWheel", "x": x, "y": y, "deltaX": 0, "deltaY": -10, "modifiers": 2})
        expect(self.picture).to_contain_text("Ended 149 0")
        self.ends(2)
        self.assertEqual(self.page.evaluate("devicePixelRatio"), 1)

        self.mouse.move(x, y)
        self.mouse.down()
        self.mouse.move(x + 50, y)
        self.mouse.up()
        expect(self.picture).to_contain_text("drags 1")
        self.page.keyboard.down("Alt")
        self.mouse.move(x + 40, y)
        self.mouse.down()
        self.mouse.move(x + 60, y)
        expect(self.picture).to_contain_text("Size 150")
        self.page.evaluate("window.dispatchEvent(new Event('blur'))")
        expect(self.picture).to_contain_text("Size 100")
        self.mouse.up()
        self.page.keyboard.up("Alt")
        expect(self.picture).to_contain_text("Ended 149 0")
        if mode == "preview":
            self.page.wait_for_timeout(300)
            shown = self.picture.inner_html()
            with self.page.expect_response("**/frame") as result:
                self.page.locator("#replay").click()
            self.assertTrue(result.value.ok)
            expect(self.page.locator("#message")).to_contain_text("Replayed")
            self.assertEqual(self.picture.inner_html(), shown)

    def test_live(self):
        self.exercise("live")

    def test_preview(self):
        self.exercise("preview")

    def test_grid(self):
        self.exercise("grid")


for name in dir(test_pointer.PointerTests):
    if name.startswith("test_") and name not in vars(PinchingTests):
        setattr(PinchingTests, name, None)

if __name__ == "__main__":
    unittest.main()
