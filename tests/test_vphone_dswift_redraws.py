"""Check that skipping unchanged views never leaves an old screen, and that it does skip them."""

import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tests"))

import random_views  # noqa: E402

BODIES = """import SwiftUI
import Observation

@MainActor var total = 0
@Observable final class Model { var a = 0; var b = 0 }
struct Tag: Equatable { var name: String }

struct Leaf: View {
    let name: String
    var body: some View { let _ = print("Leaf"); Text("\\(name) \\(total)") }
}
struct Tagged: View { let tag: Tag; var body: some View { let _ = print("Tagged"); Text(tag.name) } }
struct Reads: View { let model: Model; var body: some View { let _ = print("Reads"); Text("a \\(model.a)") } }
struct Edits: View {
    @Binding var on: Bool
    var body: some View { let _ = print("Edits"); Toggle("Switch", isOn: $on) }
}
struct Bodies: View {
    @State private var redraws = 0
    @State private var on = false
    @State private var model = Model()
    var body: some View {
        let _ = print("Bodies")
        Leaf(name: "a name that is longer than fifteen bytes \\(redraws / 10)")
        Tagged(tag: Tag(name: "another name that is longer than that \\(redraws / 2)"))
        Reads(model: model)
        Edits(on: $on)
        Button("Redraw") { redraws += 1; total += 1 }
        Button("Change a") { model.a += 1 }
        Button("Change b") { model.b += 1 }
        Button("Global only") { total += 1 }
        Text("Total \\(total), \\(redraws)")
    }
}
"""

# From StateReads in swiftui-reference.
OWNERS = """import SwiftUI

@MainActor var taps = 0
struct Named: Equatable {
    var id = 1
    var name = "first"
    static func == (a: Named, b: Named) -> Bool { a.id == b.id }
}
struct Custom: View {
    let value: Binding<Int>
    var body: some View { let _ = print("Custom"); Text("Custom \\(value.wrappedValue)") }
}
struct Once: View {
    @State private var reads = true
    @State private var value = 0
    @State private var named = Named()
    var body: some View {
        let _ = print("Once")
        Text(reads ? "Value \\(value)" : "None")
        Text(named.name)
        Button("Value") { value += 1 }
        Button("Stop") { reads = false }
        Button("Rename") { named.name = "second" }
    }
}
struct Owner: View {
    @State private var number = 0
    var body: some View {
        let _ = print("Owner")
        Custom(value: Binding(get: { number }, set: { number = $0 }))
        Once()
        Text("Taps \\(taps)")
        Button("Number") { taps += 1; number += 1 }
    }
}
"""

# Holds and NamePart come from ObservedSkips in swiftui-reference.
OBJECTS = """import SwiftUI

final class Store: ObservableObject {
    @Published var name = "start"
    @Published var unread = 0
    @Published var on = false
    @Published var given: Int
    @Published var maybe: String?
    init(given: Int) { self.given = given }
}
struct Holds: View {
    @StateObject private var store = Store(given: 1)
    var body: some View {
        let _ = print("Holds")
        NamePart(name: $store.name)
        Button("Unread") { store.unread += 1 }
    }
}
struct NamePart: View {
    @Binding var name: String
    var body: some View { let _ = print("NamePart"); TextField("Name", text: $name) }
}
struct Watches: View {
    @ObservedObject var store: Store
    var body: some View {
        let _ = print("Watches")
        Text("Given \\(store.given), \\(store.maybe ?? "none"), \\(store.on ? "on" : "off")")
        Toggle("Member", isOn: $store.on)
        Whole(name: "Observed", store: $store)
        Button("Give") { store.given += 1 }
        Button("Maybe") { store.maybe = "some" }
    }
}
struct Whole: View {
    let name: String
    let store: ObservedObject<Store>.Wrapper
    var body: some View { Toggle(name, isOn: store.on) }
}
struct Owns: View {
    @StateObject private var store = Store(given: 1)
    var body: some View { let _ = print("Owns"); Whole(name: "Owned", store: $store); Text(store.on ? "owned on" : "owned off") }
}
struct Objects: View {
    @State private var store = Store(given: 1)
    var body: some View { let _ = print("Objects"); Holds(); Watches(store: store); Owns() }
}
"""

# iOS and the host can miss a change that another thread makes while a body runs. See GAP. So the last change comes at
# a time when the main thread runs no body.
BETWEEN_BODIES = """
func betweenBodies(_ change: @escaping @Sendable () -> Void) {
    DispatchQueue.main.async {
        let done = DispatchSemaphore(value: 0)
        Thread.detachNewThread { change(); done.signal() }
        done.wait()
    }
}
"""

THREADS = """import Combine
import Foundation
import Observation
import SwiftUI

@Observable final class Model: @unchecked Sendable { var count = 0 }
final class Store: ObservableObject, @unchecked Sendable { @Published var count = 0 }

struct Threads: View {
    @State private var model = Model()
    @StateObject private var store = Store()
    var body: some View {
        Text("Model \\(model.count)")
        Text("Store \\(store.count)")
        Button("Start") {
            let (model, store) = (model, store)
            Thread.detachNewThread {
                for _ in 0..<2999 { model.count += 1; usleep(3) }
                betweenBodies { model.count += 1 }
            }
            Thread.detachNewThread { for _ in 0..<3000 { store.count += 1; usleep(3) } }
        }
    }
}
""" + BETWEEN_BODIES

BUSY = """import Foundation
import Observation
import SwiftUI

@Observable final class Model: @unchecked Sendable { var count = 0; var isOver = false }

struct Busy: View {
    @State private var model = Model()
    var body: some View {
        Text("Count \\(model.count)")
        Text(model.isOver ? "Over" : "Running")
        Button("Start") {
            let model = model
            Thread.detachNewThread {
                let end = Date().addingTimeInterval(0.5)
                while Date() < end { model.count += 1 }
                betweenBodies { model.isOver = true }
            }
        }
        Button("Other") {}
    }
}
""" + BETWEEN_BODIES

GAP = """import Foundation
import Observation
import SwiftUI

@Observable final class Model: @unchecked Sendable { var count = 0; var isOver = false }
@MainActor enum Gate { static var isArmed = false }

struct Gap: View {
    @State private var model = Model()
    var body: some View {
        let count = model.count, isOver = model.isOver
        let _ = change()
        Text("Count \\(count)")
        Text(isOver ? "Over" : "Running")
        Button("Start") { Gate.isArmed = true; model.count += 1 }
    }
    /// Another thread sets isOver after this body has read it and before the body returns.
    func change() {
        guard Gate.isArmed else { return }
        Gate.isArmed = false
        let model = model, done = DispatchSemaphore(value: 0)
        Thread.detachNewThread { model.isOver = true; done.signal() }
        done.wait()
    }
}
"""

# From PlainFields in swiftui-reference.
PLAIN = """import SwiftUI

final class Plain: ObservableObject {
    var name = "one"
    var note = ""
    var secret = ""
    var on = true
    var price = 1.0
    @Published var turns = 0
}
struct Fields: View {
    @StateObject private var model = Plain()
    var body: some View {
        let _ = print("Fields")
        TextField("Name", text: $model.name)
        TextField("Tall", text: $model.note, axis: .vertical)
        SecureField("Secret", text: $model.secret)
        TextField("Price", value: $model.price, format: .currency(code: "USD"))
        Toggle("Switch", isOn: $model.on)
        Text("Reads \\(model.name) \\(model.on ? "on" : "off")")
        Button("Turn") { model.turns += 1 }
    }
}
"""


@unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
class Redraws(unittest.TestCase):
    def run_app(self, source, view, suite):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        work = Path(temp.name)
        (work / f"{view}.swift").write_text(source)
        (work / "checks.json").write_text(json.dumps(suite))
        run = subprocess.run(
            [ROOT / "vphone", "swift", f"{view}.swift", "--view", view, "--checks", "checks.json", "--jobs", "1",
             "--output", "out"], cwd=work, capture_output=True, text=True, check=False)
        self.assertEqual(run.returncode, 0, run.stdout + run.stderr)
        report = json.loads((work / "out/swift-host/report.json").read_text())
        return [(work / "out/swift-host" / result["directory"] / "app.log").read_text().split() for result in report["results"]]

    def test_random_apps_match_a_full_rebuild(self):
        for seed in range(int(os.environ.get("VPHONE_RANDOM_APPS", "4"))):
            with self.subTest(seed=seed):
                screens, _ = random_views.check(seed)
                self.assertGreater(screens, 20)

    def test_apps_link_only_the_state_files_they_use(self):
        """A type that shared host code names belongs in Shared.swift. Otherwise every app links all of the file it is in."""
        names = {b"OpenURLAction": "Environment", b"ViewTask": "Changes", b"PreferenceReader": "Preferences", b"6StoredC": "Stored",
                 b"Adjuster": "Adjust", b"PageTabViewStyle": "Pages", b"WheelPickerStyle": "Pickers", b"RedactionReasons": "Redaction", b"DismissSearchAction": "Search",
                 b"PrimitiveStyled": "CustomButtonStyles", b"label can't hold another control": "RichLabels"}
        with tempfile.TemporaryDirectory() as temp:
            uses = Path(temp) / "Uses.swift"
            uses.write_text("""import SwiftUI
                struct Sum: PreferenceKey { static let defaultValue = 0; static func reduce(value: inout Int, nextValue: () -> Int) {} }
                struct Wide: ButtonStyle { func makeBody(configuration: Configuration) -> some View { configuration.label.padding(8) } }
                struct Root: View {
                    @Environment(\\.openURL) private var open
                    @AppStorage("n") private var n = 0
                    var body: some View {
                        Slider(value: .constant(0.5))
                        TabView {
                            Picker("p", selection: $n) { Text("b").tag(0) }.pickerStyle(.wheel)
                            Button { n += 1 } label: { VStack { Text("a") } }.buttonStyle(Wide())
                        }.tabViewStyle(.page).searchable(text: .constant("")).redacted(reason: .placeholder).task {}.onPreferenceChange(Sum.self) { _ in }
                    }
                }
                @main struct Uses: App { var body: some Scene { WindowGroup { Root() } } }
            """)
            for source, used in (ROOT / "swift-host/examples/Market.swift", False), (uses, True):
                app = random_views.build(source, view=None).read_bytes()
                self.assertEqual({file: name in app for name, file in names.items()}, dict.fromkeys(names.values(), used))

    def test_only_bodies_with_changed_inputs_run(self):
        first = ["Bodies", "Leaf", "Tagged", "Reads", "Edits"]
        steps = {
            "global": ([["tap", "Global only"], ["expect", "Total 0, 0"]], []),
            "unread": ([["tap", "Change b"], ["expect", "a 0"]], []),
            "read": ([["tap", "Change a"], ["expect", "a 1"]], ["Reads"]),
            "binding": ([["tap", "Switch"], ["value", "Switch", "on"]], []),
            # Apple compares the first pair of values of each type by their bytes only, so both run once more.
            "parent": ([["tap", "Redraw"], ["expect", "Total 1, 1"]], ["Bodies", "Leaf", "Tagged"]),
            # From then on the leaf gets equal text, so it keeps showing the old total.
            "input": ([["tap", "Redraw"], ["tap", "Redraw"], ["expect", "Total 2, 2"],
                       ["expect", "a name that is longer than fifteen bytes 0 1"]],
                      ["Bodies", "Leaf", "Tagged", "Bodies", "Tagged"]),
        }
        logs = self.run_app(BODIES, "Bodies", {name: check for name, (check, _) in steps.items()})
        for (name, (_, bodies)), log in zip(steps.items(), logs, strict=True):
            self.assertEqual(log, first + bodies, name)

    def test_views_that_store_protocol_values_draw_and_update(self):
        source = """import SwiftUI
            protocol Service { var name: String { get } }
            protocol Store: AnyObject { var name: String { get } }
            protocol Source<Item> { associatedtype Item; var name: String { get } }
            struct Real: Service, Source { typealias Item = Int; let name: String; var padding = (0, 0, 0, 0) }
            final class Kept: Store { let name = "kept" }
            struct Holder { let service: any Service }
            struct Leaf: View {
                let service: any Service
                let held: Holder
                let store: any Store
                let source: any Source<Int>
                let value: Any
                let places = (Locale(identifier: "en_US"), Calendar(identifier: .gregorian), TimeZone(identifier: "UTC"))
                @State private var taps = 0
                var body: some View {
                    Text("\\(service.name) \\(held.service.name) \\(store.name) \\(source.name) \\(value) \\(places.0.identifier)")
                    Button("Tap \\(taps)") { taps += 1 }
                }
            }
            struct Root: View {
                @State private var turn = 1
                private let store = Kept()
                var body: some View {
                    VStack {
                        Leaf(service: Real(name: "a\\(turn)"), held: Holder(service: Real(name: "b\\(turn)")), store: store,
                             source: Real(name: "c\\(turn)"), value: turn)
                        Button("Next") { turn += 1 }
                    }
                }
            }
        """
        self.run_app(source, "Root", {"check": [
            ["expect", "a1 b1 kept c1 1 en_US"], ["tap", "Tap 0"], ["expect", "Tap 1"],
            ["tap", "Next"], ["expect", "a2 b2 kept c2 2 en_US"], ["tap", "Next"], ["expect", "a3 b3 kept c3 3 en_US"], ["expect", "Tap 1"]]})

    def test_state_runs_the_view_that_declares_it_as_apple_recorded(self):
        first = ["Owner", "Custom", "Once"]
        steps = {
            "read through a closure": ([["tap", "Number"], ["expect", "Custom 1"], ["expect", "Taps 1"]],
                                       ["Owner", "Custom", "Once"]),
            "no longer read": ([["tap", "Stop"], ["tap", "Value"], ["tap", "Value"], ["expect", "None"]], ["Once"] * 3),
            "first equal value": ([["tap", "Rename"], ["expect", "second"]], ["Once"]),
        }
        logs = self.run_app(OWNERS, "Owner", {name: check for name, (check, _) in steps.items()})
        for (name, (_, bodies)), log in zip(steps.items(), logs, strict=True):
            self.assertEqual(log, first + bodies, name)

    def test_objects_run_only_the_views_that_observe_them(self):
        first = ["Objects", "Holds", "NamePart", "Watches", "Owns"]
        steps = {
            # In ObservedSkips Apple ran NamePart once more at the end, with the same text.
            "$StateObject.member": ([["enter", "Name", "new"], ["value", "Name", "new"]], ["Holds", "NamePart", "Holds"]),
            # Apple ran Holds every time and NamePart in some runs.
            "@StateObject": ([["tap", "Unread"], ["value", "Name", "start"]], ["Holds", "NamePart"]),
            "@Published without a value": ([["tap", "Give"], ["expect", "Given 2, none, off"]], ["Watches"]),
            "@Published optional": ([["tap", "Maybe"], ["expect", "Given 1, some, off"]], ["Watches"]),
            "$ObservedObject.member": ([["tap", "Member"], ["expect", "Given 1, none, on"]], ["Watches"]),
            "$ObservedObject": ([["tap", "Observed"], ["expect", "Given 1, none, on"]], ["Watches"]),
            "$StateObject": ([["tap", "Owned"], ["expect", "owned on"]], ["Owns"]),
        }
        logs = self.run_app(OBJECTS, "Objects", {name: check for name, (check, _) in steps.items()})
        for (name, (_, bodies)), log in zip(steps.items(), logs, strict=True):
            with self.subTest(name):
                self.assertEqual(log, first + bodies)

    def test_a_control_shows_a_property_that_tells_nobody_and_the_rest_waits(self):
        logs = self.run_app(PLAIN, "Fields", {"main": [
            ["enter", "Name", "two"], ["value", "Name", "two"], ["expect", "Reads one on"], ["enter", "Tall", "a\nb"], ["value", "Tall", "a\nb"],
            ["enter", "Secret", "hush"], ["value", "Secret", "hush"], ["enter", "Price", "2.5"], ["value", "Price", "$2.50"], ["tap", "Switch"], ["value", "Switch", "off"], ["expect", "Reads one on"],
            ["tap", "Turn"], ["expect", "Reads two off"], ["value", "Name", "two"], ["value", "Switch", "off"],
        ]})
        self.assertEqual(logs, [["Fields", "Fields"]])

    def test_changes_on_other_threads_reach_the_screen(self):
        check = [["tap", "Start"], ["eventually", "Model 3,000", "20000"], ["eventually", "Store 3,000", "20000"]]
        self.run_app(THREADS, "Threads", {str(i): check for i in range(10)})

    def test_another_thread_that_never_pauses_is_no_endless_loop(self):
        check = [["tap", "Start"], ["tap", "Other"], ["expect", "Running"], ["eventually", "Over", "20000"]]
        self.run_app(BUSY, "Busy", {str(i): check for i in range(5)})

    def test_a_body_misses_a_change_made_while_it_runs(self):
        # iOS 27.2 did the same in all 10 recorded runs of ObservedGap.
        self.run_app(GAP, "Gap", {"main": [
            ["tap", "Start"], ["expect", "Count 1"], ["expect", "Running"], ["tap", "Start"], ["expect", "Count 2"], ["expect", "Over"],
        ]})


if __name__ == "__main__":
    unittest.main()
