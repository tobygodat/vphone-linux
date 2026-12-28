"""Run with Linux Swift 6 on PATH."""

import json
import os
import runpy
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

RUN = Path(__file__).resolve().parents[1] / "swift-host/run"
SOURCE = r"""
import SwiftUI
import Combine

@MainActor final class Watch: ObservableObject {
    @Published var events = "start"
    let sent = PassthroughSubject<String, Never>()
    var subscription: AnyCancellable?
    var task: Task<Void, Never>?

    func begin() {
        let date = Date()
        let now = ContinuousClock.now
        subscription = sent.debounce(for: .seconds(15), scheduler: DispatchQueue.main).sink { [weak self] in
            self?.events += $0
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) {
            self.events += Date().timeIntervalSince(date) == 20 && now.duration(to: .now) == .seconds(20) ? "D" : "wrong"
        }
        sent.send("not this one")
        sent.send("C")
        _ = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { timer in
            timer.invalidate()
            MainActor.assumeIsolated { self.events += "B" }
        }
        task = Task {
            do {
                try await Task.sleep(for: .seconds(5))
                events += "A"
                try await Task.sleep(nanoseconds: 12_000_000_000)
                events += "N"
            } catch is CancellationError {
                events += "X"
            } catch {
                events += "wrong"
            }
        }
    }

    func repeatTimer() {
        let timer = Timer(fire: Date(timeIntervalSinceNow: 40), interval: 4, repeats: true) { timer in
            MainActor.assumeIsolated { self.events += "T" }
        }
        RunLoop.main.add(timer, forMode: .common)
        timer.fireDate = .now.addingTimeInterval(4)
        DispatchQueue.main.asyncAfter(wallDeadline: .now() + 10) {
            self.events += "W"
        }
    }

    func tiedTimers() {
        for name in ["1", "2"] {
            let timer = Timer(timeInterval: 5, repeats: true) { _ in
                MainActor.assumeIsolated { self.events += name }
            }
            RunLoop.main.add(timer, forMode: .default)
        }
    }
}

struct Screen: View {
    @StateObject private var watch = Watch()
    var body: some View {
        Text(watch.events)
        Button("Begin") { watch.begin() }
        Button("Cancel") { watch.task?.cancel() }
        Button("Repeat") { watch.repeatTimer() }
        Button("Timers") { watch.tiedTimers() }
        Button("Tie") {
            DispatchQueue.main.asyncAfter(wallDeadline: .distantFuture) { watch.events += "wrong" }
            let deadline = DispatchTime.now() + 5
            DispatchQueue.main.asyncAfter(deadline: deadline) { watch.events += "1" }
            let item = DispatchWorkItem { watch.events += "wrong" }
            DispatchQueue.main.asyncAfter(deadline: deadline, execute: item)
            item.cancel()
            DispatchQueue.main.asyncAfter(deadline: deadline) { watch.events += "2" }
        }
    }
}
"""

TASK = r"""
import SwiftUI

struct Screen: View {
    @State private var title = "start"
    var body: some View {
        Text(title).task {
            try? await Task.sleep(until: .now + .seconds(6))
            title = "first"
            try? await Task.sleep(for: .seconds(12), clock: .suspending)
            title = "second"
        }
    }
}
"""

MIXED = r"""
import SwiftUI
import Dispatch

nonisolated func work() { %s }

struct Screen: View {
    @State private var line = "start"
    var body: some View {
        Text(line)
        Button("Begin") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { line += " timer" }
            DispatchQueue.global().async { work(); DispatchQueue.main.async { line += " worker" } }
        }
    }
}
"""


@unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
class CheckClockTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(cls.temp.cleanup)
        cls.folder = Path(cls.temp.name)

    def check(self, source, steps, *options, repeat=1, status=0):
        with tempfile.TemporaryDirectory(dir=self.folder) as temp:
            path = Path(temp)
            (path / "App.swift").write_text(source)
            (path / "checks.json").write_text(json.dumps({"check": steps}))
            result = subprocess.run(
                [RUN, "App.swift", "--view", "Screen", "--checks", "checks.json", "--timeout", "2",
                 "--repeat", str(repeat), "--jobs", "2", "--output", "out", *options],
                env=dict(os.environ, XDG_CACHE_HOME=str(self.folder / "cache")), cwd=path,
                capture_output=True, text=True, timeout=180,
            )
            self.assertEqual(result.returncode, status, result.stderr + result.stdout)
            traces = [file.read_bytes() for file in (path / "out").glob("*/trace.json")]
            self.assertEqual(len(traces), repeat)
            self.assertEqual(len(set(traces)), 1)
            trace = json.loads(traces[0])
            self.assertEqual("failure" in trace, bool(status))
            return [frame["waited_ms"] for frame in trace["frames"] if "waited_ms" in frame]

    def test_due_order_and_replay(self):
        steps = [["tap", "Begin"], ["expect", "start"], ["eventually", "startABCND", "20000"]]
        self.assertEqual(self.check(SOURCE, steps, repeat=20), [20000])

    def test_deadline_and_cancellation(self):
        steps = [["tap", "Begin"], ["eventually", "startA", "5000"], ["tap", "Cancel"],
                 ["eventually", "startAX", "1"], ["eventually", "startAXBC", "10000"],
                 ["eventually", "startAXBCD", "5000"]]
        self.assertEqual(self.check(SOURCE, steps), [5000, 0, 10000, 5000])
        early = [["tap", "Begin"], ["eventually", "startA", "4999"]]
        self.assertEqual(self.check(SOURCE, early, status=1), [4999])

    def test_timer_reschedule_and_dispatch_wall_time(self):
        steps = [["tap", "Repeat"], ["eventually", "startTTW", "10000"]]
        self.assertEqual(self.check(SOURCE, steps), [10000])

    def test_same_deadline_keeps_queue_order(self):
        steps = [["tap", "Tie"], ["eventually", "start12", "5000"]]
        self.assertEqual(self.check(SOURCE, steps, repeat=10), [5000])

    def test_repeating_timers_keep_registration_order(self):
        steps = [["tap", "Timers"], ["eventually", "start12", "1"], ["eventually", "start121212", "10000"]]
        self.assertEqual(self.check(SOURCE, steps, repeat=20), [0, 10000])

    def test_view_task_without_combine(self):
        steps = [["expect", "start"], ["eventually", "first", "6000"], ["eventually", "second", "12000"]]
        self.assertEqual(self.check(TASK, steps, "--default-isolation", "MainActor"), [6000, 12000])

    def test_waits_the_host_cannot_move_keep_real_time(self):
        for wait in ("usleep(200_000)", "_ = DispatchSemaphore(value: 0).wait(timeout: .now() + 0.2)"):
            with self.subTest(wait=wait):
                steps = [["tap", "Begin"], ["eventually", "start worker timer", "1500"]]
                waited, = self.check("import Glibc\n" + MIXED % wait, steps)
                self.assertGreaterEqual(waited, 590)


class TimerSourceTests(unittest.TestCase):
    def test_which_apps_jump(self):
        with patch.object(sys, "path", [str(RUN.parent), *sys.path]):
            jumps = runpy.run_path(str(RUN))["timed_calls"]
        sleep = b"try await Task.sleep(for: .seconds(1))"
        self.assertTrue(jumps([sleep], False, [], []))
        self.assertTrue(jumps([b"Timer.publish(every: 1, on: .main, in: .common)"], True, [], [b"struct Words {}"]))
        self.assertFalse(jumps([b"Text(\"asleep\")"], False, [], []))
        self.assertFalse(jumps([b"Just(1).delay(for: 1, scheduler: queue)"], False, [], []))
        for own in (b"Thread.sleep(forTimeInterval: 1)", b"sleep(1)", b"DispatchSource.makeTimerSource()", b"group.wait(timeout: .now() + 1)",
                    b"Timer.scheduledTimer(timeInterval: 1, target: self,\n    selector: #selector(tick), userInfo: nil, repeats: true)",
                    b"CADisplayLink(target: self, selector: #selector(tick))"):
            self.assertFalse(jumps([sleep, own], False, [], []), own)
        self.assertFalse(jumps([sleep], False, [(RUN.parent / "frameworks/AVFAudio/Playhead.swift").read_bytes()], []))
        self.assertFalse(jumps([sleep], False, [], [sleep]))


if __name__ == "__main__":
    unittest.main()
