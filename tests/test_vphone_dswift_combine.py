"""Run apps that import Combine through the Linux Swift host."""

import json
import os
import runpy
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SEARCH = r"""
import Combine
import SwiftUI

final class Search: ObservableObject {
    @Published var query = ""
    @Published private(set) var results: [String] = []
    @Published private(set) var log: [String] = []
    private var cancellables = Set<AnyCancellable>()

    init() {
        $query
            .dropFirst()
            .debounce(for: .milliseconds(300), scheduler: DispatchQueue.main)
            .removeDuplicates()
            .map { text in ["Oslo", "Osaka", "Lima"].filter { $0.hasPrefix(text) } }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                self?.results = $0
                self?.log.append("search")
            }
            .store(in: &cancellables)
    }
}

@main struct SearchApp: App {
    var body: some Scene { WindowGroup { SearchView() } }
}

struct SearchView: View {
    @StateObject private var search = Search()
    @State private var ticks = 0
    @State private var heard = "nothing"
    @State private var showing = true
    private let timer = Timer.publish(every: 0.25, on: .main, in: .common).autoconnect()
    static let ping = Notification.Name("ping")

    var body: some View {
        VStack {
            Text("Ticks \(ticks)")
            Text("Heard \(heard)")
            Text("Results \(search.results.joined(separator: ","))")
            Text("Searches \(search.log.count)")
            Button("O") { search.query = "O" }
            Button("Os then Osl") { search.query = "Os"; search.query = "Osl" }
            Button("Ping") { NotificationCenter.default.post(name: Self.ping, object: "hello") }
            Button("Hide") { showing.toggle() }
            if showing {
                Text("Listener")
                    .onReceive(NotificationCenter.default.publisher(for: Self.ping)) { heard = $0.object as? String ?? "?" }
            }
        }
        .onReceive(timer) { _ in ticks += 1 }
    }
}
"""
ORDER = r"""
import Combine
import SwiftUI

final class Settings: ObservableObject {
    @Published var volume = 1
}
struct Broken: Error {}

func record(_ run: (@escaping (String) -> Void) -> Void) -> String {
    var lines: [String] = []
    run { lines.append($0) }
    return lines.joined(separator: " ")
}
extension Publisher {
    func log(_ name: String, _ write: @escaping (String) -> Void) -> AnyCancellable {
        sink(receiveCompletion: { completion in
            if case .failure = completion { write("\(name):failed") } else { write("\(name):finished") }
        }, receiveValue: { write("\(name)=\($0)") })
    }
}

struct Order: View {
    let willChange = record { write in
        let settings = Settings()
        let change = settings.objectWillChange.sink { write("change@\(settings.volume)") }
        let value = settings.$volume.sink { write("\($0)@\(settings.volume)") }
        settings.volume = 2
        write("set@\(settings.volume)")
        change.cancel()
        settings.volume = 3
        value.cancel()
        settings.volume = 4
    }
    let subject = record { write in
        let subject = PassthroughSubject<Int, Broken>()
        let first = subject.log("a", write)
        let second = subject.log("b", write)
        subject.send(1)
        first.cancel()
        subject.send(2)
        subject.send(completion: .failure(Broken()))
        subject.send(3)
        subject.log("late", write).cancel()
        second.cancel()
    }
    let released = record { write in
        let subject = CurrentValueSubject<Int, Never>(1)
        do {
            var bag = Set<AnyCancellable>()
            subject.log("kept", write).store(in: &bag)
            withExtendedLifetime(bag) { subject.value = 2 }
        }
        subject.value = 3
        write("stored=\(subject.value)")
    }
    let joined = record { write in
        let left = PassthroughSubject<Int, Never>(), right = PassthroughSubject<String, Never>()
        let all = [
            left.combineLatest(right).map { "\($0)\($1)" }.log("latest", write),
            left.zip(right).map { "\($0)\($1)" }.log("zip", write),
            left.map(String.init).merge(with: right).log("merge", write),
        ]
        left.send(1); left.send(2); right.send("a"); right.send("b")
        left.send(completion: .finished)
        right.send(completion: .finished)
        all.forEach { $0.cancel() }
    }
    let chains = record { write in
        _ = [3, 1, 4, 1, 5].publisher.filter { $0 > 1 }.scan(0, +).max().log("max", write)
        _ = [1, 2, 3].publisher.tryMap { if $0 == 2 { throw Broken() }; return $0 }
            .catch { _ in Just(99) }.log("caught", write)
        _ = [1, 2, 3, 4, 5].publisher.collect(2).log("pairs", write)
        _ = ["1", "x", "3"].publisher.compactMap(Int.init).flatMap { Array(repeating: $0, count: 2).publisher }
            .removeDuplicates().log("flat", write)
        _ = Future<Int, Broken> { $0(.success(7)) }.log("future", write)
    }
    let ended = record { write in
        _ = [1, 2].publisher.handleEvents(receiveOutput: { write("output=\($0)") }, receiveCancel: { write("cancel") })
            .prefix(1).log("got", write)
    }
    let retried = record { write in
        var attempts = 0
        _ = Deferred { () -> AnyPublisher<Int, Broken> in
            attempts += 1
            return attempts < 20_000 ? Fail(error: Broken()).eraseToAnyPublisher()
                : Just(attempts).setFailureType(to: Broken.self).eraseToAnyPublisher()
        }.retry(20_000).log("retry", write)
    }
    let demand = record { write in
        var subscription: (any Subscription)?
        let subscriber = AnySubscriber<Int, Never>(
            receiveSubscription: { subscription = $0 }, receiveValue: { write("\($0)"); return .none },
            receiveCompletion: { _ in write("done") })
        (1...4).publisher.subscribe(subscriber)
        write("idle")
        subscription?.request(.max(2))
        write("asked")
        subscription?.request(.unlimited)
        subscription?.request(.unlimited)
    }

    var body: some View {
        Text("willChange " + willChange)
        Text("subject " + subject)
        Text("released " + released)
        Text("joined " + joined)
        Text("chains " + chains)
        Text("ended " + ended)
        Text("retried " + retried)
        Text("demand " + demand)
    }
}
"""
ORDERED = [
    "willChange 1@1 change@1 2@1 set@2 3@2",
    "subject a=1 b=1 b=2 b:failed late:failed",
    "released kept=1 kept=2 stored=3",
    "joined merge=1 merge=2 latest=2a zip=1a merge=a latest=2b zip=2b merge=b zip:finished latest:finished merge:finished",
    "chains max=12 max:finished caught=1 caught=99 caught:finished pairs=[1, 2] pairs=[3, 4] pairs=[5] pairs:finished "
    "flat=1 flat=3 flat:finished future=7 future:finished",
    "ended output=1 got=1 cancel got:finished",
    "retried retry=20000 retry:finished",
    "demand idle 1 2 asked 3 4 done",
]
TIMING = r"""
import Combine
import SwiftUI

final class Timing: ObservableObject {
    @Published var log: [String] = []
    private var bag = Set<AnyCancellable>()
    private let start = DispatchQueue.main.now

    private func note(_ name: String) {
        let elapsed = start.distance(to: DispatchQueue.main.now).magnitude / 1_000_000
        log.append("\(name)@\(elapsed)")
    }

    init() {
        let input = PassthroughSubject<String, Never>()
        input.debounce(for: 0.05, scheduler: DispatchQueue.main).sink { [unowned self] in note("debounce-\($0)") }.store(in: &bag)
        input.throttle(for: 0.03, scheduler: RunLoop.main, latest: true)
            .sink { [unowned self] in note("throttle-\($0)") }.store(in: &bag)
        input.delay(for: .seconds(0.04), scheduler: DispatchQueue.main).sink { [unowned self] in note("delay-\($0)") }.store(in: &bag)
        Timer.publish(every: 0.02, on: .main, in: .common).autoconnect().prefix(3)
            .sink(receiveCompletion: { [unowned self] _ in note("end") }, receiveValue: { [unowned self] _ in note("tick") })
            .store(in: &bag)
        input.send("a")
        input.send("b")
    }
}

struct Clocked: View {
    @StateObject private var timing = Timing()
    var body: some View {
        Text(timing.log.joined(separator: " "))
        Text("\(timing.log.count) events")
    }
}
"""
TIMED = "throttle-b@0 tick@20 delay-a@40 delay-b@40 tick@40 debounce-b@50 tick@60 end@60"
RECEIVERS = r"""
import Combine
import SwiftUI

final class Counter: ObservableObject {
    @Published var count = 1
    let events = PassthroughSubject<Int, Never>()
}

struct Receivers: View {
    @StateObject private var counter = Counter()
    @State private var copy = 0
    @State private var seen = 0
    @State private var total = 0
    @State private var shown = true

    var body: some View {
        Text("Copy \(copy)")
        Text("Seen \(seen)")
        Text("Total \(total)")
        Button("Add") { counter.count += 1 }
        Button("Send") { counter.events.send(5) }
        Button("Toggle") { shown.toggle() }
        Text("Always").onReceive(counter.$count) { copy = $0; seen += 1 }
        if shown {
            Text("Shown").onReceive(counter.events) { total += $0 }.onReceive(counter.events) { total += $0 * 10 }
        }
    }
}
"""
RESTLESS = r"""
import Combine
import SwiftUI
struct Restless: View {
    @State private var count = 0
    var body: some View {
        Text("\(count)").onReceive(Just(count)) { count = $0 + 1 }
    }
}
"""
PRINTED = r"""
import Combine
import SwiftUI

struct Broken: Error {}
final class Lines: TextOutputStream {
    var all: [String] = []
    func write(_ text: String) { if text.contains(where: { $0 != "\n" }) { all.append(text) } }
}
typealias Printed = Publishers.Print<PassthroughSubject<Int, Broken>>

func fail(_ join: (Printed, Printed, Lines) -> AnyPublisher<String, Broken>) -> String {
    let lines = Lines(), left = PassthroughSubject<Int, Broken>(), right = PassthroughSubject<Int, Broken>()
    let watching = join(left.print("left", to: lines), right.print("right", to: lines), lines)
        .sink { _ in lines.write("ended") } receiveValue: { lines.write("got \($0)") }
    left.send(1)
    right.send(2)
    right.send(completion: .failure(Broken()))
    left.send(3)
    watching.cancel()
    return lines.all.drop { !$0.contains("error") }.joined(separator: ", ")
}
func log<P: Publisher>(_ make: (Publishers.Print<Publishers.Sequence<[Int], Never>>, Lines) -> P) -> String {
    let lines = Lines()
    make([1, 2].publisher.print("up", to: lines), lines)
        .sink { _ in lines.write("ended") } receiveValue: { lines.write("got \($0)") }.cancel()
    return lines.all.joined(separator: ", ")
}

struct PrintedView: View {
    let flatMapFails = fail { left, right, _ in left.flatMap { _ in right }.map(String.init).eraseToAnyPublisher() }
    let zipFails = fail { left, right, _ in left.zip(right).map { "\($0)" }.eraseToAnyPublisher() }
    let latestFails = fail { left, right, _ in left.combineLatest(right).map { "\($0)" }.eraseToAnyPublisher() }
    let mergeFails = fail { left, right, _ in left.merge(with: right).map(String.init).eraseToAnyPublisher() }
    let flatMap = log { up, lines in up.flatMap { Just($0 * 10) }.print("down", to: lines) }
    let dropFirst = log { up, _ in up.dropFirst() }
    let replaceEmpty = log { up, _ in up.replaceEmpty(with: 9) }
    let buffer: String = {
        let lines = Lines(), source = PassthroughSubject<Int, Broken>()
        var subscription: (any Subscription)?
        source.buffer(size: 5, prefetch: .byRequest, whenFull: .dropOldest).subscribe(AnySubscriber(
            receiveSubscription: { subscription = $0 }, receiveValue: { lines.write("\($0)"); return .none },
            receiveCompletion: { _ in lines.write("ended") }))
        source.send(1)
        source.send(completion: .finished)
        lines.write("asks for 1")
        subscription?.request(.max(1))
        lines.write("asks again")
        subscription?.request(.max(1))
        return lines.all.joined(separator: ", ")
    }()
    let times: String = {
        typealias Stride = DispatchQueue.SchedulerTimeType.Stride
        let time = DispatchQueue.SchedulerTimeType(DispatchTime(uptimeNanoseconds: 1_000_000))
        let far = time.distance(to: .init(.distantFuture)).magnitude
        return "\((Stride.seconds(4) * 3).magnitude) \((Stride.milliseconds(1500) * 0.5).magnitude) \(far == .max)"
    }()

    var body: some View {
        Text(flatMapFails)
        Text(zipFails)
        Text(latestFails)
        Text(mergeFails)
        Text(flatMap)
        Text(dropFirst)
        Text(replaceEmpty)
        Text(buffer)
        Text(times)
    }
}
"""
# Each line is what Apple's Combine printed for the same steps, in CombineEdges and CombineEdges2 of swiftui-reference.
APPLE_PRINTED = [
    "right: receive error: (Broken()), ended, left: receive value: (3)",
    "right: receive error: (Broken()), left: receive cancel, right: receive cancel, ended",
    "right: receive error: (Broken()), left: receive cancel, ended",
    "right: receive error: (Broken()), left: receive cancel, right: receive cancel, ended",
    "down: receive subscription: (FlatMap), down: request unlimited, up: receive subscription: ([1, 2]), "
    "up: request unlimited, up: receive value: (1), down: receive value: (10), got 10, up: receive value: (2), "
    "down: receive value: (20), got 20, up: receive finished, down: receive finished, ended",
    "up: receive subscription: ([1, 2]), up: request unlimited, up: receive value: (1), up: receive value: (2), got 2, "
    "up: receive finished, ended",
    "up: receive subscription: ([1, 2]), up: request unlimited, up: receive value: (1), got 1, up: receive value: (2), "
    "got 2, up: receive finished, ended, up: request unlimited",
    "asks for 1, 1, asks again, ended",
    "12000000000 750000000 true",
]
LATER = r"""
import Combine
import SwiftUI

final class Later: ObservableObject {
    @Published var log: [String] = []
    private var bag = Set<AnyCancellable>()

    func start() {
        let main = DispatchQueue.main
        let groups = PassthroughSubject<Int, Never>()
        groups.collect(.byTimeOrCount(main, .seconds(1), 2)).sink { [unowned self] in log.append("group \($0)") }.store(in: &bag)
        groups.send(1)
        groups.send(2)
        log.append("sent")
        let ended = PassthroughSubject<Int, Never>()
        let queued = ended.receive(on: main).map { [unowned self] in log.append("queued \($0)") }.sink { _ in }
        ended.send(3)
        ended.send(completion: .finished)
        queued.cancel()
        let quiet = PassthroughSubject<Int, Never>()
        quiet.debounce(for: 0.1, scheduler: RunLoop.main)
            .sink { [unowned self] _ in log.append("quiet ends") } receiveValue: { _ in }.store(in: &bag)
        quiet.send(completion: .finished)
    }
}

struct LaterView: View {
    @StateObject private var later = Later()
    var body: some View {
        Button("Start") { later.start() }
        Text(later.log.sorted().joined(separator: ", "))
        Text(later.log.first ?? "nothing")
        Text("\(later.log.count) lines")
    }
}
"""
LOOPS = r"""
import Combine
import SwiftUI

final class Model: ObservableObject {
    @Published var number = 0
    let sent = PassthroughSubject<Int, Never>()
}
@MainActor var lines: [String] = []

struct Loops: View {
    @StateObject private var model = Model()
    @State private var draft = "a1b2"
    @State private var hidden = 0
    @State private var shown = 0

    var body: some View {
        VStack {
            Text("Draft \(draft)").onReceive(Just(draft)) { value in
                lines.append("draft \(value)")
                let digits = value.filter(\.isNumber)
                if digits != value { draft = digits }
            }
            Text("Shown \(shown)")
                .onReceive(Just(1)) { _ in hidden += 1; lines.append("hidden \(hidden)") }
                .onReceive([1, 2].publisher) { lines.append("sequence \($0)") }
            Text("Number \(model.number)")
                .onReceive(model.$number) { lines.append("number \($0) of \(model.number)") }
                .onReceive(model.sent) { value in
                    lines.append("sent \(value) begins")
                    if value < 2 { model.sent.send(value + 1) }
                    lines.append("sent \(value) ends")
                }
            Button("Letters") { draft = "9z8" }
            Button("Number") { model.number = 5; model.number = 6; lines.append("number ends") }
            Button("Send") { model.sent.send(1); lines.append("send ends") }
            Button("Report") { report = lines.joined(separator: ", "); lines = [] }
            Text(report)
        }
    }
    @State private var report = ""
}
"""


@unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
class CombineTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(cls.temp.cleanup)
        cls.root = Path(cls.temp.name)

    def run_app(self, name, source, suite, *args, status=0):
        (self.root / f"{name}.swift").write_text(source)
        (self.root / f"{name}.json").write_text(json.dumps(suite))
        with tempfile.TemporaryDirectory(dir=self.root) as output:
            result = subprocess.run(
                [ROOT / "swift-host/run", f"{name}.swift", *args, "--checks", f"{name}.json", "--output", f"{output}/out"],
                cwd=self.root, env=dict(os.environ, XDG_CACHE_HOME=str(self.root / "cache")),
                capture_output=True, text=True, timeout=300, check=False,
            )
            self.assertEqual(result.returncode, status, result.stderr + result.stdout)
            reply = json.loads(result.stdout)
            if status == 2:
                return reply["error"]
            report = json.loads(Path(output, "out/report.json").read_text())
            for case in report["results"]:
                path = Path(output, "out", case["directory"], "trace.json")
                case["texts"] = [
                    [node["title"] for node in frame["tree"] if node["kind"] == "text"]
                    for frame in json.loads(path.read_text())["frames"]
                ]
            return {case["name"]: case for case in report["results"]}

    def test_search_app(self):
        suite = {
            "debounce": [["tap", "O"], ["expect", "Searches 0"], ["tap", "Os then Osl"],
                         ["eventually", "Results Oslo", "2000"], ["expect", "Searches 1"], ["expect", "Ticks 1"]],
            "timer": [["eventually", "Ticks 3", "3000"]],
            "notification": [["tap", "Ping"], ["expect", "Heard hello"]],
            "gone": [["tap", "Hide"], ["tap", "Ping"], ["expect", "Heard nothing"],
                     ["tap", "Hide"], ["tap", "Ping"], ["expect", "Heard hello"]],
        }
        results = self.run_app("Search", SEARCH, suite)
        self.assertTrue(all(case["ok"] for case in results.values()))
        wrong = {"early": [["tap", "O"], ["expect", "Results Oslo,Osaka"]],
                 "never": [["tap", "O"], ["eventually", "Results Lima", "600"]]}
        results = self.run_app("Search", SEARCH, wrong, status=1)
        self.assertIn('expect "Results Oslo,Osaka"', results["early"]["error"])
        self.assertIn('eventually "Results Lima" timed out', results["never"]["error"])

    def test_order_completion_and_cancellation(self):
        steps = [["expect", line] for line in ORDERED]
        results = self.run_app("Order", ORDER, {"order": steps}, "--view", "Order")
        self.assertEqual(results["order"]["texts"], [ORDERED])

    def test_time_is_the_same_on_every_run(self):
        suite = {"timing": [["eventually", "8 events", "2000"]]}
        results = self.run_app("Timing", TIMING, suite, "--view", "Clocked", "--repeat", "20", "--jobs", "4")
        self.assertEqual(results["timing"]["texts"][-1][0], TIMED)

    def test_views_receive_while_on_screen(self):
        suite = {
            "published": [["expect", "Copy 1"], ["expect", "Seen 1"], ["tap", "Add"], ["expect", "Copy 2"],
                          ["tap", "Send"], ["expect", "Seen 2"]],
            "screen": [["tap", "Send"], ["expect", "Total 55"], ["tap", "Toggle"], ["tap", "Send"],
                       ["expect", "Total 55"], ["tap", "Toggle"], ["tap", "Send"], ["expect", "Total 110"]],
        }
        self.run_app("Receivers", RECEIVERS, suite, "--view", "Receivers")
        results = self.run_app("Restless", RESTLESS, {"loop": [["expect", "1"]]}, "--view", "Restless", status=1)
        self.assertIn("never settles", results["loop"]["error"])

    def test_prints_what_apple_prints(self):
        steps = [["expect", line] for line in APPLE_PRINTED]
        results = self.run_app("Printed", PRINTED, {"printed": steps}, "--view", "PrintedView")
        self.assertEqual(results["printed"]["texts"], [APPLE_PRINTED])

    def test_work_waits_for_its_scheduler(self):
        suite = {"later": [["tap", "Start"], ["expect", "sent"], ["eventually", "4 lines", "2000"],
                           ["expect", "sent"], ["expect", "group [1, 2], queued 3, quiet ends, sent"]]}
        self.run_app("Later", LATER, suite, "--view", "LaterView")

    def test_receive_actions_run_in_apples_order(self):
        steps = [["expect", "Draft 12"], ["tap", "Report"],
                 ["expect", "number 0 of 0, hidden 1, sequence 1, sequence 2, draft a1b2, hidden 2, sequence 1, sequence 2, draft 12"],
                 ["tap", "Number"], ["tap", "Report"],
                 ["expect", "hidden 3, sequence 1, sequence 2, draft 12, number ends, number 5 of 6, number 6 of 6, "
                            "hidden 4, sequence 1, sequence 2, draft 12"],
                 ["tap", "Send"], ["tap", "Report"],
                 ["expect", "hidden 5, sequence 1, sequence 2, draft 12, send ends, sent 1 begins, sent 1 ends, "
                            "sent 2 begins, sent 2 ends"],
                 ["tap", "Letters"], ["expect", "Draft 98"]]
        self.run_app("Loops", LOOPS, {"loops": steps}, "--view", "Loops")

    def test_first_values_come_before_most_appearances(self):
        """The order is that of a recording from iOS 27.2."""
        source = """import Combine
import SwiftUI
@MainActor let log = Log()
final class Log { var lines: [String] = [] }
@MainActor func note(_ line: String) { log.lines.append(line) }
struct Own: View {
    var body: some View { Text("own").onAppear { note("own appear") }.onReceive(Just(0)) { _ in note("own receive") } }
}
struct Places: View {
    @State private var count = 0
    var body: some View {
        VStack {
            Text("a").onReceive(Just(0)) { _ in note("a receive") }.onAppear { note("a appear") }
            Text("b").onAppear { note("b appear") }.onReceive(Just(0)) { _ in note("b receive") }
            Text("d").onChange(of: count, initial: true) { note("d change") }.onReceive(Just(0)) { _ in note("d receive") }
            VStack { Text("f") }.onAppear { note("f appear") }.onReceive(Just(0)) { _ in note("f receive") }
            Own()
            if count >= 0 { Text("g").onAppear { note("g appear") }.onReceive(Just(0)) { _ in note("g receive") } }
            Button("Add") { log.lines = []; count += 1 }
            Report()
        }
        .onAppear { note("root appear") }
        .onReceive(Just(0)) { _ in note("root receive") }
    }
}
struct Report: View {
    @State private var text = "none"
    var body: some View { Button("Report") { text = log.lines.joined(separator: ", ") }; Text(text) }
}
"""
        steps = [["tap", "Report"],
                 ["expect", "own receive, f receive, d receive, b receive, a receive, root appear, root receive, g receive, "
                            "g appear, own appear, f appear, d change, b appear, a appear"],
                 ["tap", "Add"], ["tap", "Report"],
                 ["expect", "f receive, d change, d receive, b receive, a receive, root receive"]]
        self.run_app("Places", source, {"places": steps}, "--view", "Places")

    def test_combine_names_need_the_import(self):
        source = SEARCH.replace("import Combine\n", "")
        error = self.run_app("Missing", source, {"app": [["expect", "Ticks 0"]]}, status=2)
        self.assertIn("AnyCancellable", error)

    def test_receive_without_importing_combine(self):
        source = '''import SwiftUI
final class Model: ObservableObject { @Published var count = 1 }
struct Copying: View {
    @StateObject private var model = Model()
    @State private var copy = 0
    var body: some View {
        Button("Add") { model.count += 1 }
        Text("Copy \\(copy)").onReceive(model.$count) { copy = $0 }
    }
}
'''
        self.run_app("Copying", source, {"copy": [["tap", "Add"], ["expect", "Copy 2"]]}, "--view", "Copying")

    def test_requests_fail_offline(self):
        source = '''import Combine
import SwiftUI
final class Loader: ObservableObject {
    @Published var status = "idle"
    private var request: AnyCancellable?
    func load() {
        status = "loading"
        request = URLSession.shared.dataTaskPublisher(for: URL(string: "https://example.com")!)
            .map(\\.data.count).receive(on: DispatchQueue.main)
            .sink(receiveCompletion: { [weak self] in
                if case .failure(let error) = $0 { self?.status = "failed \\(error is URLError)" }
            }, receiveValue: { [weak self] in self?.status = "got \\($0)" })
    }
}
struct Loading: View {
    @StateObject private var loader = Loader()
    var body: some View { Text(loader.status); Button("Load") { loader.load() } }
}
'''
        suite = {"load": [["tap", "Load"], ["expect", "loading"], ["eventually", "failed true", "5000"]]}
        self.run_app("Loading", source, suite, "--view", "Loading")

    def test_foundation_offers_the_model_names(self):
        model = self.root / "Model.swift"
        model.write_text("import Foundation\nfinal class Model: ObservableObject { @Published var count = 1 }\n")
        source = '''import SwiftUI
struct Counting: View {
    @StateObject private var model = Model()
    var body: some View { Button("Count \\(model.count)") { model.count += 1 } }
}
'''
        suite = {"count": [["tap", "Count 1"], ["expect", "Count 2"]]}
        self.run_app("Counting", source, suite, "Model.swift", "--view", "Counting")

    def test_foundation_offers_observable_models(self):
        model = self.root / "Model.swift"
        model.write_text("import Foundation\n@Observable final class Model { var count = 1 }\n")
        source = '''import SwiftUI
struct Counting: View {
    @State private var model = Model()
    var body: some View { Button("Count \\(model.count)") { model.count += 1 } }
}
'''
        suite = {"count": [["tap", "Count 1"], ["expect", "Count 2"]]}
        self.run_app("Counting", source, suite, "Model.swift", "--view", "Counting")

    def test_other_apps_build_only_the_core(self):
        host = str(ROOT / "swift-host")
        sys.path.insert(0, host)
        self.addCleanup(sys.path.remove, host)
        files = runpy.run_path(f"{host}/run")["combine_sources"]
        self.assertEqual([p.name for p in files(b"import SwiftUI")], ["Core.swift"])
        self.assertNotIn("Networking.swift", [p.name for p in files(b"import Combine")])
        self.assertIn("Clock.swift", [p.name for p in files(b"import SwiftUI\nText(title).onReceive(model.$title) {}")])
        self.assertIn("Networking.swift", [p.name for p in files(b"import Combine\nsession.dataTaskPublisher(for: url)")])


if __name__ == "__main__":
    unittest.main()
