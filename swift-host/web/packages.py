"""Build Swift packages for the engine from their manifests. Runs offline in the engine's container."""

import hashlib
import json
import re
import shutil
import subprocess
from pathlib import Path

import reports
import source

# Without the Objective-C runtime a method of an extension can't be overridden, so the base method asks which class it is.
PATCHES = {
    "Kingfisher": [
        (r"(?:@objc )?func shouldPreloadAllAnimation\(\) -> Bool \{ return true \}",
         "func shouldPreloadAllAnimation() -> Bool { return !(self is AnimatedImageView) }"),
        (r"override func shouldPreloadAllAnimation\(\)", "func _vphonePreload()"),
        (r"RetrieveLivePhotoResult\?", "Never?"),
        (r"([pP]rogress = )\.init\(\)", r"\1.init(totalUnitCount: 0)"),
    ],
    # Lottie 3. The engine makes layers with init(), and its layer paths are SwiftUI's.
    "Lottie": [
        (r"var currentFrame: CGFloat \{ get \{ _genValue.*",
         'var currentFrame: CGFloat = 0 { didSet { _vphoneChanged("currentFrame", from: oldValue, to: currentFrame) } }'),
        (r"\bpresentation\(\)\?\.currentFrame", '_vphonePresented("currentFrame")'),
        (r"(?s)\A(.*\bclass \w+: (?:CALayer|ShapeContainerLayer|CompositionLayer)\b.*)", lambda file: layers(file[1])),
        (r"\bHUGE\b", ".infinity"),
        (r"inContext\.path != nil && inContext\.path!\.isEmpty == false", "!inContext.isPathEmpty"),
        (r"shapeLayer\.path = renderer\.outputPath", r"\g<0>?.path"),
        (r"maskLayer\.path = path\b", r"\g<0>.path"),
        (r"solidShape\.path = CGPath\(.*", r"\g<0>.path"),
        (r"\binContext\.clip\(\)", "let clipBox = inContext.boundingBoxOfPath; inContext.clip()"),
        (r"(?s)guard let maskGradient = (CGGradient\(.*?\)),\s*let maskContext.*?(if type == .linear \{.*?\n      \}).*?\n    \}\n",
         lambda mask: f"""if let maskGradient = {mask[1].replace("alphaColors", "alphaColors.map { CGColor(gray: 1, alpha: $0.components![0]) }")} {{
        inContext._vphoneClip(in: clipBox) {{ maskContext in
          {mask[2]}
        }}
      }}
    }}
"""),
    ],
}


def layers(text):
    """Give each layer class the init() that the engine's CALayer requires."""
    text = text.replace("override init() {", "required init() {")
    pieces = re.split(r"(?m)^(?=(?:\w+ )*class )", text)
    return "".join(
        re.sub(r"(?m)^  required init\?\(coder", '  required init() { fatalError("vphone: this layer needs its content") }\n\n\\g<0>', piece, count=1)
        if re.match(r"(?:\w+ )*class \w+: (?:CALayer|ShapeContainerLayer|CompositionLayer)\b", piece) and "required init()" not in piece else piece
        for piece in pieces)


# Files for APIs that swiftui-web lacks. An app that calls them gets a compile error.
LEFT_OUT = {"PHLivePhotoView+Kingfisher.swift"}
NATIVE = (".c", ".cc", ".cpp", ".m", ".mm", ".S")


class Unusable(Exception):
    pass


def applies(condition, traits):
    """Whether a condition in a manifest holds on iOS with these traits of its package."""
    names, wanted = (condition.get("platformNames"), condition.get("traits")) if isinstance(condition, dict) else (None, None)
    return (not names or "ios" in names) and (not wanted or bool(traits & {*wanted}))


def chosen_traits(manifests):
    """The traits of each package by its name in the manifest: those that other packages ask for, or else its default ones."""
    names = {name.lower(): manifest["name"] for key, manifest in manifests.items() for name in (manifest["name"], key)}
    asked = []
    for manifest in manifests.values():
        for dependency in manifest.get("dependencies", []):
            for item in next(iter(dependency.values())):
                if (name := names.get(str(item.get("identity")).lower())) and name != manifest["name"]:
                    asked += [(manifest["name"], name, trait.get("condition"), trait["name"]) for trait in item.get("traits") or [{"name": "default"}]]
    chosen = {name: set() if any(name == other for _, other, _, _ in asked) else {"default"} for name in names.values()}
    includes = {(manifest["name"], trait["name"]): trait["enabledTraits"] for manifest in manifests.values() for trait in manifest.get("traits") or []}
    before = None
    while before != (before := sum(map(len, chosen.values()))):
        for package, name, condition, trait in asked:
            if applies(condition, chosen[package]):
                chosen[name].add(trait)
        for (name, trait), more in includes.items():
            if trait in chosen[name]:
                chosen[name].update(more)
    return {name: traits - {"default"} for name, traits in chosen.items()}


def digest(value):
    return hashlib.sha256(json.dumps(value, sort_keys=True).encode()).hexdigest()[:16]


def module(name):
    return re.sub(r"\W", "_", name)


class Product:
    """What a target adds to the compiler's command, and the resource bundles it needs beside the app."""

    def __init__(self):
        self.flags, self.objects, self.bundles, self.identity = [], [], [], []

    def add(self, other):
        for name in ("flags", "objects", "bundles"):
            getattr(self, name).extend(getattr(other, name))
        self.identity.append(other.identity)


class Builder:
    def __init__(self, packages, problems, cache, flags, library):
        """`flags` are the engine's compiler options. `packages` maps a name to a folder and its manifest."""
        self.packages, self.problems, self.cache, self.flags, self.library = packages, problems, cache, flags, library
        self.targets, self.products, self.built = {}, {}, {}
        self.traits = chosen_traits({name: manifest for name, (_, manifest) in packages.items()})
        for package, (_, manifest) in packages.items():
            for target in manifest["targets"]:
                self.targets[package, target["name"]] = target
            for product in manifest["products"]:
                self.products.setdefault(product["name"], {})[package] = [(package, name) for name in product["targets"]]

    def wanted(self, name, package=None):
        """The targets of a product. Two packages may have one of the same name, and a manifest says which it wants."""
        found = self.products.get(name, {})
        named = (found[key] for key in found if package and package.lower() in (key.lower(), self.packages[key][1]["name"].lower()))
        return next(named, None) or next(iter(found.values()), None) or [key for key in self.targets if key[1] == name][:1]

    def dependencies(self, key):
        traits = self.traits[self.packages[key[0]][1]["name"]]
        for item in self.targets[key].get("dependencies", []):
            kind, value = next(iter(item.items()))
            if not applies(value[3 if kind == "product" else 1] if len(value) > (3 if kind == "product" else 1) else None, traits):
                continue
            if kind != "product" and (key[0], value[0]) in self.targets:
                yield key[0], value[0]
                continue
            found = self.wanted(value[0], value[1] if kind == "product" else None)
            if not found:
                package = str(value[1] if kind == "product" else "").lower()
                reason = next((f"which {why}" for name, why in self.problems.items() if name in package or package and package in name),
                              "which wasn't fetched")
                raise Unusable(f"{key[1]} needs {value[0]}, {reason}")
            yield from found

    def build(self, key):
        if key not in self.built:
            self.built[key] = self.compile(key)
        return self.built[key]

    def compile(self, key):
        manifest = self.packages[key[0]][1]
        target, name = self.targets[key], self.targets[key]["name"]
        if target["type"] in ("macro", "binary", "test", "plugin", "executable"):
            raise Unusable(f"{name} is a {target['type']} target")
        result = Product()
        for dependency in self.dependencies(key):
            if self.targets[dependency]["type"] != "plugin":
                result.add(self.build(dependency))
        root = self.root(key)
        files = self.files(root, target)
        swift = [path for path in files if path.suffix == ".swift"]
        native = [path for path in files if path.suffix in NATIVE]
        if not swift and not native:
            raise Unusable(f"{name} has no sources")
        resources = [(item["path"], Path(item["path"]).name) for item in target.get("resources", [])]
        if swift and not resources:
            for file in files:
                path = file.relative_to(root)
                for parent in path.parents:
                    if parent.suffix in (".xcassets", ".lproj"):
                        resources.append((str(path), str(path.relative_to(parent.parent))))
                        break
        if resources:
            result.bundles.append((root, resources, f"{manifest['name']}_{name}.bundle"))
        contents = [(str(path), hashlib.sha256(path.read_bytes()).hexdigest()) for path in swift + native]
        result.identity = digest([list(key), target, result.identity, contents, resources, self.flags, self.library,
                                  Path(__file__).read_text(), Path(source.__file__).read_text()])
        out = self.cache / result.identity
        if swift:
            self.swift(out, root, swift, target, manifest, result)
            result.flags += ["-I", str(out)]
            result.objects.append(str(out / f"{module(name)}.o"))
        else:
            headers = root / (target.get("publicHeadersPath") or "include")
            self.native(out, native, headers, target, root)
            result.flags += ["-Xcc", f"-fmodule-map-file={out}/module.modulemap", "-Xcc", f"-I{headers}"]
            result.objects += [str(path) for path in sorted(out.glob("*.o"))]
        return result

    def root(self, key):
        folder, name = self.packages[key[0]][0], key[1]
        return folder / (self.targets[key].get("path") or next(
            (path for path in (f"Sources/{name}", f"Source/{name}", f"src/{name}") if (folder / path).is_dir()), "Sources"))

    def files(self, root, target):
        roots = [root / path for path in target.get("sources") or ["."]]
        excluded = {root / path for path in target.get("exclude", [])}
        found = {path for start in roots for path in ([start] if start.is_file() else start.rglob("*")) if path.is_file()}
        return sorted(path for path in found if ".docc/" not in str(path) and path.name not in LEFT_OUT
                      and not excluded & {path, *path.parents})

    def settings(self, target, tool, traits=frozenset()):
        for item in target.get("settings", []):
            if item["tool"] in tool and applies(item.get("condition"), traits):
                kind, value = next(iter(item["kind"].items()))
                yield kind, value.get("_0") if isinstance(value, dict) else value

    def options(self, target, manifest):
        tools = manifest["toolsVersion"]["_version"].split(".")[0]
        modes = manifest.get("swiftLanguageVersions") or manifest.get("swiftLanguageModes")
        traits = self.traits[manifest["name"]]
        options = ["-swift-version", "6" if ("6" in modes if modes else tools == "6") else "5", "-D", "SWIFT_PACKAGE",
                   *(flag for trait in sorted(traits) for flag in ("-D", trait))]
        names = {"define": "-D", "enableUpcomingFeature": "-enable-upcoming-feature",
                 "enableExperimentalFeature": "-enable-experimental-feature"}
        return options + [flag for kind, value in self.settings(target, ("swift",), traits) if kind in names for flag in (names[kind], value)]

    def native(self, out, files, headers, target, root):
        if any(path.suffix in (".m", ".mm") for path in files):
            raise Unusable(f"{target['name']} is Objective-C")
        if (out / ".complete").exists():
            return
        shutil.rmtree(out, ignore_errors=True)
        out.mkdir(parents=True)
        given = headers / "module.modulemap"
        text = re.sub(r'header "([^"]+)"', lambda match: f'header "{headers / match[1]}"', given.read_text()) if given.exists() \
            else f'module {module(target["name"])} {{ umbrella "{headers}" export * }}'
        (out / "module.modulemap").write_text(text)
        options = [f"-D{value}" if kind == "define" else f"-I{root / value}"
                   for kind, value in self.settings(target, ("c", "cxx")) if kind in ("define", "headerSearchPath")]
        for n, path in enumerate(files):
            run = subprocess.run(["clang", "-O1", "-fPIC", "-w", f"-I{headers}", *options, "-c", str(path), "-o", str(out / f"{n}.o")],
                                 capture_output=True, text=True, check=False)
            if run.returncode:
                raise Unusable(f"{target['name']} does not compile: {run.stderr[:300]}")
        (out / ".complete").touch()

    def swift(self, out, root, files, target, manifest, result):
        if (out / ".complete").exists():
            return
        if (out / "errors.json").exists():
            raise Unusable(json.loads((out / "errors.json").read_text()))
        name = module(target["name"])
        options = self.options(target, manifest)
        texts = [path.read_text(encoding="utf-8", errors="replace") for path in files]
        fewest = None
        # Some packages support Linux themselves. Read their conditions that way if the iOS reading doesn't compile.
        for ios in (True, False):
            shutil.rmtree(out, ignore_errors=True)
            copies = self.copy(out / "src", root, files, texts, name, ios)
            if result.bundles and result.bundles[-1][0] == root:
                copies.append(str(out / "src/ResourceBundle.swift"))
                _, resources, bundle = result.bundles[-1]
                catalogs = any(part.endswith(".xcassets") for _, path in resources for part in Path(path).parts)
                Path(copies[-1]).write_text(bundle_accessor(bundle, catalogs))
            run = subprocess.run(
                ["swiftc", "-Onone", "-wmo", "-parse-as-library", *options, "-package-name", module(manifest["name"]),
                 "-module-name", name, "-emit-module", "-emit-module-path", str(out / f"{name}.swiftmodule"),
                 "-c", "-o", str(out / f"{name}.o"), *self.flags, *result.flags, *copies],
                capture_output=True, text=True, cwd="/tmp", check=False)
            if not run.returncode:
                (out / ".complete").touch()
                return
            log = run.stdout + run.stderr
            errors = sorted({(place.split("/src/", 1)[-1], text) for place, text in
                             re.findall(r"^(/\S.*?:\d+:\d+): error: (.*)$", log, re.M)}) or [("", log[-300:])]
            errors.sort(key=lambda error: "no such module" not in error[1])
            if fewest is None or rank(errors) < rank(fewest):
                fewest = errors
        message = f"{target['name']} does not compile: {len(fewest)} errors, first {fewest[0][0]}: {fewest[0][1]}"
        (out / "errors.json").write_text(json.dumps(message))
        raise Unusable(message)

    def copy(self, out, root, files, texts, name, ios):
        names, copies, calls = source.selectors(texts), [], []
        for n, (path, text) in enumerate(zip(files, texts, strict=True)):
            text = source.transform(text, ios)
            for pattern, replacement in PATCHES.get(name, ()):
                text = re.sub(pattern, replacement, text)
            code, found = source.methods(text, names, n) if names else ("", [])
            calls += found
            target = out / path.relative_to(root)
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_text(text + ("\nimport UIKit\n" + code if code else ""))
            copies.append(str(target))
        if chosen := source.core_data(texts):
            copies.append(str(out / "VphoneCoreData.swift"))
            Path(copies[-1]).write_text(chosen)
        if names:
            copies.append(str(out / "VphoneMethods.swift"))
            Path(copies[-1]).write_text(source.listing(calls))
        return copies

    def modules(self, names):
        """Build the packages behind the imported modules. Return what they add, and why some can't be used."""
        result, problems = Product(), {}
        for name in sorted(names):
            keys = [key for key, target in self.targets.items()
                    if module(key[1]) == name and target["type"] not in ("test", "executable")] or self.wanted(name)
            for key in keys[:1]:
                try:
                    result.add(self.build(key))
                except Unusable as error:
                    problems[name] = str(error)
        result.objects = list(dict.fromkeys(result.objects))
        return result, problems


def rank(errors):
    """A missing module hides the rest of a package's errors, so any other list says more."""
    return "no such module" in errors[0][1], len(errors)


def bundle_accessor(name, catalogs=False):
    report = '        _vphoneReport("Bundle.module", "package asset catalogs are uncompiled")\n' if catalogs else ""
    return (reports.DECLARE if catalogs else "") + f"""import Foundation
extension Foundation.Bundle {{
    static let module: Bundle = {{
{report}        guard let bundle = Bundle(url: Bundle.main.bundleURL.appendingPathComponent("{name}")) else {{
            fatalError("vphone: missing resource bundle {name}")
        }}
        return bundle
    }}()
}}
"""
