"""Dark mode: what views read, what is drawn, and the small modifiers that came with it.

The shades of named colors are those that Apple's simulator printed. Those of sheets and controls are estimates.
"""

import json
import os
import re
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "swift-host"))

from render import Palette, render

READER = """
struct Reads: View {
    let name: String
    @Environment(\\.colorScheme) private var scheme
    var body: some View { Text("\\(name) \\(scheme == .dark ? "dark" : "light")") }
}
"""


class Dark(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory(prefix="vphone-dark-")
        cls.addClassCleanup(temp.cleanup)
        cls.base = Path(temp.name)

    def swift(self, source, steps, *extra, status=0, imports="import SwiftUI\n"):
        work = Path(tempfile.mkdtemp(dir=self.base))
        (work / "Main.swift").write_text(imports + READER + source)
        (work / "check.json").write_text(json.dumps({"check": steps}))
        result = subprocess.run(
            [ROOT / "vphone", "swift", "Main.swift", "--view", "Root", "--checks", "check.json", "--output", "out", *extra],
            cwd=work, capture_output=True, text=True, timeout=180,
        )
        self.assertEqual(result.returncode, status, result.stdout + result.stderr)
        if status == 2:
            return result.stderr
        out = work / "out/swift-host/0001"
        subprocess.run([ROOT / "swift-host/replay", out.parent, "--output", work / "replay.html"], check=True, capture_output=True)
        frames = json.loads((out / "trace.json").read_text())["frames"]
        return (out / "app.log").read_text().splitlines(), {f["step"]: render(f["tree"], phone=True) for f in frames}

    def test_the_screen_a_part_of_it_and_a_sheet_have_their_own_scheme(self):
        _, screens = self.swift("""
            struct Root: View {
                @State private var wanted: ColorScheme?
                @State private var sheet = false
                var body: some View {
                    VStack {
                        Reads(name: "root")
                        Reads(name: "wish").preferredColorScheme(wanted)
                        VStack { Reads(name: "inner"); Color.red.frame(width: 90, height: 20) }.colorScheme(.dark)
                        Reads(name: "back").environment(\\.colorScheme, .light)
                        Button("Dark") { wanted = .dark }
                        Button("None") { wanted = nil }
                        Button("Sheet") { sheet = true }
                    }
                    .sheet(isPresented: $sheet) {
                        VStack { Reads(name: "sheet"); Button("Close") { sheet = false } }.preferredColorScheme(.dark)
                    }
                }
            }
        """, [["expect", "root light"], ["expect", "inner dark"], ["tap", "Dark"], ["expect", "root dark"], ["expect", "wish dark"],
              ["expect", "back light"], ["tap", "None"], ["expect", "root light"], ["tap", "Sheet"], ["expect", "sheet dark"],
              ["tap", "Close"], ["expect", "root light"], ["appearance", "dark"], ["expect", "root dark"],
              ["expect", "back light"], ["appearance", "light"], ["expect", "root light"], ["expect", "inner dark"]])
        light, dark = screens[0], screens[3]
        self.assertIn("#ff4245", light, "red inside the dark part")
        self.assertNotIn("#ff383c", light)
        self.assertNotEqual(light, dark)
        self.assertEqual(light, screens[16])
        self.assertEqual(dark, screens[13])

    def test_a_sheet_with_its_own_scheme_leaves_the_screen_behind_as_it_is(self):
        source = """
            struct Root: View {
                @State private var sheet = false
                @State private var cover = false
                var body: some View {
                    VStack { Reads(name: "root"); Button("Sheet") { sheet = true }; Button("Cover") { cover = true } }
                        .sheet(isPresented: $sheet) { Reads(name: "own").preferredColorScheme(%s) }
                        .fullScreenCover(isPresented: $cover) { Reads(name: "own").preferredColorScheme(%s) }
                }
            }
        """
        page = '<rect x="0" y="0" width="402" height="874" rx="0" fill="{}"/>'
        for window, own, behind, over, sheet in (("light", "dark", "#fff", "#000", "#1c1c1e"), ("dark", "light", "#000", "#fff", "#fff(fff)?")):
            steps = [["appearance", window], ["tap", "Sheet"], ["expect", f"own {own}"], ["tap", "vphone.dismiss"], ["expect", f"root {window}"],
                     ["tap", "Cover"], ["expect", f"own {own}"]]
            _, screens = self.swift(source % (f".{own}", f".{own}"), steps)
            with self.subTest(window=window):
                self.assertIn(page.format(behind), screens[2])
                self.assertRegex(screens[2], f'<rect x="0" y="62" width="402" height="812" rx="0" fill="{sheet}"/>')
                self.assertIn(page.format(over), screens[6])

    def test_the_innermost_scheme_and_the_first_wish_win(self):
        self.swift("""
            struct Root: View {
                var body: some View {
                    VStack {
                        Reads(name: "one").colorScheme(.light).colorScheme(.dark)
                        Reads(name: "two").preferredColorScheme(.dark)
                        Reads(name: "three").preferredColorScheme(.light)
                    }
                }
            }
        """, [["expect", "one light"], ["expect", "two dark"], ["expect", "three dark"]])

    def test_uikit_colors_and_traits_follow(self):
        log, screens = self.swift("""
            struct Root: View {
                @Environment(\\.colorScheme) private var scheme
                var body: some View {
                    VStack {
                        Color(.systemGroupedBackground).frame(width: 40, height: 40)
                        Color(UIColor { $0.userInterfaceStyle == .dark ? .white : .black }).frame(width: 40, height: 40)
                        Button("Look") {
                            var white: CGFloat = 0, alpha: CGFloat = 0
                            UIColor.label.getWhite(&white, alpha: &alpha)
                            print("trait", UITraitCollection.current.userInterfaceStyle == .dark, "white", white)
                        }
                    }
                }
            }
        """, [["tap", "Look"], ["appearance", "dark"], ["tap", "Look"], ["expect", "Look"]], imports="import SwiftUI\nimport UIKit\n")
        self.assertEqual([line for line in log if line.startswith("trait")], ["trait false white 0.0", "trait true white 1.0"])
        self.assertIn("#f2f2f7", screens[0])
        self.assertNotIn("#f2f2f7", screens[2])

    def test_a_swiftui_app_has_a_window_whose_scheme_can_be_set(self):
        ways = ["for case let scene as UIWindowScene in UIApplication.shared.connectedScenes { scene.windows.forEach { $0.overrideUserInterfaceStyle = STYLE } }",
                "UIApplication.shared.windows.first?.overrideUserInterfaceStyle = STYLE",
                "(UIApplication.shared.connectedScenes.first as? UIWindowScene)?.keyWindow?.overrideUserInterfaceStyle = STYLE"]
        buttons = "".join(f'Button("dark {i}") {{ {way.replace("STYLE", ".dark")} }}\nButton("reset {i}") {{ {way.replace("STYLE", ".unspecified")} }}\n'
                          for i, way in enumerate(ways))
        steps = [step for i in range(len(ways)) for step in
                 (["expect", "root light"], ["tap", f"dark {i}"], ["expect", "root dark"], ["tap", f"reset {i}"], ["expect", "root light"])]
        log, screens = self.swift(f"""
            struct Root: View {{ var body: some View {{ VStack {{
                Reads(name: "root")
                {buttons}
            }}.onAppear {{ print("windows", UIApplication.shared.windows.count) }} }} }}
        """, steps, imports="import SwiftUI\nimport UIKit\n")
        self.assertIn("windows 1", log)
        self.assertIn('height="874" rx="0" fill="#fff"', screens[0])
        self.assertIn('height="874" rx="0" fill="#000"', screens[2])

    def test_a_dark_sheet_and_its_list_are_lighter_than_the_screen(self):
        """The background, rows and fields of the SurfaceColors recordings."""
        source = """
            struct Root: View {
                @State private var sheet = false
                @State private var street = ""
                var body: some View {
                    VStack {
                        Button("Sheet") { sheet = true }
                        TextField("Street", text: $street).textFieldStyle(.roundedBorder)
                        List { Text("Row") }
                        Color(.systemBackground).frame(width: 40, height: 41)
                    }
                    .sheet(isPresented: $sheet) {
                        List { Text("Row") }
                        Color(.systemBackground).frame(width: 40, height: 42)
                        Color(.secondarySystemBackground).frame(width: 40, height: 43)
                        Color(.systemGray6).frame(width: 40, height: 44)
                        TextField("Town", text: $street).textFieldStyle(.roundedBorder)
                    }
                }
            }
        """
        steps = [["tap", "Sheet"], ["expect", "Row"]]
        found = {}
        for mode, extra in (("dark", ["--dark"]), ("light", [])):
            _, screens = self.swift(source, steps, *extra, imports="import SwiftUI\nimport UIKit\n")
            screen, fills = screens[0], lambda svg, pattern: re.findall(pattern, svg)
            grays = [fills(screens[1], rf'height="{high}" rx="0" fill="([^"]+)"')[-1][:7] for high in (43, 44)]
            self.assertEqual(grays, ["#2c2c2e", "#1c1c1e"] if mode == "dark" else ["#f2f2f7"] * 2)
            self.assertEqual(fills(screens[1], r'height="34" rx="6" fill="([^"]+)"')[-1], "#000" if mode == "dark" else "#fff")
            found[mode] = (fills(screen, r'<path d="M[^"]*C[^"]*" fill="([^"]+)"')[-1], fills(screens[1], r'<path d="M[^"]*C[^"]*" fill="([^"]+)"')[-1],
                           fills(screen, r'height="41" rx="0" fill="([^"]+)"')[-1], fills(screens[1], r'height="42" rx="0" fill="([^"]+)"')[-1],
                           fills(screen, r'height="34" rx="6" fill="([^"]+)"')[-1], fills(screen, r'rx="5.83333" fill="none" stroke="([^"]+)"')[-1])
        self.assertEqual(found["dark"], ("#1c1c1e", "#2c2c2e", "#000000", "#1c1c1e", "#000", "#333333"))
        self.assertEqual(found["light"], ("#fff", "#fff", "#ffffff", "#ffffff", "#fff", "#cccccc"))

    def test_bars_and_materials_take_on_the_color_behind_them(self):
        """Within 5 of 255 of the colors in the BarBackdrops, MaterialBackdrops and SurfaceColors recordings."""
        apple = {
            "glass": (("#3380cc", "#80c8ff", None), ("white", "#fdfdfd", "#b9b9b9"), ("black", "#858585", "#202020"), ("#ff0000", "#ff6c6c", "#ff0f0f"),
                      ("#00ff00", "#33ff33", "#00eb00"), ("#ff9933", "#ffc869", "#f68d23"), ("#1a3326", "#88a195", "#315141")),
            "ultraThin": (("#3380cc", "#7fa9d2", "#3a648c"), ("white", "#f5f5f4", "#b1b1b0"), ("black", "#585857", "#1f1f1e"), ("#ff0000", "#ea5d5d", "#a91d1d")),
            "thin": (("#3380cc", "#a0caf4", "#254d77"), ("white", "#f5f5f5", "#7d7d7d"), ("black", "#8e8e8e", "#1f1f1f"), ("#ff9933", "#ffcf96", "#885119")),
            "regular": (("#3380cc", "#c5e2ff", "#264260"), ("white", "#f5f6f6", "#535354"), ("black", "#c5c6c6", "#1f1f20"), ("#00ff00", "#a8ffa9", "#016102")),
            "thick": (("#3380cc", "#e6f3ff", "#1e2c39"), ("white", "#f5f5f5", "#252525"), ("black", "#e9e9e9", "#1f1f1f"), ("#ff0000", "#ffe2e2", "#4b1d1d")),
            "bar": (("#808080", "#eff0ef", "#4a4b4a"), ("#ff0000", "#ffbfbf", "#9c1c1c"), ("#00ff00", "#ccffcc", "#007200")),
        }
        for name, backs in apple.items():
            for back, *wanted in backs:
                for dark, want in enumerate(wanted):
                    if want is None:
                        continue
                    with self.subTest(name, back=back, dark=dark):
                        page = {"kind": "fill", "foreground": back, "steps": [["safeArea", "top", "bottom"]]}
                        if name == "glass":
                            bar = {"kind": "row", "slot": "leading", "children": [{"kind": "button", "title": "Lead"}]}
                            tree = {"kind": "column", "navigationBar": "inline", "children": [{"kind": "row", "children": [bar]}, page]}
                            found = r'height="44" rx="22" fill="(#[0-9a-f]{6})"'
                        else:
                            fill = {"kind": "material", "material": name, "color": "#f7f7f799|#26262699"}
                            tree = {"kind": "layers", "children": [page, {"kind": "fill", "paint": fill, "steps": [["frame", 50, 50, ["center", "center"]]]}]}
                            found = r'width="50" height="50" rx="0" fill="(#[0-9a-f]{6})"'
                        svg = render([{**tree, "ordered": True, **({"dark": True} if dark else {})}], phone=True)
                        got, = re.findall(found, svg)
                        self.assertLessEqual(max(abs(a - b) for a, b in zip(bytes.fromhex(got[1:]), bytes.fromhex(want[1:]))), 5, got)

    def test_what_is_behind_a_material_can_fade_turn_or_be_unknown(self):
        def drawn(*behind):
            fill = {"kind": "fill", "paint": {"kind": "material", "material": "ultraThin", "color": "#f7f7f799|#26262699"}, "steps": [["frame", 50, 50, ["center", "center"]]]}
            return re.findall(r'width="50" height="50" rx="0" fill="([^"]+)"', render([{"kind": "layers", "ordered": True, "children": [*behind, fill]}], phone=True))[-1]

        black = {"kind": "fill", "foreground": "black"}
        self.assertEqual(drawn(black), "#585858")
        half = drawn({**black, "steps": [["opacity", 0.5]]})
        self.assertTrue("#585858" < half < drawn(), half)
        self.assertEqual(drawn({**black, "steps": [["clip", {"shape": "rectangle"}], ["frame", 20, 20, ["center", "center"]], ["offset", 100, 0]]}), drawn())
        gradient = {"kind": "linear", "stops": [[0, "black"], [1, "white"]], "from": [0, 0.5], "to": [1, 0.5]}
        self.assertRegex(drawn({"kind": "fill", "paint": gradient}), r"^url\(#o\d+\)$")
        image = {"kind": "text", "title": "photo", "isSymbol": True, "stretch": [100, 100], "symbol": {"width": 100, "height": 100, "mode": "monochrome", "leading": True, "file": "0" * 24 + ".png"}}
        self.assertEqual(drawn(image), "#f7f7f799")

    def test_a_material_over_a_gradient_keeps_its_direction(self):
        fill = {"kind": "fill", "paint": {"kind": "material", "material": "ultraThin", "color": "#f7f7f799|#26262699"}}
        for end, still in (([0, 1], (True, False)), ([1, 0], (False, True))):
            with self.subTest(end):
                page = {"kind": "fill", "paint": {"kind": "linear", "stops": [[0, "black"], [1, "white"]], "from": [0, 0], "to": end}, "steps": [["safeArea", "top", "bottom"]]}
                svg = render([{"kind": "layers", "ordered": True, "children": [page, {**fill, "steps": [["safeArea", "top", "bottom"]]}]}], phone=True)
                *_, (ends, stops) = re.findall(r"<linearGradient([^>]*)>(.*?)</linearGradient>", svg)
                shades = re.findall(r'stop-color="#(..)', stops)
                self.assertGreater(len(set(shades)), 5)
                self.assertEqual(shades, sorted(shades))
                x1, y1, x2, y2 = map(float, re.findall(r'[xy][12]="([^"]*)"', ends))
                self.assertEqual((x1 == x2, y1 == y2), still)

    def test_the_chosen_tab_stands_out_from_the_color_behind_it(self):
        def ink(back, dark=False):
            tabs = [{"kind": "button", "title": "Home", "selected": True}, {"kind": "button", "title": "Search"}]
            page = {"kind": "fill", "foreground": back, "steps": [["safeArea", "top", "bottom"]]}
            tree = {"kind": "column", "ordered": True, "tabs": True, "children": [page, {"kind": "row", "children": tabs}], **({"dark": True} if dark else {})}
            return re.search(r'<text fill="(#[0-9a-f]{6})"[^>]*><tspan[^>]*>Home', render([tree], phone=True))[1]

        self.assertEqual(ink("white"), "#0081f8")
        self.assertLess(ink("black"), ink("#808080"))
        self.assertGreater(ink("white", True), ink("black", True))

    def test_a_run_can_start_dark(self):
        source = "struct Root: View { var body: some View { Reads(name: \"root\") } }"
        _, screens = self.swift(source, [["expect", "root dark"], ["appearance", "light"], ["expect", "root light"]], "--dark")
        self.assertNotEqual(screens[0], screens[2])
        self.assertIn("appearance takes light or dark", self.failure(source, [["appearance", "blue"], ["expect", "root light"]]))
        self.assertIn("--dark", self.swift(source, [], "--dark", "--pack", "x.tar.gz", status=2))

    def failure(self, source, steps):
        work = Path(tempfile.mkdtemp(dir=self.base))
        (work / "Main.swift").write_text("import SwiftUI\n" + READER + source)
        (work / "check.json").write_text(json.dumps({"check": steps}))
        result = subprocess.run([ROOT / "vphone", "swift", "Main.swift", "--view", "Root", "--checks", "check.json", "--output", "out"],
                                cwd=work, capture_output=True, text=True, timeout=180)
        self.assertNotEqual(result.returncode, 0)
        return result.stdout + result.stderr

    def test_edges_and_older_corner_forms(self):
        _, screens = self.swift("""
            struct Root: View {
                var body: some View {
                    VStack {
                        Text("Edges").padding([.horizontal, .top], 20).background(Color.yellow)
                        Text("Border").padding().border(Color.red, width: 3, cornerRadius: 12)
                        Text("Fill").padding().background(Color.orange, cornerRadius: 12)
                        Text("Corners").padding().background(Color.blue).cornerRadius(10, antialiased: false)
                    }.padding(.vertical)
                }
            }
            struct Shown: PreviewProvider { static var previews: some View { Root().previewLayout(.sizeThatFits) } }
        """, [["expect", "Edges"]])
        self.assertRegex(screens[0], r'stroke-width="3"')

    def test_the_inner_tint_wins_and_nil_goes_back(self):
        """As in Apple's TintPixels recording."""
        _, screens = self.swift("""
            struct Swatch: View {
                var body: some View { Rectangle().fill(.tint).frame(width: 40, height: 14) }
            }
            struct Root: View {
                @State private var on = true
                var body: some View {
                    VStack {
                        Swatch().tint(.red)
                        Swatch().tint(.green).tint(.purple)
                        HStack { Swatch(); Toggle("Lamp", isOn: $on) }.tint(nil).tint(.brown)
                        HStack { Swatch().tint(nil) }.tint(.brown)
                    }
                }
            }
        """, [["expect", "Lamp"]])
        for color, count in (("#ff383c", 1), ("#34c759", 2), ("#cb30e0", 0), ("#ac7f5e", 0), ("#0088ff", 2)):
            self.assertEqual(screens[0].count(color), count, color)

    def test_an_opaque_blur_stays_inside_its_box(self):
        _, screens = self.swift("""
            struct Root: View {
                var body: some View {
                    VStack { Text("Blurred"); Color.red.frame(width: 80, height: 60).blur(radius: 20, opaque: true) }
                }
            }
        """, [["expect", "Blurred"]])
        self.assertRegex(screens[0], r'<filter [^>]*width="80" height="60"[^>]*><feGaussianBlur stdDeviation="20"/><feComponentTransfer>')

    def test_pairs_of_shades(self):
        for dark, expected in ((False, "#111111"), (True, "#222222")):
            colors = Palette({"red": "#111111", "blue": "#222222"}, dark)
            self.assertEqual(colors["red|blue"], expected)
            self.assertEqual(colors["#111111|#222222"], expected)
            self.assertNotIn("red|blue|red", colors)
            self.assertNotIn("red|nothing", colors)


if __name__ == "__main__":
    unittest.main()
