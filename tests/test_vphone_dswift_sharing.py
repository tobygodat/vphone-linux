"""Drive share buttons, review requests, empty states and scene modifiers, and check what they show and record."""

import json
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "swift-host"))

import layout


@unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
class Sharing(unittest.TestCase):
    def run_app(self, source, steps, *options):
        with tempfile.TemporaryDirectory() as directory:
            work = Path(directory)
            (work / "Root.swift").write_text("import SwiftUI\n" + source)
            (work / "checks.json").write_text(json.dumps({"steps": steps}))
            proc = subprocess.run([ROOT / "vphone", "swift", "Root.swift", *options, "--checks", "checks.json", "--output", "out"],
                                  cwd=work, capture_output=True, text=True, timeout=120)
            self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
            return json.loads((work / "out/swift-host/0001/trace.json").read_text())

    def test_share_links_reviews_and_empty_states(self):
        self.run_app(r"""
struct Root: View {
    @State private var page = 0
    @Environment(\.requestReview) private var requestReview
    var body: some View {
        VStack(spacing: 20) {
            Button("Next") { page += 1 }
            switch page {
            case 0: ContentUnavailableView("No Mail", systemImage: "tray", description: Text("New mail will show here."))
            case 1:
                ContentUnavailableView { Label("Offline", systemImage: "wifi.slash") } description: {
                    Text("Check the connection and try again, or read what is saved on this phone.")
                } actions: { Button("Retry") {}; Button("Saved") {} }
            case 2: ContentUnavailableView.search
            case 3: ContentUnavailableView.search(text: "Pears")
            default:
                ShareLink(item: "Hello")
                ShareLink("Send", item: URL(string: "https://example.com/a")!, preview: SharePreview("Hello", image: Image(systemName: "star")))
                ShareLink(items: ["One", "Two"]) { Text("Both") }
                ShareLink(item: "Hi", preview: SharePreview("Hello")) { Label("Mine", systemImage: "star") }
                Button("Rate") { requestReview() }
                ScrollView { Text("Rows") }.scrollIndicators(.hidden).scrollEdgeEffectStyle(.soft, for: .top).scrollClipDisabled().scrollBounceBehavior(.basedOnSize).scrollDisabled(true).onHover { _ in }
            }
        }
    }
}
""", [
            ["expect", "No Mail"], ["expect", "New mail will show here."], ["tap", "Next"], ["expect", "Offline"], ["tap", "Retry"],
            ["tap", "Next"], ["expect", "No Results"], ["tap", "Next"], ["expect", "No Results for “Pears”"], ["tap", "Next"],
            ["tap", "Share…"], ["did", "share", "Hello"], ["tap", "Send"], ["did", "share", "https://example.com/a"],
            ["tap", "Both"], ["did", "share", "One, Two"], ["tap", "Mine"], ["did", "share", "Hi"],
            ["tap", "Rate"], ["did", "review", "request"],
        ], "--view", "Root")

    def test_empty_states_have_the_places_apple_recorded(self):
        """Within a point of the EmptyStates recording. The width of long texts differs less than that."""
        trace = self.run_app(r"""
struct Root: View {
    @State private var page = 0
    var body: some View {
        VStack(spacing: 20) {
            Button("Next") { page += 1 }
            switch page {
            case 0:
                ContentUnavailableView {
                    Label("Offline", systemImage: "wifi.slash")
                } description: {
                    Text("Check the connection and try again, or read what is saved on this phone.")
                } actions: {
                    Button("Retry") {}
                    Button("Saved") {}
                }
            default: ContentUnavailableView.search
            }
        }
    }
}
""", [["expect", "Offline"], ["tap", "Next"], ["expect", "No Results"]], "--view", "Root")
        # Apple's title and picture are one element, so only its bottom edge is compared.
        for frame, title, places in (
            (0, ("Offline", 450.67), {"Check the connection and try again, or read what is saved on this phone.": (32, 453.67, 338, 49),
                                      "Retry": (182.67, 532.67, 36.67, 18), "Saved": (180, 565.67, 42, 18)}),
            (-1, ("No Results", 487.33), {"Check the spelling or try a new search.": (32, 490.33, 338, 24)}),
        ):
            ours = {item["title"]: item["rect"] for item in layout.positions(trace["frames"][frame]["tree"])}
            _, y, _, height = ours[title[0]]
            self.assertAlmostEqual(y + height, title[1], delta=1)
            for name, place in places.items():
                for found, apple in zip(ours[name], place):
                    self.assertAlmostEqual(found, apple, delta=1.01, msg=name)

    def test_modifiers_on_a_scene(self):
        self.run_app(r"""
@Observable final class Store { var count = 1; var seen = 0 }
@main struct Counter: App {
    @State private var store = Store()
    @Environment(\.scenePhase) private var phase
    var body: some Scene {
        WindowGroup { Screen() }
            .onChange(of: store.count) { old, new in store.seen += new * 10 + old }
            .onChange(of: store.count, initial: true) { store.seen += 1000 }
            .onChange(of: phase) { _, new in store.seen += new == .active ? 10000 : 50000 }
            .environment(store)
            .environment(\.lineLimit, 7)
    }
}
struct Screen: View {
    @Environment(Store.self) private var store
    @Environment(\.lineLimit) private var limit
    private let name = "Send"
    var body: some View {
        Button("Add") { store.count += 1 }
        Text("Seen \(store.seen), limit \(limit ?? 0)")
        ShareLink("\(name) \(store.count)", item: "x", preview: SharePreview("Count \(store.count)"))
        ContentUnavailableView("Nothing for \(name)", systemImage: "tray")
    }
}
""", [["expect", "Seen 61,000, limit 7"], ["tap", "Add"], ["expect", "Seen 62,021, limit 7"], ["tap", "Send 2"], ["did", "share", "x"],
              ["expect", "Nothing for Send"]])

    def test_the_app_becomes_active_after_its_first_screen(self):
        """The log is the one in the LaunchPhase recording."""
        self.run_app(r"""
struct Root: View {
    @Environment(\.scenePhase) private var phase
    @State private var log: [String] = []
    @State private var late = false
    var body: some View {
        Text("Log " + log.joined(separator: " "))
        Text("Now \(name(phase))")
        Button("Next") { log.append("tap"); late = true }
        if late { Inside() }
        Text("Watch")
            .onAppear { log.append("appear-" + name(phase)) }
            .onChange(of: phase, initial: true) { old, new in log.append(name(old) + ">" + name(new)) }
    }
}
struct Inside: View {
    @Environment(\.scenePhase) private var phase
    var body: some View { Text("Inside \(name(phase))") }
}
func name(_ phase: ScenePhase) -> String { phase == .active ? "active" : phase == .inactive ? "inactive" : "background" }
""", [["expect", "Log appear-inactive inactive>inactive inactive>active"], ["expect", "Now active"], ["tap", "Next"],
              ["expect", "Log appear-inactive inactive>inactive inactive>active tap"], ["expect", "Inside active"]], "--view", "Root")

    def test_an_app_hears_of_its_scene_before_the_views_do(self):
        """The lines are those of the PhaseStart recording."""
        self.run_app(r"""
@MainActor @Observable final class Log { static let shared = Log(); var lines: [String] = [] }
@MainActor func note(_ line: String) { Log.shared.lines.append(line) }
@main struct PhaseStart: App {
    @Environment(\.scenePhase) private var phase
    var body: some Scene {
        WindowGroup {
            Root().onChange(of: phase) { old, new in note("app, on the view: \(name(old)) to \(name(new))") }
        }
        .onChange(of: phase) { old, new in note("app, on the scene: \(name(old)) to \(name(new))") }
    }
}
struct Root: View {
    @Environment(\.scenePhase) private var phase
    @State private var sheet = false
    @State private var late = false
    @State private var shown: [String] = []
    var body: some View {
        VStack {
            Button("Show") { shown = Log.shared.lines; Log.shared.lines = [] }
            Button("Late") { late = true }
            Button("Sheet") { sheet = true }
            Text(shown.joined(separator: "\n"))
            if late { Inside(place: "late") }
        }
        .onAppear { note("view appears \(name(phase))") }
        .task { note("view task \(name(phase))") }
        .onChange(of: phase) { old, new in note("view: \(name(old)) to \(name(new))") }
        .sheet(isPresented: $sheet) { Inside(place: "sheet") }
    }
}
struct Inside: View {
    let place: String
    @Environment(\.scenePhase) private var phase
    var body: some View {
        Text("\(place) \(name(phase))")
            .onAppear { note("\(place) appears \(name(phase))") }
            .onChange(of: phase, initial: true) { old, new in note("\(place): \(name(old)) to \(name(new))") }
    }
}
func name(_ phase: ScenePhase) -> String { phase == .active ? "active" : phase == .inactive ? "inactive" : "background" }
""", [["tap", "Show"], ["expect", "\n".join((
                "app, on the scene: background to inactive", "view appears inactive", "view task inactive",
                "app, on the scene: inactive to active", "view: inactive to active", "app, on the view: inactive to active"))],
              ["tap", "Late"], ["tap", "Show"], ["expect", "late appears active\nlate: active to active"],
              ["tap", "Sheet"], ["expect", "sheet active"]])

    def test_values_that_apple_converts(self):
        """Swift alone doesn't choose between UIColor and CGColor, and doesn't convert an optional or an array of CGFloat."""
        trace = self.run_app(r"""
import UIKit
struct Root: View {
    let side: CGFloat? = 80
    let gaps: [CGFloat] = [4, 2]
    var body: some View {
        VStack {
            Text("Shade").foregroundColor(Color(.white)).background(Color(.black))
            Text("Wide").frame(maxWidth: side, maxHeight: side).background(Color(.clear))
            Rectangle().stroke(style: StrokeStyle(lineWidth: 2, dash: gaps)).frame(width: side, height: side)
            Text("Held").contextMenu { Button("Copy") {} } preview: { Text("Peek") }.formStyle(.grouped).accessibilityAdjustableAction { _ in }
        }
    }
}
""", [["expect", "Shade"], ["expect", "Wide"], ["expect", "Held"], ["absent", "Peek"], ["absent", "Copy"]], "--view", "Root")
        tree = json.dumps(trace["frames"][0]["tree"])
        for drawn in '["limits", null, null, 80.0, null, null, 80.0', '"stroke": ["butt", "miter", 10.0, [4.0, 2.0]', '["fill", "#000000"', '"foreground": "#ffffff"':
            self.assertIn(drawn, tree)
