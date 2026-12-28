"""Build and run the cases in FOLDER/plan.json. Usage: play.py HOST FOLDER TIMEOUT [web]

Runs beside the compiler, in a container or not. Each scenario gets a directory with its trace.json and printed.txt.
"""

import argparse
import json
import os
import re
import runpy
import signal
import subprocess
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
REFUSED = re.compile(r" is disabled$| takes no touches, because of |^This slider has no step\.|^Expected one control named .*, found 0$")


def execute(command, **more):
    done = subprocess.run([str(part) for part in command], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
                          check=False, **more)
    if done.returncode:
        raise ValueError(done.stdout)
    return done.stdout


class Host:
    """The default host. Programs without a view get a clock that runs all the time, and our modules if they need more than Combine."""

    def __init__(self, host, folder):
        sys.path.insert(0, str(host))
        self.build = runpy.run_path(str(host / "run"))["build"]
        self.sources = [path for path in sorted((host / "Combine").glob("*.swift")) if path.name != "Networking.swift"]
        self.library = folder / "library"
        self.touches = False

    def app(self, args, pumped):
        args.touches = self.touches
        return self.build(args, eventual=pumped)[0]

    def script(self, main, mode, module):
        if not self.library.exists():
            self.library.mkdir()
            execute(["swiftc", "-O", "-wmo", "-swift-version", "6", "-parse-as-library", "-module-name", "Combine", "-emit-object",
                     "-o", self.library / "Combine.o", "-emit-module", "-emit-module-path", self.library / "Combine.swiftmodule",
                     *self.sources])
            execute(["clang", "-c", HERE / "Clock.c", "-o", self.library / "Clock.o"])
        app = main.with_name("app")
        try:
            execute(["swiftc", "-O", "-wmo", "-swift-version", mode, "-module-name", module, "-I", self.library, main,
                     HERE / "Clock.swift", self.library / "Combine.o", self.library / "Clock.o", "-o", app])
            return app
        except ValueError:
            main.write_text(main.read_text() + "\n" + (HERE / "Clock.swift").read_text())
            return self.app(argparse.Namespace(sources=[main], view=None, swift_version=mode, default_isolation="nonisolated", resources=None,
                                               web_project=None, program=[self.library / "Clock.o"]), False)


class Web:
    """The pinned swiftui-web engine, inside its container."""

    def __init__(self, host, folder):
        sys.path.insert(0, str(host / "web"))
        import build

        self.engine = build
        self.clock = folder / "Clock.o"

    def app(self, args, pumped):
        return self.engine.app(args)[0]

    def script(self, main, mode, module):
        if not self.clock.exists():
            execute(["clang", "-c", HERE / "Clock.c", "-o", self.clock])
        app = main.with_name("app")
        execute(["swiftc", "-O", "-wmo", "-swift-version", mode, "-module-name", module, main, HERE / "Clock.swift", self.clock,
                 *self.engine.flags(), *self.engine.link("VphoneShims", "VphoneFrameworks"), "-o", app])
        return app


def attempt(app, directory, steps, still, timeout):
    """Run a scenario. A check fails if it touches a view that is disabled or takes no touches, or adjusts a slider without steps. On
    iOS nothing happens then. Where the recording says so too, such a step counts as done."""
    while True:
        result = launch(app, directory, steps, timeout)
        trace = json.loads((directory / "trace.json").read_text()) if (directory / "trace.json").is_file() else {}
        index = trace.get("completed")
        if index not in still or not REFUSED.search(trace.get("failure") or ""):
            return result
        still, steps = still - {index}, [*steps[:index], ["absent", "vphone: refused"], *steps[index + 1:]]


def launch(app, directory, steps, timeout):
    environment = dict(os.environ, HOME=str(directory), TMPDIR=str(directory), XDG_CACHE_HOME=str(directory),
                       TZ="UTC", LANG="en_US.UTF-8", LC_ALL="en_US.UTF-8")
    with open(directory / "printed.txt", "wb") as printed, open(directory / "errors.txt", "wb") as errors, subprocess.Popen(
        [app], cwd=directory, env=environment, stdin=subprocess.PIPE, stdout=printed, stderr=errors, start_new_session=True,
    ) as process:
        try:
            process.communicate(json.dumps(steps).encode(), timeout=timeout)
        except subprocess.TimeoutExpired:
            os.killpg(process.pid, signal.SIGKILL)
            return "timed out", f"Still running after {timeout} s"
    if process.returncode:
        tail = (directory / "errors.txt").read_text(errors="replace").strip().splitlines()
        return "crashed", f"Exit {process.returncode}. " + next((line for line in tail if "error" in line.lower()), "")
    return "ok", None


def main(host, folder, timeout, engine=None):
    folder = Path(folder)
    builder = (Web if engine else Host)(Path(host), folder)
    results = {"compiler": next(line for line in execute(["swiftc", "--version"]).splitlines() if "Swift version" in line)}
    for name, case in json.loads((folder / "plan.json").read_text()).items():
        start = time.monotonic()
        builder.touches = any(step[0] == "touch" for steps in case["scenarios"].values() for step in steps)
        work = folder / name
        work.mkdir()
        source = work / ("main.swift" if case["script"] else f"{name}.swift")
        source.write_text(case["source"])
        try:
            if case["script"]:
                app = builder.script(source, case["swift"], case["module"])
            else:
                app = builder.app(argparse.Namespace(sources=[source], view=case["view"], swift_version=case["swift"],
                                                     default_isolation="nonisolated", resources=None, web_project=None),
                                  case["pumped"] or any(step[0] == "drag" for steps in case["scenarios"].values() for step in steps))
            error = None
        except ValueError as failure:
            error = str(failure)
        for scenario, steps in case["scenarios"].items():
            if error is None:
                directory = folder / f"{name}.{scenario}"
                directory.mkdir()
                status, detail = attempt(app, directory, steps, set(case.get("still", {}).get(scenario, ())), int(timeout))
            else:
                status, detail = "build", error
            seconds = round(time.monotonic() - start, 1)
            results[f"{name}.{scenario}"] = {"status": status, "error": detail, "seconds": seconds}
            print(f"{name}.{scenario}: {status}, {seconds} s", flush=True)
            start = time.monotonic()
    (folder / "results.json").write_text(json.dumps(results))


if __name__ == "__main__":
    main(*sys.argv[1:])
