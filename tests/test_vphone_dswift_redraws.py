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
            Thread.detachNewThread { for _ in 0..<3000 { model.count += 1; usleep(3) } }
            Thread.detachNewThread { for _ in 0..<3000 { store.count += 1; usleep(3) } }
        }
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

    def test_only_bodies_with_changed_inputs_run(self):
        first = ["Bodies", "Leaf", "Tagged", "Reads", "Edits"]
        steps = {
            "global": ([["tap", "Global only"], ["expect", "Total 0, 0"]], []),
            "unread": ([["tap", "Change b"], ["expect", "a 0"]], []),
            "read": ([["tap", "Change a"], ["expect", "a 1"]], ["Reads"]),
            "binding": ([["tap", "Switch"], ["value", "Switch", "on"]], []),
            # The leaf got equal text, so it keeps showing the old total.
            "parent": ([["tap", "Redraw"], ["expect", "Total 1, 1"],
                        ["expect", "a name that is longer than fifteen bytes 0 0"]], ["Bodies"]),
            "input": ([["tap", "Redraw"], ["tap", "Redraw"], ["expect", "Total 2, 2"]], ["Bodies", "Bodies", "Tagged"]),
        }
        logs = self.run_app(BODIES, "Bodies", {name: check for name, (check, _) in steps.items()})
        for (name, (_, bodies)), log in zip(steps.items(), logs, strict=True):
            self.assertEqual(log, first + bodies, name)

    def test_changes_on_other_threads_reach_the_screen(self):
        check = [["tap", "Start"], ["eventually", "Model 3000", "20000"], ["eventually", "Store 3000", "20000"]]
        self.run_app(THREADS, "Threads", {str(i): check for i in range(10)})


if __name__ == "__main__":
    unittest.main()
