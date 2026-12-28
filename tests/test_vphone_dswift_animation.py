"""Check that animated changes end where SwiftUI's do on an iPhone 17 Pro with iOS 27.2, and print in the same order."""

import json
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CASES = ROOT / "tests/fixtures/drawing"


@unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
class SwiftAnimation(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.base = Path(temp.name)

    def run_app(self, source, view, steps, error=None):
        work = Path(tempfile.mkdtemp(dir=self.base))
        (work / "Root.swift").write_text(source)
        (work / "check.json").write_text(json.dumps({"check": steps}))
        result = subprocess.run(
            [ROOT / "vphone", "swift", "Root.swift", "--view", view, "--checks", "check.json", "--output", "out"],
            cwd=work, env=dict(os.environ, XDG_CACHE_HOME=str(self.base / "cache")), capture_output=True, text=True, timeout=180,
        )
        self.assertEqual(result.returncode, int(error is not None), result.stdout + result.stderr)
        report, = json.loads((work / "out/swift-host/report.json").read_text())["results"]
        if error:
            self.assertIn(error, report["error"])
        folder = work / "out/swift-host" / report["directory"]
        return json.loads((folder / "trace.json").read_text())["frames"], (folder / "app.log").read_text().splitlines()

    def test_screens_and_printed_lines_match_apple(self):
        apple = json.loads((CASES / "apple.json").read_text())["AnimationEnds"]
        frames, log = self.run_app((CASES / "AnimationEnds.swift").read_text(), "AnimationEnds",
                                   [command for command, *_ in apple[1:]])
        self.assertEqual(log, [line for *_, printed in apple for line in printed])
        texts = {frame["step"]: [node["title"] for node in walk(frame["tree"]) if "title" in node] for frame in frames}
        for step, (_, nodes, _) in enumerate(apple):
            if step in texts:
                self.assertEqual(texts[step], [label for label, _ in nodes if label not in ("slides", "grows")])

    def test_the_usual_spellings_compile_and_end_in_the_new_state(self):
        frames, _ = self.run_app("""
import SwiftUI
struct Root: View {
    @State private var open = false
    @State private var turns = false
    let bounce: Animation = .spring(response: 0.4, dampingFraction: 0.7, blendDuration: 0).delay(0.1).speed(2)
    var slide: AnyTransition { .asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .scale(scale: 0.5)) }
    var body: some View {
        VStack {
            Button("Open") { withAnimation(bounce) { open.toggle() } }
            Button("Quiet") {
                var quiet = Transaction(animation: .easeIn)
                quiet.disablesAnimations = true
                withTransaction(quiet) { open = false }
            }
            Text(open ? "open" : "closed").contentTransition(.numericText()).animation(.easeInOut, value: open)
            if open { Text("panel").transition(slide).animation(.snappy(duration: 0.3)) }
            Circle().frame(width: 20, height: 20).rotationEffect(.degrees(turns ? 90 : 0))
                .animation(.linear(duration: 1).repeatForever(autoreverses: false), value: turns)
        }
        .transaction { $0.animation = nil }
        .onAppear { turns = true }
    }
}
""", "Root", [["expect", "closed"], ["tap", "Open"], ["expect", "open"], ["expect", "panel"], ["tap", "Quiet"], ["absent", "panel"]])
        self.assertIn("rotate\",90.0", json.dumps(frames[0]["tree"], separators=(",", ":")).replace("\\", ""))

    def test_the_shorter_of_two_animations_ends_first(self):
        source = """
import SwiftUI
struct Root: View {
    @State private var x = 0.0
    @State private var ends = "none"
    var body: some View {
        Button("Go") {
            withAnimation(.linear(duration: 0.4)) { x += 1 } completion: { ends += " long" }
            withAnimation(.linear(duration: 0.2)) { x += 1 } completion: { ends += " short" }
            withAnimation(.linear(duration: 0.2)) { x += 1 } completion: { ends += " same" }
        }
        Text(ends).offset(x: x)
    }
}
"""
        self.run_app(source, "Root", [["tap", "Go"], ["expect", "none short same long"]])
        self.run_app(source, "Root", [["tap", "Go"], ["pump", 1000], ["expect", "none short same long"]])

    def test_an_endless_chain_of_animations_is_reported(self):
        self.run_app("""
import SwiftUI
struct Root: View {
    @State private var beat = 0
    func pulse() { withAnimation(.linear) { beat += 1 } completion: { pulse() } }
    var body: some View { Button("Start") { pulse() } }
}
""", "Root", [["tap", "Start"], ["expect", "Start"]], error="starts another one each time")


def walk(nodes):
    for node in nodes:
        yield node
        yield from walk(node.get("children", ()))


if __name__ == "__main__":
    unittest.main()
