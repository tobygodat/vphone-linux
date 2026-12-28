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
from adapted import ADAPTED, phone  # noqa: E402
from fetch import Unusable as Unfetched  # noqa: E402
from fetch import Record, first, named, normal, numbers, resolve, span  # noqa: E402
from packages import Builder, Unusable, applies, bundle_accessor, module  # noqa: E402
from resources import compile_resources, entries_of, folder, watched, write_json  # noqa: E402
from support import APPLE, BUILT_ON, LIBRARIES, NEEDS, SOURCES, Support, managed_names, rewrite, shown, visible  # noqa: E402

# The oldest release that compiles on Linux without changes.
LINUX = {"alamofire": ("5.4.4", "d120af1e8638c7da36c8481fd61a66c0c08dc4fc")}
COMPILER_PLUGIN = HERE / "packages/CompilerPlugin.swift"
# Most of what it extends isn't in the host. SwiftUI apps have it only because other packages name it.
WITHOUT_UIKIT = {"UIKitNavigation"}
BUILTIN = {"SwiftUI", "Combine", "Foundation", "Observation", "Dispatch", "Swift", "Glibc"}
OURS = {*BUILTIN, *APPLE, *SOURCES}
NAMED = set(SOURCES) - APPLE  # Packages of which the host has the names. Another package that needs one gets those.

# The host's Environment is a class, whose other initializers need a word more.
ENVIRONMENT = re.compile(r"^([ \t]*)extension Environment\b[^\n]*\{\n.*?^\1\}", re.M | re.S)
WATCHES = re.compile(r"\boverride\s+(?:public\s+)?func\s+observeValue\(")

GENERIC = re.compile(r"\b(ForEach)<|^[ \t]*(?:public )?extension (NavigationLink|NavigationStack)\b", re.M)

SWIFT_6 = ("BareSlashRegexLiterals", "ConciseMagicFile", "DisableOutwardActorInference", "ImplicitOpenExistentials", "InferSendableFromCaptures",
           "GlobalActorIsolatedTypesUsability", "IsolatedDefaultValues")
LINK = re.compile(r'\blink\s+"([^"]+)"')  # In a module map.

# Names that Linux declares with another type. Without Core Foundation, a CFString can only be an NSString.
RETYPED = [
    (re.compile(r"\bpthread_mutexattr_settype\((&\w+), *(PTHREAD_MUTEX_\w+)\)"), r"pthread_mutexattr_settype(\1, Int32(\2))"),
    (re.compile(r"\bUnmanaged<CFString>"), "Unmanaged<NSString>"),
    (re.compile(r"\bNSMutableString\(\)"), "NSMutableString(capacity: 0)"),
    (re.compile(r"\bFoundation\.(?=URLSession|URLRequest\b|HTTPURLResponse\b)"), "FoundationNetworking."),
    (re.compile(r"\bUnmanaged\.passRetained\((\w+) as CFString\)"), r"Unmanaged.passRetained(NSString(string: \1))"),
    # Newer headers of glibc take no FILE that may be nil.
    (re.compile(r"\bif append \{(\s+)fseeko\(result, 0, SEEK_END\)"), r"if append, let result {\1fseeko(result, 0, SEEK_END)"),
    # The host's Security has the keychain only. Packages that ask for it want certificates too, and have a way without.
    (re.compile(r"\bcanImport\(Security\)"), "false"),
    # A file opened only for hearing of its changes. Linux has no such way to open one.
    (re.compile(r"\bO_EVTONLY\b"), "O_RDONLY"),
    # The host's modules bring in Foundation without this word, and Swift 6 then refuses these C variables.
    (re.compile(r"(?=@preconcurrency import Foundation\b(?s:.*)\bstd(?:err|out)\b)"), "@preconcurrency import SwiftGlibc; "),
]

# What a target needs for the resources in its bundle.
KINDS = {**dict.fromkeys((".xcassets", ".png", ".jpg", ".jpeg"), "VPhoneAssets"), **dict.fromkeys((".strings", ".stringsdict", ".xcstrings"), "VPhoneStrings")}


def on_linux(condition, traits=frozenset()):
    return applies(condition, traits) or isinstance(condition, dict) and "linux" in (condition.get("platformNames") or ()) and applies({**condition, "platformNames": []}, traits)


def unlinked(text):
    """A module map without the libraries that the host gives to the linker itself."""
    return LINK.sub(lambda match: "" if match[1] in LIBRARIES else match[0], text)


# What Apple's Foundation offers besides its own names, with the modules that a file may import for it instead.
OFFERED = [(re.compile(r"\b(?:Observable|withObservationTracking|ObservationRegistrar)\b"), re.compile(r"^\s*(?:@\w+\s+)*import\s+(?:SwiftUI|Observation)\b", re.M), ("Observation",)),
           (re.compile(r"\b(?:ObservableObject|Published)\b"), re.compile(r"^\s*(?:@\w+\s+)*import\s+(?:\w+\s+)?(?:SwiftUI|Combine)\b", re.M),
            ("protocol Combine.ObservableObject", "struct Combine.Published"))]
FOUNDATION = re.compile(r"^([ \t]*(?:(?:@\w+|public|package|internal)[ \t]+)*import[ \t]+)(?:Foundation|UIKit|SwiftData)\b(?!\.)", re.M)


def portable(path):
    """The text of a package's file as Linux can compile it. No edit moves a line."""
    given = path.read_text(encoding="utf-8", errors="replace")
    text = rewrite(given)
    for names, there, modules in OFFERED:
        if names.search(given) and not there.search(given):
            text = FOUNDATION.sub(lambda found: found[0] + "".join(f"; {found[1].strip()} {name}" for name in modules), text)
    for pattern, new in RETYPED:
        text = pattern.sub(new, text)
    text = ENVIRONMENT.sub(lambda block: re.sub(r"(?<![.\w`])init(?=[<(])", "convenience init", block[0]), text)
    if WATCHES.search(text):
        text = re.sub(r"(\bclass \w+\s*:\s*)NSObject\b(?=[^{}]*\{(?:(?!\n\}).)*?" + WATCHES.pattern + ")", r"\1_KeyPathObserver", text, flags=re.S)
    if "os_unfair_lock" in given and not re.search(r"#else|\b(Linux|Glibc)\b", given):  # Only for Darwin, but the host has these locks.
        text = text.replace("canImport(Darwin)", "canImport(Glibc)")
    return text


def generic(texts):
    """The host's types that a package needs in a generic form."""
    return {name for text in texts for found in GENERIC.findall(text) for name in found if name}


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

    def swap(name, version, limit):
        """The commit to use instead, None to keep the project's own, or False if nothing fits."""
        if name.lower() not in LINUX or not version or not re.search(r"\d", version):
            return None
        least, commit = LINUX[name.lower()]
        if limit != version and (not limit or numbers(least) < numbers(limit)):
            return None  # The newest it allows is no older.
        if numbers(version) >= numbers(least):
            return None
        if numbers(version)[0] != numbers(least)[0]:
            problems[name] = f"{version} does not compile on Linux; {least} does"
            return False
        notes.append(f"{name} {least} in place of {version}, which does not compile on Linux")
        return commit

    for item in wanted["remote"]:
        asked, url = item["requirement"], item["url"].lower()
        exact = recorded.get(url) or asked.get("version")
        commit = swap(item["url"].rsplit("/", 1)[-1], *((exact, exact) if exact or url in pins else span(asked) or (None, None)))
        if commit:
            pins[url] = commit
        if commit is not False:
            remote.append(item)
    for name, version, limit in wanted["pods"]:
        commit = swap(name, version, limit)
        if commit:
            remote.append({"url": f"https://github.com/{name}/{name}", "requirement": {"revision": commit}})
        elif commit is None:
            pods.append((name, version, limit))
    return dict(wanted, remote=remote, pods=pods, pins=pins, problems=problems), notes


def imported(paths):
    return {name for path in paths for name in source.imports(path.read_text(encoding="utf-8", errors="replace"))} - OURS


def prepare(root, references, sources, cache, container, update=False, own=()):
    """Find what the app imports besides Apple's frameworks: packages, and the project's own frameworks, which are built the same way.
    Return the file that `Packages` reads, or None if there is nothing."""
    asked, every, names = imported(sources), {made["name"]: imported(made["sources"]) for made in own}, {}
    while more := (asked & set(every)) - set(names):
        names.update((name, every[name]) for name in more)
        asked = asked.union(*(every[name] for name in more))
    own = [made for made in own if made["name"] in names]
    plan = fetched(root, references, asked - set(every), cache, container, update)
    if not own:
        return plan
    data = json.loads(plan.read_text()) if plan else {"modules": [], "problems": {}, "notes": [], "packages": {}}
    known = {*names, *data["modules"]}
    for made in own:
        name = made["name"]
        target = {"name": name, "type": "regular", "path": ".", "sources": [str(path.relative_to(root)) for path in made["sources"]],
                  "dependencies": [{"byName": [other, None]} for other in sorted(names[name] & known - {name})]}
        data["packages"][f"own {name}"] = (str(root), {
            "name": f"{name} framework", "own": True, "toolsVersion": {"_version": "5.0"}, "swiftLanguageVersions": [made["swift_version"]],
            "isolation": made["default_isolation"], "products": [{"name": name, "targets": [name]}], "targets": [target]})
    data["modules"] = [*data["modules"], *sorted(names)]
    text = json.dumps(data)
    cache.mkdir(parents=True, exist_ok=True)
    plan = cache / f"own-{hashlib.sha256(text.encode()).hexdigest()[:24]}.json"
    plan.write_text(text)
    return plan


def fetched(root, references, names, cache, container, update):
    """Fetch the packages with these modules. Return the plan for them, or None if there are none."""
    if not names:
        return None
    wanted = named(root, references)
    if not any(wanted[kind] for kind in ("remote", "local", "pods", "problems")):
        return None
    wanted, notes = newer(wanted, versions(root))
    if update:
        Record(cache, wanted["root"]).forget()
    asked = [sorted(names), wanted["remote"], wanted["pods"], sorted(wanted["pins"].items()), sorted(wanted["problems"].items()), notes,
             [(str(path), (path / "Package.swift").read_text()) for path in wanted["local"]], Path(__file__).read_text()]

    def place():
        """The plan for these questions and the versions chosen so far."""
        text = json.dumps([asked, Record(cache, wanted["root"]).chosen])
        return cache / f"plan-{hashlib.sha256(text.encode()).hexdigest()[:24]}.json"

    plan = place()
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
    text = json.dumps({"modules": modules, "problems": problems, "notes": notes, "remarks": remarks(builder, modules),
                       "packages": {name: (str(folder), manifest) for name, (folder, manifest) in found.items()}})
    plan = place()
    if not problems:  # What failed may work next time.
        plan.write_text(text)
        return plan
    plan = plan.with_name("partial-" + plan.name)
    plan.write_text(text)
    return plan


def failed(what, place, error):
    """The compiler's error in one line, or as it is if it names no file."""
    errors = re.findall(place + r":\d+: error: (.*)", str(error))
    return ValueError(f"{what} does not compile: {len(errors)} errors, first {errors[0][0]}: {errors[0][1]}") if errors else error


def targets(builder, name):
    return [key for key, target in builder.targets.items()
            if module(key[1]) == name and target["type"] not in ("test", "executable")][:1] or builder.wanted(name)


def remarks(builder, modules):
    """What to say about the packages that these modules need."""
    found, left = set(), [key for name in modules for key in targets(builder, name)]
    while left:
        key = left.pop()
        if key not in found:
            found.add(key)
            try:
                left += [] if builder.targets[key]["type"] in ("macro", "plugin") else builder.dependencies(key)
            except Unusable:  # Building it says why.
                pass
    macros = sorted(f"{name} ({builder.packages[package][0].name})" for package, name in found if builder.targets[package, name]["type"] == "macro")
    said = [f"Code of packages that runs during the build: {', '.join(macros)}"] if macros else []
    return said + [f"{name} is built empty, so an app that uses its types, such as NavigationStackController, does not compile"
                   for _, name in sorted(found) if name in WITHOUT_UIKIT]


class Packages(Builder):
    """The packages of one app, each after those it needs."""

    def __init__(self, plan, language=None):
        data = json.loads(plan.read_text())
        super().__init__({name: (Path(folder), manifest) for name, (folder, manifest) in data["packages"].items()},
                         data["problems"], None, [], [])
        self.order, self.macros, self.plugins = [], {}, {}
        try:
            for name in data["modules"]:
                for key in targets(self, name):
                    self.visit(key)
        except Unusable as error:
            raise ValueError(str(error)) from error
        self.sources = {key: self.swift(key) for key in self.order}
        self.support = Support([path for files in self.sources.values() for path in files if path.suffix == ".swift"])
        self.managed = {}  # The managed object classes of each module, for the app's models.
        for key, files in self.sources.items():
            text = "\n".join(path.read_text(encoding="utf-8", errors="replace") for path in files if path.suffix == ".swift")
            if NEEDS["CoreData"].search(text):
                self.managed[key] = managed_names(text, module(key[1]))
        self.support.managed = [module(key[1]) for key, text in self.managed.items() if "_VPhoneClassNames_" in text]
        if any(WATCHES.search(path.read_text(encoding="utf-8", errors="replace")) for files in self.sources.values() for path in files if path.suffix == ".swift"):
            self.support.add(["VPhoneKeyPaths", *BUILT_ON["VPhoneKeyPaths"]])
        for key, files in self.sources.items():
            if names := generic(path.read_text(encoding="utf-8", errors="replace") for path in files if path.suffix == ".swift"):
                self.support.generic |= names
                self.support.add(["VPhoneGenericViews"])
        self.support.add(LIBRARIES[name][0] for key in self.order for name in self.linked(key) if name in LIBRARIES)
        self.language = language or "en"
        self.resources = {key: found for key in self.order if self.sources[key][0].suffix == ".swift" and (found := self.resources_of(key))}
        self.kinds = {key: {KINDS[path.suffix.lower()] for path, _ in found if path.suffix.lower() in KINDS} for key, found in self.resources.items()}
        self.support.add(name for names in self.kinds.values() for name in sorted(names))
        self.for_linux = {key for key in self.order if self.knows_linux(key)}

    def knows_linux(self, key):
        """Whether a target takes the side for Linux in its conditions. One that never mentions it is for a phone, unless it shows no views and
        its C code has a side for Apple, because C always takes the one for Linux."""
        if self.sources[key][0].suffix in (".c", ".m"):
            return True
        if self.adaptation(key):
            return False
        text = b"\n".join(path.read_bytes() for path in self.sources[key])
        if re.search(rb"\b(Linux|Glibc|Musl)\b", text):
            return True
        return not re.search(rb"\bimport\s+(SwiftUI|UIKit)\b", text) and any(other[0] == key[0] and self.sources[other][0].suffix == ".c" and any(b"__APPLE__" in path.read_bytes() for path in self.root(other).rglob("*.h"))
                   for other in self.dependencies(key) if other in self.sources)

    def settings(self, target, tool, traits=frozenset()):
        names = "linux" if any(self.targets[key] is target for key in self.for_linux) else "ios"
        for item in target.get("settings", []):
            condition = item.get("condition") or {}
            if item["tool"] in tool and (not condition.get("platformNames") or names in condition["platformNames"]) and applies({**condition, "platformNames": []}, traits):
                kind, value = next(iter(item["kind"].items()))
                yield kind, value.get("_0") if isinstance(value, dict) else value

    def flags_of(self, key, files):
        names = visible("\n".join(text for _, text in files))
        names += [name for name in self.kinds.get(key, ()) if name not in names]
        # The app gets only one of these two, which hold the same titles.
        if "VPhoneNumbers" in names and "VPhoneStrings" in self.support.modules:
            names[names.index("VPhoneNumbers")] = "VPhoneStrings"
        return shown(sorted(set(names)))

    def visit(self, key):
        if key in self.order:
            return
        if self.targets[key]["type"] == "macro":
            self.macros[key] = self.helpers(key, [])
            return
        if self.targets[key]["type"] == "binary":
            raise Unusable(f"{key[1]} is a binary target")
        for needed in self.dependencies(key):
            if self.targets[needed]["type"] != "plugin" and module(needed[1]) not in NAMED:
                self.visit(needed)
        self.order.append(key)

    def helpers(self, key, found):
        """The libraries that a macro is built from, each after those it needs. The toolchain has SwiftSyntax."""
        for needed in self.dependencies(key):
            if needed not in found and self.packages[needed[0]][1]["name"] != "swift-syntax":
                self.helpers(needed, found)
                found.append(needed)
        return found

    def macro_sources(self, key):
        return [path for path in self.files(self.root(key), self.targets[key]) if path.suffix == ".swift"]

    def build_macros(self, run, once, compiler, identity, cache, tmp):
        """Compile each macro once, to a library that the compiler loads. Return the options for the app, which may use them all."""
        syntax = Path(compiler).resolve().parent.parent / "lib/swift/host"
        for key, helpers in self.macros.items():
            parts = [(module(part[1]), ["-package-name", module(self.packages[part[0]][1]["name"]),
                                        *self.options(self.targets[part], self.packages[part[0]][1])], self.macro_sources(part)) for part in (*helpers, key)]
            parts.insert(0, ("SwiftCompilerPlugin", [], [COMPILER_PLUGIN]))
            contents = [[name, options, [(str(path), hashlib.sha256(path.read_bytes()).hexdigest()) for path in files]] for name, options, files in parts]

            def make():
                made, objects = tmp / f"macro-{module(key[1])}", []
                made.mkdir()
                for name, options, files in parts:
                    command = [compiler, "-Onone", "-wmo", "-parse-as-library", "-suppress-warnings", "-module-name", name, *options, "-I", syntax, "-I", made]
                    if name == parts[-1][0]:
                        libraries = sorted(path.stem for path in syntax.glob("Swift*.swiftmodule") if (syntax / f"lib{path.stem}.so").exists())
                        command += ["-emit-library", "-L", syntax, "-Xlinker", "-rpath", "-Xlinker", syntax, "-Xlinker", "--as-needed",
                                    *(f"-l{library}" for library in libraries), *objects, "-o", made / f"lib{name}.so"]
                    else:
                        objects.append(made / f"{name}.o")
                        command += ["-emit-module", "-emit-module-path", made / f"{name}.swiftmodule", "-emit-object", "-o", objects[-1]]
                    try:
                        run([*command, *files])
                    except ValueError as error:
                        raise failed(f"macro {name}", r"([^/\s]+\.swift:\d+)", error) from error
                return made

            digest = hashlib.sha256(json.dumps([str(syntax), identity(), contents, Path(__file__).read_text()]).encode()).hexdigest()
            self.plugins[key] = ["-load-plugin-library", once(cache / f"macro-{digest}", make) / f"lib{module(key[1])}.so"]
        return [option for plugin in self.plugins.values() for option in plugin]

    def macros_for(self, key):
        """The options for the macros that a target and those it is built on have."""
        found, left = set(), [key]
        while left:
            if (one := left.pop()) not in found:
                found.add(one)
                left += self.dependencies(one) if one in self.sources else []
        return [option for macro, plugin in self.plugins.items() if macro in found for option in plugin]

    def dependencies(self, key):
        """Those for iOS, and the C libraries of the system that a package takes only on Linux."""
        yield from super().dependencies(key)
        traits = self.traits[self.packages[key[0]][1]["name"]]
        for item in self.targets[key].get("dependencies", []):
            kind, value = next(iter(item.items()))
            needed, condition = (key[0], value[0]), value[-1]
            if kind != "product" and not applies(condition, traits) and on_linux(condition, traits) and self.targets.get(needed, {}).get("type") == "system":
                yield needed

    def linked(self, key):
        """The C libraries of the system that a target links, by the names that the linker has for them."""
        if self.targets[key]["type"] == "system":
            return LINK.findall(self.sources[key][0].read_text(encoding="utf-8", errors="replace"))
        named = self.root(key) / (self.targets[key].get("publicHeadersPath") or "include") / "module.modulemap"
        found = LINK.findall(named.read_text(encoding="utf-8", errors="replace")) if named.is_file() else []
        return found + [item["kind"]["linkedLibrary"]["_0"] for item in self.targets[key].get("settings", [])
                        if "linkedLibrary" in item["kind"] and on_linux(item.get("condition"))]

    def swift(self, key):
        if self.targets[key]["type"] == "system":
            place = self.root(key) / "module.modulemap"
            if not place.is_file():
                raise ValueError(f"package {key[1]} has no module.modulemap")
            if other := next((name for name in LINK.findall(place.read_text(encoding="utf-8", errors="replace")) if name not in LIBRARIES), None):
                raise ValueError(f"package {key[1]} needs the system library {other}, which the host doesn't have")
            return [place]
        change = self.adaptation(key)
        files = [path for path in self.files(self.root(key), self.targets[key]) if (not change or change.keeps(path)) and path.suffix in (".swift", ".c", ".cc", ".cpp", ".m", ".mm", ".S")]
        if files and (all(path.suffix == ".c" for path in files) or all(path.suffix == ".m" for path in files)):
            return files
        if other := next((path for path in files if path.suffix != ".swift"), None):
            raise ValueError(f"package {key[1]} is not only Swift: {other.name}")
        if not files:
            raise ValueError(f"package {key[1]} has no sources")
        return files

    def resources_of(self, key):
        """The files that go into the target's bundle, with their names there. Xcode adds asset catalogs and strings by itself."""
        root, target = self.root(key), self.targets[key]
        found, declared = [], set()
        for item in target.get("resources", []):
            path = root / item["path"]
            if path.suffix == ".xcprivacy":
                continue
            declared.add(path)
            if not path.exists():
                raise ValueError(f"package {key[1]} has no {item['path']}, which its Package.swift names")
            if not path.is_dir():
                found.append((path, path.name))
            elif "copy" in item.get("rule", {}):
                found += folder(path, path.name)
            elif path.suffix == ".xcassets":
                found.append((path, path.name))
            else:
                found += entries_of(path, f"{path.name}/" if path.suffix == ".lproj" else "")
        for path in self.files(root, target):
            inside = [parent for parent in path.parents if parent.is_relative_to(root)]
            if declared & {path, *inside}:
                continue
            if catalog := next((parent for parent in reversed(inside) if parent.suffix == ".xcassets"), None):
                if (catalog, catalog.name) not in found:
                    found.append((catalog, catalog.name))
            elif path.parent.suffix == ".lproj":
                found.append((path, f"{path.parent.name}/{path.name}"))
            elif path.suffix == ".xcstrings":
                found.append((path, path.name))
        if model := next((path for path, _ in found if path.suffix in (".xcdatamodeld", ".xcdatamodel")), None):
            raise ValueError(f"package {key[1]} has the Core Data model {model.name}, which the default host can't give it yet")
        return found

    def bundle(self, key):
        return f"{self.packages[key[0]][1]['name']}_{key[1]}.bundle"

    def compile_bundles(self, tmp):
        """What each target finds in Bundle.module."""
        for key, entries in self.resources.items():
            out = tmp / "bundles" / self.bundle(key)
            source = self.packages[key[0]][1].get("defaultLocalization") or "en"
            try:
                report = compile_resources(entries, out, language=self.language, source=source, fonts=[])
            except ValueError as error:
                raise ValueError(f"package {key[1]}: {error}") from error
            for problem in report["skipped"]:
                print(f"Not loaded: package {key[1]}: {problem}", file=sys.stderr)
            # Assets.swift and Strings.swift tell this bundle by these two files from one they can't read.
            for name, empty in (("assets", {"colors": {}, "images": {}, "problems": {}}), ("strings", {"language": self.language, "tables": {}})):
                if not (path := out / "bundle" / f"vphone-{name}.json").exists():
                    write_json(path, empty)

    def install(self, target):
        """Put the bundles beside the executable. Their pictures go to the app's own, where drawings look for them."""
        if not self.resources:
            return
        app = target / "App.app"
        if not app.exists():
            app.mkdir()
            (target / "app").rename(app / "app")
            (target / "app").symlink_to("App.app/app")
        for made in sorted((target / "bundles").iterdir()):
            bundle = app / made.name
            shutil.copytree(made / "bundle", bundle, ignore=shutil.ignore_patterns("vphone-assets"))
            if (pictures := made / "bundle/vphone-assets").is_dir():
                shutil.copytree(pictures, app / "vphone-assets", dirs_exist_ok=True)
        shutil.rmtree(target / "bundles")

    def adaptation(self, key):
        return ADAPTED.get(self.packages[key[0]][1]["name"])

    def changed(self, key):
        """Each file of a package with the text that is compiled, and the files this host adds."""
        name, change = self.packages[key[0]][1]["name"], self.adaptation(key)
        if self.targets[key]["type"] == "system":
            return [(path, path.read_text(encoding="latin-1")) for path in sorted(self.root(key).rglob("*")) if path.is_file()]
        if self.sources[key][0].suffix in (".c", ".m"):
            root = self.root(key)
            return [(path, path.read_text(encoding="latin-1")) for path in sorted({*self.sources[key], *root.rglob("*.h"), *root.rglob("*.inc"), *root.rglob("module.modulemap")})]
        found = [(path, portable(path)) for path in self.sources[key]]
        if "InternalImportsByDefault" in self.options(self.targets[key], self.packages[key[0]][1]):
            # What Dispatch itself gives a public declaration on iOS comes from the host's Combine.
            found = [(path, re.sub(r"^([ \t]*)(?=import Combine\b)", r"\1public ", text, flags=re.M)) for path, text in found]
        if key[1] in WITHOUT_UIKIT:
            found = [(path, text.replace("canImport(UIKit)", "false")) for path, text in found]
        elif any("NavigationStackController" in text for _, text in found):  # It adds to what one of those would have.
            found = [(path, re.sub(r"canImport\(UIKit\)", "false", text) if re.search(r"\b(?:NavigationStack|UIAlert)Controller\b", text) else text)
                     for path, text in found]
        if not change and key not in self.for_linux:
            found = [(path, phone(text)) for path, text in found]  # It has no side for Linux, so what it offers is for a phone.
        for type in generic(text for _, text in found):
            found = [(path, re.sub(rf"(?<![\w.`'\"]){type}\b", "_" + type, text)) for path, text in found]
            if type == "NavigationStack":  # The type of its content may be that of a modifier.
                found = [(path, re.sub(r"\.modifier\((?!\s*active:)", "._modifier(", text) if "ModifiedContent<" in text else text) for path, text in found]
        if change:
            modules = {*BUILTIN, *SOURCES, *(module(other[1]) for other in self.order)}
            found = [(path, change.apply(path, name, text, modules)) for path, text in found]
            found += [(path, path.read_text(encoding="utf-8")) for path in change.files(name, [text for _, text in found])]
        if key in self.managed:
            found.append((Path("CoreDataNames.swift"), self.managed[key]))
        if key in self.resources:
            found.append((Path("resource_bundle_accessor.swift"), bundle_accessor(self.bundle(key))))
        return found

    def texts(self):
        return [path.read_bytes() for files in self.sources.values() for path in files if path.suffix == ".swift"]

    def identity(self):
        found = [(*key, str(path), hashlib.sha256(text.encode()).hexdigest()) for key in self.sources for path, text in self.changed(key)]
        if self.resources:
            found += [self.language, hashlib.sha256((HERE / "resources.py").read_bytes()).hexdigest()]
        found += [(*part, str(path), hashlib.sha256(path.read_bytes()).hexdigest())
                  for key, helpers in self.macros.items() for part in (*helpers, key) for path in self.macro_sources(part)]
        for key, entries in self.resources.items():
            names = [[str(path), name] for path, name in entries]
            found.append([*key, names, [(str(path), hashlib.sha256(path.read_bytes()).hexdigest()) for path in watched(entries) if path.is_file()]])
        return found

    def build(self, run, once, clang, flags, library, shared, cache, tmp):
        """Compile each package once for all apps that use it. Return the folders with what the linker and the app's imports read."""
        self.compile_bundles(tmp)
        found = []
        for key in self.sources:
            files = self.changed(key)
            name, manifest = module(key[1]), self.packages[key[0]][1]
            if self.targets[key]["type"] == "system":
                found.append(self.place_system(once, key, files, cache, tmp))
                continue
            if self.sources[key][0].suffix in (".c", ".m"):
                found.append(self.build_c(run, once, clang, key, files, [folder for folder in (*shared, *found) if (folder / "module.modulemap").exists()], cache, tmp))
                continue
            includes = [option for folder in (library / "include", *shared, *found) for option in ("-I", folder)]
            language = self.options(self.targets[key], manifest)
            if manifest.get("own"):
                language = language[:2] + (["-default-isolation", "MainActor"] if manifest["isolation"] == "MainActor" else [])
            options = [*flags, *self.macros_for(key), *language, "-Osize", "-wmo", "-num-threads", "2", "-suppress-warnings",
                       "-package-name", module(manifest["name"]), "-module-name", name, *self.flags_of(key, files), *includes]
            contents = [(path.name, hashlib.sha256(text.encode()).hexdigest()) for path, text in files]
            digest = hashlib.sha256(json.dumps([[str(option) for option in options], contents]).encode()).hexdigest()
            found.append(once(cache / f"package-{digest}", lambda: self.compile_package(run, key, options, files, tmp / f"package-{name}")))
        return found

    def place_system(self, once, key, files, cache, tmp):
        """The headers and the module map of a target that stands for a C library of the system. The library itself comes from the host."""
        root = self.root(key)
        files = [(path, unlinked(text) if path == root / "module.modulemap" else text) for path, text in files]
        digest = hashlib.sha256(json.dumps([key[1], [(str(path.relative_to(root)), text) for path, text in files]]).encode()).hexdigest()

        def place():
            work = tmp / f"package-{module(key[1])}"
            for path, text in files:
                (work / path.relative_to(root)).parent.mkdir(parents=True, exist_ok=True)
                (work / path.relative_to(root)).write_text(text, encoding="latin-1")
            return work

        return once(cache / f"package-{digest}", place)

    def build_c(self, run, once, clang, key, files, others, cache, tmp):
        """Compile a C target. Its public headers go beside the library, so that one folder is all that Swift needs."""
        name, target, root = module(key[1]), self.targets[key], self.root(key)
        options = ["-Os", "-fPIC", "-w", "-DSWIFT_PACKAGE", *(f"-D{value}" if kind == "define" else f"-I{root / value}"
                   for kind, value in self.settings(target, ("c",)) if kind in ("define", "headerSearchPath")),
                   *(f"-I{folder}" for folder in others)]
        contents = [(str(path.relative_to(root)), hashlib.sha256(text.encode()).hexdigest()) for path, text in files]
        digest = hashlib.sha256(json.dumps([name, str(clang), options, contents]).encode()).hexdigest()

        def compile():
            work = tmp / f"package-{name}"
            headers = root / (target.get("publicHeadersPath") or "include")
            if not headers.is_dir():
                raise ValueError(f"package {key[1]} has no public headers")
            shutil.copytree(headers, work)
            if (work / "module.modulemap").exists():
                (work / "module.modulemap").write_text(unlinked((work / "module.modulemap").read_text()))
            else:
                umbrella = f'umbrella header "{name}.h"' if (work / f"{name}.h").exists() else 'umbrella "."'
                (work / "module.modulemap").write_text(f"module {name} {{\n    {umbrella}\n    export *\n}}\n")
            objects = []
            for number, path in enumerate(self.sources[key]):
                if path.suffix == ".m":  # Some have nothing left without Apple's headers.
                    left = tmp / f"{name}-{number}.i"
                    try:
                        run([clang, *options, f"-I{headers}", "-E", "-P", path, "-o", left])
                    except ValueError as error:
                        raise ValueError(f"package {key[1]} is Objective-C: {path.name}") from error
                    if left.read_text().strip():
                        raise ValueError(f"package {key[1]} is Objective-C: {path.name}")
                objects.append(tmp / f"{name}-{number}.o")
                run([clang, *options, f"-I{headers}", "-c", path, "-o", objects[-1]])
            run([shutil.which("ar") or shutil.which("llvm-ar"), "rcs", work / f"lib{name}.a", *objects])
            return work

        return once(cache / f"package-{digest}", compile)

    def compile_package(self, run, key, options, files, work):
        name = module(key[1])
        (work / "objects").mkdir(parents=True)
        copies = []
        for number, (path, text) in enumerate(files):  # Files in different folders may share a name.
            copies.append(work / "objects" / f"{number}-{path.name}")
            copies[-1].write_text(text, encoding="utf-8")

        def compile(options):
            run([*options, "-emit-module", "-emit-module-path", work / f"{name}.swiftmodule", "-emit-object", *copies,
                 "-working-directory", work / "objects"])

        try:
            try:
                compile(options)
            except ValueError:
                place = options.index("-swift-version") + 1
                if options[place] != "6":
                    raise
                # It compiles for Apple as Swift 6, whose concurrency errors depend on how a framework is annotated. The host's are not
                # annotated in every place, so take these as Swift 5 does, and keep what else Swift 6 reads in another way.
                compile([*options[:place], "5", *options[place + 1:], *(flag for name in SWIFT_6 for flag in ("-enable-upcoming-feature", name))])
        except ValueError as error:
            raise failed(f"package {key[1]}", r"/\d+-([^/\s]+\.swift:\d+)", error) from error
        run([shutil.which("ar") or shutil.which("llvm-ar"), "rcs", work / f"lib{name}.a", *sorted((work / "objects").glob("*.o"))])
        shutil.rmtree(work / "objects")
        return work

    @staticmethod
    def link(folders, whole=False):
        """Newest first, because the linker reads an archive once. A --hot patch may need any part of a package."""
        archives = [path for folder in reversed(folders) for path in folder.glob("*.a")]
        if whole:
            archives = ["-Xlinker", "--whole-archive", *archives, "-Xlinker", "--no-whole-archive"]
        return [*(option for folder in folders for option in ("-I", folder)), *archives]
