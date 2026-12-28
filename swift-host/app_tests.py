"""Build an app's own unit tests into the app and run them there. `./run --tests PLAN` uses this for `vphone swift test`."""

import hashlib
import json
import os
import re
import select
import signal
import subprocess
import time
from pathlib import Path

from support import COMMENT_OR_STRING, Support

RUNNER = Path(__file__).resolve().parent / "testing/Runner.swift"
NAMES = RUNNER.with_name("VPhoneXCTest.swift")
TESTING = re.compile(rb"^\s*(?:@\w+\s+)*import\s+Testing\b", re.M)
VOID = ("()", "Void", "")
FIXTURE = re.compile(r"(@MainActor\s+)?\boverride\s+(?:class\s+)?func\s+(?:setUp|tearDown)(?:WithError)?\s*\(\s*\)\s*(throws\s*)?(?=\{)")


class Target:
    """One test target: its Swift files and how its project compiles them."""

    def __init__(self, given):
        self.name, self.module, self.conditions = given["name"], given["module"], given["conditions"]
        self.sources = [Path(path) for path in given["sources"]]
        self.language = ["-swift-version", given["swift_version"]]
        if given["default_isolation"] != "nonisolated":
            self.language += ["-default-isolation", given["default_isolation"]]
        self.support = Support(self.sources)
        for path in self.sources:
            text = self.support.rewritten.get(path) or path.read_text(encoding="utf-8", errors="replace")
            if (new := on_main(text, given["default_isolation"] == "MainActor")) != text:
                self.support.rewritten[path] = new


class Tests:
    def __init__(self, plan):
        given = json.loads(plan.read_text())
        self.module, self.conditions = given["module"], given["conditions"]
        self.targets = [Target(target) for target in given["targets"]]
        self.swift_testing = any(map(TESTING.search, self.texts()))

    def texts(self):
        return [path.read_bytes() for target in self.targets for path in target.sources]

    def app_flags(self):
        """Xcode tests a Debug build. The app keeps its own start under another name, because the tests start it."""
        return ["-Onone", "-enable-testing", "-module-name", self.module, *defines(self.conditions),
                "-Xfrontend", "-entry-point-function-name", "-Xfrontend", "vphone_app_main"]

    def identity(self):
        files = [path for target in self.targets for path in target.sources]
        return [self.module, self.conditions, [[target.name, target.module, target.conditions, target.language] for target in self.targets],
                [(str(path), hashlib.sha256(path.read_bytes()).hexdigest()) for path in [RUNNER, NAMES, Path(__file__), *files]]]

    def compile(self, run, compiler, flags, includes, names, modules, cache, tmp, combine):
        """Compile each target and the runner. Return their objects. A target that doesn't compile leaves the others to run."""
        objects, listed, files = [], [], []
        for number, target in enumerate(self.targets):
            work = tmp / f"tests-{number}"
            work.mkdir()
            record = {"name": target.name, "module": target.module, "files": len(target.sources), "tests": []}
            listed.append(record)
            inputs = [*target.sources, NAMES]
            if joined := target.support.core_data(run, compiler, cache, work):
                inputs.append(joined[0])
            try:
                run([*flags, "-Onone", "-wmo", "-enable-testing", "-module-name", target.module, *target.language, *defines(target.conditions),
                     *names, *target.support.flags, *target.support.overlay(work), *includes, "-I", modules, *inputs,
                     "-emit-module", "-emit-module-path", modules / f"{target.module}.swiftmodule",
                     "-emit-symbol-graph", "-emit-symbol-graph-dir", work, "-symbol-graph-minimum-access-level", "internal",
                     "-emit-object", "-o", work / "tests.o"])
            except ValueError as error:
                record["error"] = str(error)
                continue
            objects.append(work / "tests.o")
            record["tests"] = find(json.loads((work / f"{target.module}.symbols.json").read_text()), target.module)
            files.append(work / f"Listed{number}.swift")
            files[-1].write_text(listing(number, target.module, record["tests"]))
        if not objects:
            raise ValueError("\n".join(f"test target {record['name']!r} does not compile: {record['error']}" for record in listed))
        numbers = [path.stem.removeprefix("Listed") for path in files]
        files.append(tmp / "AllTests.swift")
        files[-1].write_text("import XCTest\n@MainActor func allTests() -> [(String, XCTestCaseEntry)] {\n    "
                             + " + ".join(f"tests{number}()" for number in numbers) + "\n}\n")
        run([*flags, "-Onone", "-wmo", "-suppress-warnings", "-swift-version", "5", "-module-name", "VPhoneTestRunner", *includes, "-I", modules,
             *defines([*(["VPHONE_COMBINE"] if combine else []), *(["VPHONE_SWIFT_TESTING"] if self.swift_testing else [])]),
             RUNNER, *files, "-emit-object", "-o", tmp / "runner.o"])
        (tmp / "tests.json").write_text(json.dumps({"targets": listed, "swift_testing": self.swift_testing}))
        return [*objects, tmp / "runner.o", "-lXCTest", *(["-lTesting"] if self.swift_testing else [])]


def on_main(text, isolated=False):
    """Apple lets setUp and tearDown of a @MainActor class use the class's own properties. XCTest on Linux declares them outside
    every actor, so their bodies say that they run on the main thread, which they do. No edit moves a line."""
    masked = re.sub(COMMENT_OR_STRING, lambda match: re.sub(r"[^\n]", " ", match[0]), text, flags=re.S)
    fixtures = {match.end(): match for match in FIXTURE.finditer(masked)}
    edits, around, head = [], [], 0
    for mark in re.finditer(r"[{};]", masked):
        at = mark.start()
        if mark[0] == "{":
            before = masked[head:at]
            on = around[-1][0] if around else isolated
            if re.search(r"\b(?:class|extension)\s+(?!func\b|var\b|let\b)\w", before):
                on = "@MainActor" in before or (isolated and "nonisolated" not in before)
            match = fixtures.get(at)
            wrapped = match and (match[1] or on and not re.search(r"\bnonisolated\b", before))
            if wrapped:
                if match[1]:
                    edits.append((match.start(1), match.end(1), re.sub(r"\S", " ", match[1])))
                edits.append((at + 1, at + 1, f" {'try ' if match[2] else ''}MainActor.assumeIsolated {{ () {'throws ' if match[2] else ''}-> Void in"))
            around.append((on, wrapped))
        elif mark[0] == "}" and around and around.pop()[1]:
            edits.append((at, at, "} "))
        head = mark.end()
    parts, end = [], 0
    for start, stop, new in sorted(edits):
        parts += [text[end:start], new]
        end = stop
    return "".join([*parts, text[end:]])


def defines(names):
    return [flag for name in names for flag in ("-D", name)]


def find(graph, module):
    """The XCTest methods that Xcode would run, from the compiler's own list of declarations. Subclasses inherit theirs."""
    classes, methods = {}, {}
    for symbol in graph["symbols"]:
        path, kind = symbol["pathComponents"], symbol["kind"]["identifier"]
        if kind == "swift.class" and "swiftGenerics" not in symbol:
            classes[symbol["identifier"]["precise"]] = ".".join(path)
        elif kind == "swift.method" and re.fullmatch(r"test\w*\(\)", path[-1]):
            signature = symbol.get("functionSignature", {})
            if "".join(part["spelling"] for part in signature.get("returns", [])) in VOID and "swiftGenerics" not in symbol:
                declared = "".join(part["spelling"] for part in symbol["declarationFragments"])
                place = symbol["location"]
                methods.setdefault(".".join(path[:-1]), {})[path[-1][:-2]] = {
                    "async": bool(re.search(r"\basync\b", declared.partition(path[-1])[2])),
                    "file": place["uri"].removeprefix("file://"), "line": place["position"]["line"] + 1}
    parents = {link["source"]: link["target"] for link in graph["relationships"] if link["kind"] == "inheritsFrom"}

    def inherited(identifier):
        if identifier == "s:6XCTest0A4CaseC":
            return {}
        if identifier not in classes or (above := inherited(parents.get(identifier))) is None:
            return None
        return {**above, **methods.get(classes[identifier], {})}

    found = {name: tests for identifier, name in classes.items() if (tests := inherited(identifier))}
    return [{"class": name, "test": test, "id": f"{module}.{name}/{test}", **found[name][test]} for name in sorted(found) for test in sorted(found[name])]


def listing(number, module, tests):
    """A file that names one target's tests. No other test module is visible in it, so equal class names don't meet."""
    lines = ["import XCTest", f"@testable import {module}", f"@MainActor func tests{number}() -> [(String, XCTestCaseEntry)] {{", "    var all: [(String, XCTestCaseEntry)] = []"]
    for name in dict.fromkeys(test["class"] for test in tests):
        lines.append(f"    all.append((\"{module}.{name}\", testCase([")
        for test in tests:
            if test["class"] == name:
                method = f"{name}.{test['test']}"
                lines.append(f"        (\"{test['test']}\", {f'asyncTest({method})' if test['async'] else method}),")
        lines.append(f"    ] as [(String, ({name}) -> () throws -> Void)])))")
    return "\n".join([*lines, "    return all", "}", ""])


class Run:
    """One pass over the tests. After a crash or a hang, the rest runs in a new process of the same app, as in Xcode."""

    def __init__(self, app, output, timeout):
        self.app, self.output, self.timeout = app, output, timeout
        built = json.loads((app.parent / "tests.json").read_text())
        self.targets, self.swift_testing = built["targets"], built["swift_testing"]
        self.tests = {test["id"]: dict(test, target=target["name"], failures=[]) for target in self.targets for test in target["tests"]}
        self.active, self.problem, self.launched, self.finished, self.serial = [], None, False, False, False

    def go(self):
        self.output.mkdir(parents=True)
        (self.output / "home").mkdir()
        while not self.finished:
            before = sum("status" in test for test in self.tests.values()), self.serial
            self.launched, self.active = False, []
            ending = self.process()
            if not self.launched:
                self.problem = self.problem or f"The app did not start: {ending}"
                break
            if self.finished:
                break
            if len(self.active) > 1 and not self.serial:
                self.serial = True  # Swift Testing ran these side by side. One at a time shows which of them it was.
                continue
            for name in self.active or [name for name, test in self.tests.items() if "status" not in test][:1]:
                self.fail(name, ending)
                self.end(name)
            if before == (sum("status" in test for test in self.tests.values()), self.serial):
                self.problem = f"The tests stopped: {ending}"
                break
        for test in self.tests.values():
            if "status" not in test:
                test.update(status="failed", failures=[{"message": f"Did not run. {self.problem or 'The tests ended early.'}"}])
        return list(self.tests.values())

    def process(self):
        """Run what is left. Return how the process ended."""
        done = self.output / "done.txt"
        done.write_text("".join(f"{name}\n" for name, test in self.tests.items() if "status" in test))
        home = str(self.output / "home")
        read, write = os.pipe()
        env = dict(os.environ, HOME=home, TMPDIR=home, XDG_CACHE_HOME=home, SWIFT_BACKTRACE="enable=no",
                   VPHONE_TESTS_EVENTS=str(write), VPHONE_TESTS_DONE=str(done), **({"VPHONE_TESTS_SERIAL": "1"} if self.serial else {}))
        with (self.output / "app.log").open("ab") as log, os.fdopen(read, "rb", buffering=0) as events:
            start = log.tell()
            process = subprocess.Popen([self.app], cwd=home, env=env, pass_fds=[write], stdin=subprocess.PIPE, stdout=log, stderr=log, start_new_session=True)
            os.close(write)
            try:
                process.stdin.write(b"[]")
                process.stdin.close()
                expired = self.follow(events)
            finally:
                if process.poll() is None:
                    if not (self.finished or expired):
                        try:
                            process.wait(1)
                        except subprocess.TimeoutExpired:
                            pass
                    try:
                        os.killpg(process.pid, signal.SIGKILL)
                    except ProcessLookupError:
                        pass
                process.wait()
        with (self.output / "app.log").open("rb") as log:
            log.seek(start)
            text = log.read().decode(errors="replace")
        self.reasons(text)
        if expired:
            return f"No progress for {self.timeout} s"
        why = [line.strip() for line in text.splitlines() if "Fatal error" in line or line.startswith("Error:")]
        code = process.returncode
        ended = f"The app crashed ({signal.Signals(-code).name})" if code < 0 else f"The app exited with {code}"
        return f"{ended}: {why[-1]}" if why else ended

    def follow(self, events):
        """Read events until the app closes the pipe. Return whether it stopped making progress instead."""
        rest = b""
        while True:
            if not select.select([events], [], [], self.timeout)[0]:
                return True
            data = events.read(1 << 16)
            if not data:
                return False
            *lines, rest = (rest + data).split(b"\n")
            for line in lines:
                if line:
                    self.take(json.loads(line))
            if self.finished:
                return False

    def take(self, event):
        kind = event.get("event")
        if kind is None:
            return self.take_swift_testing(event)
        if kind in ("launched", "finished"):
            setattr(self, kind, True)
        elif kind == "problem":
            self.problem = f"The app did not start: {event['message']}"
        elif kind == "started":
            self.active.append(event["test"])
        elif kind == "failed":
            self.fail(event["test"], event["message"], event["file"], event["line"])
        else:
            self.end(event["test"], event["skipped"], event["seconds"])

    def take_swift_testing(self, event):
        """Swift Testing writes its own events. See Documentation/ABI/JSON.md in swift-testing."""
        payload = event["payload"]
        if event["kind"] == "test":
            if payload["kind"] == "function":
                place, name = payload["sourceLocation"], payload["id"]
                module, _, rest = name.partition(".")
                target = next((target["name"] for target in self.targets if target["module"] == module), module)
                self.tests.setdefault(name, {"id": name, "test": payload.get("displayName") or payload["name"], "target": target, "failures": [],
                                             "class": rest.rpartition("/" + payload["name"])[0],
                                             "file": place.get("_filePath") or place.get("filePath"), "line": place["line"]})
            return
        name, kind = payload.get("testID"), payload["kind"]
        if name not in self.tests:
            return
        if kind == "testStarted":
            self.active.append(name)
            self.tests[name]["began"] = payload["instant"]["absolute"]
        elif kind == "issueRecorded" and not payload["issue"].get("isKnown") and payload["issue"].get("severity", "error") == "error":
            place = payload["issue"].get("sourceLocation") or {}
            self.fail(name, "\n".join(message["text"] for message in payload["messages"]), place.get("_filePath") or place.get("filePath"), place.get("line"))
        elif kind == "testSkipped":
            why = " ".join(message["text"] for message in payload["messages"]).partition(" skipped: ")[2]
            self.tests[name]["reason"] = why.strip('"')
            self.end(name, skipped=True)
        elif kind == "testEnded":
            self.end(name, seconds=payload["instant"]["absolute"] - self.tests[name].pop("began", payload["instant"]["absolute"]))

    def fail(self, name, message, file=None, line=None):
        test = self.tests[name]
        if not (file or "").startswith("/"):  # XCTest doesn't know where an error was thrown.
            file, line = test["file"], test["line"]
        test["failures"].append({"message": message, "file": file, "line": line})

    def end(self, name, skipped=False, seconds=None):
        test = self.tests[name]
        test["status"] = "failed" if test["failures"] else "skipped" if skipped else "passed"
        if seconds is not None:
            test["seconds"] = round(seconds, 4)
        if name in self.active:
            self.active.remove(name)

    def reasons(self, text):
        """XCTest only prints why a test was skipped."""
        for name, reason in re.findall(r": ([\w.]+) : Test skipped(?:: | - )?(.*)", text):
            for test in self.tests.values():
                if test.get("status") == "skipped" and f"{test['class']}.{test['test']}" == name:
                    test.setdefault("reason", reason)


def check(app, output, timeout, report, start):
    run = Run(app, output, timeout)
    began = time.monotonic()
    tests = run.go()
    counts = {status: sum(test["status"] == status for test in tests) for status in ("passed", "failed", "skipped")}
    errors = [{"target": target["name"], "error": target["error"]} for target in run.targets if "error" in target]
    report.update(counts, ok=bool(tests) and not counts["failed"] and not errors and not run.problem, tests=len(tests),
                  tests_ms=round((time.monotonic() - began) * 1000), elapsed_ms=round((time.monotonic() - start) * 1000), output=str(output))
    if problem := run.problem or (None if tests or errors else "The test targets hold no tests."):
        report["problem"] = problem
    if errors:
        report["not_compiled"] = errors
    for test in tests:
        test.pop("async", None)
        test.pop("began", None)
    with (output / "report.json").open("w") as file:
        json.dump(dict(report, results=tests), file, indent=1)
        file.write("\n")
    return report
