"""Fetch, build and start the pinned swiftui-web engine for `vphone swift --engine web`."""

import fcntl
import hashlib
import os
import shutil
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
URL = "https://github.com/iamcgn/swiftui-web.git"
COMMIT = "d4e2e21afe9bb0a041bab39d659a9f15a4eeca68"
NAME = f"swiftui-web {COMMIT[:7]}"
ENTRY = "Sources/SwiftUI/SwiftUI.swift"
HOOKS = [
    ("extension App {\n", "nonisolated(unsafe) public var _vphoneHook: (@MainActor (Runtime) -> Void)?\n"
     "nonisolated(unsafe) public var _vphoneTextEngine: (@MainActor () -> any TextEngine)?\n\nextension App {\n"),
    ("            let runtime = Runtime()\n", "            let runtime = Runtime()\n"
     "            if let engine = _vphoneTextEngine { runtime.textEngine = engine() }\n"),
    ("            runtime.mount(Self._rootView())\n", "            runtime.mount(Self._rootView())\n"
     "            if let hook = _vphoneHook { hook(runtime); return }\n"),
]
TARGET = """
package.targets.append(.executableTarget(name: "VphoneEngine", dependencies: [
    "SwiftUI", "SwiftUIWebCore", .product(name: "WebGraphicsCairo", package: "WebGraphics"),
], path: "Vphone"))
"""
MAIN = "import SwiftUI\n@main struct Main: App { var body: some Scene { WindowGroup { Text(\"\") } } }\n"


def digest(*parts):
    value = hashlib.sha256()
    for part in parts:
        value.update(part if isinstance(part, bytes) else part.encode())
    return value.hexdigest()[:12]


def container(root, *, network=False, readonly=True):
    command = [
        "docker", "run", "--rm", "--init", "--cap-drop=ALL", "--security-opt=no-new-privileges", "--read-only",
        "--tmpfs", "/tmp:exec", "--user", f"{os.getuid()}:{os.getgid()}", "-e", "HOME=/tmp",
        "-e", "PYTHONDONTWRITEBYTECODE=1", "-v", f"{HERE}:/web:ro", "-v", f"{root}:/engine:{'ro' if readonly else 'rw'}",
    ]
    if not network:
        command.append("--network=none")
    return command


def step(name, command):
    result = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, check=False)
    if result.returncode:
        raise ValueError(f"{name} exited {result.returncode}\n" + "\n".join(result.stdout.splitlines()[-40:]))


def fetch(src):
    git = ["git", "-C", str(src)]
    step("Engine fetch", ["git", "init", "-q", str(src)])
    step("Engine fetch", [*git, "remote", "add", "origin", URL])
    step("Engine fetch", [*git, "sparse-checkout", "set", "--no-cone", "/*", "!*.png", "!*.swiftinterface", "!/Apps", "!/Playwright"])
    step("Engine fetch", [*git, "fetch", "-q", "--depth", "1", "--filter=blob:none", "origin", COMMIT])
    step("Engine fetch", [*git, "checkout", "-q", "FETCH_HEAD"])
    head = subprocess.check_output([*git, "rev-parse", "HEAD"], text=True).strip()
    if head != COMMIT:
        raise ValueError(f"Expected engine {COMMIT}, got {head}")
    path = src / ENTRY
    text = path.read_text()
    for old, new in HOOKS:
        if text.count(old) != 1:
            raise ValueError(f"{ENTRY} needs exactly one {old.strip()!r}. Update the engine pin and hooks together")
        text = text.replace(old, new)
    path.write_text(text)
    with (src / "Package.swift").open("a") as manifest:
        manifest.write(TARGET)
    (src / "Vphone").mkdir()
    (src / "Vphone/Main.swift").write_text(MAIN)


def prepare():
    """Return the image and the directory of the built engine, building either if missing."""
    if not shutil.which("docker"):
        raise ValueError("--engine web needs a local Docker engine")
    dockerfile = (HERE / "Dockerfile").read_bytes()
    image = "vphone-swiftui-web:" + digest(dockerfile)
    build = (HERE / "build.py").read_bytes()
    base = Path(os.getenv("XDG_CACHE_HOME") or Path.home() / ".cache").resolve() / "vphone-swiftui-web"
    root = base / digest(COMMIT, str(HOOKS), TARGET, MAIN, dockerfile)
    adapter = digest(build, *((HERE / name).read_bytes() for name in ("Adapter.swift", "Locale.swift", "Start.c", "Start.h")))
    base.mkdir(mode=0o700, parents=True, exist_ok=True)
    with (base / "lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        if subprocess.run(["docker", "image", "inspect", image], capture_output=True, check=False).returncode:
            print("swiftui-web: building the toolchain image (downloads about 1.5 GB once)", file=sys.stderr)
            step("Image build", ["docker", "build", "-q", "-t", image, "-f", str(HERE / "Dockerfile"), str(HERE)])
        if not (root / "engine").exists():
            print("swiftui-web: fetching and building the engine (several minutes, once)", file=sys.stderr)
            shutil.rmtree(root, ignore_errors=True)
            root.mkdir()
            fetch(root / "src")
            command = container(root, network=True, readonly=False)
            step("Dependency fetch", [*command, image, "swift", "package", "--package-path", "/engine/src",
                                      "--scratch-path", "/engine/build", "resolve"])
            command = container(root, readonly=False)
            step("Engine build", [*command, image, "python3", "/web/build.py", "engine"])
            (root / "engine").touch()
        stamp = root / "adapter"
        if not stamp.exists() or stamp.read_text() != adapter:
            command = container(root, readonly=False)
            step("Adapter build", [*command, image, "python3", "/web/build.py", "adapter"])
            stamp.write_text(adapter)
    return image, root
