"""Build the pinned engine and apps for it. Runs inside the engine's container."""

import base64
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

import source

HERE = Path(__file__).resolve().parent
CGROUP = Path("/sys/fs/cgroup")
ENGINE = Path("/engine")
SOURCE = ENGINE / "src"
PRODUCTS = ENGINE / "build/out/Products/Release-linux-x86_64"
LIBRARY = ENGINE / "lib"
MODULE_MAPS = [
    "Packages/UIKitWeb/Sources/UIKitWebCTypes", "Packages/WebGraphics/Sources/CCairo",
    "Packages/WebGraphics/Sources/WebCGGeometry", "Packages/WebGraphics/Sources/WebNSRange", "Sources/WebCLGeometry",
    "Packages/Shadows/Sources/OSSubmodules/include", "Packages/Shadows/Sources/SCSubmodules/include",
    "Packages/UIKitWeb/Sources/UIKitSubmodules/include",
]
# Apple's SwiftUI and UIKit bring these in; an app may use them without an import.
IMPLICIT = "Combine FoundationNetworking VphoneFoundation CoreGraphics Observation AudioToolbox ImageIO Security QuartzCore".split()


def engine_jobs(group):
    """Budget one whole-module Swift compilation per 4 GiB, including build-system overhead."""
    memory = os.sysconf("SC_PAGE_SIZE") * os.sysconf("SC_PHYS_PAGES")
    for file in ("memory.max", "memory/memory.limit_in_bytes"):
        try:
            memory = min(memory, int((group / file).read_text()))
        except (OSError, ValueError):
            continue
    return max(1, min(len(os.sched_getaffinity(0)), memory // (4 << 30)))


def execute(command, action):
    result = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, check=False)
    if result.returncode:
        if action == "Engine build":
            try:
                events = dict(line.split() for line in (CGROUP / "memory.events").read_text().splitlines())
            except (OSError, ValueError):
                events = {}
            if int(events.get("oom_kill", 0)):
                raise ValueError("The Swift compiler ran out of memory. Give Docker at least 4 GiB for the first web engine build.")
        raise ValueError(f"{action} exited {result.returncode}\n{result.stdout}")


def maps():
    return [flag for path in MODULE_MAPS for flag in ("-Xcc", f"-fmodule-map-file={SOURCE / path / 'module.modulemap'}")]


def flags():
    """Compiler options for apps and packages."""
    result = ["-I", str(LIBRARY), "-I", str(PRODUCTS), "-I", "/usr/include/cairo", *maps()]
    for name in IMPLICIT:
        result += ["-Xfrontend", "-import-module", "-Xfrontend", name]
    for path in sorted(PRODUCTS.glob("*Macros")):
        if path.is_file() and os.access(path, os.X_OK):
            result += ["-load-plugin-executable", f"{path}#{path.name}"]
    return result


def link(*names):
    return ["-use-ld=lld", "-L", str(LIBRARY), *(f"-l{name}" for name in names), "-Xlinker", "-rpath", "-Xlinker", str(LIBRARY)]


def engine():
    sys.path.append("/host")
    import symbols

    symbols.install(SOURCE)
    jobs = str(engine_jobs(CGROUP))
    for product in ("VphoneFrameworks", "CoreDataModelGen"):
        execute(["swift", "build", "-j", jobs, "-debug-info-format", "none", "--package-path", str(SOURCE),
                 "-c", "release", "--disable-automatic-resolution",
                 "--scratch-path", str(ENGINE / "build"), "--product", product], "Engine build")
    LIBRARY.mkdir(exist_ok=True)
    shutil.copy("/host/icons/LICENSE.txt", LIBRARY / "Phosphor.txt")
    execute(["strip", "--strip-debug", "-o", str(LIBRARY / "libVphoneFrameworks.so"), str(PRODUCTS / "libVphoneFrameworks.so")],
            "Engine library")


def adapter():
    import shims

    shutil.copy(SOURCE / "Inter.woff2", LIBRARY)
    with tempfile.TemporaryDirectory() as temp:
        options = ["-I", str(PRODUCTS), "-I", "/usr/include/cairo", *maps()]
        objects = shims.build(SOURCE, options, LIBRARY, Path(temp))
        options += ["-D", "VPHONE_WEB", "/Responses.swift"]
        execute(["swiftc", "-emit-library", *objects, *link("VphoneFrameworks"), "-o", str(LIBRARY / "libVphoneShims.so")], "Module link")
        start = f"{temp}/Start.o"
        execute(["clang", "-O2", "-fPIC", "-I/usr/include/cairo", "-I/usr/include/freetype2", "-I/usr/include/harfbuzz",
                 "-c", str(HERE / "Start.c"), "-o", start], "clang")
        execute(["swiftc", "-O", "-wmo", "-swift-version", "6", "-parse-as-library", "-module-name", "VphoneAdapter",
                 "-import-objc-header", str(HERE / "Start.h"), "-emit-library", str(HERE / "Adapter.swift"), start, *options,
                 *link("VphoneFrameworks"), "-lcairo", "-lfontconfig", "-lfreetype", "-lharfbuzz",
                 "-o", str(LIBRARY / "libVphoneAdapter.so")], "Adapter build")
    execute(["swiftc", "-O", "-wmo", "-swift-version", "6", "-parse-as-library", "-module-name", "VphoneLocale",
             "-c", str(HERE / "Locale.swift"), "-o", str(LIBRARY / "Locale.o")], "Locale build")


def pdf_image(file):
    """Rasterize a single-page image set, preserving the page's point size and transparency."""
    try:
        info = subprocess.run(["pdfinfo", file], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=5, check=True)
        size = re.search(rb"^Page size:\s+([\d.]+) x ([\d.]+) pts", info.stdout, re.M)
        if not size or not re.search(rb"^Pages:\s+1\s*$", info.stdout, re.M):
            return None
        width, height = map(float, size.groups())
        if not all(0 < side <= 16384 for side in (width, height)):
            return None
        if re.search(rb"^Page rot:\s+(90|270)\s*$", info.stdout, re.M):
            width, height = height, width
        pixels = max(1, min(1200, round(max(width, height) * 3)))
        subprocess.run(["pdftocairo", "-singlefile", "-png", "-transp", "-scale-to", str(pixels), file, file],
                       stderr=subprocess.DEVNULL, timeout=10, check=True)
        return width, height
    except (ValueError, subprocess.SubprocessError):
        return None


def pictures(bundle):
    """Cairo reads only PNG, so draw the catalog's other formats as PNG."""
    index = bundle / "vphone-assets.json"
    if not index.exists():
        return
    assets, drawn = json.loads(index.read_text()), {}
    for name, picture in list(assets["images"].items()):
        file = bundle / "vphone-assets" / picture["file"]
        if file.suffix == ".png":
            continue
        if file.suffix == ".pdf":
            if file not in drawn:
                drawn[file] = pdf_image(file)
            if not drawn[file]:
                del assets["images"][name]
                assets["problems"]["image"][name] = "expected a readable single-page PDF image"
                continue
            scale = picture.pop("scale")
            picture["width"], picture["height"] = (side / scale for side in drawn[file])
        elif file not in drawn:
            vector = file.suffix == ".svg"
            width, height = picture["width"], picture["height"]
            scale = min(3 if vector else 2, 1200 / max(width, height))
            data = base64.b64encode(file.read_bytes()).decode()
            page = (f'<svg xmlns="http://www.w3.org/2000/svg" width="{width * scale}" height="{height * scale}">'
                    f'<image href="data:image/{"svg+xml" if vector else "jpeg"};base64,{data}" '
                    f'width="{width * scale}" height="{height * scale}"/></svg>')
            drawn[file] = subprocess.run(["rsvg-convert", "--unlimited", "-o", f"{file}.png"], input=page.encode(),
                                         capture_output=True, check=False).returncode == 0
        if drawn[file]:
            picture["file"] += ".png"
    index.write_text(json.dumps(assets))


def fonts(bundle):
    """Resolve SwiftUI's nine weights and two slants with the same reader as the default host."""
    folder = bundle / "vphone-assets"
    if not (folder / "vphone-fonts.json").exists():
        return
    import appfont

    faces = appfont.Typefaces(folder)
    aliases, metrics = set(), {}
    for name, entry in faces.known.items():
        aliases.update(alias for alias in (name, entry["full"], entry["family"]) if alias)
        face = faces.face(entry["file"])
        if face:
            metrics[entry["file"]] = dict(ascent=face.ascent, descent=face.descent, gap=face.gap)
    choices = {alias.lower(): [faces.choose(alias, weight, italic)["file"]
                               for italic in (False, True) for weight in range(100, 901, 100)] for alias in sorted(aliases)}
    (folder / "web-fonts.json").write_text(json.dumps(dict(choices=choices, metrics=metrics)))


def localized(bundle):
    """Write the strings where Foundation looks them up."""
    index = bundle / "vphone-strings.json"
    if index.exists():
        folder = bundle / "en.lproj"
        folder.mkdir(exist_ok=True)
        for table, entries in json.loads(index.read_text())["tables"].items():
            lines = (f"{json.dumps(key, ensure_ascii=False)} = {json.dumps(value, ensure_ascii=False)};\n"
                     for key, value in entries.items() if isinstance(value, str))
            (folder / f"{table}.strings").write_text("".join(lines), encoding="utf-8")


def copy(sources, target):
    """Write the private Linux copy of an app's sources."""
    texts = [path.read_text(encoding="utf-8", errors="replace") for path in sources]
    names, calls, copies = source.selectors(texts), [], {}
    for n, (path, text) in enumerate(zip(sources, texts, strict=True)):
        text = source.transform(text)
        code, found = source.methods(text, names, n) if names else ("", [])
        calls += found
        file = target / str(n) / path.name
        file.parent.mkdir(parents=True)
        file.write_text(text + ("\nimport UIKit\n" + code if code else ""))
        copies[str(file)] = str(path)
    added = {"VphoneLaunch.swift": source.launch(texts)}
    if names:
        added["VphoneMethods.swift"] = source.listing(calls)
    for name, text in added.items():
        (target / name).write_text(text)
        copies[str(target / name)] = name
    return texts, copies


def read_project(path):
    """The packages and Core Data models engine.py passes in."""
    if not path:
        return [], {}, {}
    data = json.loads(path.read_text())
    packages = {name: (Path(folder), manifest) for name, (folder, manifest) in data["packages"].items()}
    return [Path(model) for model in data["models"]], packages, data["problems"]


def digest(path):
    files = sorted(path.rglob("*")) if path.is_dir() else [path]
    return [(str(file), hashlib.sha256(file.read_bytes()).hexdigest()) for file in files if file.is_file()]


@contextmanager
def locked(path):
    with path.open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        yield


def library():
    """What the built modules are, so that code compiled against others is built again."""
    return [(path.name, path.stat().st_mtime_ns, path.stat().st_size) for path in sorted(LIBRARY.iterdir())]


def app(args):
    """Return the built app and whether it was cached."""
    sources = [path.resolve(strict=True) for path in args.sources]
    models, packages, problems = read_project(args.web_project)
    options = ["-swift-version", args.swift_version, "-Onone", "-wmo", "-suppress-warnings", "-module-name", "App"]
    if not any(path.name == "main.swift" for path in sources):
        options.append("-parse-as-library")
    if args.default_isolation != "nonisolated":
        options += ["-default-isolation", args.default_isolation]
    cache = Path("/cache/apps")
    cache.mkdir(parents=True, exist_ok=True)

    def key():
        tools = [digest(HERE / name) for name in ("build.py", "source.py", "packages.py")]
        if args.resources and (args.resources / "bundle/vphone-assets/vphone-fonts.json").exists():
            import appfont
            tools.append(digest(Path(appfont.__file__)))
        inputs = [digest(path) for path in (*sources, *models, *([args.resources] if args.resources else []))]
        used = [(name, str(folder), digest(folder) if name.endswith("(local)") else None) for name, (folder, _) in packages.items()]
        relative = json.dumps(inputs).replace(str(args.resources), "resources")
        return hashlib.sha256(json.dumps([library(), tools, options, args.view, relative, used]).encode()).hexdigest()

    initial = key()
    target = cache / initial
    with locked(cache / f"{initial}.lock"):
        if (target / "app").is_file():
            return target / "app", "hit"
        with tempfile.TemporaryDirectory(dir=cache) as temp:
            built = compile_app(args, sources, models, packages, problems, options, Path(temp), cache.with_name("packages"))
            if key() != initial:
                raise ValueError("Source changed during compilation; rerun")
            built.rename(target)
    return target / "app", "built"


def package_aliases(log, objects, imports):
    """Prefer a unique imported package model over the Combine protocol the host imports implicitly."""
    if "Combine" in imports or "WebCombine" in imports:
        return ""
    modules = {obj.parent / "src": obj.stem for obj in map(Path, objects) if obj.stem in imports}
    aliases = set()
    for error in re.split(r"(?m)^.+:\d+:\d+: error: ", log)[1:]:
        match = re.match(r"'(\w+)' is ambiguous for type lookup in this context", error)
        if not match:
            continue
        name = match[1]
        notes = re.findall(r"^(.+):\d+:\d+: note: found this candidate$", error, re.M)
        if len(notes) != 2 or f"WebCombine.{name}" not in notes:
            continue
        notes.remove(f"WebCombine.{name}")
        for root, module in modules.items():
            if Path(notes[0]).is_relative_to(root):
                aliases.add(f"import {module}\ntypealias {name} = {module}.{name}\n")
    return "".join(sorted(aliases))


def compile_app(args, sources, models, packages, problems, options, temp, saved):
    copied = temp / "src"
    copied.mkdir()
    texts, copies = copy(sources, copied)

    def add(name, text):
        (copied / name).write_text(text)
        copies[str(copied / name)] = name

    if args.view:
        if not re.fullmatch("[A-Za-z_][A-Za-z_0-9]*", args.view):
            raise ValueError("--view requires a type name, e.g. ContentView")
        add("HostEntry.swift", "import SwiftUI\n@main struct HostEntry: App {\n"
                               "    var body: some Scene { WindowGroup { " + args.view + "() } }\n}\n")
    work = temp / "app"
    work.mkdir()
    bundle = work / "App.app"
    if args.resources:
        shutil.copytree(args.resources / "bundle", bundle)
        pictures(bundle)
        localized(bundle)
        fonts(bundle)
        if (args.resources / "AssetSymbols.swift").exists():
            add("AssetSymbols.swift", source.symbols((args.resources / "AssetSymbols.swift").read_text()))
    if models:
        generated = copied / "VphoneModels.swift"
        execute([str(PRODUCTS / "CoreDataModelGen"), str(generated), "App", *map(str, models)], "Core Data model")
        add(generated.name, source.models(generated.read_text(), texts))
    objects, package_flags = [], []
    if packages or problems:
        from packages import Builder

        shared = flags()
        imports = set().union(*map(source.imports, texts))
        saved.mkdir(exist_ok=True)
        with locked(saved / "lock"):
            product, failed = Builder(packages, problems, saved, shared, library()).modules(imports)
        problems = {**problems, **failed}
        objects, package_flags = product.objects, product.flags
        for root, paths, name in product.bundles:
            for path, relative in paths:
                place = bundle / name / relative
                place.parent.mkdir(parents=True, exist_ok=True)
                if (root / path).is_dir():
                    shutil.copytree(root / path, place, dirs_exist_ok=True)
                elif (root / path).exists():
                    shutil.copy(root / path, place)
    command = ["swiftc", *options, *package_flags, *flags(), *copies, *objects, str(LIBRARY / "Locale.o"),
               *link("VphoneAdapter", "VphoneShims", "VphoneFrameworks"), "-Xlinker", "--export-dynamic-symbol=vphone_delegates",
               "-diagnostic-style=llvm", "-o", str(work / "app")]
    result = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, check=False)
    if result.returncode and objects and (aliases := package_aliases(result.stdout, objects, imports)):
        names = copied / "VphonePackageTypes.swift"
        names.write_text(aliases)
        retry = subprocess.run([*command, str(names)], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, check=False)
        if not retry.returncode:
            result = retry
    log = result.stdout
    for private, original in copies.items():
        log = log.replace(private, original)
    if result.returncode:
        reasons = [f"Package {name}: {why}" for name, why in problems.items() if re.search(rf"no such module '{re.escape(name)}'", log)]
        if "no such module" in log and not reasons:
            reasons = [f"Package {name} {why}" for name, why in problems.items()]
        raise ValueError("\n".join([f"swiftc exited {result.returncode}", *reasons, log]))
    if log:
        print(log, file=sys.stderr)
    if bundle.exists():
        # Bundle.main looks beside the executable.
        (work / "app").rename(bundle / "app")
        (work / "app").symlink_to("App.app/app")
    return work


def stand_ins(sources):
    """The modules an app imports that have no real device or service behind them here."""
    import shims

    used = set().union(*(source.imports(path.read_text(encoding="utf-8", errors="replace")) for path in sources))
    return sorted(used & set(shims.STAND_INS))


if __name__ == "__main__":
    try:
        os.umask(0o022)
        {"engine": engine, "adapter": adapter}[sys.argv[1]]()
    except ValueError as error:
        sys.exit(str(error))
