"""Run the unit tests and UI tests of an Xcode project's app on Linux. Not an Xcode build, iOS or an IPA."""

import argparse
import json
import sys
import tempfile
import time
from pathlib import Path

import vphone_swift as cli
from app_resources import Selection
from xcode_sources import SYNC_GROUP, checked, optional_refs, resolve


class TestSelection(Selection):
    """The app's resources, and beside them those of its tests. One program holds both, so they share a bundle."""

    def __init__(self, args):
        super().__init__(args)
        self.plan = None

    def visit(self, project, target):
        super().visit(project, target)
        app = project.obj(target)
        names = {name for _, name in self.entries}
        targets = []
        for ref, is_ui in project.test_targets(target, self.args.tests):
            node = project.obj(ref)
            files = checked(project.sources(ref), project.observe)
            if not files:
                raise ValueError(f"no Swift sources in test target {node['name']!r}")
            targets.append({"name": node["name"], "ui": is_ui, "module": self.module(project, node), "sources": [str(path) for path in files],
                            "conditions": project.conditions(node), **project.language(node)})
            found = [entry for group in optional_refs(node, "fileSystemSynchronizedGroups")
                     for entry in self.synchronized(project.path_for(group, SYNC_GROUP), project.excluded(group, ref), project.observe)]
            for path, name in [*found, *self.phase(project, node)]:
                if name in names:
                    self.missing.append(f"{path.name} of {node['name']}: the app has a file of this name")
                else:
                    names.add(name)
                    self.entries.append((path, name))
        self.plan = {"module": self.module(project, app), "bundle": (self.info or {}).get("CFBundleIdentifier"),
                     "name": (self.info or {}).get("CFBundleDisplayName") or (self.info or {}).get("CFBundleName") or app["name"], "conditions": project.conditions(app), "targets": targets}

    def module(self, project, target):
        return project.module(self.settings(project, target))


def options(argv):
    parser = argparse.ArgumentParser(prog="vphone swift test", description=__doc__, allow_abbrev=False,
                                     epilog="Exit 0: pass, 1: a test failed or a test target didn't compile, 2: input, build or host error.")
    parser.add_argument("project", type=Path, help="an .xcodeproj, or a folder that holds one")
    parser.add_argument("--target", metavar="NAME", help="the app target, if the project has several iPhone apps")
    parser.add_argument("--tests", metavar="NAME", action="append", default=[], help="only this test target (repeatable)")
    parser.add_argument("--timeout", type=int, default=60, help="seconds without progress before the running test fails (default 60)")
    parser.add_argument("--output", type=Path, help="new results directory (default runs/tests-<timestamp>)")
    parser.add_argument("--json", action="store_true", help="print the JSON summary instead of readable results")
    parser.add_argument("--docker", action="store_true", help="use pinned Swift 6.4.4 (pulls 1.35 GB if missing)")
    parser.add_argument("--update-packages", action="store_true", help="choose again among the Swift package versions that the project allows")
    parser.add_argument("--responses", type=Path, metavar="FILE.json", help="answer URLSession requests from this file. No network is used")
    parser.add_argument("--language", metavar="CODE", help="language for strings (default: the project's)")
    cli.dark_option(parser)
    return parser.parse_args(argv)


def project_in(path):
    if path.suffix == ".xcodeproj":
        return path
    found = sorted(path.glob("*.xcodeproj")) or sorted(path.glob("*/*.xcodeproj"))
    if len(found) != 1:
        raise ValueError(f"expected one .xcodeproj in {path}, found {len(found)}" + (": " + ", ".join(map(str, found)) if found else ""))
    return found[0]


def run(args):
    if args.timeout < 1:
        raise ValueError("Use a --timeout of at least 1 second")
    bundle = project_in(args.project)
    args.resource_paths, args.problems, args.engine = [], [], "host"
    selection = args.selection = TestSelection(args)
    sources, project = resolve(bundle, target=args.target, visit=selection.visit)
    tested = [Path(path) for target in selection.plan["targets"] for path in target["sources"]]
    selection.finish([*sources, *tested])
    output = args.output or Path("runs") / f"tests-{time.time_ns()}"
    if output.exists():
        raise FileExistsError(f"Already exists: {output}")
    packages, folders = cli.package_plan(args)
    with selection.compiled([*sources, *tested]) as (resources, report), tempfile.TemporaryDirectory(prefix="swift-tests-") as temp:
        plan = Path(temp) / "plan.json"
        plan.write_text(json.dumps(selection.plan))
        output.mkdir(parents=True, mode=0o700)
        command = cli.docker([*sources, *tested, plan, *folders, *([resources] if resources else [])], output.resolve()) if args.docker else []
        command += [cli.HOST / "run", *sources, "--tests", plan, "--swift-version", project["swift_version"],
                    "--default-isolation", project["default_isolation"], "--timeout", str(args.timeout), "--output", output.resolve() / "swift-host"]
        if resources:
            command += ["--resources", resources]
        if packages:
            command += ["--packages", packages, "--package-language", args.package_language]
        status, summary = cli.invoke(command, project, report)
    summary["root"] = str(bundle.parent.resolve())
    if args.problems:
        summary["left_out"] = args.problems
    if notes := getattr(args, "package_notes", None):
        summary["replaced_packages"] = notes
    (output / "summary.json").write_text(json.dumps(summary, indent=2) + "\n")
    return status, summary


def show(summary):
    root = summary.get("root", "")

    def place(item):
        file = str(item.get("file") or "")
        return f"{file.removeprefix(root + '/')}:{item['line']}" if file else ""

    if project := summary.get("project"):
        print(f"Target {project['target']!r}: {len(project['sources'])} Swift files only (not an Xcode build)")
        for item in project.get("left_out", ()):
            print("Left out:", item)
    for problem in summary.get("resources", {}).get("skipped", ()):
        print("Not loaded:", problem)
    for problem in summary.get("left_out", ()):
        print("Not used:", problem)
    for note in summary.get("replaced_packages", ()):
        print("Package:", note)
    if "error" in summary:
        print(f"vphone swift test: {summary['error']}", file=sys.stderr)
        return
    report = Path(summary["output"]) / "report.json"
    for test in json.loads(report.read_text())["results"]:
        name = f"{test['class']}/{test['test']}" if test.get("class") else test["test"]
        took = f" {test['seconds'] * 1000:.0f} ms" if "seconds" in test else ""
        print(f"{test['status'][:4].upper()} {name} ({place(test)}){took}" + (f": {test['reason']}" if test.get("reason") else ""))
        for measured in test.get("measurements", ()):
            print(f"     {measured['metric']}: {sum(measured['seconds']) / len(measured['seconds']) * 1000:.0f} ms, the average of {len(measured['seconds'])}")
        for failure in test["failures"]:
            print(f"     {place(failure)}: {failure['message']}" if failure.get("file") else f"     {failure['message']}")
    for target in summary.get("not_compiled", ()):
        print(f"FAIL test target {target['target']!r} does not compile: {target['error']}")
    if "problem" in summary:
        print(summary["problem"])
    build = "cached" if summary["build"] == "hit" else summary["build"]
    print(f"{summary['passed']}/{summary['tests']} passed · {summary['failed']} failed · {summary['skipped']} skipped · "
          f"{build} · {summary['elapsed_ms']} ms in Swift host")
    print("Report:", report)


def main(argv):
    args = options(argv)
    cli.choose_scheme(args)
    try:
        status, summary = run(args)
    except (OSError, ValueError) as error:
        status, summary = 2, {"ok": False, "error": str(error)}
    print(json.dumps(summary)) if args.json else show(summary)
    return status
