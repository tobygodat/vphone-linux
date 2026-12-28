"""Scroll with a wheel and a finger on the open grid app, a live recording and a replayed preview."""

import json
import re
import unittest

import test_pointer
from test_pointer import expect

SOURCE = r"""import SwiftUI

@main struct Feed: App {
    var body: some Scene { WindowGroup { Page() } }
}

struct Page: View {
    @State var taps = 0
    @State var drops = 0
    @State var fresh = 0
    @State var seen = 0
    @State var isOpen = false
    var body: some View {
        VStack(spacing: 0) {
            Text("Taps \(taps) drops \(drops) fresh \(fresh) seen \(seen)")
            Button("Open") { isOpen = true }
                .popover(isPresented: $isOpen) {
                    ScrollView {
                        VStack(spacing: 0) {
                            GeometryReader { place in Text("Inside \(Int(place.frame(in: .scrollView).minY.rounded()))") }.frame(height: 40)
                            ForEach(0..<20) { index in Text("Line \(index)").frame(width: 200, height: 40) }
                        }
                    }.frame(width: 220, height: 200)
                }
            ScrollView {
                VStack(spacing: 0) {
                    GeometryReader { place in Text("Top \(Int(place.frame(in: .scrollView).minY.rounded()))") }.frame(height: 40)
                    ScrollView(.horizontal) {
                        HStack(spacing: 0) {
                            ForEach(0..<8) { index in Text("Card \(index)").frame(width: 150, height: 60) }
                        }
                    }
                    Text("Drag me").frame(width: 200, height: 50).background(.mint)
                        .gesture(DragGesture().onEnded { _ in drops += 1 })
                    Text("Hold me").frame(width: 200, height: 50).background(.yellow).onLongPressGesture { drops += 100 }
                    ForEach(0..<20) { index in
                        Button("Button \(index)") { taps += 1 }.frame(width: 300, height: 50)
                            .scrollTransition { view, phase in view.opacity(phase.isIdentity ? 1 : 0.2) }
                    }
                }
            }.frame(width: 340, height: 330)
            List(0..<200) { index in Text("Row \(index)").onAppear { seen = max(seen, index) } }
                .frame(height: 300).refreshable { fresh += 1 }
        }
    }
}
"""


class ScrollingTests(test_pointer.PointerTests):
    SOURCE, READY = SOURCE, "Top 0"

    def recording(self, mode):
        if mode == "grid":
            return self.page.request.get(self.page.url.split("#")[0] + "steps/1").json()
        steps, = json.loads(self.page.locator("#json").text_content()).values()
        return steps

    def over(self, text):
        self.page.wait_for_timeout(200)
        box = self.picture.locator("text").filter(has_text=re.compile(rf"^{text}(?!\d)")).bounding_box()
        self.mouse.move(box["x"] + box["width"] / 2, box["y"] + box["height"] / 2)
        return box["x"] + box["width"] / 2, box["y"] + box["height"] / 2

    def rests(self, mode, count):
        """Waits until so many movements ended."""
        for _ in range(100):
            steps = self.recording(mode)
            if sum(step[0] == "pan" and step[2].startswith("end") for step in steps) == count:
                return steps
            self.page.wait_for_timeout(50)
        self.fail(f"{count} movements did not end: {steps}")

    def scale(self):
        return self.picture.locator("svg").evaluate("svg => svg.getScreenCTM().a")

    def exercise(self, mode):
        self.open_page(mode)
        if mode != "grid":
            self.page.locator("#phone").check()
            expect(self.page.locator("#screen.phone svg")).to_be_visible()
        scale = self.scale()
        self.over("Button 0")
        for _ in range(5):
            self.mouse.wheel(0, 20 * scale)
        expect(self.picture).to_contain_text("Top -100")
        self.assertEqual([step[1] for step in self.rests(mode, 1)], ["1", "1"])
        self.mouse.wheel(0, -500)
        expect(self.picture).to_contain_text("Top 0")
        self.rests(mode, 2)

        self.over("Card 1")
        self.mouse.wheel(150 * scale, 0)
        expect(self.picture).to_contain_text("Top 0")
        steps = self.rests(mode, 3)
        self.assertEqual(steps[-2:], [["pan", "2", "by 150 0"], ["pan", "2", "end"]])
        self.mouse.wheel(0, 40 * scale)
        expect(self.picture).to_contain_text("Top -40")
        self.rests(mode, 4)
        self.mouse.wheel(0, -40 * scale)
        expect(self.picture).to_contain_text("Top 0")
        self.rests(mode, 5)

        self.over("Row 1")
        for _ in range(40):
            self.mouse.wheel(0, 50 * scale)
        expect(self.picture).to_contain_text("Row 40")
        steps = self.rests(mode, 6)
        self.assertEqual(sum(map(float, steps[-2][2].split()[2::2])), 2000)

        x, y = self.over("Button 1")
        self.mouse.down()
        self.mouse.move(x, y - 6 * scale)
        self.mouse.up()
        expect(self.picture).to_contain_text("Taps 1")
        self.mouse.move(x, y)
        self.mouse.down()
        self.mouse.move(x, y - 30 * scale)
        expect(self.picture).to_contain_text("Top -20")
        self.mouse.move(x, y - 70 * scale)
        expect(self.picture).to_contain_text("Top -60")
        self.mouse.move(x, y - 30 * scale)
        expect(self.picture).to_contain_text("Top -20")
        self.mouse.up()
        self.rests(mode, 7)
        expect(self.picture).to_contain_text("Taps 1")

        x, y = self.over("Drag me")
        self.mouse.down()
        self.mouse.move(x, y - 60 * scale)
        self.mouse.up()
        expect(self.picture).to_contain_text("drops 1 ")
        expect(self.picture).to_contain_text("Top -20")
        x, y = self.over("Hold me")
        self.mouse.down()
        self.mouse.move(x, y - 40 * scale)
        expect(self.picture).to_contain_text("Top -50")
        self.mouse.up()
        expect(self.picture).to_contain_text("drops 1 ")

        if mode == "grid":
            return
        for _ in range(100):
            steps = self.recording(mode)
            if sum(step[0] == "pointer" and step[2].startswith("end ") for step in steps) == 2:
                break
            self.page.wait_for_timeout(50)
        expect(self.page.locator("#phone")).to_be_enabled()
        shown = self.picture.inner_html()
        if mode == "preview":
            with self.page.expect_response("**/frame") as result:
                self.page.locator("#replay").click()
            self.assertTrue(result.value.ok)
            expect(self.page.locator("#message")).to_contain_text("Replayed")
        else:
            self.open_page("preview")
            self.page.locator("#phone").check()
            expect(self.page.locator("#screen.phone svg")).to_be_visible()
            self.page.evaluate("steps => run(steps)", steps)
            expect(self.picture).to_contain_text("Top -50")
        self.assertEqual(self.picture.inner_html(), shown)

    def test_live(self):
        self.exercise("live")

    def test_preview(self):
        self.exercise("preview")

    def test_grid(self):
        self.exercise("grid")

    def test_pulling_a_list_down_refreshes_it_once(self):
        self.open_page("grid")
        scale = self.scale()
        x, y = self.over("Row 0")
        self.mouse.down()
        self.mouse.move(x, y + 60 * scale)
        self.mouse.move(x, y + 220 * scale)
        expect(self.picture).to_contain_text("fresh 1")
        self.mouse.move(x, y + 230 * scale)
        self.mouse.up()
        self.rests("grid", 1)
        expect(self.picture).to_contain_text("fresh 1")

    def test_a_finger_on_a_touch_screen_scrolls_the_view_and_not_the_page(self):
        self.open_page("grid")
        scale = self.scale()
        x, y = self.over("Button 1")
        client = self.page.context.new_cdp_session(self.page)
        def touch(kind, *points):
            client.send("Input.dispatchTouchEvent", {"type": kind, "touchPoints": [{"x": x, "y": at} for at in points]})
        touch("touchStart", y)
        for way in range(10, 111, 10):
            touch("touchMove", y - way * scale)
        expect(self.picture).to_contain_text("Top -100")
        touch("touchEnd")
        self.rests("grid", 1)
        expect(self.picture).to_contain_text("Top -100")
        expect(self.picture).to_contain_text("Taps 0")

    def test_the_wheel_scrolls_a_popover_and_not_the_page_behind_it(self):
        self.open_page("grid")
        self.page.locator("#screen").get_by_role("button", name="Open", exact=True).click()
        expect(self.picture).to_contain_text("Inside 0")
        scale = self.scale()
        self.over("Line 1")
        self.mouse.wheel(0, 60 * scale)
        expect(self.picture).to_contain_text("Inside -60")
        self.assertEqual(self.rests("grid", 1)[-2:], [["pan", "1", "by 0 60"], ["pan", "1", "end"]])
        expect(self.picture).to_contain_text("Top 0")

    def test_a_long_scroll_is_one_step_and_the_wheel_at_the_end_moves_the_page(self):
        self.open_page("live")
        self.page.locator("#phone").check()
        expect(self.page.locator("#screen.phone svg")).to_be_visible()
        x, y = self.over("Row 1")
        # From inside the page, because a busy machine can hold the mouse still for so long that the scroll ends.
        self.page.evaluate("""async ([x, y]) => {
            const node = document.elementFromPoint(x, y);
            for (let i = 0; i < 200; i++) {
                if (i % 10 === 0) await new Promise(requestAnimationFrame);
                node.dispatchEvent(new WheelEvent("wheel", {clientX: x, clientY: y, deltaY: 10, bubbles: true, cancelable: true}));
            }
        }""", [x, y])
        self.assertEqual(len(self.rests("live", 1)), 2)
        self.over("Button 1")
        self.mouse.wheel(0, 5000)
        self.rests("live", 2)
        self.mouse.wheel(0, 100)
        self.page.wait_for_timeout(400)
        self.assertEqual(len(self.recording("live")), 4)


for name in dir(test_pointer.PointerTests):
    if name.startswith("test_") and name not in vars(ScrollingTests):
        setattr(ScrollingTests, name, None)

if __name__ == "__main__":
    unittest.main()
