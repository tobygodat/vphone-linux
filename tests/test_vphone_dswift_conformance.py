"""Check that swift-host/conformance/run can't count a wrong, crashed or unfinished case as a match."""

import contextlib
import hashlib
import io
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

ROOT = Path(__file__).resolve().parents[1]
RUN = ROOT / "swift-host/conformance/run"
runner = runpy.run_path(str(RUN))
CHROMIUM = shutil.which("chromium")
try:
    reference, offline = runner["fetch"](), None
except ValueError as error:
    reference, offline = None, str(error)
FAULTY = """
import SwiftUI

struct Faulty: View {
    @State private var count = 0
    var body: some View {
        VStack {
            Text("Count \\(count)")
            Button("Add") { count += 1 }
            Button("Trap") { print("before the trap"); fatalError("trap") }
            Button("Hang") { while count >= 0 { count = 1 } }
        }
    }
}
"""


def node(kind, label, frame=(0, 0, 10, 10), value="", enabled=True):
    return {"kind": kind, "label": label, "value": value, "enabled": enabled, "frame": list(frame)}


def leaf(kind, title, rect=(0, 0, 10, 10), **more):
    return {"kind": kind, "title": title, "rect": list(rect), **more}


def recording(*steps, printed=()):
    return {"window": [402, 874], "steps": [
        {"step": i, "printed": list(printed) if i == 0 else [], "nodes": nodes} for i, nodes in enumerate(steps)]}


class Download(unittest.TestCase):
    def test_a_run_that_fetched_the_recordings_first_is_no_failure(self):
        with tempfile.TemporaryDirectory() as cache:
            target = Path(cache).resolve() / "vphone-conformance" / runner["COMMIT"]

            def git(folder, command, *_):
                if command == "checkout":
                    for copy in (folder, target):
                        copy.mkdir(exist_ok=True)
                        (copy / "recording.json").touch()
                return runner["COMMIT"] if command == "rev-parse" else ""

            with patch.dict(os.environ, XDG_CACHE_HOME=cache), patch.dict(runner["fetch"].__globals__, git=git):
                self.assertEqual(runner["fetch"](), target)
            self.assertEqual(os.listdir(target.parent), [target.name])


@unittest.skipIf(offline, f"needs the pinned recordings: {offline}")
class Verdicts(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.work = Path(tmp.name)
        self.compare, self.record = runner["modules"](reference)

    def judge(self, apple, *screens, printed="", status="ok", error=None, **trace):
        frames = [{"step": i, "tree": tree} for i, tree in enumerate(screens)]
        (self.work / "trace.json").write_text(json.dumps({"completed": len(screens) - 1, "frames": frames, **trace}))
        (self.work / "printed.txt").write_text(printed)
        return runner["judge"]({"status": status, "error": error, "seconds": 1}, self.work, apple, self.compare, self.record)

    def test_first_difference_of_screens_and_printed_lines(self):
        apple = recording([node("text", "1")], [node("text", "2")], printed=["body"])
        self.assertEqual(self.judge(apple, [leaf("text", "1")], [leaf("text", "2")], printed="body\n")["status"], "match")
        result = self.judge(apple, [leaf("text", "1")], [leaf("text", "3")], printed="other\n")
        self.assertEqual(result["status"], "differs")
        self.assertEqual({k: result["difference"][k] for k in ("step", "part", "item", "ours", "apple")},
                         {"step": 0, "part": "printed", "item": 1, "ours": "'other'", "apple": "'body'"})
        self.assertEqual((result["also"][0]["step"], result["also"][0]["part"]), (1, "screen"))

    def test_crash_timeout_and_unfinished_steps_never_match(self):
        apple = recording([node("text", "1")], [node("text", "1")])
        same = [leaf("text", "1")]
        self.assertEqual(self.judge(apple, same, same, status="crashed", error="Exit -4")["status"], "crashed")
        self.assertEqual(self.judge(apple, same, same, status="timed out")["status"], "timed out")
        result = self.judge(apple, same, completed=0, failure="no control")
        self.assertEqual((result["status"], result["difference"]["part"]), ("differs", "stopped"))
        (self.work / "trace.json").unlink()
        result = runner["judge"]({"status": "ok", "seconds": 1}, self.work, apple, self.compare, self.record)
        self.assertEqual(result["status"], "crashed")

    def test_agreement_on_a_few_labels_is_not_a_match(self):
        apple = recording([node("text", "a"), node("element", "b"), node("element", "c")])
        self.assertEqual(self.judge(apple, [leaf("text", "a")])["status"], "not comparable")
        self.assertEqual(self.judge(apple, [leaf("text", "z")])["status"], "differs")

    def test_navigation_titles_and_drawn_text(self):
        apple = recording([node("title", "Home"), node("text", "body")])
        bar = {"kind": "row", "children": [leaf("text", "Home"), {"kind": "spacer"}]}
        self.assertEqual(self.judge(apple, [{"kind": "column", "navigationBar": "large", "children": [bar, leaf("text", "body")]}])
                         ["status"], "match")
        self.assertEqual(self.judge(apple, [{"kind": "column", "children": [bar, leaf("text", "body")]}])["status"], "differs")
        only_drawn = self.judge(apple, [leaf("text", "body", role="drawn")], drawn=True)
        self.assertEqual(only_drawn["status"], "differs")

    def test_frames_are_scored_apart_and_within_one_point(self):
        apple = recording([node("text", "a", (10, 20, 30, 40)), node("text", "b", (10, 80, 30, 40)), node("text", "c", (0, 160, 5, 5))])
        result = self.judge(apple, [leaf("text", "c", (0, 160, 9, 5)), leaf("text", "b", (13, 80, 30, 40)),
                                    leaf("text", "a", (11, 19, 30, 41))], drawn=True)
        self.assertEqual((result["status"], result["frames"]), ("match", {"frame": 1, "size": 2, "of": 3}))
        self.assertEqual(result["screens"], {"unplaced": 0, "of": 1})
        flat = self.judge(apple, [leaf("text", n) for n in "abc"])
        self.assertEqual((flat["status"], flat["frames"], flat["screens"]), ("match", None, {"unplaced": 1, "of": 1}))

    def test_positions_and_labels_of_ordered_screens(self):
        apple = recording([node("text", "low", (180, 100, 42, 20.33)), node("element", "box", (191, 463, 20, 10)),
                           node("element", "star", (191, 473, 20, 10))])
        box = {"kind": "fill", "foreground": "red", "steps": [["frame", 20, 10, ["center", "center"]]]}
        star = {"kind": "text", "title": "star.fill", "isSymbol": True, "stretch": [20, 20], "steps": box["steps"]}
        tree = [{"kind": "column", "ordered": True, "gap": 0, "children": [
            {**box, "label": "box"}, box, {**star, "label": "star"}]}]
        result = self.judge(apple, tree)
        self.assertEqual(result["frames"], {"frame": 0, "size": 2, "of": 3})
        self.assertIn("item 1: Linux shows nothing more, Apple shows text 'low'", result["difference"]["text"])
        apple = recording([node("button", "Add")])
        self.assertEqual(self.judge(apple, [{"kind": "button", "title": "plus", "label": "Add", "disabled": False}])["status"], "match")

    def test_symbols_hidden_views_and_steppers_are_listed_as_voiceover_reads_them(self):
        apple = recording([node("text", "Mail"), node("button", "Count, Decrement"), node("button", "Count, Increment"), node("button", "Wifi"),
                           node("toggle", "", value="on")])
        buttons = [{"kind": "button", "title": name, "label": f"Count, {name}", "disabled": True} for name in ("Decrement", "Increment")]
        tree = [{"kind": "column", "ordered": True, "gap": 0, "children": [
            {"kind": "row", "children": [{"kind": "text", "title": "star", "isSymbol": True}, {"kind": "text", "title": "Mail"}]},
            {"kind": "column", "unspoken": True, "children": [{"kind": "text", "title": "Secret"}]},
            {"kind": "row", "children": [{"kind": "text", "title": "Count"}, {"kind": "row", "children": buttons}]},
            {"kind": "toggle", "title": "Wifi", "value": "on", "unlabeled": True}]}]
        result = self.judge(apple, tree)
        self.assertEqual(result["status"], "match", result)

    def test_a_color_that_was_not_compared_is_counted(self):
        self.assertEqual(runner["translated"](["color", "screen", "8 90"], {}, {}), ["absent", "vphone: no color"])
        apple = recording([node("text", "a")], [node("text", "a")], [node("text", "a")])
        apple["steps"][1]["command"], apple["steps"][2]["command"] = ["color", "screen", "8 90"], ["ink", "a"]
        same = [leaf("text", "a")]
        result = self.judge(apple, same, completed=2)
        self.assertEqual((result["status"], result["colors"]), ("matches, colors not compared", 2))
        self.assertIn("2 colors left out", runner["reason"](result))
        self.assertEqual(self.judge(apple, same, [leaf("text", "b")], completed=2)["status"], "differs")

        def lost(old, new):
            before, after = ({"engine": "default", "reference": "r", "host": "0" * 40, "frames": None, "results": {"A.main": r}} for r in (old, new))
            with contextlib.redirect_stdout(io.StringIO()):
                return runner["changes"](before, after)
        full = {key: value for key, value in result.items() if key != "colors"} | {"status": "match"}
        differs = {"status": "differs", "difference": {"text": "step 1"}}
        self.assertFalse(lost(full, result))
        self.assertFalse(lost(result, full))
        self.assertTrue(lost(result, differs))

    @unittest.skipUnless(CHROMIUM, "needs chromium")
    def test_colors_are_read_where_the_recorder_read_them(self):
        """On a white screen, a point beside the text is white and the text itself black."""
        def look(point, letters, *screens):
            apple = recording(*[[node("text", "a", (196, 431, 10, 20))]] * 3)
            apple["steps"][1].update(command=["color", "a", "-100 40"], color=point)
            apple["steps"][2].update(command=["ink", "a"], color=letters)
            return self.judge(apple, *(screens or ([leaf("text", "a")],)), completed=2)
        self.assertEqual(look("#fffaf8", "#0c0c0c")["status"], "match")
        result = look("#fff0ff", "#ff0000")
        self.assertEqual((result["status"], result["wrong colors"]), ("differs", 2))
        self.assertEqual(result["difference"], {"text": "step 1 ['color', 'a', '-100 40']: Linux #ffffff, Apple #fff0ff", "step": 1,
                                                "part": "color", "ours": "#ffffff", "apple": "#fff0ff"})
        many = recording(*[[node("text", "a", (196, 431, 10, 20))]] * 31)
        for step in many["steps"][1:]:
            step.update(command=["ink", "a"], color="#000000")
        self.assertEqual(self.judge(many, [leaf("text", "a")], completed=30)["status"], "match")
        box = {"kind": "fill", "foreground": "#ff0000", "label": "a", "steps": [["frame", 40, 40, ["center", "center"]]]}
        apple = recording(*[[node("element", "a", (181, 431, 40, 40))]] * 5)
        points = (("0 20", "#ff8080"), ("0 20", "#8080ff"), ("0 15", "#ff8080"), ("0 25", "#ff8080"))
        for step, (at, color) in zip(apple["steps"][1:], points):
            step.update(command=["color", "a", at], color=color)
        result = self.judge(apple, [{"kind": "column", "ordered": True, "gap": 0, "children": [box]}], completed=4)
        self.assertEqual((result["wrong colors"], result["difference"]["step"]), (3, 2), "only an edge mixes its two colors")
        early = look("#fff0ff", "#000000", [leaf("text", "b")])
        self.assertEqual((early["difference"]["part"], early["also"]), ("screen", []))

    def test_missing_names_come_from_the_compiler(self):
        errors = ("a.swift:3:4: error: type 'Color' has no member 'gray'\na.swift:5:1: error: cannot find type 'Wide' in scope\n"
                  "a.swift:9:1: error: type 'Color' has no member 'gray'\n")
        result = self.judge(recording([]), status="build", error=errors)
        self.assertEqual((result["status"], result["missing"]), ("does not compile", ["gray", "Wide"]))
        self.assertEqual(result["error"], "type 'Color' has no member 'gray'")

    def test_an_engine_that_accepts_the_wrong_step_is_refused(self):
        folder = self.work / "Studio.wrong"
        folder.mkdir()
        played = {"Studio.wrong": {"status": "ok"}}
        for trace, trusted in (({"completed": 3, "failure": 'expect "3 prints"; visible: []'}, True), ({"completed": 4}, False)):
            (folder / "trace.json").write_text(json.dumps(trace))
            if trusted:
                self.assertEqual(runner["check_wrong_step"](played, self.work), "rejected at step 4")
            else:
                self.assertRaisesRegex(ValueError, "wrong step", runner["check_wrong_step"], played, self.work)


@unittest.skipIf(offline, f"needs the pinned recordings: {offline}")
@unittest.skipUnless(shutil.which("swiftc"), "needs swiftc on PATH")
class Command(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.work = Path(tmp.name)
        self.copy = self.work / "reference"
        shutil.copytree(reference, self.copy, ignore=shutil.ignore_patterns(".git"))

    def run_tool(self, *arguments, status):
        done = subprocess.run([sys.executable, RUN, *map(str, arguments)], capture_output=True, text=True, check=False)
        self.assertEqual(done.returncode, status, done.stdout + done.stderr)
        return done.stdout, done.stderr

    def test_right_and_wrong_expectations(self):
        text, _ = self.run_tool("Studio", "--json", status=0)
        before = self.work / "before.json"
        before.write_text(text)
        self.assertEqual(json.loads(text)["totals"]["match"], 2)
        self.assertEqual(json.loads(text)["wrong step"], "rejected at step 4")
        path = self.copy / "recordings/Studio.add.json"
        path.write_text(path.read_text().replace('"2 prints"', '"3 prints"'))
        text, _ = self.run_tool("Studio", "--reference", self.copy, status=1)
        self.assertRegex(text, r"Studio\.add +differs +step 3 .*Linux '2 prints', Apple '3 prints'")
        changed = json.loads(before.read_text())
        changed["results"]["Studio.fresh"] = {"status": "crashed", "error": "Exit 1"}
        before.write_text(json.dumps(changed))
        text, _ = self.run_tool("Studio", "--compare", before, status=0)
        self.assertIn("Studio.fresh: crashed -> match", text)
        after = json.loads(json.dumps(changed))
        after["results"]["Studio.add"] = {"status": "crashed", "error": "Exit 1"}
        self.assertTrue(runner["changes"](changed, after))

    @unittest.skipUnless(os.environ.get("VPHONE_TEST_WEB_ENGINE") == "1", "set VPHONE_TEST_WEB_ENGINE=1 (needs Docker)")
    def test_web_engine_scores_frames_in_the_recorded_window(self):
        text, _ = self.run_tool("StackFlex", "StateID", "Studio", "--engine", "web", "--json", status=1)
        summary = json.loads(text)
        self.assertEqual({name: result["status"] for name, result in summary["results"].items()},
                         {"StackFlex.main": "not comparable", "StateID.main": "match", "Studio.add": "match", "Studio.fresh": "match"})
        self.assertEqual(summary["results"]["StackFlex.main"]["frames"], {"frame": 17, "size": 17, "of": 17})
        self.assertEqual(summary["wrong step"], "rejected at step 4")

    def test_a_case_that_traps_or_hangs(self):
        steps = {"trap": [["tap", "Trap"]], "hang": [["tap", "Hang"]], "add": [["tap", "Add"]]}
        (self.copy / "cases/Faulty.swift").write_text(FAULTY)
        (self.copy / "cases/Faulty.json").write_text(json.dumps(steps))
        digests = {key: hashlib.sha256((self.copy / "cases" / f"Faulty.{suffix}").read_bytes()).hexdigest()
                   for key, suffix in (("sourceSha256", "swift"), ("stepsSha256", "json"))}
        for name in steps:
            screens = [[node("text", f"Count {n}"), *(node("button", b) for b in ("Add", "Trap", "Hang"))] for n in (0, int(name == "add"))]
            (self.copy / f"recordings/Faulty.{name}.json").write_text(json.dumps(
                {**recording(*screens), "case": "Faulty", "scenario": name, "swiftMode": 6, **digests}))
        text, _ = self.run_tool("Faulty", "--reference", self.copy, "--timeout", 3, "--json", status=1)
        self.assertEqual({name: r["status"] for name, r in json.loads(text)["results"].items()},
                         {"Faulty.add": "match", "Faulty.hang": "timed out", "Faulty.trap": "crashed"})

    def test_the_second_of_two_equal_names_and_a_hidden_text(self):
        source = """import SwiftUI
struct Twice: View {
    @State private var last = "none"
    var body: some View {
        VStack {
            Text("Last \\(last)")
            Button("Add") { last = "first" }
            Button("Add") { last = "second" }
            Text("Quiet").accessibilityHidden(true)
        }
    }
}
"""
        (self.copy / "cases/Twice.swift").write_text(source)
        (self.copy / "cases/Twice.json").write_text(json.dumps({"main": [["tap", "Add", "2"]], "third": [["tap", "Add", "3"]]}))
        digests = {key: hashlib.sha256((self.copy / "cases" / f"Twice.{suffix}").read_bytes()).hexdigest()
                   for key, suffix in (("sourceSha256", "swift"), ("stepsSha256", "json"))}
        screens = [[node("text", f"Last {last}"), node("button", "Add"), node("button", "Add")] for last in ("none", "second")]
        for name in ("main", "third"):
            (self.copy / f"recordings/Twice.{name}.json").write_text(json.dumps(
                {**recording(*screens), "case": "Twice", "scenario": name, "swiftMode": 6, **digests}))
        text, _ = self.run_tool("Twice", "--reference", self.copy, "--json", status=1)
        results = json.loads(text)["results"]
        self.assertEqual(results["Twice.main"]["status"], "match", results["Twice.main"])
        self.assertIn('Expected one control named "Add", found 2', results["Twice.third"]["difference"]["text"])

    def test_a_refused_touch_counts_only_where_nothing_happened_on_apple(self):
        source = """import SwiftUI
struct Refusing: View {
    @State private var count = 0
    var body: some View {
        VStack {
            Text("Count \\(count)")
            Button("Off") { count += 10 }.disabled(true)
            Button("Add") { count += 1 }
        }
    }
}
"""
        (self.copy / "cases/Refusing.swift").write_text(source)
        steps = [["touch", "Off"], ["tap", "Add"], ["touch", "Off"]]
        (self.copy / "cases/Refusing.json").write_text(json.dumps({"same": steps, "other": steps}))
        digests = {key: hashlib.sha256((self.copy / "cases" / f"Refusing.{suffix}").read_bytes()).hexdigest()
                   for key, suffix in (("sourceSha256", "swift"), ("stepsSha256", "json"))}
        for name, last in (("same", 1), ("other", 11)):
            screens = [[node("text", f"Count {n}"), node("button", "Off", enabled=False), node("button", "Add")] for n in (0, 0, 1, last)]
            (self.copy / f"recordings/Refusing.{name}.json").write_text(json.dumps(
                {**recording(*screens), "case": "Refusing", "scenario": name, "swiftMode": 6, **digests}))
        text, _ = self.run_tool("Refusing", "--reference", self.copy, "--json", status=1)
        results = json.loads(text)["results"]
        self.assertEqual(results["Refusing.same"]["status"], "match", results["Refusing.same"])
        self.assertIn("Off is disabled", results["Refusing.other"]["difference"]["text"])

    def test_a_program_without_a_view_gets_our_modules(self):
        source = """import SwiftUI
import UIKit
let box = Path(CGRect(x: 0, y: 0, width: 10, height: 4)).boundingRect
print(box.width, UIEdgeInsets(top: 1, left: 2, bottom: 3, right: 4).right)
try await Task.sleep(for: .milliseconds(10))
print("later")
"""
        (self.copy / "cases/Program.swift").write_text(source)
        (self.copy / "cases/Program.json").write_text('{"main": []}')
        digests = {key: hashlib.sha256((self.copy / "cases" / f"Program.{suffix}").read_bytes()).hexdigest()
                   for key, suffix in (("sourceSha256", "swift"), ("stepsSha256", "json"))}
        (self.copy / "recordings/Program.main.json").write_text(json.dumps(
            {**recording([], printed=("10.0 4.0", "later")), "window": None, "case": "Program", "scenario": "main", "swiftMode": 6, **digests}))
        text, _ = self.run_tool("Program", "--reference", self.copy, "--json", status=0)
        self.assertEqual(json.loads(text)["results"]["Program.main"]["status"], "match", text)

    def test_a_recording_of_another_source_is_refused(self):
        with (self.copy / "cases/Studio.swift").open("a") as file:
            file.write("\n")
        _, errors = self.run_tool("Studio", "--reference", self.copy, status=2)
        self.assertIn("another version of Studio.swift", errors)
        self.run_tool("NoSuchCase", status=2)


if __name__ == "__main__":
    unittest.main()
