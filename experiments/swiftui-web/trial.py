#!/usr/bin/env python3
"""Run unmodified SwiftUI source on a pinned swiftui-web build. Opt-in; the normal host does not use this."""

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
URL = "https://github.com/iamcgn/swiftui-web.git"
COMMIT = "d4e2e21afe9bb0a041bab39d659a9f15a4eeca68"
IMAGE = "vphone-swiftui-web:" + COMMIT[:12]
ENTRY = "Sources/SwiftUI/SwiftUI.swift"
MARK = "\n// vphone trial\n"
HOOKS = [
    ("extension App {\n", "nonisolated(unsafe) public var _vphoneHook: (@MainActor (Runtime) -> Void)?\n"
     "nonisolated(unsafe) public var _vphoneTextEngine: (@MainActor () -> any TextEngine)?\n\nextension App {\n"),
    ("            let runtime = Runtime()\n", "            let runtime = Runtime()\n"
     "            if let engine = _vphoneTextEngine { runtime.textEngine = engine() }\n"),
    ("            runtime.mount(Self._rootView())\n", "            runtime.mount(Self._rootView())\n"
     "            if let hook = _vphoneHook { hook(runtime); return }\n"),
]
TARGETS = """
let trialSwift: [SwiftSetting] = [.swiftLanguageMode(Context.environment["TRIAL_SWIFT"] == "5" ? .v5 : .v6)]
package.targets += [
    .target(name: "VphoneStart", path: "Trial/Start"),
    .target(name: "VphoneTrial", dependencies: [
        "VphoneStart", "SwiftUI", "SwiftUIWebCore", .product(name: "WebGraphicsCairo", package: "WebGraphics"),
    ], path: "Trial/Adapter"),
    .executableTarget(name: "TrialApp", dependencies: ["VphoneTrial", "SwiftUI"], path: "Trial/App", swiftSettings: trialSwift),
]
"""


def cache():
    return Path(os.getenv("XDG_CACHE_HOME") or Path.home() / ".cache").resolve() / "vphone-swiftui-web" / COMMIT[:12]


def box(root, command, *, network=False, mounts=(), env=()):
    args = ["docker", "run", "--rm", "--user", f"{os.getuid()}:{os.getgid()}", "--cap-drop", "ALL",
            "--security-opt", "no-new-privileges", "--read-only", "--tmpfs", "/tmp:exec", "--pids-limit", "2048",
            "-v", f"{root}:/engine", "-w", "/engine/src", "-e", "HOME=/engine/home"]
    if not network:
        args += ["--network", "none"]
    for host, guest, mode in mounts:
        args += ["-v", f"{host}:{guest}:{mode}"]
    for item in env:
        args += ["-e", item]
    return subprocess.run([*args, IMAGE, *command], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)


def build(root, product, swift="6"):
    return box(root, ["swift", "build", "-c", "release", "--disable-automatic-resolution", "--scratch-path",
                      "/engine/build", "--product", product], env=[f"TRIAL_SWIFT={swift}"])


def patch(src):
    path = src / ENTRY
    text = path.read_text()
    for old, new in HOOKS:
        if text.count(old) != 1:
            raise ValueError(f"{ENTRY} no longer has exactly one {old.strip()!r}; update the pin and hooks together")
        text = text.replace(old, new)
    path.write_text(text)
    manifest = src / "Package.swift"
    manifest.write_text(manifest.read_text() + MARK + TARGETS)


def adapter(src):
    for name, folder in (("Adapter.swift", "Adapter"), ("Start.c", "Start")):
        target = src / "Trial" / folder
        target.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(HERE / name, target / name)
    include = src / "Trial/Start/include"
    include.mkdir(exist_ok=True)
    (include / "Start.h").write_text("void vphone_anchor(void);\n")


def install(src, sources):
    app = src / "Trial/App"
    shutil.rmtree(app, ignore_errors=True)
    app.mkdir(parents=True)
    for i, source in enumerate(sources):
        shutil.copyfile(source, app / f"{i:03}-{source.name}")


def check(result, action):
    if result.returncode:
        lines = [line for line in result.stdout.splitlines() if re.search(r"error:", line)]
        raise ValueError(f"{action} failed:\n" + "\n".join(lines[:20] or result.stdout.splitlines()[-20:]))


def setup():
    root, src = cache(), cache() / "src"
    if (root / "ready").exists():
        return root
    shutil.rmtree(root, ignore_errors=True)
    (root / "home").mkdir(parents=True)
    subprocess.run(["docker", "build", "-q", "-t", IMAGE, "-f", HERE / "Dockerfile", HERE], check=True, stdout=subprocess.DEVNULL)
    git = ["git", "-C", src]
    subprocess.run(["git", "init", "-q", src], check=True)
    subprocess.run([*git, "sparse-checkout", "set", "--no-cone", "/*", "!*.png", "!*.swiftinterface", "!/Apps", "!/Playwright"], check=True)
    subprocess.run([*git, "remote", "add", "origin", URL], check=True)
    subprocess.run([*git, "fetch", "-q", "--depth", "1", "--filter=blob:none", "origin", COMMIT], check=True)
    subprocess.run([*git, "checkout", "-q", "FETCH_HEAD"], check=True)
    head = subprocess.check_output([*git, "rev-parse", "HEAD"], text=True).strip()
    if head != COMMIT:
        raise ValueError(f"Expected {COMMIT}, got {head}")
    patch(src)
    adapter(src)
    install(src, [HERE / "Hello.swift"])
    check(box(root, ["swift", "package", "resolve", "--scratch-path", "/engine/build"], network=True), "Dependency fetch")
    print("Building the engine offline. This takes several minutes, once.", file=sys.stderr)
    check(build(root, "TrialApp"), "Engine build")
    (root / "ready").touch()
    return root


def run(args):
    sources = [p.resolve(strict=True) for p in args.sources]
    cases = json.loads(args.checks.read_text())
    if not isinstance(cases, dict) or not cases:
        raise ValueError("Expected a nonempty JSON object of named scenarios")
    root = setup()
    adapter(root / "src")
    install(root / "src", sources)
    output = args.output.resolve()
    output.mkdir(parents=True)
    check(build(root, "TrialApp", args.swift), "App build")
    shutil.copyfile(root / "build/release/TrialApp", output / "app")
    (output / "app").chmod(0o755)
    results = []
    for i, (name, steps) in enumerate(cases.items(), 1):
        folder = output / f"{i:04}"
        folder.mkdir()
        (folder / "steps.json").write_text(json.dumps(steps))
        done = box(root, ["sh", "-c", "timeout 60 /out/app < /case/steps.json"],
                   mounts=[(output, "/out", "ro"), (folder, "/case", "rw")],
                   env=["VPHONE_TRACE=/case/trace.json", "VPHONE_PNG=/case/screen.png"])
        (folder / "app.log").write_text(done.stdout)
        trace = json.loads((folder / "trace.json").read_text()) if (folder / "trace.json").exists() else {}
        result = {"name": name, "completed": trace.get("completed", 0), "steps": len(steps)}
        result["ok"] = done.returncode == 0 and "failure" not in trace and result["completed"] == len(steps)
        if not result["ok"]:
            result["error"] = trace.get("failure", f"App exited {done.returncode}; see app.log")
        results.append(result)
    report = {"engine": f"swiftui-web {COMMIT}", "ok": all(r["ok"] for r in results), "results": results}
    (output / "report.json").write_text(json.dumps(report, indent=2, ensure_ascii=False) + "\n")
    print(json.dumps(report, ensure_ascii=False))
    return 0 if report["ok"] else 1


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("sources", nargs="+", type=Path)
    parser.add_argument("--checks", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--swift", choices=["5", "6"], default="6", help="language mode for the app")
    try:
        return run(parser.parse_args())
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        print(error, file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
