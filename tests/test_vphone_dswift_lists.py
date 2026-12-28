"""Run Swift list callbacks through the CLI and inspect every rendered row."""

import json
import os
import shutil
import subprocess
import tempfile
import unittest
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
EXAMPLES = ROOT / "swift-host/examples"


@unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
class SwiftLists(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.base = Path(temp.name)

    def check(self, cases, source=None, status=0):
        work = self.base / self._testMethodName
        work.mkdir()
        sources = [EXAMPLES / "Mixer.swift"]
        if source:
            (work / "Desk.swift").write_text("import SwiftUI\n" + source)
            sources = ["Desk.swift", "--view", "Desk"]
        (work / "checks.json").write_text(json.dumps(cases))
        result = subprocess.run(
            [ROOT / "vphone", "swift", *sources, "--checks", "checks.json", "--parallel", "2", "--output", "out"],
            cwd=work, env=dict(os.environ, XDG_CACHE_HOME=str(self.base / "cache")),
            capture_output=True, text=True, timeout=60, check=False,
        )
        self.assertEqual(result.returncode, status, result.stdout + result.stderr)
        self.host = work / "out/swift-host"
        results = json.loads((self.host / "report.json").read_text())["results"]
        self.assertEqual([r["steps"] for r in results], list(cases.values()))
        self.assertEqual(len({r["pid"] for r in results}), len(cases))
        return results

    def test_guides_move_the_separators(self):
        result, = self.check({"start": [["expect", "Usual"]]}, """
struct Desk: View {
    var body: some View {
        List {
            HStack { Color.red.frame(width: 40, height: 20); Text("Usual") }
            HStack { Color.red.frame(width: 40, height: 20); Text("Leading") }.alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            HStack { Color.red.frame(width: 40, height: 20); Text("Inside").alignmentGuide(.listRowSeparatorLeading) { $0[.leading] + 10 } }
            Text("Ends").frame(width: 200, alignment: .leading).alignmentGuide(.listRowSeparatorTrailing) { $0[.trailing] }
            Text("Last")
        }
        .listStyle(.plain)
    }
}
""")
        picture = ET.parse(self.host / result["directory"] / "000.svg")
        lines = [(float(rect.get("x")), float(rect.get("x")) + float(rect.get("width"))) for rect in picture.iter("{http://www.w3.org/2000/svg}rect")
                 if abs(float(rect.get("height") or 0) - 1 / 3) < 0.01]
        starts = [round(start, 1) for start, _ in lines]
        self.assertEqual((starts[-4] - starts[-5], starts[-3] - starts[-5]), (-48, 10))
        self.assertEqual(round(lines[-2][1] - lines[-2][0], 1), 200)

    def test_reorder_and_reverse_tap(self):
        result, = self.check(json.loads((EXAMPLES / "mixer.json").read_text()))
        path = self.host / result["directory"]
        frames = json.loads((path / "trace.json").read_text())["frames"]
        self.assertEqual([f["step"] for f in frames], [0, 3, 7, 9, 12, 14, 15])

        def strips(nodes, disabled=False):
            for node in nodes:
                blocked = disabled or node.get("disabled", False)
                if node.get("identifier", "").startswith("channel-"):
                    yield node["title"], node["value"], blocked
                yield from strips(node.get("children", []), blocked)

        names = ["Vocals", "Bass", "Keys", "Guitar", "Drums", "Room"]
        for frame, muted in zip(frames, [{5}, {0, 5}, {0, 5}, {0}, {0}, {0}, set()], strict=True):
            step = frame["step"]
            order = list(range(6)) if step < 7 else list(reversed(range(6)))
            expected = [(names[i], "speaker.slash" if i in muted else "speaker.wave.2") for i in order]
            self.assertEqual(list(strips(frame["tree"])), [(n, v, step == 12) for n, v in expected])
            labels = ET.parse(path / f"{step:03}.svg").findall(".//{*}text")
            texts = ["".join(t.itertext()) for t in labels[-12:]]
            self.assertEqual(list(zip(texts[1::2], texts[::2])), expected)

    def test_wrong_neighbor_double_tap_and_fresh_state(self):
        neighbor, double, locked, fresh = self.check({
            "neighbor": [["tap", "Bass"], ["value", "Vocals", "speaker.slash"]],
            "double": [["tap", "Bass"], ["tap", "Bass"], ["value", "Bass", "speaker.slash"]],
            "locked": [["tap", "Lock"], ["expect", "Edits: 0"], ["tap", "Bass"]],
            "fresh": [["expect", "Edits: 0"], ["value", "Bass", "speaker.wave.2"],
                      ["tap", "Bass"], ["value", "Bass", "speaker.slash"], ["expect", "Edits: 1"]],
        }, status=1)
        for result, step in [(neighbor, 2), (double, 3)]:
            self.assertEqual(result["failed_step"], step)
            self.assertIn('got "speaker.wave.2"', result["error"])
        self.assertEqual(locked["failed_step"], 3)
        self.assertIn("disabled", locked["error"])
        self.assertTrue(fresh["ok"])

    def test_ranges_optional_images_toolbar_and_disabled_ancestors(self):
        good, blocked, label, ambiguous = self.check({
            "actions": [["tap", "play"], ["tap", "Lane 4"], ["expect", "Score 5"],
                        ["tap", "pause"], ["expect", "Score 0"]],
            "ancestor": [["tap", "play"], ["expect", "Score 1"], ["tap", "Lane 1"]],
            "label": [["expect", "Score 0"], ["tap", "Fader"]],
            "ambiguous": [["expect", "Score 0"], ["tap", "Repeat"]],
        }, r"""
enum Transport: String { case play, pause }
extension Image {
    init?(_ symbol: Transport) { self.init(systemName: symbol.rawValue) }
}
struct Desk: View {
    @State private var score = 0
    var body: some View {
        NavigationView {
            List {
                ForEach(1..<5) { i in
                    HStack {
                        Text("Lane \(i)").fontWeight(.medium)
                        Image(systemName: "circle").font(.system(size: 24))
                    }.onTapGesture { score += i }.disabled(i == 1)
                }
                Text("Fader").disabled(true).onTapGesture { score += 10 }
                ForEach(0..<2) { _ in Text("Repeat").onTapGesture { score += 1 } }
            }.toolbar {
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button(action: { score = 0 }) { HStack { Image(.pause) } }
                    Button(action: { score = 1 }) { Image(.play) }
                }
                ToolbarItemGroup(placement: .navigationBarLeading) { Text("Score \(score)") }
            }
        }
    }
}
struct Sample: PreviewProvider {
    static var previews: some View {
        Group { Desk().previewLayout(.fixed(width: 320, height: 480)) }
    }
}
""", status=1)
        self.assertTrue(good["ok"])
        for result in (blocked, label):
            self.assertIn("disabled", result["error"])
        self.assertIn("found 2", ambiguous["error"])

    def test_reject_nested_actions_after_rebuild(self):
        failed, = self.check({"nested": [["expect", "Show"], ["tap", "Show"]]}, """
struct Desk: View {
    @State private var expanded = false
    var body: some View {
        Button("Show") { expanded = true }
        if expanded {
            Toggle(isOn: .constant(true)) { HStack { Button("Inner") {} } }
        }
    }
}
""", status=1)
        self.assertEqual(failed["failed_step"], 2)
        self.assertIn("label", failed["error"])

    def test_symbol_identity_and_unsupported_layouts(self):
        good, columns, images, nested = self.check({
            "escape": [["tap", "first"], ["value", "first", 'out & <aux> "A"'], ["expect", "A&B"]],
            "columns": [["expect", "Split"], ["tap", "Split"]],
            "multiple labels": [["expect", "Join"], ["tap", "Join"], ["tap", "two"], ["expect", "Split"]],
            "multiple gestures": [["tap", "Again"], ["tap", "Ambiguous"], ["value", "first", 'out & <aux> "A"']],
        }, r"""
struct Desk: View {
    @State private var mode = ""
    var body: some View {
        Button("Split") { mode = "split" }
        Button("Join") { mode = "join" }
        Button("Again") { mode = "again" }
        if mode == "split" {
            NavigationView { Group { Text("Left"); Text("Right") } }
        } else if mode == "join" {
            HStack { Image(systemName: "one"); Image(systemName: "two") }.onTapGesture { mode = "" }
        } else if mode == "again" {
            Text("Ambiguous").onTapGesture { mode = "edited" }.onTapGesture { mode = "split" }
        } else {
            List(0..<1) { _ in
                HStack {
                    Text("A&B").accessibilityIdentifier("first")
                    Image(systemName: mode == "edited" ? "out & <aux> \"A\"" : "in")
                }.onTapGesture { mode = "edited" }
            }
        }
    }
}
""", status=1)
        self.assertTrue(good["ok"])
        root = ET.parse(self.host / good["directory"] / "001.svg")
        self.assertEqual(["".join(t.itertext()) for t in root.findall(".//{*}text")][-2:], ["A&B", 'out & <aux> "A"'])
        self.assertIn("to be one view", columns["error"])
        self.assertTrue(images["ok"])
        # Recorded on iOS 27: the inner gesture gets the touch.
        self.assertTrue(nested["ok"])


if __name__ == "__main__":
    unittest.main()
