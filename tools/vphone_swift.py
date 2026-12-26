"""Run trusted Swift views and JSON checks on Linux, not iOS or an IPA."""

import argparse
import csv
import io
import json
import os
import shutil
import subprocess
import sys
import time
from pathlib import Path

HOST = Path(__file__).resolve().parents[1] / "swift-host"
IMAGE = "swift:6.2.3-jammy@sha256:33c73fc133767cdaafde26f0f9967c96ab25ff77618b7df1eabf46140bf2b6e6"


def run_options(parser):
    parser.add_argument("--parallel", "--jobs", type=int, help="simultaneous scenarios (default 2)")
    parser.add_argument("--repeat", type=int, help="run the whole suite N times (default 1)")
    parser.add_argument("--timeout", type=int, help="seconds per scenario (default 10)")
    parser.add_argument("--output", type=Path, help="new results directory (default runs/swift-<timestamp>)")
    parser.add_argument("--json", action="store_true", help="print the JSON summary instead of readable results")


def options(worker):
    if worker:
        parser = argparse.ArgumentParser(description="Replay a trusted Linux bundle, not an iOS app or sandbox.",
                                         allow_abbrev=False)
        parser.set_defaults(pack=None)
        parser.add_argument("--checks", type=Path, default=worker / "checks.json", help="replace the bundled suite")
        run_options(parser)
        return parser.parse_args()
    parser = argparse.ArgumentParser(
        prog="vphone swift",
        description=__doc__,
        allow_abbrev=False,
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog="""Examples:
  ./vphone swift --demo --docker
  ./vphone swift --demo --docker --pack runs/market.tar.xz
  ./vphone swift Store.xcodeproj --checks checkout.json
  ./vphone swift App.swift Cart.swift --checks checkout.json --repeat 8
  ./vphone swift Notes.swift --view Notes --checks notes.json --output runs/notes

By default, use swiftc on PATH and download nothing. Each scenario runs in
a fresh process. See swift-host/README.md for the synchronous SwiftUI subset
and check format. Exit 0: pass, 1: failed scenario, 2: input, build or host error.""",
    )
    parser.add_argument("sources", nargs="*", type=Path, metavar="SOURCE",
                        help="Swift files or one local .xcodeproj (app sources only, not an Xcode build)")
    parser.add_argument("--checks", type=Path, metavar="JSON", help="named scenarios exported for swift-host")
    parser.add_argument("--view", help="root View type for sources without an @main App")
    parser.add_argument("--demo", action="store_true", help="use the Market app and its two scenarios")
    parser.add_argument("--docker", action="store_true", help="use pinned Swift 6.2.3 (pulls 1.23 GB if missing)")
    parser.add_argument("--pack", type=Path, metavar="FILE.tar.xz",
                        help="build a private x86-64 Linux worker instead of running the suite")
    run_options(parser)
    args = parser.parse_args()
    if args.pack and any(x is not None for x in (args.output, args.parallel, args.repeat, args.timeout)):
        parser.error("pass --output, --jobs, --repeat and --timeout to the extracted worker, not --pack")
    if args.demo:
        if args.sources or args.checks or args.view:
            parser.error("--demo supplies the sources, app entry point and checks")
        args.sources = [HOST / "examples/Market.swift"]
        args.checks = HOST / "examples/market.json"
    elif not args.sources or not args.checks:
        parser.error("pass Swift files or an .xcodeproj with --checks JSON, or --demo")
    return args


def mount(path, *, target=None, readonly=False):
    spec = io.StringIO()
    fields = ["type=bind", f"src={path}", f"dst={target or path}"]
    if readonly:
        fields.append("readonly")
    csv.writer(spec, lineterminator="").writerow(fields)
    return ["--mount", spec.getvalue()]


def docker(inputs, output):
    if not shutil.which("docker"):
        raise ValueError("--docker needs a local Docker engine, or omit it to use swiftc on PATH")
    cache = Path(os.getenv("XDG_CACHE_HOME") or Path.home() / ".cache") / "vphone-swift-docker"
    cache.mkdir(mode=0o700, parents=True, exist_ok=True)
    command = [
        "docker", "run", "--rm", "--init", "--network=none", "--cap-drop=ALL",
        "--security-opt=no-new-privileges", "--user", f"{os.getuid()}:{os.getgid()}",
        "-e", "HOME=/cache", "-e", "XDG_CACHE_HOME=/cache",
    ]
    command.extend(mount(HOST, readonly=True))
    for path in dict.fromkeys(inputs):
        if not path.is_relative_to(HOST):
            command.extend(mount(path, readonly=True))
    return [*command, *mount(cache.resolve(), target="/cache"), *mount(output), IMAGE]


def host_command(args, output):
    sources = [p.resolve(strict=True) for p in args.sources]
    checks = args.checks.resolve(strict=True)
    for path in [*sources, checks]:
        if not path.is_file():
            raise ValueError(f"expected a file: {path}")
    command = []
    if args.docker:
        extra = [HOST.parent / "LICENSE", Path(__file__).resolve()] if args.pack else []
        command = docker([*sources, checks, *extra], output)
    elif not shutil.which("swiftc"):
        raise ValueError("swiftc not found on PATH. Install Swift for Linux or rerun with --docker.")
    command.extend([HOST / "run", *sources, "--checks", checks])
    if args.view is not None:
        command.extend(["--view", args.view])
    return command


def invoke(command, project):
    if command[0] == "docker":
        print("Docker: pinned Swift 6.2.3 (1.23 GB download if missing)", file=sys.stderr)
    process = subprocess.run(command, stdout=subprocess.PIPE, check=False)
    if not process.stdout or process.returncode not in (0, 1, 2):
        raise ValueError(f"{command[0]} exited {process.returncode} without a Swift host result")
    summary = json.loads(process.stdout)
    if project:
        summary["project"] = project
    return process.returncode, summary


def pack(args):
    import tempfile

    if not args.pack.name.endswith(".tar.xz"):
        raise ValueError("--pack needs a new .tar.xz file")
    if args.pack.exists() or args.pack.is_symlink():
        raise FileExistsError(f"Already exists: {args.pack}")
    args.pack.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=args.pack.parent.resolve()) as tmp:
        archive = Path(tmp) / "bundle.tar.xz"
        command = host_command(args, Path(tmp))
        status, summary = invoke([*command, "--portable", "--prepare", archive], args.project)
        if not status:
            archive.chmod(0o600)
            os.link(archive, args.pack)
            summary["archive"] = str(args.pack)
        return status, summary


def run(args, worker):
    output = args.output or Path("runs") / f"swift-{time.time_ns()}"
    if worker:
        command = [sys.executable, "-B", worker / "swift-host/run", "--portable", "--binary", worker / "app",
                   "--checks", args.checks.resolve(strict=True)]
    else:
        command = host_command(args, output.resolve())
    output.mkdir(parents=True, mode=0o700)
    status, summary = invoke([
        *command, "--output", output.resolve() / "swift-host",
        "--jobs", str(2 if args.parallel is None else args.parallel),
        "--repeat", str(1 if args.repeat is None else args.repeat),
        "--timeout", str(10 if args.timeout is None else args.timeout),
    ], args.project)
    (output / "summary.json").write_text(json.dumps(summary, indent=2) + "\n")
    return status, summary


def show(summary):
    if project := summary.get("project"):
        print(f"Target {project['target']!r}: {len(project['sources'])} Swift files only (not an Xcode build)")
    if "error" in summary:
        print(f"vphone swift: {summary['error']}", file=sys.stderr)
        return
    if "archive" in summary:
        print(f"Private bundle: {summary['archive']} ({summary['bytes']} bytes, Linux x86-64)")
        print("SHA-256:", summary["sha256"])
        print("Checks not run. Extract in an empty directory, then run ./vphone-check/run")
        return
    path = Path(summary["output"])
    passed = summary["scenarios"] - summary["failed"]
    build = "cached" if summary["build"] == "hit" else summary["build"]
    print(f"{passed}/{summary['scenarios']} passed · {summary['jobs']} jobs · "
          f"{build} · {summary['elapsed_ms']} ms in Swift host")
    if failure := summary.get("first_failure"):
        step = f" step {failure['failed_step']}" if "failed_step" in failure else ""
        print(f"FAIL {failure['name']}{step}: {failure['error']}")
        directory = path / failure["directory"]
        print("Evidence:", directory / (failure.get("frames") or ["app.log"])[-1])
    else:
        print("Screens:", path / "0001")
    print("Report:", path / "report.json")


def main(worker=None):
    args = options(worker)
    args.project = None
    try:
        if not worker and any(path.suffix != ".swift" for path in args.sources):
            if len(args.sources) != 1 or args.sources[0].suffix != ".xcodeproj" or args.view is not None:
                raise ValueError("pass only Swift files or one .xcodeproj without --view")
            from xcode_sources import resolve

            args.sources, args.project = resolve(args.sources[0])
        status, summary = pack(args) if args.pack else run(args, worker)
    except (OSError, ValueError) as error:
        status, summary = 2, {"ok": False, "error": str(error)}
    if args.json:
        print(json.dumps(summary))
    else:
        show(summary)
    return status


if __name__ == "__main__":
    os.umask(0o077)
    sys.exit(main())
