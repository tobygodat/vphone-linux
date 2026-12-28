"""Fetch, build and start the pinned swiftui-web engine for `vphone swift --engine web`."""

import fcntl
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from contextlib import contextmanager
from pathlib import Path

import patches

HERE = Path(__file__).resolve().parent
URL = "https://github.com/iamcgn/swiftui-web.git"
COMMIT = "d4e2e21afe9bb0a041bab39d659a9f15a4eeca68"
NAME = f"swiftui-web {COMMIT[:7]}"


def digest(*parts):
    value = hashlib.sha256()
    for part in parts:
        value.update(part.read_bytes() if isinstance(part, Path) else part.encode())
    return value.hexdigest()[:12]


def container(*mounts, network=False):
    """An offline, unprivileged container. A mount is (folder, place) and read-only, or (folder, place, "rw")."""
    command = [
        "docker", "run", "--rm", "--init", "--cap-drop=ALL", "--security-opt=no-new-privileges", "--read-only",
        "--tmpfs", "/tmp:exec", "--user", f"{os.getuid()}:{os.getgid()}", "-e", "HOME=/tmp",
        "-e", "PYTHONDONTWRITEBYTECODE=1", "-e", "VPHONE_WINDOW", "-e", "VPHONE_WEB_REACHABILITY", "-v", f"{HERE}:/web:ro",
    ]
    for folder, place, *mode in mounts:
        command += ["-v", f"{folder}:{place}:{mode[0] if mode else 'ro'}"]
    if not network:
        command.append("--network=none")
        if "VPHONE_WEB_LOCATION" in os.environ:
            point = os.environ["VPHONE_WEB_LOCATION"].split(",")
            if len(point) != 2 or not all(re.fullmatch(r"[+-]?[0-9]+(?:\.[0-9]+)?", value) and abs(float(value)) <= limit
                                          for value, limit in zip(point, (90, 180))):
                raise ValueError("VPHONE_WEB_LOCATION needs latitude,longitude in decimal degrees, for example 48.5,-2.25")
            command += ["-e", "VPHONE_WEB_LOCATION"]
    return command


def step(name, command):
    result = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, check=False)
    if name == "Engine build" and result.returncode == 137:
        raise ValueError("Engine build killed (exit 137). Check Docker’s memory limit; allow at least 4 GiB for the first build.")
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
    patches.install(src)


def cache():
    return Path(os.getenv("XDG_CACHE_HOME") or Path.home() / ".cache").resolve() / "vphone-swiftui-web"


def prepare():
    """Return the image and the directory of the built engine, building either if missing."""
    if not shutil.which("docker"):
        raise ValueError("--engine web needs a local Docker engine")
    dockerfile = HERE / "Dockerfile"
    image = "vphone-swiftui-web:" + digest(dockerfile)
    base = cache()
    root = base / digest(COMMIT, dockerfile, *patches.inputs())
    names = ("build.py", "shims.py", "reports.py", "Adapter.swift", "Locale.swift", "Start.c", "Start.h")
    answers = HERE.parent / "support/Responses.swift"
    adapter = digest(*(HERE / name for name in names), answers, *sorted((HERE / "modules").rglob("*.swift")))
    base.mkdir(mode=0o700, parents=True, exist_ok=True)
    with (base / "lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        if subprocess.run(["docker", "image", "inspect", image], capture_output=True, check=False).returncode:
            print("swiftui-web: building the toolchain image (downloads about 1.5 GB once)", file=sys.stderr)
            step("Image build", ["docker", "build", "-q", "-t", image, "-f", str(dockerfile), str(HERE)])
        engine = root, "/engine", "rw"
        if not (root / "engine").exists():
            print("swiftui-web: fetching and building the engine (several minutes, once)", file=sys.stderr)
            shutil.rmtree(root, ignore_errors=True)
            root.mkdir()
            fetch(root / "src")
            step("Dependency fetch", [*container(engine, network=True), image, "swift", "package", "--package-path", "/engine/src",
                                      "--scratch-path", "/engine/build", "resolve"])
            step("Engine build", [*container(engine, (HERE.parent, "/host")), image, "python3", "/web/build.py", "engine"])
            (root / "engine").touch()
        stamp = root / "adapter"
        if not stamp.exists() or stamp.read_text() != adapter:
            print("swiftui-web: building the modules that apps import", file=sys.stderr)
            stamp.unlink(missing_ok=True)
            step("Adapter build", [*container(engine, (answers, "/Responses.swift")), image, "python3", "/web/build.py", "adapter"])
            stamp.write_text(adapter)
    return image, root


@contextmanager
def project(reader, image, update=False):
    """Yield a file that names the app's packages and models, the folders it mentions, and the packages left out."""
    from fetch import Record, resolve

    folder = cache() / "packages"
    if update:
        Record(folder, str(reader.root)).forget()
    packages, problems = resolve(reader.packages(), folder, lambda package: [*container((package, "/package")), image])
    models = [reader.root / path for path in reader.members if path.endswith((".xcdatamodeld", ".xcdatamodel"))]
    with tempfile.TemporaryDirectory(prefix="swift-project-") as temp:
        path = Path(temp) / "project.json"
        path.write_text(json.dumps({
            "models": [str(model) for model in models], "problems": problems,
            "packages": {name: (str(place), manifest) for name, (place, manifest) in packages.items()},
        }))
        yield path, [path, *models, *(place for place, _ in packages.values())], problems
