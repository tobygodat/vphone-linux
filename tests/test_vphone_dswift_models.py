"""Exercise stored reference models and labeled controls in real Swift programs."""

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
PARCELS = r"""
@MainActor final class Parcel: ObservableObject {
    static var made = 0
    let ticket: Int
    @Published var address: String
    @Published private(set) var visits = [Int]()

    init(_ label: String) {
        Self.made += 1
        ticket = Self.made
        address = label
    }

    func scan() { visits.append(ticket) }
}

struct Desk: View {
    @StateObject private var parcel: Parcel
    @StateObject private var receipt = Parcel("receipt")
    var opened: Bool
    init(_ label: String, opened: Bool) {
        _parcel = StateObject(wrappedValue: Parcel(label))
        self.opened = opened
    }

    var body: some View {
        if opened {
            Text("\(parcel.ticket): \(parcel.address), \(parcel.visits.count) stops")
            Button("Scan", action: parcel.scan)
            Button("Mail") { receipt.scan() }
            Button("Rename") { parcel.address = "Dock" }
        }
        Text("Made \(Parcel.made)")
    }
}

struct Route: View {
    @State private var street = "Lake"
    @State private var opened = false
    @State private var replacement = false

    var body: some View {
        TextField("Street", text: $street)
        Button("Open") { opened.toggle() }
        Button("Swap") { replacement.toggle() }
        if replacement {
            Desk(street, opened: opened)
        } else {
            Desk(street, opened: opened)
        }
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

    def run_app(self, source, cases, *, view="Root", failed_step=None):
        work = Path(tempfile.mkdtemp(dir=self.base))
        (work / "Root.swift").write_text("import SwiftUI\n" + source)
        (work / "cases.json").write_text(json.dumps(cases))
        proc = subprocess.run(
            [ROOT / "vphone", "swift", "Root.swift", "--view", view, "--checks", "cases.json",
             "--jobs", "1", "--output", "out"],
            cwd=work, env=dict(os.environ, XDG_CACHE_HOME=str(self.base / "cache")),
            capture_output=True, text=True, timeout=60,
        )
        self.assertEqual(proc.returncode, int(failed_step is not None), proc.stdout + proc.stderr)
        host = work / "out/swift-host"
        rows = json.loads((host / "report.json").read_text())["results"]
        if failed_step is not None:
            self.assertEqual([r["failed_step"] for r in rows], [failed_step] * len(cases), rows)
            return host / rows[0]["directory"]
        self.assertEqual([(r["name"], r["completed"]) for r in rows], [(k, len(v)) for k, v in cases.items()])
        return host / rows[0]["directory"]

    def test_models_follow_keys_and_restart_per_scenario(self):
        self.run_app(LEDGERS, {
            "desks": [
                ["expect", "Office #1 0 posts, 0 notices"], ["expect", "East #3 0 posts, 0 notices"],
                ["tap", "Post East"], ["tap", "Open East"], ["tap", "Reverse"], ["tap", "Post East"],
                ["expect", "East #3 2 posts, 0 notices"], ["value", "Open East", "on"],
                ["expect", "West #4 0 posts, 0 notices"], ["value", "Open West", "off"],
                ["expect", "Office #1 0 posts, 0 notices"], ["expect", "Created 4"],
            ],
            "fresh": [
                ["expect", "Created 2"], ["expect", "East #3 0 posts, 0 notices"], ["tap", "Post West"],
                ["expect", "West #4 1 posts, 0 notices"],
            ],
        })
        self.run_app(LEDGERS, {
            "lazy": [["expect", "Created 1"]],
            "second model skipped": [["expect", "East #2 0 posts, 0 notices"]],
        }, failed_step=1)
        self.run_app(LEDGERS, {"notice": [["tap", "Post East"], ["expect", "East #3 1 posts, 1 notices"]]}, failed_step=2)

    def test_removal_releases_action_captures_and_restarts_model(self):
        self.run_app(LEDGERS, {"lifetime": [
            ["tap", "Post East"], ["expect", "East #3 1 posts, 0 notices"], ["tap", "Remove"],
            ["absent", "Post East"], ["tap", "Check release"], ["expect", "Released"],
            ["tap", "Restore"], ["expect", "East #5 0 posts, 0 notices"], ["expect", "West #4 0 posts, 0 notices"],
        ]})

    def test_unused_models_match_apple_recording(self):
        steps = [
            ["expect", "Made 2"], ["enter", "Street", "Avenue"], ["expect", "Made 2"], ["tap", "Open"],
            ["expect", "1: Lake, 0 stops"], ["expect", "Made 2"], ["tap", "Scan"], ["tap", "Mail"],
            ["expect", "Made 2"], ["tap", "Mail"], ["expect", "Made 2"], ["tap", "Rename"],
            ["expect", "1: Dock, 1 stops"], ["tap", "Open"], ["tap", "Open"], ["expect", "1: Dock, 1 stops"],
            ["tap", "Swap"], ["expect", "3: Avenue, 0 stops"], ["tap", "Swap"], ["expect", "5: Avenue, 0 stops"],
        ]
        self.run_app(PARCELS, {
            "deferred": steps, "relaunch": [["expect", "Made 2"], *steps[3:6]],
        }, view="Route")
        self.run_app(PARCELS, {"lazy": [["expect", "Made 0"]]}, view="Route", failed_step=1)
        self.run_app(PARCELS, {"reused": [*steps[:-1], ["expect", "4: Avenue, 0 stops"]]}, view="Route", failed_step=20)

    def test_only_observable_models_notify_observation(self):
        self.run_app(r"""
import Observation

@Observable final class Tracked { var value = 0 }
final class Stored: ObservableObject { @Published var value = 0 }
@MainActor final class Count { var value = 0 }

struct Root: View {
    @StateObject private var stored = Stored()
    @State private var tracked = Tracked()
    @State private var result = "Idle"
    var body: some View {
        Text(result)
        Button("Write") {
            let observable = Count(), published = Count()
            withObservationTracking { _ = tracked.value } onChange: { MainActor.assumeIsolated { observable.value += 1 } }
            withObservationTracking { _ = stored.value } onChange: { MainActor.assumeIsolated { published.value += 1 } }
            tracked.value += 1
            stored.value += 1
            result = "\(tracked.value) \(stored.value), \(observable.value) \(published.value)"
        }
    }
}
""", {"control": [["tap", "Write"], ["expect", "1 1, 1 0"]]})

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
            self.assertEqual(panel["steps"], [["border", "blue", 2], ["limits", None, None, "infinity", None, None, 96, ["center", "center"]]])
            control = panel["children"][0]
            self.assertEqual((control["kind"], control["title"], control["value"]), ("button", title, symbol))
            svg = ET.parse(path / f'{frame["step"]:03d}.svg')
            self.assertEqual([t.text for t in svg.findall(".//{*}tspan")], [title])
            self.assertEqual([t.text for t in svg.findall('.//{*}text[@fill="none"]')], [symbol])
            self.assertIsNotNone(svg.find(".//{*}g[@stroke-linecap]//{*}path"))
            self.assertIsNotNone(svg.find(f'.//{{*}}rect[@fill="{fill}"][@rx="9"]'))
            self.assertIsNotNone(svg.find('.//{*}rect[@stroke="#075fc1"][@stroke-width="2"]'))
        with patch.object(sys, "path", [str(ROOT / "swift-host"), *sys.path]):
            render = runpy.run_path(str(ROOT / "swift-host/render.py"))["render"]
            phone = ET.fromstring(render(frames[0]["tree"], phone=True))
        border = phone.find('.//{*}rect[@stroke-width="2"]')
        self.assertEqual(float(border.get("height")) + 2, 96)
