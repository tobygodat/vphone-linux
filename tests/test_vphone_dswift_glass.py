"""Glass of an app's own. Colors and places come from the GlassFrames recording of Apple's simulator."""

import re
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import test_vphone_dswift_bars as bars
from render import render


class GlassColors(unittest.TestCase):
    def test_colors_over_white_blue_and_black(self):
        apple = {
            ("glass", None): ("#f9f9f9", "#4fcdff", "#828282"), ("clear", None): ("#ffffff", "#14a4ff", "#202020"),
            ("glass", "red"): ("#fe363a", "#ee2528", "#e21819"),
        }
        for (name, tint), wanted in apple.items():
            for back, want in zip(("white", "blue", "black"), wanted):
                with self.subTest(name, tint=tint, back=back):
                    fill = {"kind": "material", "material": name, "color": "white", **({"tint": tint} if tint else {})}
                    page = {"kind": "fill", "foreground": back, "steps": [["safeArea", "top", "bottom"]]}
                    glass = {"kind": "fill", "paint": fill, "steps": [["frame", 50, 50, ["center", "center"]]]}
                    svg = render([{"kind": "layers", "ordered": True, "children": [page, glass]}], phone=True)
                    got, = re.findall(r'width="50" height="50" rx="0" fill="(#[0-9a-f]{6})"', svg)
                    self.assertLessEqual(max(abs(a - b) for a, b in zip(bytes.fromhex(got[1:]), bytes.fromhex(want[1:]))), 5, got)


class Glass(unittest.TestCase):
    setUpClass = classmethod(bars.Bars.setUpClass.__func__)
    exercise, places = bars.Bars.exercise, bars.Bars.places

    def test_glass_keeps_sizes_and_buttons_work(self):
        log, trees = self.exercise("""
            struct Root: View {
                @State private var page = 0
                @Namespace private var space
                var body: some View {
                    ZStack {
                        [Color.white, .blue, .black][page].ignoresSafeArea()
                        VStack(spacing: 16) {
                            Button("Next") { page += 1 }
                            Text("Plain").glassEffect()
                            Text("Padded").padding().glassEffect()
                            Text("Rounded").padding().glassEffect(.regular.interactive(), in: .rect(cornerRadius: 12))
                            Text("Tinted").padding().glassEffect(.regular.tint(.red))
                            Text("Clear").padding().glassEffect(.clear)
                            Text("None").padding().glassEffect(.identity)
                            GlassEffectContainer(spacing: 12) {
                                HStack(spacing: 12) {
                                    Text("One").padding().glassEffect().glassEffectID("one", in: space)
                                    Text("Two").padding().glassEffect()
                                }
                            }
                            Button("Glass") { print("glass") }.buttonStyle(.glass)
                            Button("Prominent") { print("prominent") }.buttonStyle(.glassProminent)
                        }
                    }
                }
            }
        """, [["tap", "Glass"], ["tap", "Prominent"], ["tap", "Next"], ["tap", "Next"], ["expect", "Plain"]])
        self.assertEqual(log, ["glass", "prominent"])
        found = self.places(trees[0])
        for title, box in {"Next": [183.33, 167.33, 35.67, 20.33], "Glass": [168, 650, 66, 34.33], "Prominent": [150, 700.33, 102, 34.33]}.items():
            for ours, theirs in zip(found[title], box):
                self.assertAlmostEqual(ours, theirs, delta=1, msg=title)
        self.assertEqual(len({render(tree, phone=True) for tree in trees.values()}), 3)


if __name__ == "__main__":
    unittest.main()
