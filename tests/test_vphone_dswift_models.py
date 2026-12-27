"""Exercise stored reference models and labeled controls in real Swift programs."""

import json
import os
import runpy
import shutil
import subprocess
import tempfile
import unittest
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
LEDGERS = r"""
import Observation

@MainActor final class Ledger: ObservableObject {
    static var created = 0
    static weak var recent: Ledger?
    let serial: Int
    @Published private var entries: [String] = []
    private var notifications = 0

    init() {
        Self.created += 1
        serial = Self.created
    }

    func post() {
        Self.recent = self
        withObservationTracking {
            _ = entries
        } onChange: {
            MainActor.assumeIsolated { self.notifications += 1 }
        }
        entries.append("stamp")
    }

    var summary: String { "#\(serial) \(entries.count) posts, \(notifications) notices" }
}

struct Desk: View {
    let name: String
    @StateObject private var book = Ledger()
    @State private var open = false

    var body: some View {
        Text("\(name) \(book.summary)")
        Button("Post \(name)", action: book.post)
        Toggle("Open \(name)", isOn: $open)
    }
}

struct Root: View {
    @StateObject private var office = Ledger()
    @StateObject private var unused = Ledger()
    @State private var desks = ["East", "West"]
    @State private var released = false

    var body: some View {
        Text("Office \(office.summary)")
        Text("Created \(Ledger.created)")
        Button("Reverse") { desks.reverse() }
        Button("Remove") { desks.removeAll { $0 == "East" } }
        Button("Check release") { released = Ledger.recent == nil }
        if released { Text("Released") }
        Button("Restore") { desks.append("East") }
        ForEach(desks, id: \.self) { Desk(name: $0) }
    }
}
"""


@unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
class SwiftModels(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.base = Path(temp.name)

    def run_app(self, source, cases):
        work = Path(tempfile.mkdtemp(dir=self.base))
        (work / "Root.swift").write_text("import SwiftUI\n" + source)
        (work / "cases.json").write_text(json.dumps(cases))
        proc = subprocess.run(
            [ROOT / "vphone", "swift", "Root.swift", "--view", "Root", "--checks", "cases.json",
             "--jobs", "1", "--output", "out"],
            cwd=work, env=dict(os.environ, XDG_CACHE_HOME=str(self.base / "cache")),
            capture_output=True, text=True, timeout=60,
        )
        self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
        host = work / "out/swift-host"
        rows = json.loads((host / "report.json").read_text())["results"]
        self.assertEqual([(r["name"], r["completed"]) for r in rows], [(k, len(v)) for k, v in cases.items()])
        return host / rows[0]["directory"]

    def test_lazy_models_follow_keys_and_restart_per_scenario(self):
        self.run_app(LEDGERS, {
            "desks": [
                ["expect", "Office #1 0 posts, 0 notices"], ["expect", "East #2 0 posts, 0 notices"],
                ["tap", "Post East"], ["tap", "Open East"], ["tap", "Reverse"], ["tap", "Post East"],
                ["expect", "East #2 2 posts, 2 notices"], ["value", "Open East", "on"],
                ["expect", "West #3 0 posts, 0 notices"], ["value", "Open West", "off"],
                ["expect", "Office #1 0 posts, 0 notices"], ["expect", "Created 3"],
            ],
            "fresh": [
                ["expect", "East #2 0 posts, 0 notices"], ["tap", "Post West"],
                ["expect", "West #3 1 posts, 1 notices"], ["expect", "Created 3"],
            ],
        })
        self.run_app(r"""
class Route: ObservableObject {
    @Published var destination = "Pier"
    func divert() { destination = "Station" }
}
struct Root {
    @StateObject var route = Route()
}
extension Root: View {
    var body: some View {
        Text(route.destination)
        Button("Divert", action: route.divert)
    }
}
""", {"extension": [["expect", "Pier"], ["tap", "Divert"], ["expect", "Station"]]})

    def test_removal_releases_action_captures_and_restarts_model(self):
        self.run_app(LEDGERS, {"lifetime": [
            ["tap", "Post East"], ["expect", "East #2 1 posts, 1 notices"], ["tap", "Remove"],
            ["absent", "Post East"], ["tap", "Check release"], ["expect", "Released"],
            ["tap", "Restore"], ["expect", "East #4 0 posts, 0 notices"], ["expect", "West #3 0 posts, 0 notices"],
        ]})

    def test_styled_label_activates_and_redraws(self):
        path = self.run_app(r"""
struct Root: View {
    @State private var posted = false
    var body: some View {
        VStack {
            Button { posted.toggle() } label: {
                Label(posted ? "Undo" : "Stamp", systemImage: posted ? "arrow.uturn.left" : "seal")
                    .padding(10)
                    .background(posted ? .purple : .mint, in: RoundedRectangle(cornerRadius: 9))
                    .foregroundStyle(.black)
            }
            Spacer()
        }
        .border(.blue, width: 2)
        .frame(maxWidth: .infinity, maxHeight: 96)
    }
}
""", {"style": [["tap", "Stamp"], ["expect", "Undo"], ["tap", "Undo"], ["expect", "Stamp"]]})
        frames = json.loads((path / "trace.json").read_text())["frames"]
        self.assertEqual([f["step"] for f in frames], [0, 1, 3])
        for frame in frames:
            title, symbol, fill = ("Undo", "arrow.uturn.left", "#773d93") if frame["step"] == 1 else (
                "Stamp", "seal", "#bcebcf"
            )
            panel, = frame["tree"]
            self.assertEqual((panel["maxWidth"], panel["maxHeight"]), ("infinity", 96))
            control = panel["children"][0]
            self.assertEqual((control["kind"], control["title"], control["value"]), ("button", title, symbol))
            svg = ET.parse(path / f'{frame["step"]:03d}.svg')
            self.assertEqual([t.text for t in svg.findall(".//{*}tspan")], [title, symbol])
            self.assertIsNotNone(svg.find(f'.//{{*}}rect[@fill="{fill}"][@rx="9"]'))
            self.assertIsNotNone(svg.find('.//{*}rect[@stroke="#075fc1"][@stroke-width="2"]'))
        render = runpy.run_path(str(ROOT / "swift-host/render.py"))["render"]
        phone = ET.fromstring(render(frames[0]["tree"], phone=True))
        border = phone.find('.//{*}rect[@stroke-width="2"]')
        self.assertEqual(float(border.get("height")) + 2, 96)
