"""Answer an unedited app's URLSession requests from a file, offline."""

import http.client
import http.server
import json
import os
import platform
import shutil
import subprocess
import sys
import tempfile
import threading
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
EXAMPLE = ROOT / "swift-host/examples/Ferries"
with patch.object(sys, "path", [str(ROOT / "swift-host"), *sys.path]):
    import responses
HAS_SWIFT = shutil.which("swiftc")
API = "https://api.ferries.example/v1"
SOURCE = """
import Foundation
import SwiftUI

@MainActor final class Probe: ObservableObject {
    @Published var lines: [String] = ["Ready"]
    private var delegate = Collector()

    func say(_ line: String) { lines.append(line) }
    func code(_ error: any Error) -> String { "error \\((error as? URLError)?.code.rawValue ?? 0)" }
    func get(_ url: String, _ session: URLSession = .shared) {
        Task {
            do {
                let (data, response) = try await session.data(from: URL(string: url)!)
                let http = response as! HTTPURLResponse
                say("\\(http.statusCode) \\(http.value(forHTTPHeaderField: "x-kind") ?? "-") \\(String(decoding: data, as: UTF8.self))")
            } catch { say(code(error)) }
        }
    }
    func together() {
        Task {
            await withTaskGroup(of: String.self) { group in
                for name in ["c", "a", "b"] {
                    group.addTask {
                        let (data, _) = try! await URLSession.shared.data(from: URL(string: "https://one.example/\\(name)")!)
                        return String(decoding: data, as: UTF8.self)
                    }
                }
                for await line in group { say(line) }
            }
        }
    }
    func background() {
        URLSession(configuration: .ephemeral).dataTask(with: URL(string: "https://one.example/a")!) { data, _, _ in
            DispatchQueue.global().async {
                Thread.sleep(forTimeInterval: 0)
                let text = String(decoding: data!, as: UTF8.self)
                DispatchQueue.main.async { DispatchQueue.main.async { self.say("hopped \\(text)") } }
            }
        }.resume()
    }
    func collect() {
        delegate.done = { [weak self] text in Task { @MainActor in self?.say(text) } }
        let session = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
        session.dataTask(with: URL(string: "https://one.example/a")!).resume()
    }
    func chain() {
        Task {
            for _ in 0..<3 { _ = try? await URLSession.shared.data(from: URL(string: "https://one.example/slow")!) }
            say("three slow answers")
        }
    }
    func forever() {
        Task {
            _ = try? await URLSession.shared.data(from: URL(string: "https://one.example/a")!)
            forever()
        }
    }
    func cancel() {
        let task = Task {
            do { _ = try await URLSession.shared.data(from: URL(string: "https://one.example/slow")!) } catch { say(code(error)) }
        }
        Task { task.cancel() }
    }
    func later() { DispatchQueue.main.async { self.say("queued") } }
    func timer() { Timer.scheduledTimer(withTimeInterval: 0, repeats: false) { _ in MainActor.assumeIsolated { self.say("timer") } } }
    func block() { say((try? String(decoding: Data(contentsOf: URL(string: "https://one.example/a")!), as: UTF8.self)) ?? "none") }
    func download() {
        URLSession.shared.downloadTask(with: URL(string: "https://one.example/a")!) { _, _, error in
            Task { @MainActor in self.say(self.code(error!)) }
        }.resume()
    }
}

final class Collector: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    var text = ""
    var done: (String) -> Void = { _ in }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        text += String(decoding: data, as: UTF8.self)
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        done("collected \\(text)")
    }
}

struct Root: View {
    @StateObject private var probe = Probe()
    @State private var url = ""
    var body: some View {
        VStack {
            ForEach(probe.lines.indices, id: \\.self) { Text(probe.lines[$0]) }
            TextField("URL", text: $url)
            Button("Get") { probe.get(url) }
            Button("Get alone") { probe.get(url, URLSession(configuration: .default)) }
            Button("Together") { probe.together() }
            Button("Background") { probe.background() }
            Button("Collect") { probe.collect() }
            Button("Chain") { probe.chain() }
            Button("Forever") { probe.forever() }
            Button("Cancel") { probe.cancel() }
            Button("Later") { probe.later() }
            Button("Timer") { probe.timer() }
            Button("Block") { probe.block() }
            Button("Download") { probe.download() }
        }
    }
}
"""
COMBINE = """
import Combine
import Foundation
import SwiftUI

final class Search: ObservableObject {
    @Published var query = ""
    @Published var line = "Idle"
    private var bag = Set<AnyCancellable>()

    init() {
        $query.dropFirst().debounce(for: .milliseconds(200), scheduler: DispatchQueue.main)
            .flatMap { self.text("https://one.example/any?q=\\($0)") }
            .receive(on: DispatchQueue.main).sink { [weak self] in self?.line += " \\($0)" }.store(in: &bag)
    }
    func text(_ url: String) -> some Publisher<String, Never> {
        URLSession.shared.dataTaskPublisher(for: URL(string: url)!).map { String(decoding: $0.data, as: UTF8.self) }
            .catch { Just("error \\($0.code.rawValue)") }
    }
    func load(_ name: String) {
        text("https://one.example/\\(name)").receive(on: DispatchQueue.main).sink { self.line = $0 }.store(in: &bag)
    }
    func race() {
        line = ""
        text("https://one.example/slow").receive(on: DispatchQueue.main).sink { self.line += $0 }.store(in: &bag)
        for (name, delay) in [("before", 290), ("after", 310)] {
            Just(name).delay(for: .milliseconds(delay), scheduler: DispatchQueue.main).sink { self.line += $0 }.store(in: &bag)
        }
    }
}

struct Finder: View {
    @StateObject private var search = Search()
    var body: some View {
        VStack {
            Text(search.line)
            TextField("Query", text: Binding(get: { search.query }, set: { search.query = $0 }))
            Button("Load") { search.load("a") }
            Button("Miss") { search.load("nowhere") }
            Button("Race") { search.race() }
        }
    }
}
"""
ANSWERS = {
    "GET https://one.example/a": {"text": "A", "headers": {"X-Kind": "first"}},
    "GET https://one.example/b": {"text": "B"},
    "GET https://one.example/c": {"text": "C"},
    "GET https://one.example/slow": {"text": "S", "wait": 300},
    "GET https://one.example/any?*": {"text": "any"},
    "GET https://one.example/missing": {"status": 404},
}


def titles(tree):
    for node in tree:
        if "children" in node:
            yield from titles(node["children"])
        elif "title" in node:
            yield node["title"]


class Case(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.base = Path(temp.name)
        cls.env = dict(os.environ, XDG_CACHE_HOME=str(cls.base / "cache"))
        (cls.base / "Probe.swift").write_text(SOURCE)

    def setUp(self):
        self.work = Path(tempfile.mkdtemp(dir=self.base))

    def command(self, *args, status=0, data=None):
        result = subprocess.run([str(a) for a in args], cwd=self.work, env=self.env, input=data,
                                capture_output=True, text=True, timeout=180, check=False)
        self.assertEqual(result.returncode, status, result.stdout + result.stderr)
        return result.stdout

    def swift(self, *args, status=0):
        return json.loads(self.command(ROOT / "vphone", "swift", *args, "--json", status=status))

    def probe(self, scenarios, *extra, answers=ANSWERS, status=0):
        (self.work / "answers.json").write_text(json.dumps(answers))
        (self.work / "steps.json").write_text(json.dumps(scenarios))
        return self.swift(self.base / "Probe.swift", "--view", "Root", "--responses", "answers.json",
                          "--checks", "steps.json", *extra, status=status)

    def results(self, summary):
        return json.loads((Path(summary["output"]) / "report.json").read_text())["results"]

    def trace(self, summary, result):
        trace = json.loads((Path(summary["output"]) / result["directory"] / "trace.json").read_text())
        for frame in trace["frames"]:
            frame.pop("waited_ms", None)
        return trace


@unittest.skipUnless(HAS_SWIFT, "needs Swift on PATH")
class SwiftResponses(Case):
    example = [EXAMPLE / "Ferries.swift", "--responses", EXAMPLE / "responses.json"]

    def test_example_gives_the_same_screens_every_time(self):
        summary = self.swift(*self.example, "--checks", EXAMPLE / "checks.json", "--repeat", "25", "--jobs", "8")
        self.assertEqual((summary["scenarios"], summary["failed"], summary["resources"]["responses"]), (100, 0, 4))
        self.assertEqual(summary["unanswered"], [f"GET {API}/sailings?day=today&harbor=west"])
        seen = {}
        for result in self.results(summary):
            seen.setdefault(result["name"], set()).add(json.dumps(self.trace(summary, result)))
            self.assertEqual("unanswered" in result, result["name"].startswith("a harbor without"))
        self.assertEqual([len(traces) for traces in seen.values()], [1, 1, 1, 1])
        self.command(ROOT / "swift-host/replay", summary["output"], "--output", "replay.html")

    def test_without_the_option_requests_still_fail(self):
        (self.work / "steps.json").write_text(json.dumps({"offline": [["tap", "North"], ["eventually", "You are offline", "5000"]]}))
        summary = self.swift(self.example[0], "--checks", "steps.json")
        self.assertNotIn("unanswered", summary)

    def test_a_failed_check_names_the_request_to_add(self):
        steps = {"west": [["tap", "West"], ["expect", "1 sailings"]], "notice": [["tap", "Show notice"], ["expect", "Bring a coat"]]}
        (self.work / "steps.json").write_text(json.dumps(steps))
        first, second = self.results(self.swift(*self.example, "--checks", "steps.json", status=1))
        self.assertIn(f"Requests not in the responses file: GET {API}/sailings?day=today&harbor=west", first["error"])
        self.assertIn(f"Requests still waiting, use eventually: GET {API}/notice (400 ms)", second["error"])
        text = self.command(ROOT / "vphone", "swift", *self.example, "--checks", "steps.json", status=1)
        self.assertIn(f"Not in the responses file: GET {API}/sailings?day=today&harbor=west\n", text)

    def test_orders_find_an_older_answer_that_wins(self):
        north, south = (f"GET {API}/sailings?day=today&harbor={harbor}" for harbor in ("north", "south"))
        answers = {north: {"json": [{"id": 1, "route": "Heron", "leaves": "9:00", "seats": 3}], "wait": 100}, south: {"json": [], "wait": 100}}
        (self.work / "answers.json").write_text(json.dumps(answers))
        (self.work / "steps.json").write_text(json.dumps({
            "one": [["tap", "North"], ["eventually", "1 sailings", "500"]],
            "both": [["tap", "North"], ["tap", "South"], ["eventually", "No sailings today", "500"]],
        }))
        source = [EXAMPLE / "Ferries.swift", "--responses", "answers.json", "--checks", "steps.json"]
        self.assertNotIn("orders", self.swift(*source))
        summary = self.swift(*source, "--orders", "12", status=1)
        results = self.results(summary)
        self.assertEqual((summary["scenarios"], summary["orders"], summary["order_draws"]), (24, [1, 12], 11))
        self.assertTrue(all(result["ok"] for result in results if result["name"] == "one"))
        both = {result["order"]: result for result in results if result["name"] == "both"}
        self.assertTrue(both[1]["ok"])
        self.assertEqual({order for order, result in both.items() if not result["ok"]},
                         {order for order, result in both.items() if result.get("first_answers") == [south]})
        failed = summary["first_failure"]
        for _ in range(3):
            again = self.swift(*source, "--order", failed["order"], status=1)
            self.assertEqual(self.trace(again, again["first_failure"]), self.trace(summary, failed))
        text = self.command(ROOT / "vphone", "swift", *source, "--orders", "12", status=1)
        self.assertIn(f"Repeat it with --order {failed['order']}\n", text)

    def test_orders_say_when_there_was_nothing_to_draw(self):
        text = self.command(ROOT / "vphone", "swift", *self.example, "--checks", EXAMPLE / "checks.json", "--orders", "3")
        self.assertIn("No two answers were due together", text)

    @unittest.skipUnless(platform.machine() in ("x86_64", "aarch64"), "packing needs x86-64 or Arm64 Linux")
    def test_pack_keeps_its_answers(self):
        self.swift(*self.example, "--checks", EXAMPLE / "checks.json", "--pack", "app.tar.xz")
        self.command("tar", "xf", "app.tar.xz")
        runner = self.work / "vphone-check/run"
        self.assertEqual(json.loads(self.command(runner, "--json", "--repeat", "4"))["failed"], 0)
        steps = '["tap","North"]\n["expect","2 sailings"]\n'
        for mode in ([], ["--live"]):
            replies = self.command(runner, "explore", *mode, data=steps).splitlines()
            self.assertEqual(len(replies), 3)
        sessions = '[1,1,["tap","North"]]\n[1,2,["expect","2 sailings"]]\n'
        with subprocess.Popen([runner, "explore", "--live", "--sessions", "1", "--compact"], cwd=self.work, env=self.env,
                              stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as app:
            app.stdout.readline()
            for line in sessions.splitlines(True):
                app.stdin.write(line)
                app.stdin.flush()
                self.assertTrue(json.loads(app.stdout.readline())["ok"])
            app.stdin.close()
            self.assertEqual(app.wait(10), 0)

    def test_explore_reports_and_records(self):
        copy = shutil.copytree(EXAMPLE, self.work / "app")
        steps = '["tap","West"]\n["tap","Show notice"]\n["eventually","Bring a coat","2000"]\n'
        plain, live = (
            [json.loads(line) for line in self.command(
                ROOT / "vphone", "swift", "explore", copy / "Ferries.swift", "--responses", copy / "responses.json",
                *mode, "--record", f"{name}.json", data=steps).splitlines()]
            for name, mode in (("plain", []), ("live", ["--live", "--verify", "verified"]))
        )
        for reply in (*plain[:4], *live[:4]):
            reply.pop("waited_ms", None)
        self.assertEqual(plain[:4], live[:4])
        self.assertNotIn("unanswered", plain[0])
        self.assertEqual(plain[1]["unanswered"], [f"GET {API}/sailings?day=today&harbor=west"])
        self.assertTrue(live[-1]["ok"])
        self.assertEqual((self.work / "plain.json").read_text(), (self.work / "live.json").read_text())

        with subprocess.Popen([ROOT / "vphone", "swift", "explore", copy / "Ferries.swift", "--responses",
                               copy / "responses.json"], env=self.env, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                              text=True) as app:
            app.stdout.readline()
            (copy / "north.json").write_text("[]")
            app.stdin.write('["tap","North"]\n')
            app.stdin.close()
            self.assertIn("Stale input", json.loads(app.stdout.readline())["error"])

    def test_xcode_project_with_resources(self):
        project = shutil.copytree(ROOT / "tests/fixtures/ResourceApp", self.work / "birds")
        (self.work / "answers.json").write_text('{"GET https://weather.invalid/marsh": {"text": "Fog"}}')
        (self.work / "steps.json").write_text('{"fog": [["tap", "Check weather"], ["expect", "Fog"], ["expect", "Bird log"]]}')
        summary = self.swift(project / "Bird Log.xcodeproj", "--responses", "answers.json", "--checks", "steps.json")
        self.assertEqual((summary["resources"]["images"], summary["resources"]["responses"]), (3, 1))

    def test_preview_rebuilds_when_a_body_changes(self):
        app = shutil.copytree(EXAMPLE, self.work / "app")
        with subprocess.Popen([ROOT / "swift-host/preview", app / "Ferries.swift", "--responses", app / "responses.json",
                               "--watch"], env=self.env, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True) as server:
            try:
                origin = server.stdout.readline().strip().rstrip("/")

                def tap():
                    client = http.client.HTTPConnection(origin.removeprefix("http://"), timeout=90)
                    client.request("GET", "/initial")
                    revision = json.loads(client.getresponse().read())["revision"]
                    client.request("POST", "/frame", '[["tap", "North"]]', {
                        "Origin": origin, "Content-Type": "application/json", "X-Revision": revision})
                    reply = json.loads(client.getresponse().read())
                    client.close()
                    return [item["title"] for item in reply["items"]]

                self.assertIn("2 sailings", tap())
                (app / "north.json").write_text("[]")
                self.assertIn("No sailings today", tap())
            finally:
                server.terminate()

    def test_ways_to_load(self):
        summary = self.probe({
            "shared": [["enter", "URL", "https://one.example/a"], ["tap", "Get"], ["expect", "200 first A"]],
            "own session": [["enter", "URL", "https://one.example/a"], ["tap", "Get alone"], ["expect", "200 first A"]],
            "status": [["enter", "URL", "https://one.example/missing"], ["tap", "Get"], ["expect", "404 - "]],
            "queues": [["tap", "Background"], ["expect", "hopped A"]],
            "delegate": [["tap", "Collect"], ["expect", "collected A"]],
            "no request": [["tap", "Later"], ["expect", "queued"], ["tap", "Timer"], ["expect", "timer"]],
            "blocked main thread": [["tap", "Block"], ["expect", "A"]],
            "cancelled": [["tap", "Cancel"], ["expect", "error -999"]],
            "delays add up": [["tap", "Chain"], ["eventually", "three slow answers", "900"]],
            "together": [["tap", "Together"], ["expect", "A"], ["expect", "B"], ["expect", "C"]],
        }, "--repeat", "20", "--jobs", "8")
        self.assertNotIn("unanswered", summary)
        orders = {tuple(titles(self.trace(summary, result)["frames"][-1]["tree"]))[:4]
                  for result in self.results(summary) if result["name"] == "together"}
        self.assertEqual(orders, {("Ready", "A", "B", "C")})

    def test_combine_publishers_and_clock(self):
        (self.work / "Finder.swift").write_text(COMBINE)
        (self.work / "answers.json").write_text(json.dumps(ANSWERS))
        (self.work / "steps.json").write_text(json.dumps({
            "load": [["tap", "Load"], ["expect", "A"], ["tap", "Miss"], ["expect", "error -1003"]],
            "search": [["enter", "Query", "o"], ["enter", "Query", "os"], ["expect", "Idle"], ["eventually", "Idle any", "200"]],
            "race": [["tap", "Race"], ["eventually", "beforeSafter", "1000"]],
        }))
        summary = self.swift("Finder.swift", "--view", "Finder", "--responses", "answers.json", "--checks", "steps.json",
                             "--repeat", "20", "--jobs", "8")
        self.assertEqual(summary["unanswered"], ["GET https://one.example/nowhere"])

    def test_what_is_not_supported_says_so(self):
        steps = {
            "too short": [["tap", "Chain"], ["eventually", "three slow answers", "899"]],
            "forever": [["tap", "Forever"], ["expect", "Ready"]],
            "download": [["tap", "Download"], ["expect", "error -1003"]],
        }
        short, forever, download = self.results(self.probe(steps, status=1))
        self.assertIn("timed out after 899 ms", short["error"])
        self.assertIn("never settles", forever["error"])
        self.assertTrue(download["ok"])
        self.assertEqual(download["unanswered"],
                         ["GET https://one.example/a (a download, which --responses does not support)"])

    def test_urls_compare_the_same_in_the_app_and_the_file(self):
        urls = {
            "HTTPS://One.Example:443/x?b=2&a=1&a=0#top": "https://one.example/x?a=0&a=1&b=2",
            "http://one.example:80": "http://one.example/",
            "http://one.example:8080/?": "http://one.example:8080/",
            "https://user:pass@one.example/%7Eme/a%20b?q=%26&flag&": "https://one.example/%7Eme/a%20b?&flag&q=%26",
            "https://[::1]:9/x?date=2026-12-27T00:00:00Z": "https://[::1]:9/x?date=2026-12-27T00:00:00Z",
        }
        for url in urls.values():
            self.assertEqual(responses.request_key(f"GET {url}"), f"GET {url}")
        steps = {url: [["enter", "URL", url], ["tap", "Get"], ["expect", "error -1003"]] for url in urls}
        found = {r["name"]: r["unanswered"] for r in self.results(self.probe(steps))}
        self.assertEqual(found, {url: [f"GET {name}"] for url, name in urls.items()})
        answers = {f"GET {name}": {"text": name} for name in urls.values()} | ANSWERS
        steps = {url: [["enter", "URL", url], ["tap", "Get"], ["expect", f"200 - {name}"]] for url, name in urls.items()}
        steps["any"] = [["enter", "URL", "https://one.example/any?now=1"], ["tap", "Get"], ["expect", "200 - any"],
                        ["enter", "URL", "https://one.example/any"], ["tap", "Get"], ["expect", "200 - any"]]
        self.probe(steps, answers=answers)

    def test_nothing_connects(self):
        hits = []

        class Server(http.server.BaseHTTPRequestHandler):
            def do_GET(self):
                hits.append(self.path)
                self.send_response(200)
                self.end_headers()

            def log_message(self, *args):
                pass

        with http.server.ThreadingHTTPServer(("127.0.0.1", 0), Server) as server:
            threading.Thread(target=server.serve_forever, daemon=True).start()
            url = f"http://127.0.0.1:{server.server_port}/x"
            self.probe({"local": [["enter", "URL", url], ["tap", "Get"], ["tap", "Get alone"], ["expect", "error -1003"]]})
            server.shutdown()
        self.assertEqual(hits, [])


class ResponsesFile(Case):
    def compile(self, table):
        path = self.work / "answers.json"
        path.write_text(table if isinstance(table, str) else json.dumps(table))
        bundle = Path(tempfile.mkdtemp(dir=self.work))
        return responses.compile_responses(path, bundle), bundle

    def test_bodies(self):
        (self.work / "deep").mkdir()
        (self.work / "deep/a.bin").write_bytes(b"\x00\xff")
        count, bundle = self.compile({"GET https://x.example": [{"file": "deep/a.bin"}, {"text": "é"}], "POST http://x.example/": {}})
        self.assertEqual(count, 2)
        table = json.loads((bundle / "vphone-responses.json").read_text())
        bodies = [(bundle / "vphone-responses" / a["body"]).read_bytes() for e in table for a in e["answers"]]
        self.assertEqual(bodies, [b"\x00\xff", "é".encode(), b""])

    def test_bodies_stay_in_the_folder(self):
        outside = self.base / "secret.txt"
        outside.write_text("secret")
        (self.work / "link.txt").symlink_to(outside)
        (self.work / "folder").symlink_to(self.base)
        os.mkfifo(self.work / "pipe")
        for name, message in (("../secret.txt", "inside the folder"), (str(outside), "inside the folder"), ("a/../b", "inside"),
                              ("link.txt", "symlink"), ("folder/secret.txt", "symlink"), ("gone.json", "missing file"),
                              ("pipe", "regular file"), (".", "inside"), ("", "inside"), (7, "unsafe")):
            with self.subTest(name=name), self.assertRaisesRegex(ValueError, message):
                self.compile({"GET https://x.example/": {"file": name}})
        (self.work / "alias.json").symlink_to(self.work / "answers.json")
        with self.assertRaisesRegex(ValueError, "symlink"):
            responses.load(self.work / "alias.json")

    def test_mistakes_name_the_entry(self):
        good = "GET https://x.example/"
        for table, message in (
            ("{", "answers.json"), ("[]", "expected an object"), ({}, "expected an object"), ("[" * 100000, "answers.json"),
            (f'{{"{good}": {{}}, "{good}": {{}}}}', "listed twice"),
            ({good: {}, "GET HTTPS://X.example:443": {}}, "listed twice"),
            ({"https://x.example/": {}}, "start with the method"), ({"GET /items": {}}, "http or https"),
            ({"GET ftp://x.example/": {}}, "http or https"), ({"GET https://x.example/a b": {}}, "percent-encoded"),
            ({"GET https://x.example/#a": {}}, "fragment"), ({good: []}, "expected an object"),
            ({good: {"body": "x"}}, "only error, file"), ({good: {"text": "a", "json": 1}}, "only one of"),
            ({good: {"text": 1}}, "needs a string"), ({good: {"status": 99}}, "200 to 599"), ({good: {"status": True}}, "200 to 599"),
            ({good: {"wait": -1}}, "milliseconds"), ({good: {"wait": 60001}}, "milliseconds"),
            ({good: {"error": "oops"}}, "Use one of badServerResponse"), ({good: {"error": "timedOut", "text": ""}}, "only with wait"),
            ({good: {"headers": {"a b": "c"}}}, "invalid header"), ({good: {"headers": {"a": "b\r\nc"}}}, "invalid header"),
            ({good: {"status": 401, "headers": {"WWW-Authenticate": "Basic"}}}, "not supported"),
        ):
            with self.subTest(table=str(table)[:60]), self.assertRaisesRegex(ValueError, message):
                self.compile(table)
        with patch.object(responses, "TOTAL_LIMIT", 1), self.assertRaisesRegex(ValueError, "more than"):
            self.compile({good: {"text": "ab"}})

    def test_the_command_stops_before_building(self):
        (self.work / "steps.json").write_text('{"a": [["expect", "a"]]}')
        (self.work / "bad.json").write_text('{"GET https://x.example/": {"file": "../secret"}}')
        with patch.dict(self.env, PATH="/usr/bin:/bin"):
            summary = self.swift(self.base / "Probe.swift", "--view", "Root", "--responses", "bad.json",
                                 "--checks", "steps.json", status=2)
            result = subprocess.run([ROOT / "vphone", "swift", self.base / "Probe.swift", "--view", "Root", "--checks", "steps.json", "--engine", "web",
                                     "--responses", "bad.json"], cwd=self.work, env=self.env, capture_output=True, text=True)
        self.assertEqual(result.returncode, 2)
        self.assertIn("bad.json, GET https://x.example/: '../secret' must stay inside", result.stderr)
        self.assertIn("bad.json, GET https://x.example/: '../secret' must stay inside", summary["error"])


if __name__ == "__main__":
    unittest.main()
