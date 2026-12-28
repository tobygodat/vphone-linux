"""Test many live apps in one page: through its server, and with genuine browser input."""

import contextlib
import http.client
import io
import json
import os
import platform
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from unittest import mock

try:
    from playwright.sync_api import expect, sync_playwright
except ImportError:
    sync_playwright = None

import grid
from grid import differences
from one_library import Unlinked

HERE = Path(__file__).resolve().parent
SOURCE = r"""import Glibc
import SwiftUI

@main struct Kiosk: App {
    init() {
        let file = fopen(getenv("LEDGER"), "a")!
        fputs("\(getpid())\n", file)
        fclose(file)
    }
    var body: some Scene { WindowGroup { Panel() } }
}

struct Panel: View {
    @State var count = 0
    @State var note = ""
    @State var late = false
    var body: some View {
        Text("Count \(count)")
        LinearGradient(colors: [count == 0 ? .red : .blue, .white], startPoint: .top, endPoint: .bottom).frame(height: 20)
        TextField("Note", text: $note)
        Text("Reads \(note)")
        Toggle("Late", isOn: $late)
        Button("Add") { count += 1 }
        Button("Crash") { fatalError("Paper jam") }
        Button("Leave") { exit(3) }
        Button("Block") { sleep(60) }
    }
}
"""

ISLAND = r"""import Foundation
import SwiftUI

@main struct Island: App {
    init() {
        let file = fopen(getenv("LEDGER"), "a")!
        fputs("\(getpid())\n", file)
        fclose(file)
    }
    var body: some Scene { WindowGroup { Shore() } }
}

enum Tide { nonisolated(unsafe) static var level = "low" }

struct Shore: View {
    @State var seen = "Nothing"
    func look() {
        let seed = dlsym(nil, "_swift_stdlib_Hashing_parameters")?.load(fromByteOffset: 16, as: Bool.self) ?? false
        seen = [Tide.level, NSTimeZone.default.identifier, String(cString: getenv("BUOY") ?? strdup("none")),
                UserDefaults.standard.string(forKey: "boat") ?? "none", "\(seed)"].joined(separator: " ")
    }
    var body: some View {
        Text(seen)
        Button("Look") { look() }
        Button("Change") {
            Tide.level = "high"
            NSTimeZone.default = TimeZone(identifier: "Asia/Tokyo")!
            setenv("BUOY", "red", 1)
            UserDefaults.standard.set("ferry", forKey: "boat")
            dlsym(nil, "_swift_stdlib_Hashing_parameters")?.storeBytes(of: true, toByteOffset: 16, as: Bool.self)
            look()
        }
        Button("Crash") { fatalError("Aground") }
        Button("Smash") { UnsafeMutableRawPointer(bitPattern: 8)!.storeBytes(of: 1, as: Int.self) }
    }
}
"""
RADIO = r"""import Foundation
import SwiftUI

@main struct Radio: App { var body: some Scene { WindowGroup { Dial() } } }

struct Dial: View {
    @State var heard = "Nothing"
    @State var address = ""
    var body: some View {
        Text(heard)
        TextField("Address", text: $address)
        Button("Call") {
            let done = DispatchSemaphore(value: 0)
            nonisolated(unsafe) var answer = "An answer"
            URLSession.shared.dataTask(with: URL(string: address)!) { _, _, error in
                if let error = error as? URLError { answer = "\(error.code.rawValue)" }
                done.signal()
            }.resume()
            heard = done.wait(timeout: .now() + 5) == .success ? answer : "Silence"
        }
    }
}
"""


class WithoutTheLibraryTests(unittest.TestCase):
    """The grid also works where the library can't be built or loaded, or where an app can't use it."""

    def setUp(self):
        self.enterContext(mock.patch.object(sys, "path", [str(HERE.parent / "tools"), *sys.path]))
        self.args = grid.options(["One.swift", "Two.swift"])
        self.said = io.StringIO()

    def launcher(self, build):
        with mock.patch.dict(grid.RUN, build=build), contextlib.redirect_stderr(self.said):
            return grid.shared_launcher(self.args)

    def test_it_can_not_be_built(self):
        self.assertIsNone(self.launcher(mock.Mock(side_effect=ValueError("clang exited 1\nno lld here"))))
        self.assertIn("each gets its own copy of Swift: no lld here\n", self.said.getvalue())

    def test_it_can_not_be_loaded(self):
        with tempfile.TemporaryDirectory() as folder:
            program = Path(folder, "launcher")
            program.write_text("#!/bin/sh\necho libvphone.so: file too short >&2\nexit 127\n")
            program.chmod(0o755)
            self.assertIsNone(self.launcher(mock.Mock(return_value=Path(folder))))
        self.assertIn("each gets its own copy of Swift: libvphone.so: file too short\n", self.said.getvalue())

    def test_an_app_can_not_use_it(self):
        def build(options, run, *, portable, pooled=False):
            if pooled and options.sources[0].stem == "Two":
                raise Unlinked("undefined symbol")
            return Path("pooled" if pooled else "portable")
        with mock.patch("vphone_swift.build", build), mock.patch("vphone_swift.resolve_sources"), contextlib.redirect_stderr(self.said):
            apps = grid.build_apps(self.args, pooled=True)
        self.assertEqual([(str(app.path), app.pooled) for app in apps], [("pooled", True), ("portable", False)])
        self.assertIn("Two can't use the shared library", self.said.getvalue())


class OneByOneTests(unittest.TestCase):
    """Apps come alive as soon as they are built."""

    def test_a_small_app_does_not_wait_for_a_large_one(self):
        for builds in (1, 2):
            with self.subTest(builds), tempfile.TemporaryDirectory() as folder:
                sources = [Path(folder, name) for name in ("Large.swift", "Broken.swift", "Small.swift")]
                for source, size in zip(sources, (900, 500, 100), strict=True):
                    source.write_text("/" * size)
                live, seen = threading.Event(), []

                def build(options, run, *, portable, pooled):
                    name = options.sources[0].stem
                    if name == "Broken":
                        raise ValueError("Broken.swift:1:1: error: slashes")
                    if name == "Large":
                        self.assertTrue(live.wait(10))
                    return options.sources[0]

                def ready(app):
                    seen.append((app.name, bool(app.path), bool(app.error)))
                    if app.name == "Small":
                        live.set()

                with (mock.patch.object(sys, "path", [str(HERE.parent / "tools"), *sys.path]), mock.patch("vphone_swift.build", build),
                      mock.patch.object(grid, "side_by_side", return_value=builds), contextlib.redirect_stderr(io.StringIO())):
                    apps = grid.build_apps(grid.options(list(map(str, sources))), pooled=True, ready=ready)
                self.assertEqual([app.name for app in apps], ["Large", "Broken", "Small"])
                self.assertEqual(sorted(seen), [("Broken", False, True), ("Large", True, False), ("Small", True, False)])
                self.assertLess(seen.index(("Small", True, False)), seen.index(("Large", True, False)))

    def test_nothing_runs_in_an_app_that_is_still_being_built(self):
        apps = [grid.App(1, "Late")]
        live = grid.Grid(apps, 1, 10, {})
        session = live.sessions[1]
        self.assertEqual(session.state, "building")
        self.assertIn("still being built", live.compare([["tap", "Add"]]))
        self.assertIn("not running", session.step(0, ["tap", "Add"], False))
        session.stop()
        self.assertEqual(session.state, "building")
        apps[0].error = "Late.swift: no such type"
        session.start()
        self.assertEqual((session.state, session.error), ("failed", "Late.swift: no such type"))
        live.close()


@unittest.skipUnless(shutil.which("swiftc") and platform.machine() in ("x86_64", "aarch64"), "needs Linux x86-64 or Arm64 Swift")
class GridTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.root = Path(temp.name)
        cls.source = cls.root / "Kiosk.swift"
        cls.source.write_text(SOURCE)
        cls.folder = cls.root / "Pair"
        cls.folder.mkdir()
        (cls.folder / "Main.swift").write_text(
            "import SwiftUI\n@main struct Pair: App { var body: some Scene { WindowGroup { Other() } } }\n")
        (cls.folder / "Other.swift").write_text('import SwiftUI\nstruct Other: View { var body: some View { Text("Second file") } }\n')
        cls.edited = cls.root / "Edited.swift"
        cls.edited.write_text(SOURCE.replace("count += 1", "count += count == 1 ? 2 : 1"))
        cls.fragile = cls.root / "Fragile.swift"
        cls.fragile.write_text(SOURCE.replace("count += 1", 'count += 1; if count == 2 { fatalError("Out of film") }'))
        cls.broken = cls.root / "Broken.swift"
        cls.broken.write_text("import SwiftUI\nlet x: Int = missing\n")

    def serve(self, *args):
        self.work = self.root / self._testMethodName
        self.work.mkdir()
        self.ledger = self.work / "ledger"
        self.ledger.touch()
        env = dict(os.environ, XDG_CACHE_HOME=str(self.root / "cache"), TMPDIR=str(self.work), LEDGER=str(self.ledger))
        self.server = subprocess.Popen([HERE.parent / "vphone", "swift", "grid", *args], env=env, text=True,
                                       stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        self.addCleanup(self.server.stdout.close)
        self.addCleanup(self.server.stderr.close)
        self.addCleanup(self.server.wait, 10)
        self.addCleanup(self.server.terminate)
        self.origin = self.server.stdout.readline().strip().rstrip("/")
        self.assertRegex(self.origin, r"^http://127\.0\.0\.1:\d+$")
        # The page opens with the first app, and the compiler may take long for the others on a busy machine.
        self.until(lambda: self.without("building"), 300)

    def request(self, path, body=None, status=200, **headers):
        connection = http.client.HTTPConnection(self.origin[7:], timeout=20)
        fields = {"Origin": self.origin, "Content-Type": "application/json", **headers}
        try:
            connection.request("GET" if body is None else "POST", path, None if body is None else json.dumps(body), fields)
            response = connection.getresponse()
            result = json.load(response)
            self.assertEqual(response.status, status, result)
            return result
        finally:
            connection.close()

    def until(self, check, seconds=20):
        deadline = time.monotonic() + seconds
        while not (result := check()):
            self.assertLess(time.monotonic(), deadline)
            time.sleep(0.02)
        return result

    def settled(self):
        return self.until(lambda: self.without("starting"))

    def without(self, state):
        rows = self.request("/sessions")
        return rows if all(row["state"] != state for row in rows) else None

    def step(self, number, *step, revision=1, status=200):
        return self.request("/step", {"session": number, "revision": revision, "step": step}, status)

    def titles(self, reply):
        (state,) = reply["sessions"]
        return [item["title"] for item in reply["drawings"][state["drawing"]]["items"]]

    def finish(self):
        self.server.send_signal(signal.SIGINT)
        self.assertEqual(self.server.wait(10), 0, self.server.stderr.read())
        for pid in self.ledger.read_text().split():
            self.assertFalse(Path("/proc", pid).exists(), pid)
        self.assertFalse(list(self.work.glob("swift-explore-*")))

    def test_sessions_are_independent(self):
        self.serve(self.source, "--sessions", "6", "--timeout", "3")
        self.assertEqual([row["state"] for row in self.settled()], ["running"] * 6)
        same = self.request("/screens/1,2,3,4,5,6")
        self.assertEqual(len(same["drawings"]), 1)
        self.assertEqual(len({state["drawing"] for state in same["sessions"]}), 1)

        self.assertIn("Count 1", self.titles(self.step(1, "tap", "Add")))
        self.assertIn("Count 0", self.titles(self.request("/screens/2")))
        self.assertIn("changed", self.step(1, "tap", "Add", status=409)["error"])
        self.assertIn("Reads é", self.titles(self.step(1, "enter", "Note", "é", revision=2)))

        crashed = self.step(2, "tap", "Crash")["sessions"][0]
        self.assertEqual(crashed["state"], "failed")
        self.assertRegex(crashed["error"], r"crashed \(SIG\w+\)[\s\S]*Paper jam")
        self.assertIn("Count 0", self.titles(self.request("/screens/2")))
        self.assertIn("not running", self.step(2, "tap", "Add", status=409)["error"])
        self.assertIn("status 3", self.step(3, "tap", "Leave")["sessions"][0]["error"])
        self.assertRegex(self.step(4, "expect", "Count 7")["sessions"][0]["error"], "^Step 1: .*Count 7")

        with ThreadPoolExecutor(2) as pool:
            blocked = pool.submit(self.step, 5, "tap", "Block")
            time.sleep(0.5)
            self.assertIn("Count 2", self.titles(self.step(1, "tap", "Add", revision=3)))
            self.assertEqual(self.request("/stop", {"session": 5})["sessions"][0]["state"], "stopped")
            self.assertEqual(blocked.result()["sessions"][0]["state"], "stopped")
        self.assertIn("Timed out after 3s", self.step(6, "tap", "Block")["sessions"][0]["error"])

        memory = self.request("/memory")
        self.assertEqual({number for number, kib in memory["sessions"].items() if kib}, {"1"})
        self.assertGreater(memory["launchers"], 100)
        self.assertGreater(memory["server"], 1000)
        self.finish()

    def test_app_that_dies_between_steps(self):
        self.serve(self.source, "--sessions", "2")
        self.settled()
        os.kill(int(self.ledger.read_text().split()[0]), signal.SIGTERM)

        def noticed():
            self.request("/memory")
            return [row["error"] for row in self.request("/sessions") if row["state"] == "failed"]
        self.assertIn("SIGTERM", self.until(noticed)[0])
        self.finish()

    def parents(self):
        """The launcher of each app that has started, in that order."""
        return [int(Path("/proc", pid, "stat").read_text().rpartition(")")[2].split()[1]) for pid in self.ledger.read_text().split()]

    def test_apps_that_share_a_library_stay_apart(self):
        island, other = self.root / "Island.swift", self.root / "Other.swift"
        island.write_text(ISLAND)
        other.write_text(ISLAND.replace('"low"', '"ebb"'))
        self.serve(island, other, "--sessions", "4")
        rows = self.settled()
        self.assertEqual([(row["app"], row["state"]) for row in rows], [("Island", "running")] * 2 + [("Other", "running")] * 2)
        self.assertEqual(len(set(self.parents())), 1)

        def tap(number, title):
            revision = self.request("/sessions")[number - 1]["revision"]
            return self.step(number, "tap", title, revision=revision)

        def look(number):
            return self.titles(tap(number, "Look"))[0]
        before, foreign = look(2), look(3)
        self.assertRegex(before, "^low .* none none false$")
        self.assertRegex(foreign, "^ebb .* none none false$")
        self.assertEqual(self.titles(tap(1, "Change"))[0], "high Asia/Tokyo red ferry true")
        self.assertEqual((look(2), look(3)), (before, foreign))
        for button, reason in (("Crash", "SIGILL|SIGTRAP"), ("Smash", "SIGSEGV")):
            self.request("/open", {"session": 1, "steps": []})
            (state,) = tap(1, button)["sessions"]
            self.assertRegex(state["error"], reason)
            self.assertEqual([row["state"] for row in self.request("/sessions")], ["failed", "running", "running", "running"])
        self.request("/open", {"session": 1, "steps": []})
        self.assertEqual((look(1), look(2), look(3)), (before, before, foreign))
        self.finish()

    def test_an_app_with_swift_data_shares_the_library(self):
        self.serve(HERE / "examples/Greenhouse.swift", "--sessions", "2")
        self.assertEqual([row["state"] for row in self.settled()], ["running"] * 2)
        self.step(1, "enter", "New plant", "Fern")
        self.assertIn("Fern: 0 l", self.titles(self.step(1, "tap", "Add", revision=2)))
        self.assertNotIn("Fern: 0 l", self.titles(self.request("/screens/2")))
        self.finish()
        self.assertNotIn("own copy", self.server.stderr.read())

    def test_an_app_that_shares_the_library_stays_offline(self):
        radio = self.root / "Radio.swift"
        radio.write_text(RADIO)
        self.serve(radio, self.folder, "--sessions", "2")
        self.settled()
        with socket.create_server(("127.0.0.1", 0)) as station:
            port = station.getsockname()[1]
            # This server never answers, so an app that reached it would hear silence. Offline.c blocks the connection.
            self.assertEqual(self.titles(self.step(1, "enter", "Address", f"http://localhost:{port}/"))[0], "Nothing")
            self.assertEqual(self.titles(self.step(1, "tap", "Call", revision=2))[0], "-1")
        self.finish()

    def test_apps_with_and_without_a_locale_of_their_own_share_the_library(self):
        apps = [self.root / "Plain.swift", self.root / "German.swift"]
        for app, locale in zip(apps, ("", '.environment(\\.locale, Locale(identifier: "de_DE"))'), strict=True):
            app.write_text(SOURCE.replace("import Glibc", "import Foundation").replace("count = 0", "count = 1234567")
                           .replace("{ Panel() }", "{ Panel()" + locale + " }"))
        self.serve(*apps, "--sessions", "2")
        self.settled()
        self.assertEqual(len(set(self.parents())), 1)
        self.assertEqual([self.titles(self.request(f"/screens/{number}"))[0] for number in (1, 2)], ["Count 1,234,567", "Count 1.234.567"])
        self.finish()

    def test_apps_with_web_views_a_store_or_health_data_share_the_library(self):
        uses = {"WebKit": "WKWebView(frame: .zero).url == nil", "StoreKit": "AppStore.canMakePayments",
                "HealthKit": "HKHealthStore.isHealthDataAvailable()"}
        apps = []
        for module, use in uses.items():
            apps.append(self.root / f"{module}Radio.swift")
            apps[-1].write_text(f"import {module}\n" + RADIO.replace("Text(heard)", f'Text(heard)\n        Text("{module} \\({use})")'))
        self.serve(*apps, "--sessions", "3")
        self.settled()
        with socket.create_server(("127.0.0.1", 0)) as station:
            port = station.getsockname()[1]
            for number, module in enumerate(uses, 1):
                heard, name, *_ = self.titles(self.step(number, "enter", "Address", f"http://localhost:{port}/"))
                self.assertEqual((heard, name.split()[0]), ("Nothing", module))
                self.assertEqual(self.titles(self.step(number, "tap", "Call", revision=2))[0], "-1")
        self.server.send_signal(signal.SIGINT)
        self.assertEqual(self.server.wait(10), 0)
        self.assertNotIn("shared library", self.server.stderr.read())

    def test_an_app_can_show_a_picture_that_it_draws_itself(self):
        source = self.root / "Drawn.swift"
        source.write_text("""import SwiftUI
import UIKit
@main struct Drawn: App { var body: some Scene { WindowGroup { VStack { Text("Drawn"); Image(uiImage: square) } } } }
@MainActor let square = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { context in
    UIColor.red.setFill()
    context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
}
""")
        self.serve(source, self.source, "--sessions", "2")
        self.assertEqual([row["state"] for row in self.settled()], ["running", "running"])
        self.assertEqual(self.titles(self.request("/screens/1"))[0], "Drawn")
        self.finish()

    def test_a_new_launcher_takes_over(self):
        self.serve(self.source, self.folder, "--sessions", "3")
        self.settled()
        (launcher,) = set(self.parents())
        self.ledger.write_text("")
        os.kill(launcher, signal.SIGKILL)

        def noticed():
            self.request("/memory")
            rows = self.request("/sessions")
            return rows if all(row["state"] == "failed" for row in rows) else None
        for row in self.until(noticed):
            self.assertIn("The program that starts the apps stopped", row["error"])
        for number in (1, 2, 3):
            self.request("/open", {"session": number, "steps": []})
        self.assertEqual([row["state"] for row in self.request("/sessions")], ["running"] * 3)
        self.assertEqual(len(set(self.parents())), 1)
        self.assertNotIn(launcher, self.parents())
        self.assertIn("Count 1", self.titles(self.step(1, "tap", "Add", revision=self.request("/sessions")[0]["revision"])))
        self.assertEqual(self.titles(self.request("/screens/3")), ["Second file"])
        self.finish()

    def test_only_this_page_can_ask(self):
        self.serve(self.source, "--sessions", "1")
        self.settled()
        step = {"session": 1, "revision": 1, "step": ["tap", "Add"]}
        for fields in [{"Origin": "null"}, {"Host": "bad"}, {"Sec-Fetch-Site": "cross-site"}]:
            self.request("/step", step, 403, **fields)
            self.request("/screens/1", None, 403, **fields)
        for bad in [dict(step, session=2), dict(step, session=True), dict(step, step=["tap"]), dict(step, step="tap"), [], 1]:
            self.request("/step", bad, 400)
        self.request("/step", dict(step, revision=None), 409)
        self.request("/screens/1,2", status=404)
        self.request("/live/step", [], 404)
        self.assertIn("Count 0", self.titles(self.request("/screens/1")))
        self.finish()

    def test_several_apps_and_one_that_does_not_compile(self):
        self.serve(self.source, self.broken, self.folder, "--sessions", "5")
        rows = self.settled()
        self.assertEqual([row["app"] for row in rows], ["Kiosk", "Kiosk", "Broken", "Broken", "Pair"])
        self.assertEqual([row["state"] for row in rows], ["running", "running", "failed", "failed", "running"])
        self.assertIn("Broken.swift", rows[2]["error"])
        self.assertIn("missing", rows[2]["error"])
        self.assertEqual(self.titles(self.request("/screens/5")), ["Second file"])
        self.finish()

    def comparison(self):
        """What the page would hear now about the last run."""
        connection = http.client.HTTPConnection(self.origin[7:], timeout=20)
        try:
            connection.request("GET", "/events", headers={"Accept": "text/event-stream"})
            line = connection.getresponse().readline()
            return json.loads(line.removeprefix(b"data: ")).get("comparison")
        finally:
            connection.close()

    def compare(self, *steps):
        self.request("/compare", {"steps": steps})
        return self.until(lambda: (result := self.comparison())["state"] != "running" and result)

    def test_restart_and_open_at_a_step(self):
        self.serve(self.source, "--sessions", "3")
        self.settled()
        others = set(self.ledger.read_text().split())
        self.step(1, "tap", "Add")
        self.step(2, "tap", "Add")
        crashed = self.step(1, "tap", "Crash", revision=2)["sessions"][0]
        self.assertEqual((crashed["state"], crashed["step"]), ("failed", 2))
        again = self.request("/open", {"session": 1, "steps": []})
        self.assertEqual((again["sessions"][0]["state"], again["sessions"][0]["step"]), ("running", 0))
        self.assertIn("Count 0", self.titles(again))
        self.assertIn("Count 1", self.titles(self.request("/screens/2")))
        self.assertEqual(len(set(self.ledger.read_text().split()) - others), 1)

        steps = [["tap", "Add"], ["enter", "Note", "é"], ["tap", "Add"]]
        titles = self.titles(self.request("/open", {"session": 2, "steps": steps}))
        self.assertIn("Count 2", titles)
        self.assertIn("Reads é", titles)
        self.assertEqual(self.request("/steps/2"), steps)
        failed = self.request("/open", {"session": 3, "steps": [["tap", "Add"], ["expect", "Count 9"], ["tap", "Add"]]})
        self.assertRegex(failed["sessions"][0]["error"], "^Step 2: ")
        self.request("/stop", {"session": 2})
        self.assertIn("Count 0", self.titles(self.request("/open", {"session": 2, "steps": []})))
        for body in [{"session": 9, "steps": []}, {"session": 1}, {"session": 1, "steps": [["tap"]]}, {"session": 1, "steps": [["tap", "Add"]] * 129}]:
            self.request("/open", body, 400)
        self.finish()

    def test_same_steps_stop_at_the_first_difference(self):
        self.serve(self.source, self.edited, self.fragile, self.broken, "--sessions", "8", "--timeout", "3")
        self.settled()
        self.step(1, "tap", "Add")
        result = self.compare(["tap", "Late"], ["tap", "Add"], ["expect", "Count 1"])
        self.assertEqual((result["state"], result["step"], result["different"]), ("same", 3, {}))

        result = self.compare(["tap", "Add"], ["enter", "Note", "x"], ["tap", "Add"], ["tap", "Late"])
        self.assertEqual((result["state"], result["step"], result["steps"]), ("different", 3, 4))
        self.assertEqual(result["different"].keys(), {"3", "4", "5", "6"})
        self.assertEqual(result["different"]["3"], "Shows “Count 3” instead of “Count 2”.")
        self.assertIn("Out of film", result["different"]["5"])
        self.assertEqual([len(self.request(f"/steps/{number}")) for number in range(1, 7)], [3] * 6)
        self.assertIn("Count 2", self.titles(self.request("/screens/1")))

        result = self.compare(["tap", "Add"], ["expect", "Count 7"], ["tap", "Add"])
        self.assertEqual((result["state"], result["step"]), ("failed", 2))
        self.assertIn("Count 7", result["error"])

        self.request("/compare", {"steps": [["tap", "Block"], ["tap", "Add"]]})
        self.until(lambda: len(self.request("/steps/1")) == 1)
        self.assertIn("same steps", self.step(1, "tap", "Add", status=409)["error"])
        self.request("/open", {"session": 1, "steps": []}, 409)
        self.request("/compare", {"steps": []}, 409)
        self.request("/cancel", {})
        self.assertEqual(self.until(lambda: (r := self.comparison())["state"] != "running" and r)["state"], "cancelled")
        self.finish()

    def test_what_a_difference_says(self):
        def says(before, after):
            return differences({"items": before}, {"items": after})
        empty, filled = {"title": "", "value": ""}, {"title": "", "value": "x"}
        named = {"title": "Note", "value": ""}
        self.assertEqual(says([empty], [filled]), "Shows “x” instead of nothing.")
        self.assertEqual(says([named], [dict(named, value="x")]), "Shows “Note = x” instead of “Note”.")
        self.assertIn("draws them differently", says([empty], []))

    def test_a_screen_that_depends_on_set_order_differs(self):
        source = self.root / "Shuffled.swift"
        source.write_text("import SwiftUI\n@main struct Shuffled: App { var body: some Scene { WindowGroup { "
                          'Text(Set(0..<40).map(String.init).joined(separator: " ")) } } }\n')
        self.serve(source, "--sessions", "4")
        self.settled()
        result = self.compare()
        self.assertEqual((result["state"], result["step"]), ("different", 0))
        self.finish()

    def test_an_animation_goes_straight_to_its_last_screen(self):
        source = self.root / "Slide.swift"
        source.write_text("""import SwiftUI
@main struct Slide: App { var body: some Scene { WindowGroup { Panel() } } }
struct Panel: View {
    @State var on = false
    @State var beats = false
    @State var ends = 0
    var body: some View {
        Button("Go") { withAnimation(.linear(duration: 5)) { on.toggle() } completion: { ends += 1 } }
        Text("Ends \\(ends)")
        if on { Text("Guest").transition(.opacity) }
        Color.red.frame(width: on ? 200 : 100, height: 20)
        Circle().frame(width: 20, height: 20).opacity(beats ? 0.5 : 1)
            .animation(.linear(duration: 0.2).repeatForever(), value: beats).onAppear { beats = true }
    }
}
""")
        self.serve(source)
        self.settled()
        reply = self.step(1, "tap", "Go")
        self.assertEqual(self.titles(reply), ["Go", "Ends 1", "Guest"])
        (drawing,) = reply["drawings"].values()
        self.assertEqual(set(drawing), {"items", "svg"})
        self.assertIn('width="200"', drawing["svg"])

    def test_only_an_asked_step_is_filmed(self):
        self.serve(self.moving())
        self.settled()

        def go(number, revision, film):
            reply = self.request("/step", {"session": number, "revision": revision, "step": ["tap", "Go"], "film": film})
            self.assertEqual("film" in reply, film)
            return reply
        go(1, 1, False)
        go(1, 2, True)
        film = self.request("/film/1/3")
        self.request("/film/1/3", status=404)
        self.assertAlmostEqual(len(film["shots"]), 31, delta=1)
        self.assertIsNone(film["loop"])
        go(1, 3, True)
        go(1, 4, False)
        self.request("/film/1/4", status=404)
        self.request("/film/1/5", status=404)
        self.request("/film/9/1", status=404)
        reply = go(2, 1, True)
        first, *later = self.request("/film/2/2")["shots"]
        self.assertAlmostEqual(len(later), 30, delta=1)
        for shot in later:
            for index, line in shot.items():
                first[int(index)] = line
        (drawing,) = reply["drawings"].values()
        self.assertEqual("\n".join(first), drawing["svg"])
        self.assertEqual(self.request("/steps/2"), [["tap", "Go"]])
        self.finish()

    def moving(self):
        source = self.root / "Moving.swift"
        source.write_text("""import SwiftUI
@main struct Moving: App { var body: some Scene { WindowGroup { Bar() } } }
struct Bar: View {
    @State var on = false
    var body: some View {
        Button("Go") { withAnimation(.linear(duration: 0.5)) { on.toggle() } }
        Color.red.frame(width: on ? 200 : 100, height: 20)
    }
}
""")
        return source

    @unittest.skipUnless(sync_playwright and shutil.which("chromium"), "Needs Playwright and chromium")
    def test_the_open_app_plays_its_animation(self):
        self.serve(self.moving())
        with sync_playwright() as api:
            browser = api.chromium.launch(executable_path=shutil.which("chromium"), chromium_sandbox=True)
            page = browser.new_page()
            problems = []
            page.on("pageerror", lambda error: problems.append(str(error)))
            page.goto(self.origin + "/#2")
            width = "() => +document.querySelector('#picture rect[height=\"20\"]').getAttribute('width')"
            go = page.locator("#screen").get_by_role("button", name="Go")
            go.click()
            page.wait_for_function(f"() => {{ const w = ({width})(); return w > 110 && w < 190; }}")
            page.wait_for_function(f"() => ({width})() === 200")
            go.click()
            page.wait_for_function(f"() => {{ const w = ({width})(); return w > 110 && w < 190; }}")
            page.keyboard.press("Escape")
            expect(page.locator("dialog")).to_be_hidden()
            page.wait_for_timeout(700)
            self.assertEqual(page.locator("#picture").inner_html(), "")
            page.emulate_media(reduced_motion="reduce")
            page.evaluate("location.hash = 2")
            with page.expect_response("**/step") as answer:
                go.click()
            self.assertNotIn("film", answer.value.json())
            page.wait_for_function(f"() => ({width})() === 200")
            self.assertEqual(problems, [])
            browser.close()
        self.finish()

    def test_input_errors(self):
        for args, message in [
            ([], "one source per app"), ([self.source, "--sessions", "0"], "--sessions"),
            ([self.source, "--sessions", "257"], "--sessions"), ([self.source, self.broken, "--sessions", "1"], "one per app"),
            ([self.broken], "No app compiled"),
        ]:
            with self.subTest(args=args):
                env = dict(os.environ, XDG_CACHE_HOME=str(self.root / "cache"))
                result = subprocess.run([HERE.parent / "vphone", "swift", "grid", *args], env=env, capture_output=True,
                                        text=True, timeout=180, check=False)
                self.assertEqual((result.returncode, result.stdout), (2, ""), result.stderr)
                self.assertIn(message, result.stderr)

    @unittest.skipUnless(sync_playwright and shutil.which("chromium"), "Needs Playwright and chromium")
    def test_sliders_move_in_a_browser(self):
        source = self.root / "Sliders.swift"
        source.write_text(r"""import SwiftUI

@main struct Sliders: App {
    var body: some Scene { WindowGroup { Page() } }
}

struct Page: View {
    @State var size = 10.0
    @State var speed = 0.5
    var body: some View {
        VStack {
            Text("Size \(Int(size)) speed \(Int(speed * 100))")
            Slider(value: $size, in: 10...40).padding(.horizontal)
            Slider(value: $speed)
            Slider(value: $speed) { Text("Speed") }
            Slider(value: .constant(0.5)).disabled(true)
        }
    }
}
""")
        self.serve(source, "--sessions", "1")
        with sync_playwright() as api:
            browser = api.chromium.launch(executable_path=shutil.which("chromium"), chromium_sandbox=True)
            page = browser.new_page(viewport={"width": 1280, "height": 1000})
            page.goto(self.origin + "/#1")
            screen = page.locator("#screen")
            expect(screen).to_contain_text("Size 10 speed 50")
            first = screen.get_by_role("slider", name="Slider 1")
            box = first.bounding_box()
            page.mouse.click(box["x"] + box["width"] - 2, box["y"] + box["height"] / 2)
            expect(screen).to_contain_text("Size 40 speed 50")
            expect(first).to_have_attribute("aria-valuetext", "40")
            first.press("Home")
            expect(screen).to_contain_text("Size 10 speed 50")
            screen.get_by_role("slider", name="Slider 2").press("End")
            expect(screen).to_contain_text("Size 10 speed 100")
            named = screen.get_by_role("slider", name="Speed")
            expect(named).to_have_value("1")
            named.press("Home")
            expect(screen).to_contain_text("Size 10 speed 0")
            expect(screen.get_by_role("slider")).to_have_count(3)
            expect(page.locator("#states")).to_have_text("1 running")
            browser.close()
        self.finish()

    @unittest.skipUnless(sync_playwright and shutil.which("chromium"), "Needs Playwright and chromium")
    def test_watch_and_drive_in_a_browser(self):
        self.serve(self.source, "--sessions", "40")
        with sync_playwright() as api:
            browser = api.chromium.launch(executable_path=shutil.which("chromium"), chromium_sandbox=True)
            page = browser.new_page(viewport={"width": 900, "height": 700})
            problems, asked = [], []
            page.on("pageerror", lambda error: problems.append(str(error)))
            page.on("request", lambda request: asked.append(request.url) if "/screens/" in request.url else None)
            page.goto(self.origin)
            expect(page.locator("#states")).to_have_text("40 running")
            tiles = page.locator(".tile")
            expect(tiles.nth(0)).to_contain_text("Count 0")
            expect(tiles.nth(0)).to_contain_text("KiB")
            drawn = {int(n) for url in asked for n in url.rsplit("/", 1)[1].split(",")}
            self.assertNotIn(40, drawn)
            tiles.nth(39).scroll_into_view_if_needed()
            expect(tiles.nth(39)).to_contain_text("Count 0")

            tiles.nth(1).click()
            screen = page.locator("#screen")
            expect(page.locator("#name")).to_have_text("2 · Kiosk")
            screen.get_by_role("button", name="Add").click()
            expect(screen).to_contain_text("Count 1")
            field = screen.get_by_role("textbox", name="Note")
            field.click()
            page.keyboard.type("Night ferry", delay=5)
            expect(screen).to_contain_text("Reads Night ferry")
            expect(field).to_be_focused()
            screen.get_by_role("switch", name="Late").click()
            expect(screen.get_by_role("switch", name="Late")).to_have_attribute("aria-checked", "true")
            page.keyboard.press("Escape")
            expect(page.locator("dialog")).to_be_hidden()
            page.evaluate("location.hash = 1; document.querySelector('#close').click(); location.hash = 2")
            expect(page.locator("#name")).to_have_text("2 · Kiosk")
            expect(screen).to_contain_text("Reads Night ferry")
            page.keyboard.press("Escape")
            expect(page.locator("dialog")).to_be_hidden()
            expect(tiles.nth(1)).to_contain_text("Count 1")
            expect(tiles.nth(0)).to_contain_text("Count 0")

            # An answer that a later step overtakes must not leave the tile on the older screen.
            overtaken = []

            def overtake(route):
                if overtaken:
                    return route.continue_()
                overtaken.append(route)
                answer = route.fetch()
                self.step(3, "tap", "Add", revision=2)
                time.sleep(0.5)
                route.fulfill(response=answer)
            page.route("**/screens/*", overtake)
            self.step(3, "tap", "Add")
            expect(tiles.nth(2)).to_contain_text("Count 2")

            other = browser.new_page()
            other.goto(self.origin + "/#2")
            expect(other.locator("#screen")).to_contain_text("Reads Night ferry")
            other.locator("#screen").get_by_role("button", name="Add").click()
            expect(tiles.nth(1)).to_contain_text("Count 2")
            other.locator("#screen").get_by_role("button", name="Crash").click()
            expect(other.locator("#error")).to_contain_text("Paper jam")
            expect(page.locator("#states")).to_have_text("39 running · 1 failed")
            expect(tiles.nth(1)).to_contain_text("Paper jam")
            other.goto(self.origin + "/#30")
            other.reload()
            other.get_by_role("button", name="Stop app").click()
            expect(page.locator("#states")).to_have_text("38 running · 1 stopped · 1 failed")
            self.assertEqual(problems, [])
            browser.close()
        self.finish()

    @unittest.skipUnless(sync_playwright and shutil.which("chromium"), "Needs Playwright and chromium")
    def test_compare_and_go_back_in_a_browser(self):
        checks = self.root / "compare.json"
        checks.write_text(json.dumps({"Two boxes": [["tap", "Add"], ["enter", "Note", "x"], ["tap", "Add"], ["expect", "Count 2"]]}))
        self.serve(self.source, self.edited, "--sessions", "5", "--checks", checks)
        with sync_playwright() as api:
            browser = api.chromium.launch(executable_path=shutil.which("chromium"), chromium_sandbox=True)
            page = browser.new_page(viewport={"width": 1200, "height": 900})
            problems = []
            page.on("pageerror", lambda error: problems.append(str(error)))
            page.goto(self.origin)
            page.get_by_role("button", name="Run in all apps", exact=True).click()
            expect(page.locator("#result")).to_have_text("Step 3 of 4: different in 4, 5")
            tiles = page.locator(".tile")
            expect(tiles.nth(3)).to_contain_text("Shows “Count 3” instead of “Count 2”.")
            for number in range(3):
                expect(tiles.nth(number)).to_contain_text("Count 2")
                expect(tiles.nth(number)).not_to_contain_text("instead of")
            page.locator("#result").get_by_role("link", name="4").click()
            expect(page.locator("#difference")).to_contain_text("Differs at step 3.")
            steps = page.locator("#steps button")
            expect(steps).to_have_count(4)
            steps.nth(1).click()
            expect(page.locator("#screen")).to_contain_text("Count 1")
            expect(steps.nth(1)).to_have_attribute("aria-current", "step")
            expect(steps).to_have_count(4)
            steps.nth(3).click()
            expect(page.locator("#screen")).to_contain_text("Count 3")
            steps.nth(1).click()
            expect(steps.nth(1)).to_have_attribute("aria-current", "step")
            page.locator("#screen").get_by_role("switch", name="Late").click()
            expect(steps).to_have_count(3)
            page.get_by_role("button", name="Run these steps in all apps").click()
            expect(page.locator("#result")).to_have_text("All screens were the same after each of the 2 steps.")
            expect(page.locator(".different")).to_have_count(0)
            tiles.nth(0).click()
            page.get_by_role("button", name="Restart").click()
            expect(page.locator("#screen")).to_contain_text("Count 0")
            self.assertEqual(problems, [])
            browser.close()
        self.finish()


if __name__ == "__main__":
    unittest.main()
