"""Check the pictures that an app makes of its views with `ImageRenderer`."""

import json
import os
import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CHROMIUM = shutil.which("chromium")
SOURCE = r"""import SwiftUI

struct Card: View {
    @State private var count = 1
    var body: some View {
        HStack(spacing: 0) {
            Color(red: 1, green: 0, blue: 0).frame(width: 50, height: 100)
            GeometryReader { proxy in Color(red: 0, green: 0, blue: proxy.size.width == 50 ? 1 : 0).frame(height: 50) }.frame(width: 50, height: 100)
        }.onAppear { print("appeared") }.accessibilityHint("\(count)")
    }
}
/// Makes a picture of itself. On the screen it keeps its state.
struct Own: View {
    @State private var count = 1
    @Environment(\.colorScheme) private var scheme
    @State private var wide = 0
    var body: some View {
        Text("own \(count) \(scheme == .dark ? "dark" : "light") \(wide)").frame(width: scheme == .dark ? 300 : CGFloat(count * 100))
        Button("Add") { count += 1 }
        Button("Own") {
            let renderer = ImageRenderer(content: self)
            wide = Int(renderer.uiImage!.size.width) + renderer.cgImage!.width
        }
    }
}
struct Root: View {
    @State private var made: [UIImage] = []
    @State private var sizes = "none"
    var body: some View {
        VStack {
            Text("sizes \(sizes)")
            Button("Render") {
                let first = ImageRenderer(content: Card())
                first.scale = 2
                let second = ImageRenderer(content: Color(red: 0, green: 1, blue: 0).padding(20))
                second.proposedSize = ProposedViewSize(width: 100, height: 100)
                second.isOpaque = true
                let third = ImageRenderer(content: HStack(spacing: 0) { Image(uiImage: first.uiImage!).resizable().frame(width: 50, height: 100); Color.clear.frame(width: 50, height: 100) })
                let text = ImageRenderer(content: Text("Some words that fit in one line"))
                made = [first.uiImage!, second.uiImage!, third.uiImage!]
                sizes = "\(Int(first.uiImage!.size.width)) \(first.cgImage!.width) \(second.cgImage!.height) \(text.uiImage!.size.width > 200) \(ImageRenderer(content: EmptyView()).cgImage == nil)"
            }
            Own()
            ForEach(made, id: \.self) { Image(uiImage: $0) }
        }
    }
}
"""
READ = """<!doctype html><script type=module>
const canvas = document.createElement("canvas"), context = canvas.getContext("2d"), found = [];
canvas.width = canvas.height = 100;
for (const text of %s) {
  const image = new Image();
  await new Promise((done, failed) => { image.onload = done; image.onerror = failed; image.src = "data:image/svg+xml;base64," + text; });
  context.clearRect(0, 0, 100, 100);
  context.drawImage(image, 0, 0, 100, 100);
  found.push([[25, 25], [75, 25], [25, 75], [75, 75], [5, 5]].map(([x, y]) => [...context.getImageData(x, y, 1, 1).data].map((n) => n.toString(16).padStart(2, "0")).join("")).join(" "));
}
document.body.innerHTML = "<pre>" + found.join("|") + "</pre>";
</script>"""


@unittest.skipUnless(shutil.which("swiftc") and CHROMIUM, "needs Swift and Chromium on PATH")
class ImageRenderer(unittest.TestCase):
    def test_views_become_pictures(self):
        with tempfile.TemporaryDirectory() as temp:
            work = Path(temp)
            (work / "Root.swift").write_text(SOURCE)
            (work / "check.json").write_text(json.dumps({
                "a": [["expect", "sizes none"], ["tap", "Render"], ["expect", "sizes 100 200 100 true true"]],
                "b": [["appearance", "dark"], ["tap", "Add"], ["expect", "own 2 dark 0"], ["tap", "Own"], ["expect", "own 2 dark 200"], ["tap", "Add"], ["expect", "own 3 dark 200"]],
            }))
            result = subprocess.run(
                [ROOT / "vphone", "swift", "Root.swift", "--view", "Root", "--checks", "check.json", "--output", "out"],
                cwd=work, env=dict(os.environ, XDG_CACHE_HOME=str(work / "cache")), capture_output=True, text=True, timeout=300)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            run = work / "out/swift-host/0001"
            self.assertEqual((run / "app.log").read_text().count("appeared"), 1)
            files = list(dict.fromkeys(re.findall(r'"file":\s*"([0-9a-f]{24}\.svg)"', (run / "trace.json").read_text())))
            self.assertEqual(len(files), 3)
            pictures = [subprocess.check_output(["base64", "-w0", run.parent / "assets" / file], text=True) for file in files]
            page = work / "page.html"
            page.write_text(READ % json.dumps(pictures))
            dom = subprocess.run([CHROMIUM, "--headless", "--no-sandbox", "--force-color-profile=srgb", "--virtual-time-budget=20000", "--dump-dom", page.as_uri()],
                                 capture_output=True, text=True, timeout=120).stdout
        pixels = re.search(r"<pre>([0-9a-f |]+)</pre>", dom)
        self.assertTrue(pixels, dom[-500:])
        red, blue, green, black, clear = "ff0000ff", "0000ffff", "00ff00ff", "000000ff", "00000000"
        expected = [[red, blue, red, clear, red], [green, green, green, green, black], [blue, clear, clear, clear, red]]
        self.assertEqual([part.split() for part in pixels[1].split("|")], expected)

    def test_rendered_views_act_after_the_action(self):
        """The lines and sizes are those of the RendererFacts recording."""
        source = r"""import SwiftUI
struct Told: View {
    let name: String
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let _ = print("\(name): body, \(scheme == .dark ? "dark" : "light")")
        Text("Hello").padding(20)
            .onAppear { print("\(name): appears") }
            .onDisappear { print("\(name): disappears") }
            .task { print("\(name): task") }
    }
}
struct Root: View {
    @State private var kept: ImageRenderer<Told>?
    var body: some View {
        Button("Twice") {
            let renderer = ImageRenderer(content: Told(name: "local"))
            print("first \(size(renderer.uiImage))")
            print("second \(size(renderer.uiImage))")
        }
        Button("Keep") {
            let renderer = ImageRenderer(content: Told(name: "kept"))
            kept = renderer
            print("kept \(size(renderer.uiImage))")
        }
        Button("Told dark") {
            _ = ImageRenderer(content: Told(name: "told").environment(\.colorScheme, .dark)).uiImage
            print("action ends")
        }
        Button("Sizes") {
            let hundred = ProposedViewSize(width: 100, height: nil)
            say(Text("Hello"))
            say(Text("Hello").environment(\.displayScale, 3))
            say(Color.red)
            say(Color.red, in: hundred)
            say(GeometryReader { _ in Color.red })
            say(GeometryReader { _ in Color.red }, in: hundred)
            say(VStack { Color.red; Text("Hello") })
            say(VStack { Color.red; Text("Hello") }, in: hundred)
            say(Text("Hello there, this is a longer text"), in: hundred)
            say(EmptyView())
            say(Color.clear.frame(width: 0, height: 0))
        }
    }
    private func size(_ image: UIImage?) -> String { image.map { "\(Int($0.size.width))x\(Int($0.size.height))" } ?? "nil" }
    private func say(_ view: some View, in proposal: ProposedViewSize = .unspecified) {
        let renderer = ImageRenderer(content: view)
        renderer.proposedSize = proposal
        print("size \(size(renderer.uiImage))")
    }
}
"""
        with tempfile.TemporaryDirectory() as temp:
            work = Path(temp)
            (work / "Root.swift").write_text(source)
            (work / "check.json").write_text(json.dumps({"a": [["appearance", "dark"], *(["tap", name] for name in ("Twice", "Keep", "Told dark", "Sizes")), ["expect", "Sizes"]]}))
            result = subprocess.run(
                [ROOT / "vphone", "swift", "Root.swift", "--view", "Root", "--checks", "check.json", "--output", "out"],
                cwd=work, env=dict(os.environ, XDG_CACHE_HOME=str(work / "cache")), capture_output=True, text=True, timeout=300)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            lines = [line for line in (work / "out/swift-host/0001/app.log").read_text().splitlines() if re.match(r"(first|second|kept|action|size|local|told)\b", line)]
        self.assertEqual(lines, [
            "local: body, light", "first 79x61", "second 79x61", "local: appears", "local: task",
            "kept: body, light", "kept 79x61", "kept: appears", "kept: task",
            "told: body, dark", "action ends", "told: appears", "told: task",
            *(f"size {size}" for size in ("39x21", "39x21", "10x10", "100x10", "10x10", "100x10", "39x39", "100x39", "92x65", "nil", "nil"))])


if __name__ == "__main__":
    unittest.main()
