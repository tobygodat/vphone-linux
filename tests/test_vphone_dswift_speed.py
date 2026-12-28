"""Notice when the host gets slower. Each case stresses one thing, and counts the instructions and the peak memory it takes.

Slower on purpose? Run `python3 tests/test_vphone_dswift_speed.py record [CASE ...]`, commit speed.json, and say why in the
pull request. Do the same after making a case faster, so that it stays fast."""

import base64
import json
import os
import platform
import re
import shutil
import statistics
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
RECORD = Path(__file__).with_name("speed.json")
SOURCE = Path(__file__).with_name("fixtures") / "Speed.swift"
MORE = 0.15
PICTURE = base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAE0lEQVR42mM4YaMBRAwaUSeACAAhsATt+XKuzgAAAABJRU5ErkJggg==")
ADD = [["tap", "Add"]] * 10
CASES = {
    "list": [["expect", "Row 3"], *ADD, ["expect", "Count 10"]],
    "grid": [["expect", "Cell 3"], *[["scroll", "500"]] * 20, ["absent", "Cell 3"]],
    "stack": [["expect", "Line 3"], *ADD, ["expect", "Count 10"]],
    "deep": [["expect", "Count 0"], *ADD * 5, ["expect", "Count 50"]],
    "form": [*[["enter", f"Name {row}", "Mara"] for row in range(5)], *[["tap", f"Choice {row}"] for row in range(5)], ["value", "Name 4", "Mara"]],
    "text": [["expect", "Inset 0"], *ADD, ["expect", "Inset 10"]],
    "screens": [*[["tap", "Next"]] * 20, ["expect", "Screen 20"], *[["tap", "vphone.back"]] * 20, ["expect", "Screen 0"]],
    "images": [["expect", "Count 0"], *ADD, ["expect", "Count 10"]],
    "animation": [["tap", "Move"], *[["pump", "50"]] * 20, ["expect", "Move"]],
    "objects": [["expect", "2,000 notes"], ["expect", "Note 0"]],
}


class CannotCount(Exception):
    pass


def swift_version():
    return re.search(r"Swift version (\S+)", subprocess.run(["swiftc", "--version"], capture_output=True, text=True).stdout)[1]


def build(folder):
    checks = folder / "checks.json"
    checks.write_text('{"ready": [["pump", "1"], ["expect", "Ready"]]}')
    for number in range(100):
        picture = folder / f"Pictures.xcassets/Picture {number}.imageset"
        picture.mkdir(parents=True)
        (picture / "picture.png").write_bytes(PICTURE)
        (picture / "Contents.json").write_text('{"images": [{"filename": "picture.png", "idiom": "universal"}]}')
    env = dict(os.environ, XDG_CACHE_HOME=str(folder / "cache"))
    result = subprocess.run([ROOT / "vphone", "swift", SOURCE, "--view", "Root", "--checks", checks, "--output", folder / "out",
                             "--resources", folder / "Pictures.xcassets"], cwd=folder, env=env, capture_output=True, text=True, timeout=300)
    if result.returncode:
        raise AssertionError(result.stdout + result.stderr)
    app, = (folder / "cache/vphone-swift-host").glob("*/app")
    return app


def measure(app, name, runs=3):
    """The medians of a few runs. Without the fixed seed, the order of sets and dictionaries changes the count from run to run."""
    found = []
    for _ in range(runs):
        with tempfile.TemporaryDirectory() as folder:
            env = {"HOME": folder, "TMPDIR": folder, "XDG_CACHE_HOME": folder, "PATH": os.environ["PATH"], "VPHONE_PREVIEW": "1",
                   "SWIFT_DETERMINISTIC_HASHING": "1", "SPEED_CASE": name}
            env |= {key: os.environ[key] for key in ("LD_LIBRARY_PATH",) if key in os.environ}
            result = subprocess.run([sys.executable, "-S", "-E", "-B", Path(__file__).with_name("measure.py"), app], cwd=folder, env=env,
                                    input=json.dumps(CASES[name]), capture_output=True, text=True, timeout=60)
            if result.stderr.startswith("cannot count"):
                raise CannotCount(result.stderr.strip())
            run = json.loads(result.stdout or "{}")
            trace = json.loads((Path(folder) / "trace.json").read_text()) if run.get("status") == 0 else {}
            if trace.get("completed") != len(CASES[name]) or trace.get("failure"):
                raise AssertionError(f"{name} did not finish: {trace.get('failure') or result.stderr or run}")
            found.append(run)
    return {key: statistics.median(run[key] for run in found) for key in ("instructions", "memory")}


def worse(name, saved, now):
    """What got worse by more than the limit, in words."""
    return [f"{name}: {100 * (now[key] / saved[key] - 1):.0f}% more {word}, {now[key] / 1e6:,.1f} instead of {saved[key] / 1e6:,.1f} {unit}"
            for key, word, unit in (("instructions", "instructions", "million"), ("memory", "memory", "MB"))
            if now[key] > saved[key] * (1 + MORE)]


def record(names):
    saved = json.loads(RECORD.read_text()) if RECORD.exists() else {"cases": {}}
    with tempfile.TemporaryDirectory() as temp:
        app = build(Path(temp).resolve())
        saved["swift"] = swift_version()
        saved["cases"] = {name: measure(app, name, 5) if name in names or name not in saved["cases"] else saved["cases"][name] for name in CASES}
    RECORD.write_text(json.dumps(saved, indent=1) + "\n")


class Speed(unittest.TestCase):
    def test_every_case_is_saved_for_the_pinned_swift(self):
        """Without this, a new toolchain would skip the limits and nobody would see it."""
        saved = json.loads(RECORD.read_text())
        pinned = re.search(r'IMAGE = "swift:([\d.]+)', (ROOT / "tools/vphone_swift.py").read_text())[1]
        self.assertEqual(saved["swift"], pinned, "record the cases again with the new Swift")
        self.assertEqual(list(saved["cases"]), list(CASES))

    def test_the_message_names_the_case_and_how_much(self):
        saved = {"instructions": 200_000_000, "memory": 20_000_000}
        self.assertEqual(worse("list", saved, {"instructions": 229_000_000, "memory": 22_900_000}), [])
        self.assertEqual(worse("list", saved, {"instructions": 460_000_000, "memory": 24_000_000}),
                         ["list: 130% more instructions, 460.0 instead of 200.0 million", "list: 20% more memory, 24.0 instead of 20.0 MB"])

    @unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
    def test_no_case_got_much_slower(self):
        saved = json.loads(RECORD.read_text())
        if platform.machine() != "x86_64" or swift_version() != saved["swift"]:
            self.skipTest(f"the numbers are for x86-64 and Swift {saved['swift']}")
        with tempfile.TemporaryDirectory() as temp:
            app = build(Path(temp).resolve())
            try:
                found = [line for name in CASES for line in worse(name, saved["cases"][name], measure(app, name))]
            except CannotCount as error:
                self.skipTest(f"{error}. In Docker, this needs --security-opt seccomp=unconfined")
        if found:
            self.fail("\n".join(["", *found, __doc__.partition("\n\n")[2]]))


if __name__ == "__main__":
    if sys.argv[1:2] == ["record"]:
        record(sys.argv[2:] or list(CASES))
    else:
        unittest.main()
