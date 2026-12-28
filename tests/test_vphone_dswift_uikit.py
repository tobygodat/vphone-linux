"""Check the UIKit values and services that SwiftUI apps use on Linux."""

import base64
import json
import os
import shutil
import struct
import subprocess
import sys
import tarfile
import tempfile
import unittest
import zlib
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
with patch.object(sys, "path", [str(ROOT / "swift-host"), *sys.path]):
    from support import Support


def png(width, height, color=(255, 0, 0)):
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

    rows = (b"\0" + bytes(color) * width) * height
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b""))


def jpeg(width, height, orientation=None):
    """The parts of a JPEG that carry its size and orientation."""
    exif = b""
    if orientation:
        block = b"Exif\0\0MM\0*\0\0\0\x08\0\x01" + struct.pack(">HHIHHI", 0x0112, 3, 1, orientation, 0, 0)
        exif = b"\xff\xe1" + struct.pack(">H", len(block) + 2) + block
    return b"\xff\xd8" + exif + b"\xff\xc0" + struct.pack(">HBHHB", 11, 8, height, width, 1) + b"\x01\x11\0" + b"\xff\xd9"


def swift(data):
    return f'Data(base64Encoded: "{base64.b64encode(data).decode()}")!'


class Choice(unittest.TestCase):
    def modules(self, text):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "App.swift"
            path.write_text(text)
            return set(Support([path]).modules)

    def test_only_apps_that_name_uikit_get_it(self):
        plain = ["import SwiftUI", "TextField().keyboardType(.numberPad)", "let kind: UIKeyboardType = .decimalPad",
                 "Color.red", "Color(red: 1, green: 0, blue: 0)", "struct BUILD {}", "let GUIDE = 1"]
        for text in plain:
            with self.subTest(text):
                self.assertNotIn("UIKit", self.modules(text))
        for text in ("import UIKit", "import class UIKit.UIImage", "Color(.systemBackground)", "Color(uiColor: x)",
                     "Image(uiImage: x)", "UIScreen.main", "x.cgColor"):
            with self.subTest(text):
                self.assertLessEqual({"UIKit", "CoreGraphics", "VPhoneAssets"}, self.modules(text))
        self.assertEqual(self.modules("import CoreGraphics"), {"CoreGraphics"})


@unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
class UIKit(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.base = Path(temp.name)
        cls.env = dict(os.environ, XDG_CACHE_HOME=str(cls.base / "cache"))

    def run_app(self, source, checks, *extra, status=0, error=None):
        work = Path(tempfile.mkdtemp(dir=self.base))
        (work / "Root.swift").write_text(source)
        (work / "checks.json").write_text(json.dumps(checks if isinstance(checks, dict) else {"check": checks}))
        result = subprocess.run(
            [ROOT / "vphone", "swift", "Root.swift", "--view", "Root", "--checks", "checks.json", "--output", "out", *extra],
            cwd=work, env=self.env, capture_output=True, text=True, timeout=180, check=False)
        self.assertEqual(result.returncode, status, result.stdout + result.stderr)
        if error:
            self.assertIn(error, result.stdout + result.stderr)
        self.output = result.stdout
        return work / "out/swift-host"

    def says(self, lines, expected, *, helpers="", before="import SwiftUI\nimport UIKit\n"):
        """Compare lines that a view shows."""
        body = "\n".join(f"Text(String(describing: {line}))" for line in lines)
        host = self.run_app(f"{before}{helpers}\nstruct Root: View {{ var body: some View {{ VStack {{ Group {{\n{body}\n}} }} }} }}",
                            [["expect", text] for text in expected])
        shown = json.loads((host / "0001/trace.json").read_text())["frames"][0]["tree"][0]["children"]
        self.assertEqual([node["title"] for node in shown], expected)

    def fails(self, body, message, helpers=""):
        host = self.run_app(f"import SwiftUI\nimport UIKit\n{helpers}\nstruct Root: View {{ var body: some View {{ VStack {{ {body} }} }} }}",
                            [["expect", "never"]], status=1)
        self.assertIn(message, json.loads((host / "report.json").read_text())["results"][0]["error"])

    def test_bezier_paths_become_paths(self):
        helpers = """
struct RoundedCorner: Shape {
    var radius: CGFloat = .infinity
    var corners: UIRectCorner = .allCorners
    func path(in rect: CGRect) -> Path {
        let path = UIBezierPath(roundedRect: rect, byRoundingCorners: corners, cornerRadii: CGSize(width: radius, height: radius))
        return Path(path.cgPath)
    }
}
let box = CGRect(x: 0, y: 0, width: 100, height: 60)
func has(_ path: Path, _ x: CGFloat, _ y: CGFloat) -> Bool { path.contains(CGPoint(x: x, y: y)) }
func corners(_ path: Path) -> [Bool] { [has(path, 1, 1), has(path, 99, 1), has(path, 99, 59), has(path, 1, 59)] }
func arc(clockwise: Bool) -> CGRect {
    let path = UIBezierPath(arcCenter: .zero, radius: 10, startAngle: 0, endAngle: .pi / 2, clockwise: clockwise)
    return path.bounds.integral
}
func drawn() -> UIBezierPath {
    let path = UIBezierPath()
    path.move(to: .zero)
    path.addLine(to: CGPoint(x: 10, y: 0))
    path.addCurve(to: CGPoint(x: 10, y: 10), controlPoint1: CGPoint(x: 12, y: 2), controlPoint2: CGPoint(x: 12, y: 8))
    path.addQuadCurve(to: CGPoint(x: 0, y: 10), controlPoint: CGPoint(x: 5, y: 12))
    path.close()
    return path
}
func moved() -> CGRect {
    let path = drawn(), copy = UIBezierPath(cgPath: path.cgPath)
    copy.apply(CGAffineTransform(translationX: 100, y: 0))
    path.append(copy)
    return path.bounds.integral
}
func wing() -> CGPath {
    let path = CGMutablePath()
    path.move(to: .zero)
    path.addLines(between: [.zero, CGPoint(x: 4, y: 0), CGPoint(x: 4, y: 4)])
    path.closeSubpath()
    var twice = CGAffineTransform(scaleX: 2, y: 2)
    return path.copy(using: &twice) ?? path
}
"""
        self.says([
            "corners(RoundedCorner(radius: 20, corners: [.topLeft, .bottomRight]).path(in: box))",
            "corners(RoundedCorner().path(in: box))",
            "RoundedCorner(radius: 20).path(in: box) == Path(roundedRect: box, cornerRadius: 20)",
            "corners(UnevenRoundedRectangle(topLeadingRadius: 20, style: .continuous).path(in: box))",
            "arc(clockwise: true)", "arc(clockwise: false)",
            "Path(drawn().cgPath)", "moved()", "Path(wing())",
            "Path(CGPath(ellipseIn: box, transform: nil)) == Path(ellipseIn: box)",
        ], [
            "[false, true, false, true]", "[false, false, false, false]", "true", "[false, true, true, true]",
            "(0.0, 0.0, 10.0, 10.0)", "(-10.0, -10.0, 20.0, 20.0)",
            "0 0 m 10 0 l 12 2 12 8 10 10 c 5 12 0 10 q h", "(0.0, 0.0, 112.0, 11.0)", "0 0 m 8 0 l 8 8 l h", "true",
        ], helpers=helpers)
        for name, code in (("CoreGraphics", "import CoreGraphics\n"), ("SwiftUI", "import SwiftUI\n")):
            with self.subTest(name):
                self.says(["Path(CGPath(rect: CGRect(x: 0, y: 0, width: 2, height: 1), transform: nil))"], ["0 0 m 2 0 l 2 1 l 0 1 l h"],
                          before="import SwiftUI\n" + code)

    def test_colors_have_light_and_dark_values(self):
        helpers = """
func rgba(_ color: UIColor, dark: Bool = false) -> String {
    var (r, g, b, a): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
    color.resolvedColor(with: UITraitCollection(userInterfaceStyle: dark ? .dark : .light)).getRed(&r, green: &g, blue: &b, alpha: &a)
    return [r, g, b, a].map { String(format: "%.2f", $0) }.joined(separator: " ")
}
extension UIColor { convenience init(gray: Int) { self.init(red: CGFloat(gray) / 255, green: 0, blue: 0, alpha: 1) } }
"""
        self.says([
            "rgba(.systemBackground)", "rgba(.systemBackground, dark: true)", "rgba(.secondaryLabel, dark: true)",
            "rgba(UIColor { $0.userInterfaceStyle == .dark ? .white : .black }, dark: true)", "rgba(UIColor(gray: 51))",
            "rgba(UIColor.systemRed.withAlphaComponent(0.5))", "rgba(UIColor(Color(red: 0.2, green: 0.4, blue: 0.6)))",
            "rgba(UIColor(Color.primary), dark: true)", "UIColor(Color.red) == .systemRed", "UIColor.white.cgColor.numberOfComponents",
            "UIColor(red: 0.25, green: 0.5, blue: 1, alpha: 1).cgColor.components!", "UIColor(named: \"none\") == nil",
        ], ["1.00 1.00 1.00 1.00", "0.00 0.00 0.00 1.00", "0.92 0.92 0.96 0.60", "1.00 1.00 1.00 1.00", "0.20 0.00 0.00 1.00",
            "1.00 0.22 0.24 0.50", "0.20 0.40 0.60 1.00", "1.00 1.00 1.00 1.00", "true", "2", "[0.25, 0.5, 1.0, 1.0]", "true"],
            helpers=helpers)

    def test_values_match_apples_recordings(self):
        """The lines come from the UIColorValues, UIColorBridge, GrayValues, UIFontValues and UIKitServices recordings in swiftui-reference."""
        helpers = """
func rgba(_ color: UIColor, dark: Bool = false) -> String {
    var (r, g, b, a): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
    color.resolvedColor(with: UITraitCollection(userInterfaceStyle: dark ? .dark : .light)).getRed(&r, green: &g, blue: &b, alpha: &a)
    return [r, g, b, a].map { String(format: "%.3f", $0) }.joined(separator: " ")
}
func gray(_ color: UIColor) -> String {
    var (white, alpha): (CGFloat, CGFloat) = (0, 0)
    return "\\(color.getWhite(&white, alpha: &alpha)) " + String(format: "%.4f %.1f", white, alpha)
}
func about(_ font: UIFont) -> String { "\\(font.fontName) \\(font.familyName) " + String(format: "%.3f %.3f %.3f", font.lineHeight, font.ascender, font.descender) }
"""
        self.says([
            "rgba(.link)", "rgba(.link, dark: true)", "rgba(.separator)", "rgba(.separator, dark: true)", "rgba(.opaqueSeparator)",
            "rgba(.quaternaryLabel, dark: true)", "rgba(.placeholderText)", "rgba(UIColor(displayP3Red: 1, green: 0.2, blue: 0.2, alpha: 1))",
            "UIColor(red: 0.2, green: 0.4, blue: 0.6, alpha: 0.5)", "UIColor(white: 0.3, alpha: 1)", "UIColor(Color.white).cgColor.numberOfComponents",
            "gray(.red)", "gray(UIColor(red: 0.8, green: 0, blue: 0, alpha: 0.4))", "gray(UIColor(red: 0.2, green: 0.5, blue: 1, alpha: 0.4))",
            "gray(UIColor(red: 1.2, green: -0.2, blue: 0.1, alpha: 1))", "gray(UIColor(red: 0.8, green: 0.8, blue: 0.8, alpha: 0.4))",
            "about(.boldSystemFont(ofSize: 20))", "about(.italicSystemFont(ofSize: 14))", "about(.monospacedSystemFont(ofSize: 13, weight: .regular))",
            "UIDevice.current.orientation.rawValue", "UIApplication.shared.supportsAlternateIcons",
        ], ["0.000 0.478 1.000 1.000", "0.035 0.518 1.000 1.000", "0.235 0.235 0.263 0.120", "0.329 0.329 0.345 0.500", "0.906 0.906 0.910 1.000",
            "0.922 0.922 0.961 0.157", "0.235 0.235 0.263 0.298", "1.090 -0.083 0.124 1.000",
            "UIExtendedSRGBColorSpace 0.2 0.4 0.6 0.5", "UIExtendedGrayColorSpace 0.3 1", "4",
            "true 0.5090 1.0", "true 0.4021 0.4", "true 0.5079 0.4", "true 0.5964 1.0", "true 0.8000 0.4",
            ".SFUI-Semibold .AppleSystemUIFont 23.867 19.043 -4.824", ".SFUI-RegularItalic .AppleSystemUIFont 16.707 13.330 -3.377",
            ".AppleSystemUIFontMonospaced-Regular .AppleSystemUIFontMonospaced 15.514 12.378 -3.136", "0", "false"], helpers=helpers)

    def test_colors_and_fonts_reach_the_drawing(self):
        cases = {
            "Color(.systemBackground)": "white|black", "Color(UIColor.systemRed)": "red", "Color(uiColor: .label)": "primary",
            "Color(uiColor: .systemRed.withAlphaComponent(0.5))": "red@80", "Color(UIColor.secondarySystemFill)": "#78788029|#78788052",
            "Color(UIColor { $0.userInterfaceStyle == .dark ? .red : .systemBlue })": "blue|#ff0000",
            "Color(cgColor: UIColor(red: 1, green: 0, blue: 0, alpha: 1).cgColor)": "#ff0000",
        }
        body = "\n".join(f'Text("{i}").foregroundColor({code})' for i, code in enumerate(cases))
        fonts = [("Font(UIFont.systemFont(ofSize: 21, weight: .light))", 21, 300), ("Font(UIFont.preferredFont(forTextStyle: .headline))", None, None),
                 ("Font(UIFont.preferredFont(forTextStyle: .title1).withSize(30))", 30, 400)]
        body += "\n" + "\n".join(f'Text("f{i}").font({code})' for i, (code, _, _) in enumerate(fonts))
        host = self.run_app(f"import SwiftUI\nstruct Root: View {{ var body: some View {{ VStack {{ Group {{ {body} }} }} }} }}", [["expect", "0"]])
        nodes = json.loads((host / "0001/trace.json").read_text())["frames"][0]["tree"][0]["children"]
        self.assertEqual([node["foreground"] for node in nodes[:len(cases)]], list(cases.values()))
        self.assertEqual([(node.get("fontSize"), node.get("fontWeight")) for node in nodes[len(cases):]], [f[1:] for f in fonts])
        self.assertEqual(nodes[-2]["font"], "headline")

    def test_color_and_image_literals(self):
        self.assertIn("UIKit", Choice.modules(self, "let red = #colorLiteral(red: 1, green: 0, blue: 0, alpha: 1)"))
        self.says(["#colorLiteral(red: 0.2, green: 0.4, blue: 0.6, alpha: 0.5)", "warm.cgColor.numberOfComponents"],
                  ["UIExtendedSRGBColorSpace 0.2 0.4 0.6 0.5", "4"],
                  helpers="@MainActor let warm = #colorLiteral(red: 0.8, green: 0.4, blue: 0.2, alpha: 1)\n")
        host = self.run_app("""import SwiftUI
struct Root: View { var body: some View { Text("a").foregroundColor(Color(#colorLiteral(red: 1, green: 0, blue: 0, alpha: 1))) } }
""", [["expect", "a"]])
        self.assertEqual(json.loads((host / "0001/trace.json").read_text())["frames"][0]["tree"][0]["foreground"], "#ff0000")
        self.fails("Image(uiImage: #imageLiteral(resourceName: \"none.jpg\"))", "there is no picture named")

    def test_uikit_alone_brings_foundation_and_core_graphics(self):
        self.says(["name", "size.width", "Holder.wide", "UIEdgeInsets(top: 1, left: 2, bottom: 3, right: 4).left"], ["iPhone", "402.0", "true", "2.0"],
                  helpers="""
@MainActor let name = UIDevice.current.name
@MainActor let size = UIScreen.main.bounds.size
struct Holder { @MainActor static let wide = UIScreen.main.bounds.width > 400 }
""")
        with tempfile.TemporaryDirectory() as temp:
            work = Path(temp)
            (work / "Model.swift").write_text("import UIKit\nfinal class Model { let url = URL(string: \"https://a.example\")!, tint: CGColor = UIColor.red.cgColor }\n")
            (work / "Root.swift").write_text("import SwiftUI\nstruct Root: View { var body: some View { Text(Model().url.host!) } }\n")
            (work / "c.json").write_text('{"a":[["expect","a.example"]]}')
            subprocess.run([ROOT / "vphone", "swift", "Model.swift", "Root.swift", "--view", "Root", "--checks", "c.json", "--output", "out"],
                           cwd=work, env=self.env, check=True, capture_output=True, timeout=180)

    def test_checks_see_what_left_the_app(self):
        source = """import SwiftUI
struct Root: View {
    @State private var result = "waiting"
    var body: some View { VStack {
        Button("Open") { UIApplication.shared.open(URL(string: "https://example.com/a")!) { result = "opened \\($0)" } }
        Button("Call") { UIApplication.shared.open(URL(string: "other-app://x")!) { result = "called \\($0)" } }
        Button("Copy") { UIPasteboard.general.string = "code 7"; UINotificationFeedbackGenerator().notificationOccurred(.success) }
        Button("Paste") { result = UIPasteboard.general.string ?? "nothing" }
        Text(result)
    } }
}"""
        host = self.run_app(source, {
            "ok": [["tap", "Paste"], ["expect", "nothing"], ["tap", "Open"], ["did", "open", "https://example.com/a"], ["eventually", "opened true", "2000"],
                   ["tap", "Copy"], ["did", "copy", "code 7"], ["did", "haptic", "notification success"], ["tap", "Paste"], ["expect", "code 7"]],
            "refused": [["tap", "Call"], ["eventually", "called false", "2000"]],
            "late": [["tap", "Open"], ["tap", "Paste"], ["did", "open", "https://example.com/a"]],
            "wrong": [["tap", "Copy"], ["did", "copy", "code 8"]],
        }, status=1)
        results = {r["name"]: r for r in json.loads((host / "report.json").read_text())["results"]}
        self.assertEqual({name: r["ok"] for name, r in results.items()}, {"ok": True, "refused": True, "late": False, "wrong": False})
        self.assertEqual(results["ok"]["effects"][0], {"kind": "open", "step": 3, "value": "https://example.com/a"})
        self.assertNotIn("effects", results["refused"])
        self.assertIn("since the last action: nothing", results["late"]["error"])
        self.assertIn('copy "code 7", haptic', results["wrong"]["error"])

    def test_checks_see_what_a_moved_row_did(self):
        source = """import SwiftUI
struct Root: View {
    @State private var names = ["Ann", "Bo"]
    var body: some View { VStack {
        Button("Copy") { UIPasteboard.general.string = "x" }
        List { ForEach(names, id: \\.self) { Text($0) }.onMove { names.move(fromOffsets: $0, toOffset: $1); UISelectionFeedbackGenerator().selectionChanged() } }
    } }
}"""
        host = self.run_app(source, {
            "moved": [["tap", "Copy"], ["move", "Bo", "Ann"], ["did", "haptic", "selection"]],
            "earlier": [["tap", "Copy"], ["move", "Bo", "Ann"], ["did", "copy", "x"]],
        }, status=1)
        results = {r["name"]: r["ok"] for r in json.loads((host / "report.json").read_text())["results"]}
        self.assertEqual(results, {"moved": True, "earlier": False})

    def test_ignored_calls_are_reported(self):
        host = self.run_app("""import SwiftUI
struct Root: View { var body: some View {
    Text("ready").onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in }
} }""", [["expect", "ready"]])
        self.assertIn("Ignored: Observing UIKeyboardWillShowNotification", self.output)
        self.assertEqual(len(json.loads((host / "report.json").read_text())["ignored"]), 1)

    def test_pictures_keep_their_size_and_bytes(self):
        red, photo = png(40, 20), jpeg(30, 10, orientation=6)
        self.says([f"UIImage(data: {swift(red)})!.size.width", f"UIImage(data: {swift(red)}, scale: 2)!.size.width", f"UIImage(data: {swift(photo)})!.size.height",
                   f"UIImage(data: {swift(photo)})!.imageOrientation", "UIImage(data: Data([1, 2, 3])) == nil", "UIImage().size.width", "UIImage(named: \"none\") == nil",
                   f"UIImage(data: {swift(red)})!.pngData() == {swift(red)}", f"UIImage(data: {swift(photo)})!.jpegData(compressionQuality: 0.1)!.count"],
                  ["40.0", "20.0", "30.0", "right", "true", "0.0", "true", "true", str(len(photo))])
        host = self.run_app(f"""import SwiftUI
let picture = UIImage(data: {swift(red)})!
struct Root: View {{ var body: some View {{ VStack {{
    Text("shown")
    Image(uiImage: picture)
    Image(uiImage: picture).resizable().scaledToFit().frame(width: 100, height: 100)
    Image(uiImage: UIImage())
}} }} }}""", [["expect", "shown"]])
        nodes = json.loads((host / "0001/trace.json").read_text())["frames"][0]["tree"][0]["children"]
        self.assertEqual((nodes[1]["symbol"]["width"], nodes[1]["symbol"]["height"]), (40, 20))
        name = nodes[1]["symbol"]["file"]
        self.assertEqual((host / "assets" / name).read_bytes(), red)
        self.assertIn(name, (host / "0001/000.svg").read_text())

    def test_what_the_host_cannot_do_stops_the_app(self):
        gif = swift(b"GIF89a\1\0\1\0\0\0\0;")
        self.fails(f"Text(UIImage(data: {gif}) == nil ? \"a\" : \"b\")", "not GIF")
        self.fails(f"Text(\"\\(UIImage(data: {swift(png(1, 1))})!.jpegData(compressionQuality: 1) == nil)\")", "can't convert a PNG picture")
        self.fails("Text(\"a\").font(Font(UIFont(name: \"Helvetica-Bold\", size: 12)!))", "can only use the system font")
        for name, error in (("UICollectionView", "cannot find 'UICollectionView' in scope"), ("UITableView", "missing argument for parameter 'coder'")):
            self.run_app(f"import SwiftUI\nstruct Root: View {{ var body: some View {{ Text(\"\\({name}())\") }} }}", [["expect", "x"]],
                         status=2, error=error)

    def test_hot_edits_can_use_parts_of_uikit_that_the_app_did_not(self):
        work = Path(tempfile.mkdtemp(dir=self.base))
        source = """import SwiftUI
import UIKit
@main struct Hot: App { var body: some Scene { WindowGroup { Root() } } }
struct Root: View {
    @State private var count = 0
    private var line: String { UIDevice.current.name }
    private var tint: Color { Color(uiColor: .systemRed) }
    var body: some View { VStack { Text(line).foregroundColor(tint); Button("Add") { count += 1 }; Text("Count \\(count)") } }
}
"""
        path = work / "Hot.swift"
        path.write_text(source)
        process = subprocess.Popen([ROOT / "vphone", "swift", "explore", "--live", "--hot", path], env=self.env, text=True,
                                   stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        self.addCleanup(lambda: (process.kill(), process.communicate()))

        def send(*step):
            process.stdin.write(json.dumps(step) + "\n")
            process.stdin.flush()
            return json.loads(process.stdout.readline())

        process.stdout.readline()
        send("tap", "Add")
        path.write_text(source.replace("UIDevice.current.name", "UIFont.boldSystemFont(ofSize: 20).fontName").replace(".systemRed", ".link"))
        reply = send("reload")
        self.assertEqual(reply["reload"], "patched", reply)
        shown = json.dumps(reply["items"])
        self.assertIn(".SFUI-Semibold", shown)
        self.assertIn("Count 1", shown)
        process.communicate(timeout=60)

    def test_packed_app_shows_a_picture_made_at_run_time(self):
        work = Path(tempfile.mkdtemp(dir=self.base))
        (work / "Root.swift").write_text(f"import SwiftUI\nstruct Root: View {{ var body: some View {{ VStack {{ Text(\"x\"); Image(uiImage: UIImage(data: {swift(png(4, 4))})!) }} }} }}")
        (work / "c.json").write_text('{"a":[["expect","x"]]}')
        subprocess.run([ROOT / "vphone", "swift", "Root.swift", "--view", "Root", "--checks", "c.json", "--pack", "p.tar.xz"],
                       cwd=work, env=self.env, check=True, capture_output=True, timeout=300)
        with tarfile.open(work / "p.tar.xz") as archive:
            archive.extractall(work, filter="tar")
        subprocess.run([work / "vphone-check/run", "--output", work / "out"], cwd=work, env=dict(self.env, PATH="/usr/bin:/bin"),
                       check=True, capture_output=True, timeout=60)
        self.assertEqual(len(list(work.glob("out/**/assets/*.png"))), 1)


if __name__ == "__main__":
    unittest.main()
