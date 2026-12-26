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


def options():
    parser = argparse.ArgumentParser(
        prog="vphone swift",
        description=__doc__,
        allow_abbrev=False,
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog="""Examples:
  ./vphone swift --demo --docker
  ./vphone swift App.swift Cart.swift --checks checkout.json --repeat 8
  ./vphone swift Notes.swift --view Notes --checks notes.json --output runs/notes

By default, use swiftc on PATH and download nothing. Each scenario runs in
a fresh process. See swift-host/README.md for the synchronous SwiftUI subset
and check format. Exit 0: pass, 1: failed scenario, 2: input, build or host error.""",
    )
    parser.add_argument("sources", nargs="*", type=Path, metavar="FILE.swift", help="one or more Swift files")
    parser.add_argument("--checks", type=Path, metavar="JSON", help="named scenarios exported for swift-host")
    parser.add_argument("--view", help="root View type for sources without an @main App")
    parser.add_argument("--demo", action="store_true", help="use the Market app and its two scenarios")
    parser.add_argument("--docker", action="store_true", help="use pinned Swift 6.2.3 (pulls 1.23 GB if missing)")
    parser.add_argument("--parallel", "--jobs", type=int, default=2, help="simultaneous scenarios (default 2)")
    parser.add_argument("--repeat", type=int, default=1, help="run the whole suite N times (default 1)")
    parser.add_argument("--timeout", type=int, default=10, help="seconds per scenario (default 10)")
    parser.add_argument("--output", type=Path, help="new results directory (default runs/swift-<timestamp>)")
    parser.add_argument("--json", action="store_true", help="print the JSON summary instead of readable results")
    args = parser.parse_args()
    if args.demo:
        if args.sources or args.checks or args.view:
            parser.error("--demo supplies the sources, app entry point and checks")
        args.sources = [HOST / "examples/Market.swift"]
        args.checks = HOST / "examples/market.json"
    elif not args.sources or not args.checks:
        parser.error("pass FILE.swift [FILE.swift ...] --checks JSON, or --demo")
    if any(path.suffix != ".swift" for path in args.sources):
        parser.error("expected Swift source files, not a project directory or IPA")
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
        command = docker([*sources, checks], output)
    elif not shutil.which("swiftc"):
        raise ValueError("swiftc not found on PATH. Install Swift for Linux or rerun with --docker.")
    command.extend([
        HOST / "run", *sources, "--checks", checks, "--output", output / "swift-host",
        "--jobs", str(args.parallel), "--repeat", str(args.repeat), "--timeout", str(args.timeout),
    ])
    if args.view is not None:
        command.extend(["--view", args.view])
    return command


def run(args):
    output = args.output or Path("runs") / f"swift-{time.time_ns()}"
    command = host_command(args, output.resolve())
    output.mkdir(parents=True, mode=0o700)
    if args.docker:
        print("Docker: pinned Swift 6.2.3 (1.23 GB download if missing)", file=sys.stderr)
    process = subprocess.run(command, stdout=subprocess.PIPE, check=False)
    if not process.stdout or process.returncode not in (0, 1, 2):
        raise ValueError(f"{command[0]} exited {process.returncode} without a Swift host result")
    summary = json.loads(process.stdout)
    (output / "summary.json").write_text(json.dumps(summary, indent=2) + "\n")
    return process.returncode, summary


def show(summary):
    if "error" in summary:
        print(f"vphone swift: {summary['error']}", file=sys.stderr)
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


def main():
    args = options()
    try:
        status, summary = run(args)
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
