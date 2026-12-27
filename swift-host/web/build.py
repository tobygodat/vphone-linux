"""Build the pinned engine and apps for it. Runs inside the engine's container."""

import fcntl
import hashlib
import json
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
ENGINE = Path("/engine")
SOURCE = ENGINE / "src"
PRODUCTS = ENGINE / "build/out/Products/Release-linux-x86_64"
LIBRARY = ENGINE / "lib"


def execute(command, action):
    result = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, check=False)
    if result.returncode:
        raise ValueError(f"{action} exited {result.returncode}\n{result.stdout}")
    if result.stdout and action == "swiftc":
        print(result.stdout, file=sys.stderr)


def flags():
    maps = [
        "Packages/UIKitWeb/Sources/UIKitWebCTypes", "Packages/WebGraphics/Sources/CCairo",
        "Packages/WebGraphics/Sources/WebCGGeometry", "Packages/WebGraphics/Sources/WebNSRange",
    ]
    macros = PRODUCTS / "SwiftUIWebMacros"
    result = ["-I", str(PRODUCTS), "-I", "/usr/include/cairo", "-load-plugin-executable", f"{macros}#{macros.name}",
              "-use-ld=lld", "-L", str(LIBRARY), "-lVphoneAdapter", "-lVphoneEngine", "-Xlinker", "-rpath", "-Xlinker", str(LIBRARY)]
    for path in maps:
        result += ["-Xcc", f"-fmodule-map-file={SOURCE / path / 'module.modulemap'}"]
    return result


def engine():
    execute(["swift", "build", "--package-path", str(SOURCE), "-c", "release", "--disable-automatic-resolution",
             "--scratch-path", str(ENGINE / "build"), "--product", "VphoneEngine"], "Engine build")
    listing, = (ENGINE / "build").rglob("VphoneEngine.LinkFileList")
    objects = [line for line in listing.read_text().splitlines() if Path(line).name != "VphoneEngine.o"]
    LIBRARY.mkdir(exist_ok=True)
    execute(["swiftc", "-emit-library", "-use-ld=lld", "-o", str(LIBRARY / "libVphoneEngine.so"), *objects, "-lcairo",
             "-Xlinker", "--strip-debug"], "Engine link")


def adapter():
    with tempfile.TemporaryDirectory() as temp:
        start = f"{temp}/Start.o"
        execute(["clang", "-O2", "-fPIC", "-I/usr/include/cairo", "-c", str(HERE / "Start.c"), "-o", start], "clang")
        options = [flag for flag in flags() if flag != "-lVphoneAdapter"]
        execute(["swiftc", "-O", "-wmo", "-swift-version", "6", "-parse-as-library", "-module-name", "VphoneAdapter",
                 "-import-objc-header", str(HERE / "Start.h"), "-emit-library", str(HERE / "Adapter.swift"), start,
                 *options, "-lcairo", "-o", str(LIBRARY / "libVphoneAdapter.so")], "Adapter build")
    execute(["swiftc", "-O", "-wmo", "-swift-version", "6", "-parse-as-library", "-module-name", "VphoneLocale",
             "-c", str(HERE / "Locale.swift"), "-o", str(LIBRARY / "Locale.o")], "Locale build")


def app(args):
    """Return the built app and whether it was cached."""
    sources = [path.resolve(strict=True) for path in args.sources]
    options = ["-swift-version", args.swift_version, "-O", "-wmo", "-parse-as-library", "-module-name", "App"]
    if args.default_isolation != "nonisolated":
        options += ["-default-isolation", args.default_isolation]
    cache = Path("/cache/apps")
    cache.mkdir(parents=True, exist_ok=True)

    def key():
        library = [(path.name, path.stat().st_mtime_ns, path.stat().st_size) for path in sorted(LIBRARY.iterdir())]
        files = [(str(path), hashlib.sha256(path.read_bytes()).hexdigest()) for path in sources]
        return hashlib.sha256(json.dumps([library, options, args.view, files]).encode()).hexdigest()

    initial = key()
    target = cache / initial
    with (cache / "lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        if (target / "app").is_file():
            return target / "app", "hit"
        with tempfile.TemporaryDirectory(dir=cache) as temp:
            work = Path(temp) / "app"
            work.mkdir()
            inputs = [str(path) for path in sources]
            if args.view:
                if not re.fullmatch("[A-Za-z_][A-Za-z_0-9]*", args.view):
                    raise ValueError("--view requires a type name, e.g. ContentView")
                entry = Path(temp) / "HostEntry.swift"
                entry.write_text("import SwiftUI\n@main struct HostEntry: App {\n"
                                 "    var body: some Scene { WindowGroup { " + args.view + "() } }\n}\n")
                inputs.append(str(entry))
            execute(["swiftc", *options, *inputs, str(LIBRARY / "Locale.o"), *flags(), "-o", str(work / "app")], "swiftc")
            if key() != initial:
                raise ValueError("Source changed during compilation; rerun")
            work.rename(target)
    return target / "app", "built"


if __name__ == "__main__":
    try:
        os.umask(0o022)
        {"engine": engine, "adapter": adapter}[sys.argv[1]]()
    except ValueError as error:
        sys.exit(str(error))
