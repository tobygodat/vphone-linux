"""Check real Swift controls in the worker drawing and offline Phone layout."""

import base64
import json
import os
import runpy
import shutil
import subprocess
import sys
import tempfile
import unittest
import xml.etree.ElementTree as ET
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
with patch.object(sys, "path", [str(ROOT / "swift-host"), *sys.path]):
    REPLAY = runpy.run_path(str(ROOT / "swift-host/replay"))


@unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
class SwiftFrames(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.base = Path(temp.name)

    def exercise(self, body, steps, error=None):
        work = Path(tempfile.mkdtemp(dir=self.base))
        source = "import SwiftUI\nstruct Root: View {\n" + body + "\n}"
        (work / "Root.swift").write_text(source)
        (work / "check.json").write_text(json.dumps({"check": steps}))
        proc = subprocess.run(
            [ROOT / "vphone", "swift", "Root.swift", "--view", "Root", "--checks", "check.json", "--output", "out"],
            cwd=work, env=dict(os.environ, XDG_CACHE_HOME=str(self.base / "cache")),
            capture_output=True, text=True, timeout=60,
        )
        self.assertEqual(proc.returncode, int(error is not None), proc.stdout + proc.stderr)
        host = work / "out/swift-host"
        result, = json.loads((host / "report.json").read_text())["results"]
        if error:
            self.assertIn(error, result["error"])
            return
        self.assertEqual(result["completed"], len(steps))
        data = (host / "0001/trace.json").read_bytes()
        replay = REPLAY["Replay"]()
        frames = replay.frames(result, data)
        images = {}
        for frame, saved, index in zip(json.loads(data)["frames"], frames, replay.phone_frames[0], strict=True):
            step = frame["step"]
            worker = (host / f"0001/{step:03}.svg").read_bytes()
            self.assertEqual(base64.b64decode(list(replay.images.values())[saved["image"]][1]), worker)
            phone = base64.b64decode(list(replay.phone_images.values())[index][1])
            self.assertEqual(phone, REPLAY["render"](frame["tree"], phone=True).encode())
            images[step] = ET.fromstring(worker), ET.fromstring(phone)
        return images

    def test_child_field_and_constant(self):
        images = self.exercise(r"""
    struct Ticket: View {
        @Binding var name: String
        var body: some View {
            TextField(text: $name) { Text("Rider") }
            TextField(text: .constant("Express")) { Text("Line") }
        }
    }
    @State private var draft = ""
    @State private var riders: [String] = []
    var body: some View {
        Ticket(name: $draft)
        Button("Board") { riders.append(draft); draft = "" }
        ForEach(riders, id: \.self) { Text($0) }
        Button("Arrive") { riders.removeAll() }
    }
""", [
            ["enter", "Line", "Local"], ["value", "Line", "Express"],
            ["enter", "Rider", "A&B"], ["tap", "Board"], ["value", "Rider", ""],
            ["enter", "Rider", "Lou"], ["tap", "Board"], ["value", "Rider", ""],
            ["tap", "Arrive"], ["absent", "Lou"], ["absent", "A&B"],
        ])
        for step, drawings in images.items():
            name = {3: "A&B", 6: "Lou"}.get(step, "Rider")
            riders = {4: ["A&B"], 6: ["A&B"], 7: ["A&B", "Lou"]}.get(step, [])
            for svg in drawings:
                labels = ["".join(t.itertext()) for t in svg.findall(".//{*}text")]
                self.assertEqual(labels, [name, "Express", "Board", *riders, "Arrive"])

    def test_gradient_changes_direction_and_stops(self):
        images = self.exercise("""
    @State private var night = false
    var body: some View {
        ZStack {
            LinearGradient(gradient: Gradient(colors: night ? [.purple, .black] : [.white, .mint, .green]),
                           startPoint: night ? .bottom : .topTrailing, endPoint: night ? .top : .bottomLeading)
                .edgesIgnoringSafeArea(.all)
            Button("Invert") { night.toggle() }
        }
    }
""", [["tap", "Invert"], ["expect", "Invert"]])
        for step, drawings in images.items():
            for svg in drawings:
                gradient, = svg.findall(".//{*}linearGradient")
                coords = [float(gradient.get(k)) for k in ("x1", "y1", "x2", "y2")]
                wide, high = float(svg.get("width")), float(svg.get("height"))
                self.assertEqual(coords, [wide / 2, high, wide / 2, 0] if step else [wide, 0, 0, high])
                stops = gradient.findall("{*}stop")
                self.assertLessEqual({0, 1} if step else {0, 0.5, 1}, {float(s.get("offset")) for s in stops})
                self.assertEqual(stops[-1].get("stop-color"), "#000000" if step else (
                    "#34c759" if svg.get("width") == "402" else "#14634a"
                ))
                fill = svg.find(f'.//{{*}}rect[@fill="url(#{gradient.get("id")})"]')
                self.assertEqual([fill.get(k) for k in ("width", "height")], [svg.get("width"), svg.get("height")])

    def test_fixed_field_and_weighted_button(self):
        images = self.exercise("""
    @State private var number = ""
    var body: some View {
        VStack {
            TextField("Platform", text: $number).padding(12).frame(width: 286, height: 48).background(.white)
            Button { number = "9" } label: {
                Text("Assign").font(.system(size: 19, weight: .semibold, design: .default))
                    .frame(width: 190, height: 46).background(.indigo).foregroundStyle(.white)
            }
            Button { number = "" } label: { Text("Unset").frame(height: 40).foregroundStyle(.red) }
        }
    }
""", [["tap", "Assign"], ["value", "Platform", "9"], ["tap", "Unset"], ["value", "Platform", ""]])
        for svg in images[1]:
            field, assign, unset = svg.findall(".//{*}text")
            self.assertEqual("".join(field.itertext()), "9")
            self.assertEqual((assign.get("font-size"), assign.get("font-weight"), assign.get("fill")), ("19", "600", "#ffffff"))
            self.assertIn(unset.get("fill"), ("#bf3f26", "#ff383c"))
            hits = [list(map(float, g.get("data-hit").split())) for g in svg.findall(".//{*}g[@data-hit]")]
            self.assertEqual(hits[0][2:], [262, 22])
            self.assertEqual(hits[1][2:], [190, 46])
            self.assertEqual(hits[0][0] + 131, hits[1][0] + 95)

    def test_resized_symbol_and_selector(self):
        images = self.exercise("""
    @State private var open = false
    var body: some View {
        HStack {
            Button { open.toggle() } label: {
                Image(systemName: open ? "lock.open" : "lock").resizable()
                    .frame(width: 32, height: 28).symbolRenderingMode(.multicolor)
            }.accessibilityIdentifier("latch")
            Button { open = false } label: {
                HStack {
                    Image(systemName: "key").resizable().frame(width: 24, height: 24)
                    Text("Secure").font(.system(size: 16, weight: .bold))
                }.frame(width: 156, height: 44)
            }
        }
    }
""", [["tap", "latch"], ["expect", "lock.open"], ["value", "Secure", "key"], ["tap", "Secure"], ["expect", "lock"]])
        for svg in images[1]:
            symbol, key, label = svg.findall(".//{*}text")
            self.assertEqual(["".join(t.itertext()) for t in (symbol, key, label)], ["lock.open", "key", "Secure"])
            self.assertEqual([t.get("fill") for t in (symbol, key)], ["none", "none"])
            self.assertEqual((label.get("font-size"), label.get("font-weight")), ("16", "700"))
            latch, pair = svg.findall(".//{*}g[@data-hit]")
            self.assertEqual(latch.get("data-hit").split()[2:], ["32", "28"])
            self.assertEqual(pair.get("data-hit").split()[2:], ["156", "44"])
            for button in (latch, pair):
                icon, = button.findall("{*}g[@stroke-linecap]")
                self.assertGreaterEqual(len(icon.findall(".//{*}path")), 2)
            self.assertIsNone(svg.find(".//{*}rect[@data-symbol]"))

    def test_refuses_invalid_geometry_and_layers(self):
        for view, error in (
            ('Text("Stop").frame(width: -.infinity)', "frame"),
            ('Text("Stop").frame(height: -1)', "frame"),
            ('Text("Stop").font(.system(size: 0, weight: .bold))', "font"),
        ):
            with self.subTest(view=view):
                self.exercise("var body: some View { " + view + " }", [["expect", "Stop"]], error)
        for view in (
            'ZStack { LinearGradient(gradient: Gradient(colors: [.red]), startPoint: .top, endPoint: .bottom); Text("Stop") }',
            'ZStack { LinearGradient(gradient: Gradient(colors: [.red, .blue]), startPoint: .top, endPoint: .bottom).edgesIgnoringSafeArea(.leading); Text("Stop") }',
        ):
            with self.subTest(view=view):
                self.exercise("var body: some View { " + view + " }", [["expect", "Stop"]])
        gradient = {"startPoint": "top", "endPoint": "bottom", "colors": ["mint", "green"]}
        symbol = {"width": 12, "height": 15, "mode": "monochrome", "leading": True}
        for invalid in (
            {"frameWidth": True}, {"frameHeight": -1}, {"fontSize": 20}, {"fontSize": 20, "fontWeight": "600"},
            {"symbol": dict(symbol, height=float("inf"))}, {"symbol": dict(symbol, leading=1)},
            {"symbol": dict(symbol, mode="unknown")}, {"gradient": dict(gradient, startPoint="left")},
            {"gradient": dict(gradient, colors=["blue"] * 17)}, {"gradient": dict(gradient, colors=["white", "<script>"])},
        ):
            with self.subTest(invalid=invalid):
                label = {"kind": "text", "title": "Gate"}
                panel = {"kind": "overlay", "children": [label]}
                (panel if "gradient" in invalid else label).update(invalid)
                data = json.dumps({"completed": 1, "frames": [{"step": 0, "tree": [panel]}]})
                case = {"completed": 1, "steps": [["expect", "Gate"]]}
                replay = REPLAY["Replay"]()
                frames = replay.frames(case, data)
                self.assertEqual(len(frames), 1)
                self.assertFalse(replay.phone_frames)
                svg = ET.fromstring(base64.b64decode(list(replay.images.values())[frames[0]["image"]][1]))
                self.assertEqual(svg.find(".//{*}text").text, "Gate")
