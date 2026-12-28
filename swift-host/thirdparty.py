"""Build the Swift packages an app imports, from their own source, for the default host.

fetch.py finds and pins them for both engines. Only projects that import a package use this file.
"""

import hashlib
import json
import re
import shutil
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
if str(HERE / "web") not in sys.path:
    sys.path.append(str(HERE / "web"))

import source  # noqa: E402
from adapted import ADAPTED  # noqa: E402
from fetch import Unusable as Unfetched  # noqa: E402
from fetch import first, named, normal, numbers, resolve  # noqa: E402
from packages import Builder, Unusable, module  # noqa: E402
from support import APPLE, SOURCES, Support  # noqa: E402

# The oldest release that compiles on Linux without changes.
LINUX = {"alamofire": ("5.4.4", "d120af1e8638c7da36c8481fd61a66c0c08dc4fc")}
BUILTIN = {"SwiftUI", "Combine", "Foundation", "Observation", "Dispatch", "Swift"}
OURS = {*BUILTIN, *APPLE, *SOURCES}


def versions(root):
    """The package versions that the project's Package.resolved files record."""
    found = {}
    for path in sorted(root.rglob("Package.resolved")):
        try:
            data = json.loads(path.read_text())
        except ValueError:
            continue
        for pin in data.get("pins") or data.get("object", {}).get("pins", []):
            if (url := pin.get("location") or pin.get("repositoryURL")) and pin["state"].get("version"):
                found.setdefault(normal(url).lower(), pin["state"]["version"])
    return found


def newer(wanted, recorded):
    """Take a release that compiles on Linux in place of an older one of the same major version. Return what to say about it."""
    notes, remote, pods, problems, pins = [], [], [], dict(wanted["problems"]), dict(wanted["pins"])

    def swap(name, version):
        """The commit to use instead, None to keep the project's own, or False if nothing fits."""
        if name.lower() not in LINUX or not version or not re.search(r"\d", version):
            return None
        least, commit = LINUX[name.lower()]
        if numbers(version) >= numbers(least):
            return None
        if numbers(version)[0] != numbers(least)[0]:
            problems[name] = f"{version} does not compile on Linux; {least} does"
            return False
        notes.append(f"{name} {least} in place of {version}, which does not compile on Linux")
        return commit

    for item in wanted["remote"]:
        asked, url = item["requirement"], item["url"].lower()
        commit = swap(item["url"].rsplit("/", 1)[-1], recorded.get(url) or asked.get("minimumVersion") or first(asked.get("version")))
        if commit:
            pins[url] = commit
        if commit is not False:
            remote.append(item)
    for name, version, exact in wanted["pods"]:
        commit = swap(name, version)
        if commit:
            remote.append({"url": f"https://github.com/{name}/{name}", "requirement": {"revision": commit}})
        elif commit is None:
            pods.append((name, version, exact))
    return dict(wanted, remote=remote, pods=pods, pins=pins, problems=problems), notes


def prepare(root, references, sources, cache, container):
    """Fetch the packages behind what the app imports. Return the file that `Packages` reads, or None if there are none."""
    names = {name for path in sources for name in source.imports(path.read_text(encoding="utf-8", errors="replace"))} - OURS
    if not names:
        return None
    wanted = named(root, references)
    if not any(wanted[kind] for kind in ("remote", "local", "pods", "problems")):
        return None
    wanted, notes = newer(wanted, versions(root))
    asked = [sorted(names), wanted["remote"], wanted["pods"], sorted(wanted["pins"].items()), sorted(wanted["problems"].items()), notes,
             [(str(path), (path / "Package.swift").read_text()) for path in wanted["local"]], Path(__file__).read_text()]
    plan = cache / f"plan-{hashlib.sha256(json.dumps(asked).encode()).hexdigest()[:24]}.json"
    if plan.exists():
        return plan
    try:
        found, problems = resolve(wanted, cache, container)
    except Unfetched as error:
        raise ValueError(str(error)) from error
    builder = Builder(found, problems, None, [], [])
    modules = sorted(name for name in names if targets(builder, name))
    for name in sorted(names - set(modules)):
        if why := next((why for key, why in problems.items() if key.lower() == name.lower()), None):
            raise ValueError(f"package {name} {why}")
    text = json.dumps({"modules": modules, "problems": problems, "notes": notes,
                       "packages": {name: (str(folder), manifest) for name, (folder, manifest) in found.items()}})
    if not problems:  # What failed may work next time.
        plan.write_text(text)
        return plan
    plan = plan.with_name("partial-" + plan.name)
    plan.write_text(text)
    return plan


def targets(builder, name):
    return [key for key, target in builder.targets.items()
            if module(key[1]) == name and target["type"] not in ("test", "executable")][:1] or builder.wanted(name)


class Packages(Builder):
    """The packages of one app, each after those it needs."""

    def __init__(self, plan):
        data = json.loads(plan.read_text())
        super().__init__({name: (Path(folder), manifest) for name, (folder, manifest) in data["packages"].items()},
                         data["problems"], None, [], [])
        self.order = []
        try:
            for name in data["modules"]:
                for key in targets(self, name):
                    self.visit(key)
        except Unusable as error:
            raise ValueError(str(error)) from error
        self.sources = {key: self.swift(key) for key in self.order}
        self.support = Support([path for files in self.sources.values() for path in files])

    def visit(self, key):
        if key in self.order:
            return
        if self.targets[key]["type"] in ("macro", "binary"):
            raise Unusable(f"{key[1]} is a {self.targets[key]['type']} target")
        for needed in self.dependencies(key):
            if self.targets[needed]["type"] != "plugin":
                self.visit(needed)
        self.order.append(key)

    def swift(self, key):
        change = self.adaptation(key)
        files = [path for path in self.files(self.root(key), self.targets[key]) if (not change or change.keeps(path)) and path.suffix in (".swift", ".c", ".cc", ".cpp", ".m", ".mm", ".S")]
        if other := next((path for path in files if path.suffix != ".swift"), None):
            raise ValueError(f"package {key[1]} is not only Swift: {other.name}")
        if any(not item["path"].endswith(".xcprivacy") for item in self.targets[key].get("resources", [])):
            raise ValueError(f"package {key[1]} has resources, which the default host can't give it yet")
        if not files:
            raise ValueError(f"package {key[1]} has no sources")
        return files

    def adaptation(self, key):
        return ADAPTED.get(self.packages[key[0]][1]["name"])

    def ours(self, key):
        """What decides how a package is changed: this host's own files for it and the shared rewriting."""
        if not self.adaptation(key):
            return []
        own = [HERE / "adapted.py", HERE / "web/packages.py", Path(source.__file__),
               *sorted((HERE / "packages" / self.packages[key[0]][1]["name"]).glob("*.swift"))]
        return [hashlib.sha256(path.read_bytes()).hexdigest() for path in own]

    def identity(self):
        return [*(digest for key in self.sources for digest in self.ours(key)), *((*key, str(path), hashlib.sha256(path.read_bytes()).hexdigest()) for key, files in self.sources.items() for path in files)]

    def build(self, run, once, flags, library, shared, cache, tmp):
        """Compile each package once for all apps that use it. Return the folders with what the linker and the app's imports read."""
        found = []
        for key, files in self.sources.items():
            name, manifest = module(key[1]), self.packages[key[0]][1]
            includes = [option for folder in (library / "include", *shared, *found) for option in ("-I", folder)]
            options = [*flags, *self.options(self.targets[key], manifest), "-Osize", "-wmo", "-num-threads", "2", "-suppress-warnings",
                       "-package-name", module(manifest["name"]), "-module-name", name, *self.support.flags, *includes]
            contents = [(path.name, hashlib.sha256(path.read_bytes()).hexdigest()) for path in files]
            digest = hashlib.sha256(json.dumps([[str(option) for option in options], contents, self.ours(key)]).encode()).hexdigest()
            found.append(once(cache / f"package-{digest}", lambda: self.compile_package(run, key, options, files, tmp / f"package-{name}")))
        return found

    def compile_package(self, run, key, options, files, work):
        name = module(key[1])
        (work / "objects").mkdir(parents=True)
        copies = []
        if change := self.adaptation(key):
            texts = [path.read_text(encoding="utf-8", errors="replace") for path in files]
            self.copy(work / "changed", self.root(key), files, texts, name, True)
            files = change.apply(work / "changed", self.packages[key[0]][1]["name"], {*BUILTIN, *SOURCES, "Glibc", *self.order_names()})
        for number, path in enumerate(files):  # Files in different folders may share a name.
            copies.append(work / "objects" / f"{number}-{path.name}")
            shutil.copyfile(path, copies[-1])
        try:
            run([*options, "-emit-module", "-emit-module-path", work / f"{name}.swiftmodule", "-emit-object", *copies,
                 "-working-directory", work / "objects"])
        except ValueError as error:
            errors = re.findall(r"/\d+-([^/\s]+\.swift:\d+):\d+: error: (.*)", str(error))
            if not errors:
                raise
            print(error, file=sys.stderr)
            raise ValueError(f"package {key[1]} does not compile: {len(errors)} errors, first {errors[0][0]}: {errors[0][1]}") from error
        run([shutil.which("ar") or shutil.which("llvm-ar"), "rcs", work / f"lib{name}.a", *sorted((work / "objects").glob("*.o"))])
        for folder in ("objects", "changed"):
            shutil.rmtree(work / folder, ignore_errors=True)
        return work

    def order_names(self):
        return {module(key[1]) for key in self.order}

    @staticmethod
    def link(folders, whole=False):
        """Newest first, because the linker reads an archive once. A --hot patch may need any part of a package."""
        archives = [path for folder in reversed(folders) for path in folder.glob("*.a")]
        if whole:
            archives = ["-Xlinker", "--whole-archive", *archives, "-Xlinker", "--no-whole-archive"]
        return [*(option for folder in folders for option in ("-I", folder)), *archives]
