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
