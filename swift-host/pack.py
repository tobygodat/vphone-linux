"""Pack one trusted Swift-host executable and its checks, never a build tree."""

import hashlib
import io
import json
import os
import re
import subprocess
import tarfile
import tempfile
from pathlib import Path

import icons
from support import Support

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
WORKER = b"""#!/usr/bin/env python3
import os
import sys
from pathlib import Path

sys.dont_write_bytecode = True
os.umask(0o077)
from vphone_swift import main

sys.exit(main(worker=Path(__file__).resolve().parent))
"""
VIEWER = b"""#!/usr/bin/env python3
import os
import runpy
import sys
from pathlib import Path

sys.dont_write_bytecode = True
os.umask(0o077)
root = Path(__file__).resolve().parent
host = root / "swift-host"
sys.path.insert(0, str(host))
"""
MACHINES = {"x86_64-unknown-linux-gnu": "x86-64", "aarch64-unknown-linux-gnu": "Arm64"}
HOST_FILES = (
    "run", "live_pool.py", "render.py", "layout.py", "motion.py", "lists.py", "cells.py", "gauges.py", "mesh.py", "paint.py", "shades.py", "typeset.py", "text.py", "icons.py", "font/metrics.json", "font/serif.json",
    "font/fitted.json", "font/Inter.woff2", "font/SourceSerif.woff2", "preview", "recorder/index.html", "recorder/preview.css", "recorder/film.js", "recorder/preview.js", "recorder/screen.js", "replay", "replay.html",
)
README = """Private Swift checks for {machine} Linux, not iOS or an IPA.
Only run trusted bundles. This is native code, not a sandbox. Checks, compiled
strings and results may contain private data. Hashes are not signatures.

Requires Python 3.10+, glibc {glibc}+, libstdc++6 and libgcc-s1{more}.
See manifest.json for the exact ELF dependencies, symbol versions and hashes.
The executable includes the Swift runtime and Foundation. See notices/.

./run
./run explore --help   # inspect screens and record JSON steps without Swift
./run explore --live --record new.json --verify verified  # record, then check
./run --repeat 64 --jobs 2 --output results --json
./replay results

Open results/replay.html offline. Clear Phone layout to see the original
semantic drawing. Switching never runs the app. Keep this file private.
For one result only, use a position starting at 1 or the first failure:
./replay results --run 2 --output second.html
./replay results --run first-failure --output failure.html

To record a new test, run ./preview and open the printed loopback URL on
this machine. Use only deterministic apps without external side effects.
Each edit reruns all actions. Do not expose or proxy the server. Select text
to add a check, then Export JSON before reloading. Press Ctrl+C to stop.
Pass the download to ./run --checks /path/to/checks.json

Use a new output directory. Open summary.json and swift-host/report.json
there. Each numbered directory contains the app log and any trace and SVGs.
Exit 0: pass. Exit 1: scenario failed. Exit 2: input or host error.
"""


def digest(path):
    sha = hashlib.sha256()
    with path.open("rb") as file:
        for chunk in iter(lambda: file.read(1024 * 1024), b""):
            sha.update(chunk)
    return sha.hexdigest()


def symbols(args):
    """The icons that stand in for the symbols this app names."""
    texts = [path.read_text(encoding="utf-8", errors="replace") for path in args.sources]
    if args.resources:
        texts += [path.read_text(encoding="utf-8", errors="replace") for path in sorted(args.resources.rglob("*"))
                  if path.suffix in (".json", ".plist", ".strings", ".swift", ".txt", ".csv")]
    if not any(re.search(r"system(Name|Image|SymbolName)\b", text) for text in texts):
        return None
    return icons.subset(texts)


# What an app may need from the other computer, by the names that Ubuntu and Debian give it.
INSTALLED = {"libcurl.so.4": "libcurl4", "libsqlite3.so.0": "libsqlite3-0"}


def fingerprint(args):
    host = ("Batch.c", "LivePool.c", *(path.name for path in sorted(HERE.glob("*.swift"))), "preview_macro.py", "run", "pack.py",
            "support.py", "icons.py", "icons/icons.json", *(f"Combine/{path.name}" for path in sorted((HERE / "Combine").glob("*.swift"))),
            *(f"support/{path.name}" for path in sorted((HERE / "support").iterdir()) if path.is_file()),
            *(str(path.relative_to(HERE)) for path in sorted((HERE / "frameworks").rglob("*.*")) if path.suffix in (".swift", ".c", ".h", ".modulemap")),
            *(f"web/modules/{name}/{name}.swift" for name in ("CoreBluetooth", "CoreLocationUI", "MessageUI", "MultipeerConnectivity")),
            *(f"{name}/{path.name}" for name in ("CoreData", "CoreData/ModelGen", "CoreGraphics", "UIKit") for path in sorted((HERE / name).glob("*.swift"))))
    resources = {}
    if folder := args.resources:
        resources["resources"] = {str(p.relative_to(folder)): digest(p) for p in sorted(folder.rglob("*")) if p.is_file()}
    return {
        **resources,
        "sources": [digest(path) for path in args.sources],
        "checks": digest(args.checks),
        "host": {name: digest(HERE / name) for name in host},
    }


def requirements(app):
    elf = subprocess.check_output(["readelf", "-WdV", app], text=True, env=dict(os.environ, LC_ALL="C"))
    libraries = sorted(re.findall(r"\(NEEDED\).*?\[(.+?)\]", elf))
    allowed = {"libc.so.6", "libm.so.6", "libstdc++.so.6", "libgcc_s.so.1", "ld-linux-x86-64.so.2", "ld-linux-aarch64.so.1"}
    if extra := set(libraries) - allowed - set(INSTALLED):
        raise ValueError(f"Unbundled dependencies: {', '.join(sorted(extra))}")
    if "(RUNPATH)" in elf or "(RPATH)" in elf:
        raise ValueError("Unexpected library search path in executable")
    versions = {}
    for family, version in re.findall(r"Name: (\w+?)_([0-9.]+)", elf):
        versions.setdefault(family, []).append(version)
    if not libraries or "GLIBC" not in versions:
        raise ValueError("Expected a glibc Linux executable")
    minimum = {name: max(values, key=lambda s: tuple(map(int, s.split(".")))) for name, values in versions.items()}
    return {"libraries": libraries, "minimum_versions": minimum}


def write_bundle(app, args, inputs):
    target = json.loads(subprocess.check_output(["swiftc", "-print-target-info"]))
    machine = MACHINES.get(target["target"]["triple"])
    if not machine:
        raise ValueError("Packing requires a Linux x86-64 or Arm64 Swift toolchain")
    license_dir = Path(target["paths"]["runtimeResourcePath"]).parents[1] / "share/swift"
    manifest = {
        "target": target["target"]["triple"],
        "swift": target["compilerVersion"],
        "view": args.view,
        "inputs_sha256": inputs,
        "files_sha256": {},
    }
    with tempfile.TemporaryDirectory() as tmp:
        binary = Path(tmp) / "app"
        subprocess.run(["strip", "-o", binary, app], check=True)
        manifest.update(requirements(binary))
        files = {
            "run": WORKER,
            "preview": VIEWER + b'runpy.run_path(str(host / "preview"))["main"](root / "app")\n',
            "replay": VIEWER + b'runpy.run_path(str(host / "replay"))["main"]()\n',
            "README.txt": README.format(
                machine=machine,
                glibc=manifest["minimum_versions"]["GLIBC"],
                more="".join(f", plus {name}" for file, name in INSTALLED.items() if file in manifest["libraries"]),
            ).encode(),
            "app": binary,
            "checks.json": args.checks,
            **{f"swift-host/{name}": HERE / name for name in HOST_FILES},
            "vphone_swift.py": ROOT / "tools/vphone_swift.py",
            "LICENSE": ROOT / "LICENSE",
            "notices/Swift.txt": license_dir / "LICENSE.txt",
            "notices/Foundation.txt": HERE / "notices/Foundation.txt",
            "notices/ICU.txt": HERE / "notices/ICU.txt",
            "notices/Inter.txt": HERE / "font/OFL.txt",
            "notices/SourceSerif.txt": HERE / "font/OFL-SourceSerif.txt",
        }
        chosen = symbols(args)
        if chosen:
            files["swift-host/icons/icons.json"] = chosen.encode()
            files["notices/Phosphor.txt"] = HERE / "icons/LICENSE.txt"
        if "CoreData" in Support(args.sources).modules:
            files["notices/SwiftUIWeb.txt"] = HERE / "notices/SwiftUIWeb.txt"
        folders = ["vphone-check", "vphone-check/swift-host", "vphone-check/swift-host/recorder", "vphone-check/swift-host/font",
                   "vphone-check/notices", *(["vphone-check/swift-host/icons"] if chosen else [])]
        if app.is_symlink() or "UIKit" in Support(args.sources).modules:
            files["swift-host/support.py"] = HERE / "support.py"
        if app.is_symlink():
            contents = app.resolve().parent
            if (contents / "vphone-assets/vphone-fonts.json").is_file():
                files["swift-host/appfont.py"] = HERE / "appfont.py"
            files["App.app/app"] = files.pop("app")
            folders.append("vphone-check/App.app")
            for path in sorted(contents.rglob("*")):
                name = f"App.app/{path.relative_to(contents)}"
                if path.is_dir():
                    folders.append(f"vphone-check/{name}")
                elif name != "App.app/app":
                    files[name] = path
        with tarfile.open(args.prepare, "x:xz", preset=2) as archive:
            for directory in folders:
                entry = tarfile.TarInfo(directory)
                entry.type, entry.mode = tarfile.DIRTYPE, 0o700
                archive.addfile(entry)
            if app.is_symlink():
                entry = tarfile.TarInfo("vphone-check/app")
                entry.type, entry.linkname = tarfile.SYMTYPE, "App.app/app"
                archive.addfile(entry)
            for name, source in files.items():
                data = source.read_bytes() if isinstance(source, Path) else source
                entry = tarfile.TarInfo(f"vphone-check/{name}")
                entry.mode = 0o700 if name in ("run", "app", "App.app/app", "preview", "replay") else 0o600
                entry.size = len(data)
                archive.addfile(entry, io.BytesIO(data))
                manifest["files_sha256"][name] = hashlib.sha256(data).hexdigest()
            data = (json.dumps(manifest, indent=2) + "\n").encode()
            entry = tarfile.TarInfo("vphone-check/manifest.json")
            entry.mode, entry.size = 0o600, len(data)
            archive.addfile(entry, io.BytesIO(data))
    if inputs != fingerprint(args):
        raise ValueError("Inputs changed while packing; rerun")
    return {"machine": machine, "bytes": args.prepare.stat().st_size, "sha256": digest(args.prepare)}
