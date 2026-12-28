"""Close the keyboard with a finger on the open grid app, a live recording and a replayed preview."""

import unittest

import test_pointer
import test_scrolling
from test_pointer import expect

SOURCE = r"""import SwiftUI

@main struct Notes: App {
    var body: some Scene { WindowGroup { Page() } }
}

struct Page: View {
    @State var name = ""
    @State var city = ""
    @FocusState var focused: Bool
    var body: some View {
        VStack(spacing: 0) {
            TextField("Name", text: $name).focused($focused).frame(height: 40)
            Button("Type") { focused = true }.frame(height: 40)
            ScrollView {
                VStack(spacing: 0) { ForEach(0..<40) { index in Text("Row \(index)").frame(height: 50) } }
            }.scrollDismissesKeyboard(.interactively)
            TextField("City", text: $city).frame(height: 40)
            Text(focused ? "Typing" : "Resting").frame(height: 30)
        }
    }
}
"""


class KeyboardTests(test_scrolling.ScrollingTests):
    SOURCE, READY = SOURCE, "Resting"

    def exercise(self, mode):
        self.open_page(mode)
        if mode != "grid":
            self.page.locator("#phone").check()
        board = self.picture.locator("[data-keyboard]")
        expect(board).to_have_count(0)
        self.page.locator("#screen").get_by_role("button", name="Type", exact=True).click()
        expect(board).to_have_count(1)
        expect(self.picture).to_contain_text("Typing")
        scale = self.scale()
        self.assertAlmostEqual(board.bounding_box()["height"], 328 * scale, delta=1)

        x, y = self.over("Row 2")
        self.mouse.down()
        self.mouse.move(x, y - 60 * scale, steps=4)
        self.mouse.up()
        self.rests(mode, 1)
        expect(board).to_have_count(1)

        x, y = self.over("Row 3")
        self.mouse.down()
        self.mouse.move(x, board.bounding_box()["y"] + 40, steps=8)
        self.mouse.up()
        expect(board).to_have_count(0)
        expect(self.picture).to_contain_text("Resting")
        self.assertRegex(self.rests(mode, 2)[-1][2], "^end.* keyboard$")

        self.page.locator("#screen").get_by_role("textbox", name="City", exact=True).click()
        expect(board).to_have_count(1)
        expect(self.picture).to_contain_text("Resting")
        self.assertEqual(self.recording(mode)[-1], ["tap", "City"])


for name in dir(test_scrolling.ScrollingTests):
    if name.startswith("test_") and name not in ("test_live", "test_preview", "test_grid"):
        setattr(KeyboardTests, name, None)


if __name__ == "__main__":
    unittest.main()
