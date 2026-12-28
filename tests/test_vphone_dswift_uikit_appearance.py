"""Check what UIKit's appearance settings change in SwiftUI's bars. The colors come from the recording Appearances in swiftui-reference."""

import json
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
with patch.object(sys, "path", [str(ROOT / "swift-host"), *sys.path]):
    import layout
    from render import render

APP = """import SwiftUI
import UIKit
struct Root: View {
    @State private var shown: String?
    private let red = UIColor(red: 1, green: 0, blue: 0, alpha: 1), green = UIColor(red: 0, green: 1, blue: 0, alpha: 1)
    private let blue = UIColor(red: 0, green: 0, blue: 1, alpha: 1)

    private func set(_ name: String) {
        let bar = UINavigationBar.appearance(), tabs = UITabBar.appearance()
        let look = UINavigationBarAppearance(), tabLook = UITabBarAppearance()
        look.configureWithOpaqueBackground()
        look.backgroundColor = blue
        look.titleTextAttributes = [.foregroundColor: red]
        look.largeTitleTextAttributes = [.foregroundColor: green]
        switch name {
        case "Both looks": (bar.standardAppearance, bar.scrollEdgeAppearance) = (look, look)
        case "Standard look": bar.standardAppearance = look
        case "Old names":
            (bar.barTintColor, bar.tintColor) = (blue, red)
            bar.titleTextAttributes = [.foregroundColor: red]
            bar.largeTitleTextAttributes = [.foregroundColor: green, .font: UIFont.systemFont(ofSize: 24)]
        case "Old background": bar.backgroundColor = blue
        case "Opaque look":
            let plain = UINavigationBarAppearance()
            plain.configureWithOpaqueBackground()
            bar.scrollEdgeAppearance = plain
        case "Solid bar": (bar.isTranslucent, bar.barTintColor) = (false, blue)
        case "Tab colors": (tabs.backgroundColor, tabs.unselectedItemTintColor) = (blue, red)
        case "Tab look":
            tabLook.backgroundColor = blue
            tabLook.stackedLayoutAppearance.normal.iconColor = red
            tabLook.stackedLayoutAppearance.selected.iconColor = green
            (tabs.standardAppearance, tabs.scrollEdgeAppearance) = (tabLook, tabLook)
        case "Tables":
            UITableView.appearance().backgroundColor = red
            UITableViewCell.appearance().backgroundColor = blue
            UIView.appearance(whenContainedInInstancesOf: [UIAlertController.self]).tintColor = red
        default: break
        }
        // A bar keeps a copy, so this comes too late.
        look.backgroundColor = red
        shown = name
    }

    var body: some View {
        if let shown {
            TabView {
                NavigationStack {
                    List {
                        Text(shown)
                        NavigationLink("Next") {
                            Text("Second page").navigationTitle("Small").navigationBarTitleDisplayMode(.inline)
                        }
                    }
                    .navigationTitle("Large")
                }
                .tabItem { Label("Home", systemImage: "square.fill") }
                Text("Other").tabItem { Label("Rest", systemImage: "circle.fill") }
            }
        } else {
            VStack {
                ForEach(["Nothing", "Both looks", "Standard look", "Old names", "Old background", "Opaque look", "Solid bar", "Tab colors", "Tab look", "Tables"], id: \\.self) { name in
                    Button(name) { set(name) }
                }
            }
        }
    }
}
"""
NAMES = ["Nothing", "Both looks", "Standard look", "Old names", "Old background", "Opaque look", "Solid bar", "Tab colors", "Tab look", "Tables"]


def drawn(tree):
    """The bar's color and height, the title's color and place, the color under the tabs and the color of the chosen one."""
    list(layout.checked(tree))
    svg = render(tree, phone=True)
    found = re.search(r'<rect x="0" y="0" width="402" height="([\d.]+)" rx="0" fill="#0000ff"/>', svg)
    strip = re.search(r'<rect x="0" y="([\d.]+)" width="402" height="[\d.]+" rx="0" fill="#0000ff"/>', svg.replace(found[0] if found else "\0", ""))
    text = {title: color for color, title in re.findall(r'<text fill="(#\w+)"[^>]*>(?:<tspan[^>]*>)?([^<]+)', svg)}
    title = "Large" if "Large" in text else "Small"
    return found and round(float(found[1])), text[title], strip and round(float(strip[1])), text["Home"], text["Rest"]


@unittest.skipUnless(shutil.which("swiftc") and sys.platform == "linux", "Swift on Linux")
class Appearances(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        with tempfile.TemporaryDirectory() as temp:
            temp = Path(temp)
            (temp / "Root.swift").write_text(APP)
            (temp / "checks.json").write_text(json.dumps({name: [["tap", name], ["tap", "Next"], ["expect", "Second page"]] for name in NAMES}))
            result = subprocess.run([ROOT / "vphone", "swift", temp / "Root.swift", "--view", "Root", "--checks", temp / "checks.json",
                                     "--output", temp / "out"], capture_output=True, text=True, timeout=900)
            cls.output = result.stdout + result.stderr
            if result.returncode:
                raise AssertionError(cls.output)
            cls.trees = {}
            for path in (temp / "out/swift-host").glob("*/trace.json"):
                frames = json.loads(path.read_text())["frames"]
                trees = [frame["tree"] for frame in sorted(frames, key=lambda frame: frame["step"])]
                name = next(name for name in NAMES if json.dumps({"title": name})[1:-1] in json.dumps(trees[1]))
                cls.trees[name] = trees

    def test_large_titles(self):
        usual = drawn(self.trees["Nothing"][1])
        self.assertEqual((usual[0], usual[1], usual[2]), (None, "#000000", None))
        found = {name: drawn(trees[1]) for name, trees in self.trees.items()}
        self.assertEqual({name: value[:3] for name, value in found.items()}, {
            "Nothing": (None, "#000000", None), "Both looks": (168, "#00ff00", None), "Standard look": (None, "#00ff00", None),
            "Old names": (None, "#00ff00", None), "Old background": (168, "#000000", None),
            "Opaque look": (None, "#000000", None), "Solid bar": (None, "#000000", None), "Tab colors": (None, "#000000", 791),
            "Tab look": (None, "#000000", None), "Tables": (None, "#000000", None)})
        self.assertEqual({name for name, value in found.items() if value[3] != usual[3]} - {"Tab colors"}, {"Tab look"})
        self.assertEqual({value[4] for value in found.values()}, {usual[4]})

    def test_a_color_hides_the_large_title(self):
        """iOS draws the title behind the bar's color, except on a bar that is not translucent."""
        for name, color, hidden in (("Both looks", "#0000ff", True), ("Old background", "#0000ff", True), ("Opaque look", "#ffffff", True), ("Solid bar", "#ffffff", False)):
            with self.subTest(name):
                svg = render(self.trees[name][1], phone=True)
                fill = svg.rindex(f'<rect x="0" y="0" width="402" height="168" rx="0" fill="{color}"/>')
                self.assertEqual(svg.index(">Large<") < fill, hidden)
        self.assertIn("Ignored: the large title behind the background of UINavigationBar.appearance() (iOS 26 and later hide it too)", self.output)

    def test_small_titles(self):
        self.assertEqual({name: drawn(trees[2])[:2] for name, trees in self.trees.items()}, {
            "Nothing": (None, "#000000"), "Both looks": (116, "#ff0000"), "Standard look": (None, "#ff0000"), "Old names": (None, "#ff0000"),
            "Old background": (116, "#000000"), "Opaque look": (None, "#000000"), "Solid bar": (None, "#000000"), "Tab colors": (None, "#000000"), "Tab look": (None, "#000000"), "Tables": (None, "#000000")})

    def test_a_smaller_title_stands_on_the_same_line(self):
        def places(name):
            return {item["title"]: item["rect"] for item in layout.positions(self.trees[name][1])}
        usual, small = places("Nothing"), places("Old names")
        self.assertEqual(usual["Next"], small["Next"])
        for got, recorded in zip(small["Large"], (16, 129, 58.67, 28.67)):
            self.assertAlmostEqual(got, recorded, delta=1)

    def test_what_shows_nothing_is_listed(self):
        for setting in ("UINavigationBar.appearance().barTintColor (iOS shows it only while content is scrolled under a bar that isn't translucent)",
                        "UINavigationBar.appearance().standardAppearance.backgroundColor (iOS shows it only while content is scrolled under the bar)",
                        "UITabBar.appearance().standardAppearance.backgroundColor (iOS ignores it in SwiftUI too)",
                        "UIView.appearance(whenContainedInInstancesOf:).tintColor",
                        "UITableView.appearance().backgroundColor (iOS ignores it in SwiftUI too)"):
            self.assertIn(f"Ignored: {setting}", self.output)
        self.assertNotIn("UINavigationBar.appearance().backgroundColor", self.output)


if __name__ == "__main__":
    unittest.main()
