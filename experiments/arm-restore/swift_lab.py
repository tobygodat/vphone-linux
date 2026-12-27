import json
import os
import re
import runpy
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

import bench
from swift_guest import MAX_REQUEST

HERE = Path(__file__).resolve().parent
HOST = HERE.parents[1] / "swift-host"
MAX_PARALLEL = 20


def recording(text):
    sys.path.insert(0, str(HOST))
    try:
        scenarios = runpy.run_path(str(HOST / "run"))["scenarios"]
    finally:
        sys.path.pop(0)
    suite = json.loads(text, object_pairs_hook=scenarios)
    if not isinstance(suite, dict) or not suite:
        raise ValueError("Expected a nonempty JSON object of named scenarios")
    for name, steps in suite.items():
        if any(step[0] == "eventually" for step in steps):
            raise ValueError(f"{name}: eventually needs the wait-enabled host. Use ./vphone swift instead.")
        if len(json.dumps(steps)) > MAX_REQUEST:
            raise ValueError(f"{name}: encoded steps exceed the 32 KiB console limit")
    return suite


def stage(context, sources, view):
    if view is not None and not re.fullmatch("[A-Za-z_][A-Za-z_0-9]*", view):
        raise ValueError("--view requires a type name, e.g. ContentView")
    for path in sources:
        if path.suffix != ".swift" or not path.is_file() or path.is_symlink():
            raise ValueError(f"Expected a regular .swift file: {path}")
    inputs = [
        (path, context / path.name)
        for path in (*HOST.glob("*.swift"), HOST / "preview_macro.py", HERE / "compile", HERE / "no_responses.c")
    ]
    (context / "Combine").mkdir()
    inputs.append((HOST / "Combine/Core.swift", context / "Combine/Core.swift"))
    app = context / "app"
    for i, path in enumerate(sources):
        folder = app / f"{i:04d}"
        folder.mkdir(parents=True)
        inputs.append((path, folder / path.name))
    for path, copy in inputs:
        shutil.copyfile(path, copy)
    if view:
        folder = app / "entry"
        folder.mkdir()
        (folder / "HostEntry.swift").write_text(
            "import SwiftUI\n@main struct HostEntry: App {\n"
            "    var body: some Scene { WindowGroup { " + view + "() } }\n}\n"
        )
    return inputs


def docker(*args, data=None):
    result = subprocess.run(["docker", *args], input=data, capture_output=True, check=False)
    if result.returncode:
        detail = result.stderr.decode(errors="replace").strip()
        if args[0] == "build":
            detail = detail.partition("bash compile app\n")[2].partition("\n------")[0] or detail
            if "undefined symbol: main" in detail:
                detail += "\nInclude one @main App or pass --view RootView."
            if "no such module" in detail:
                detail += "\nUse the Linux Swift subset. Apple SDKs and packages are unavailable."
        raise ValueError(f"docker {args[0]} exited {result.returncode}: {detail}")
    return result.stdout


def check_parallel(parallel):
    if not 1 <= parallel <= MAX_PARALLEL:
        raise ValueError(f"Use 1–{MAX_PARALLEL} parallel workers")


def check_workers(parallel, jobs, reuse_guests):
    check_parallel(parallel)
    if jobs is not None:
        if parallel != 1 or not 1 <= jobs <= MAX_PARALLEL:
            raise ValueError(f"Use 1–{MAX_PARALLEL} jobs without --parallel")
    elif reuse_guests:
        raise ValueError("--reuse-guests requires --jobs")


def launch(sources, cases, parallel, *, view=None, start=None, jobs=None, reuse_guests=False):
    check_workers(parallel, jobs, reuse_guests)
    if not cases:
        raise ValueError("Use at least one scenario")
    began = time.monotonic()
    with tempfile.TemporaryDirectory() as work:
        context = Path(work) / "build"
        context.mkdir()
        inputs = stage(context, sources, view)
        lab = Path(work) / "lab"
        docker("build", "--progress=plain", "-f", HERE / "Swift.Dockerfile", "-o", lab, context)
        image = docker("build", "-q", "-", data=(HERE / "Dockerfile").read_bytes()).decode().strip()
        build_ms = bench.ms(began)
        lab.chmod(0o755)
        for name in ("bench.py", "restore.py", "vm.py", "swift_guest.py", "swift.c"):
            shutil.copyfile(HERE / name, lab / name)
            (lab / name).chmod(0o644)
        cpus = ",".join(map(str, sorted(os.sched_getaffinity(0))[:2]))
        limit = os.environ.get("ARM_MEMORY", "1g")
        report = json.loads(
            docker(
                "run",
                "--rm",
                "-i",
                "--network=none",
                "--memory",
                limit,
                "--memory-swap",
                limit,
                "--shm-size",
                limit,
                "--cpuset-cpus",
                os.environ.get("ARM_CPUS", cpus),
                "-v",
                f"{lab}:/lab:ro",
                image,
                "python3",
                "-B",
                "/lab/swift_guest.py",
                data=json.dumps(
                    {
                        "cases": cases,
                        "parallel": jobs or parallel,
                        "start": start,
                        "reuse_guests": reuse_guests,
                    }
                ).encode(),
            )
        )
        for path, copy in inputs:
            if path.read_bytes() != copy.read_bytes():
                raise ValueError(f"{path} changed during the run; rerun")
    results = report["results"]
    if len(results) != len(cases):
        raise ValueError("Missing guest result")
    failed = sum(not result["ok"] for result in results)
    report.update(
        ok=not failed, failed=failed, parallel=parallel, build_ms=build_ms, elapsed_ms=bench.ms(began)
    )
    if jobs is not None:
        report.update(jobs=jobs, reuse_guests=reuse_guests)
    return report


def exit_code(report):
    for result in report["results"]:
        code = result["arm_exit"] or result["native_exit"]
        if code:
            return code if code > 0 else 128 - code
    return int(not report["ok"])
