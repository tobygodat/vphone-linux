"""Build an app's own tests into the app and run them: unit tests inside it, and UI tests in a process beside it.

`./run --tests PLAN` uses this for `vphone swift test`.
"""

import base64
import hashlib
import json
import os
import re
import select
import signal
import subprocess
import sys
import time
from pathlib import Path

from support import COMMENT_OR_STRING, Support

RUNNER = Path(__file__).resolve().parent / "testing/Runner.swift"
NAMES = RUNNER.with_name("VPhoneXCTest.swift")
AUTOMATION = sorted(RUNNER.with_name("XCUIAutomation").glob("*.swift"))
PREDICATES = RUNNER.with_name("Predicates.swift")
# XCTest on Linux has no such property to override. Apple runs the test once for each look of the app, and we run it once.
CONFIGURATIONS = re.compile(r"\boverride(?=\s+(?:open\s+|public\s+)?class\s+var\s+runsForEachTargetApplicationUIConfiguration\b)")
TESTING = re.compile(rb"^\s*(?:@\w+\s+)*import\s+Testing\b", re.M)
VOID = ("()", "Void", "")
FIXTURE = re.compile(r"(@MainActor\s+)?\boverride\s+(?:class\s+)?func\s+(?:setUp|tearDown)(?:WithError)?\s*\(\s*\)\s*(throws\s*)?(?=\{)")


class Target:
    """One test target: its Swift files and how its project compiles them."""

    def __init__(self, given):
        self.name, self.ui, self.module, self.conditions = given["name"], given["ui"], given["module"], given["conditions"]
        self.sources = [Path(path) for path in given["sources"]]
        self.language = ["-swift-version", given["swift_version"]]
        if given["default_isolation"] != "nonisolated":
            self.language += ["-default-isolation", given["default_isolation"]]
        self.support = Support(self.sources)
        self.shims = [NAMES]
        if "CoreData" not in self.support.modules and any(re.search(r"\bNSPredicate\(\s*format", path.read_text(errors="replace")) for path in self.sources):
            self.support.modules.append("CoreData")  # It has the parser of formats.
            self.shims.append(PREDICATES)
        for path in self.sources:
            text = self.support.rewritten.get(path) or path.read_text(encoding="utf-8", errors="replace")
            if (new := CONFIGURATIONS.sub(" " * len("override"), on_main(text, given["default_isolation"] == "MainActor"))) != text:
                self.support.rewritten[path] = new


class Tests:
    def __init__(self, plan):
        given = json.loads(plan.read_text())
        self.module, self.bundle, self.name, self.conditions = given["module"], given["bundle"], given["name"], given["conditions"]
        self.targets = [Target(target) for target in given["targets"]]
        self.ui = any(target.ui for target in self.targets)
        self.swift_testing = any(map(TESTING.search, self.texts()))

    def texts(self):
        return [path.read_bytes() for target in self.targets for path in target.sources]

    def app_flags(self):
        """Xcode tests a Debug build. The app keeps its own start under another name, because the runner starts it."""
        return ["-Onone", "-enable-testing", "-module-name", self.module, *defines(self.conditions),
                "-Xfrontend", "-entry-point-function-name", "-Xfrontend", "vphone_app_main"]

    def identity(self):
        files = [path for target in self.targets for path in target.sources]
        return [self.module, self.bundle, self.name, self.conditions, [[target.name, target.ui, target.module, target.conditions, target.language] for target in self.targets],
                [(str(path), hashlib.sha256(path.read_bytes()).hexdigest()) for path in [RUNNER, NAMES, PREDICATES, *AUTOMATION, Path(__file__), *files]]]

    def compile(self, run, compiler, flags, includes, names, app, cache, tmp, combine, keep):
        """Compile each target and the runner. Return their objects. A target that doesn't compile leaves the others to run.

        `keep` gives back what an earlier build made of the same files. A test target is compiled again only if its files
        change, or what the app's module declares."""
        def automation(folder):
            run([*flags, "-O", "-wmo", "-swift-version", "6", "-module-name", "XCUIAutomation", *includes, *AUTOMATION,
                 "-emit-module", "-emit-module-path", folder / "XCUIAutomation.swiftmodule", "-emit-object", "-o", folder / "automation.o"])

        ours = digests([Path(__file__), RUNNER, NAMES, PREDICATES])
        # The module names the folder that it was built in. That is another one each time, and an earlier one if it was kept.
        declared = hashlib.sha256(re.sub(re.escape(bytes(tmp.parent)) + rb"/tmp\w{8}", b"", app.read_bytes())).hexdigest()
        beside = keep("automation", digests(AUTOMATION), automation)
        seen = [*includes, "-I", beside, "-I", app.parent]
        made, listed, listings = [], [], []
        for number, target in enumerate(self.targets):
            def build(folder, target=target):
                inputs = [*target.sources, *target.shims]
                if joined := target.support.core_data(run, compiler, cache, folder):
                    inputs.append(joined[0])
                run([*flags, "-Onone", "-wmo", "-enable-testing", "-module-name", target.module, *target.language, *defines(target.conditions),
                     *names, "-Xfrontend", "-import-module", "-Xfrontend", "XCUIAutomation", *target.support.flags, *target.support.overlay(folder), *seen, *inputs,
                     "-emit-module", "-emit-module-path", folder / f"{target.module}.swiftmodule",
                     "-emit-symbol-graph", "-emit-symbol-graph-dir", folder, "-symbol-graph-minimum-access-level", "internal",
                     "-emit-object", "-o", folder / "tests.o"])
                found = find(json.loads((folder / f"{target.module}.symbols.json").read_text()), target.module)
                (folder / "found.json").write_text(json.dumps(found))

            record = {"name": target.name, "ui": target.ui, "module": target.module, "files": len(target.sources), "tests": []}
            listed.append(record)
            parts = [ours, declared, digests(target.sources), beside.name, target.module, target.conditions, target.language, names, target.support.flags,
                     target.support.identity(), target.support.chosen, [[str(path), text] for path, text in target.support.rewritten.items()]]
            try:
                folder = keep(f"target-{number}", parts, build)
            except ValueError as error:
                record["error"] = str(error)
                continue
            made.append(folder)
            record["tests"] = json.loads((folder / "found.json").read_text())
            listings.append((number, listing(number, target.module, record["tests"])))
        if not made:
            raise ValueError("\n".join(f"test target {record['name']!r} does not compile: {record['error']}" for record in listed))
        listings.append(("All", "import XCTest\n@MainActor func allTests() -> [(String, XCTestCaseEntry)] {\n    "
                         + " + ".join(f"tests{number}()" for number, _ in listings) + "\n}\n"))
        chosen = defines([*(["VPHONE_COMBINE"] if combine else []), *(["VPHONE_SWIFT_TESTING"] if self.swift_testing else [])])

        def runner(folder):
            files = []
            for number, text in listings:
                files.append(folder / f"Listed{number}.swift")
                files[-1].write_text(text)
            run([*flags, "-Onone", "-wmo", "-suppress-warnings", "-swift-version", "5", "-module-name", "VPhoneTestRunner", *seen,
                 *(option for place in made for option in ("-I", place)), *chosen, RUNNER, *files, "-emit-object", "-o", folder / "runner.o"])

        started = keep("runner", [ours, listings, chosen, [folder.name for folder in made]], runner)
        (tmp / "tests.json").write_text(json.dumps({"targets": listed, "swift_testing": self.swift_testing, "bundle": self.bundle, "name": self.name}))
        return [*(folder / "tests.o" for folder in made), beside / "automation.o", started / "runner.o", "-lXCTest", *(["-lTesting"] if self.swift_testing else [])]


def digests(paths):
    return [(str(path), hashlib.sha256(path.read_bytes()).hexdigest()) for path in paths]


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
        self.targets, self.swift_testing, self.bundle = built["targets"], built["swift_testing"], built["bundle"]
        self.tests = {test["id"]: dict(test, target=target["name"], ui=target["ui"], failures=[]) for target in self.targets for test in target["tests"]}
        self.active, self.problem, self.launched, self.finished, self.stopped, self.serial = [], None, False, False, False, False
        self.ui, self.phone = False, None

    def go(self):
        self.output.mkdir(parents=True)
        (self.output / "home").mkdir()
        for self.ui in sorted({target["ui"] for target in self.targets if "error" not in target}):
            if self.ui:
                sys.path.insert(0, str(RUNNER.parent))
                from ui_session import Phone

                self.phone = Phone(self.app, self.output, self.timeout)
            self.finished = False
            try:
                self.rounds()
            finally:
                if self.phone:
                    self.phone.stop()
            for test in self.tests.values():
                if "status" not in test and test.get("ui", False) == self.ui:
                    test.update(status="failed", failures=[{"message": f"Did not run. {self.problem or 'The tests ended early.'}"}])
        return list(self.tests.values())

    def rounds(self):
        while not self.finished:
            before = sum("status" in test for test in self.tests.values()), self.serial
            self.launched, self.stopped, self.active = False, False, []
            ending = self.process()
            if not self.launched:
                self.problem = self.problem or f"The app did not start: {ending}"
                break
            if self.finished:
                break
            if self.stopped:
                continue  # A test with continueAfterFailure = false failed.
            if len(self.active) > 1 and not self.serial:
                self.serial = True  # Swift Testing ran these side by side. One at a time shows which of them it was.
                continue
            for name in self.active or [name for name, test in self.tests.items() if "status" not in test and test.get("ui", False) == self.ui][:1]:
                self.fail(name, ending)
                self.end(name)
            if before == (sum("status" in test for test in self.tests.values()), self.serial):
                self.problem = f"The tests stopped: {ending}"
                break

    def process(self):
        """Run what is left. Return how the process ended."""
        done = self.output / "done.txt"
        done.write_text("".join(f"{name}\n" for name, test in self.tests.items() if "status" in test or test.get("ui", False) != self.ui))
        home = str(self.output / "home")
        read, write = os.pipe()
        env = dict(os.environ, HOME=home, TMPDIR=home, XDG_CACHE_HOME=home, SWIFT_BACKTRACE="enable=no",
                   VPHONE_TESTS_EVENTS=str(write), VPHONE_TESTS_DONE=str(done),
                   VPHONE_TESTS_OTHERS=",".join(target["module"] for target in self.targets if target["ui"] != self.ui), **({"VPHONE_TESTS_SERIAL": "1"} if self.serial else {}))
        given = [write]
        if self.ui:
            given += self.phone.connect()
            env.update(VPHONE_UI=",".join(map(str, given[1:])), VPHONE_UI_APP=self.bundle or "")
        with (self.output / "app.log").open("ab") as log, os.fdopen(read, "rb", buffering=0) as events:
            start = log.tell()
            process = subprocess.Popen([self.app], cwd=home, env=env, pass_fds=given, stdin=subprocess.PIPE, stdout=log, stderr=log, start_new_session=True)
            for pipe in given:
                os.close(pipe)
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
            ready = select.select([events, *([self.phone.requests] if self.ui else [])], [], [], self.timeout)[0]
            if not ready:
                return True
            if events not in ready:
                self.phone.serve()
                continue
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
        if kind in ("launched", "finished", "stopped"):
            setattr(self, kind, True)
        elif kind == "problem":
            self.problem = f"The app did not start: {event['message']}"
        elif kind == "started":
            self.active.append(event["test"])
        elif kind == "failed":
            self.fail(event["test"], event["message"], event["file"], event["line"])
        elif kind == "attachment":
            self.attach(event)
        elif kind == "measured":
            self.tests[self.active[-1]].setdefault("measurements", []).append({"metric": event["metric"], "seconds": event["seconds"]})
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
                self.tests.setdefault(name, {"id": name, "test": payload.get("displayName") or payload["name"], "target": target, "ui": self.ui, "failures": [],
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

    def attach(self, event):
        test = self.tests[self.active[-1]]
        kept = test.setdefault("attachments", [])
        folder = self.output / "attachments"
        folder.mkdir(exist_ok=True)
        name = re.sub(r"[^\w.-]+", "_", f"{test['class']}-{test['test']}-{len(kept) + 1}-{event['name']}".rstrip("-"))[:120]
        name = name if name.endswith("." + event["ending"]) else f"{name}.{event['ending']}"
        (folder / name).write_bytes(base64.b64decode(event["data"]))
        kept.append({"name": event["name"], "file": f"attachments/{name}", "keep": event["keep"]})

    def end(self, name, skipped=False, seconds=None):
        test = self.tests[name]
        test["status"] = "failed" if test["failures"] else "skipped" if skipped else "passed"
        for item in test.pop("attachments", []):
            if item.pop("keep") or test["failures"]:
                test.setdefault("attachments", []).append(item)
            else:
                (self.output / item["file"]).unlink()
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
        test.pop("ui", None)
    with (output / "report.json").open("w") as file:
        json.dump(dict(report, results=tests), file, indent=1)
        file.write("\n")
    return report
