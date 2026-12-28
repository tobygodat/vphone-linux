#!/usr/bin/env python3
"""Split a commit's own tests/run over several machines, and add up what every machine reports.

  parts.py plan REPO WHAT [PATTERN...]        print which files each machine runs
  parts.py run REPO OUT WHAT FILE...          run those files and write OUT/tests.log and OUT/outcomes.json
  parts.py summary PLAN FOLDER                count every outcome; fails if a file or a test has none"""

import contextlib
import importlib.util
import json
import shutil
import sys
from collections import Counter
from importlib.machinery import SourceFileLoader
from pathlib import Path

HERE = Path(__file__).resolve().parent
DOCKER = ("tests/test_vphone_dswift.py", "tests/test_vphone_dswift_declarations.py", "tests/test_vphone_dswift_pack.py",
          "tests/test_vphone_dswift_project.py")
MACHINES = 8
SECONDS = 900  # recorded test time that is worth one machine
UNKNOWN = 60  # for a file without a recorded time
JOBS = {"docker": 1}  # classes at a time, otherwise two: with more on GitHub's four CPUs, tests ran past their own time limits
GOOD = ("ok", "skipped", "expected failure")


def runner(repo):
    loader = SourceFileLoader("tests_run", str(Path(repo).resolve() / "tests/run"))
    module = importlib.util.module_from_spec(importlib.util.spec_from_loader(loader.name, loader))
    sys.dont_write_bytecode = True
    loader.exec_module(module)
    return module


def find(repo, patterns):
    root, files = Path(repo).resolve(), set()
    for pattern in patterns:
        if Path(pattern).is_absolute() or ".." in Path(pattern).parts:
            raise SystemExit(f"Not a path in the repository: {pattern}")
        found = {str(path.relative_to(root)) for path in root.glob(pattern) if path.is_file()}
        if not found:
            raise SystemExit(f"No test files match {pattern}")
        files |= found
    return files


def split(files, seconds):
    """The longest file first, each to the machine with the least to do."""
    cost = {file: sum(seconds.get(file, {"": UNKNOWN}).values()) for file in files}
    count = max(1, min(MACHINES, len(files), -int(-sum(cost.values()) // SECONDS)))
    parts = [[0, []] for _ in range(count)]
    for file in sorted(files, key=lambda file: (-cost[file], file)):
        part = min(parts, key=lambda part: part[0])
        part[0] += cost[file]
        part[1].append(file)
    return [{"part": number, "files": sorted(files), "seconds": round(total)} for number, (total, files) in enumerate(parts, 1)]


def plan(repo, what, patterns):
    everything = find(repo, runner(repo).FILES)
    if what == "full":
        files = everything
    elif what == "docker":
        files = find(repo, DOCKER)
    else:
        files = find(repo, patterns or [""])
        if files - everything:
            raise SystemExit(f"Not in the full suite: {' '.join(sorted(files - everything))}")
    if what == "docker":
        return [{"part": number, "files": [file], "seconds": 0} for number, file in enumerate(sorted(files), 1)]
    return split(files, json.loads((HERE / "seconds.json").read_text()))


def run(repo, out, what, files):
    module, out, jobs = runner(repo), Path(out).resolve(), JOBS.get(what, 2)
    out.mkdir(parents=True, exist_ok=True)
    collected, count = {}, module.summary

    def summary(results, seconds):
        for (file, name), found in results.items():
            collected.setdefault(file, {})[name] = found
        return count(results, seconds)

    module.summary = summary
    options = ["--log", str(out / "tests.log"), "--jobs", str(jobs)]
    if what == "full":  # tests/run prepares the shared hosts only when no file is named
        module.FILES = tuple(files)
        prepare = module.warm
        module.warm = lambda env, jobs: prepare(env, 2 * jobs)  # it compiles half as many hosts at a time
    else:
        options += files
    sys.argv = [str(Path(repo).resolve() / "tests/run"), *options]
    try:
        return module.main()
    finally:
        (out / "outcomes.json").write_text(json.dumps({"files": files, "outcomes": collected}))
        with contextlib.suppress(OSError):
            shutil.copy(Path(module.os.environ["XDG_CACHE_HOME"], "vphone-tests/seconds.json"), out / "seconds.json")


def summary(parts, folder):
    tests, bad = {}, []
    for part in parts:
        path = Path(folder, f"part-{part['part']}", "outcomes.json")
        report = json.loads(path.read_text()) if path.exists() else {"outcomes": {}}
        for file in part["files"]:
            classes = report["outcomes"].get(file, {})
            if not any(classes.values()):
                bad.append(f"did not run: {file} (machine {part['part']})")
            for found in classes.values():
                for name, (outcome, reason) in found.items():
                    if (file, name) in tests:
                        bad.append(f"ran twice: {file} {name}")
                    tests[file, name] = outcome, reason
    count = Counter(outcome for outcome, _ in tests.values())
    bad += [f"{outcome}: {file} {name} {reason}".rstrip() for (file, name), (outcome, reason) in sorted(tests.items()) if outcome not in GOOD]
    skipped = Counter(reason for outcome, reason in tests.values() if outcome == "skipped")
    lines = [f"{'FAILED' if bad else 'OK'}: {len(tests)} tests in {sum(len(part['files']) for part in parts)} files on {len(parts)} machines",
             ", ".join(f"{number} {outcome}" for outcome, number in sorted(count.items()))]
    lines += [f"{number} skipped: {reason}" for reason, number in skipped.most_common()]
    return "\n".join(lines + bad) + "\n", not bad and bool(tests)


def main():
    command, *args = sys.argv[1:]
    if command == "plan":
        print(json.dumps(plan(args[0], args[1], args[2:])))
    elif command == "run":
        return run(args[0], args[1], args[2], args[3:])
    elif command == "summary":
        text, good = summary(json.loads(args[0]), args[1])
        print(text, end="")
        return int(not good)
    else:
        raise SystemExit(__doc__)
    return 0


if __name__ == "__main__":
    sys.exit(main())
