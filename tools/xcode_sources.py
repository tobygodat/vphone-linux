"""Read Swift membership from one local Xcode app target. Never run a build phase.

What the app may compile without is left out and named. What would change its own Swift files unseen is refused.
"""

import json
import re


TOKEN = re.compile(r'\s+|//[^\n]*|/\*.*?\*/|"(?:[^"\\]|\\["\\nrt])*"|(?:[\w.+-]|/(?![*/]))+|[{}()=;,]', re.S)
SYNC_GROUP = "PBXFileSystemSynchronizedRootGroup"
UNSUPPORTED_SETTINGS = {"EXCLUDED_SOURCE_FILE_NAMES", "INCLUDED_SOURCE_FILE_NAMES", "SWIFT_EXEC"}
UNUSED_SETTINGS = {
    "OTHER_SWIFT_FLAGS", "OTHER_LDFLAGS", "SWIFT_OBJC_BRIDGING_HEADER", "SWIFT_INCLUDE_PATHS", "SWIFT_ACTIVE_COMPILATION_CONDITIONS",
}
SWIFT_VERSIONS = {"4": "4", "4.0": "4", "4.2": "4.2"}
APP = "com.apple.product-type.application"
FRAMEWORKS = {"com.apple.product-type.framework", "com.apple.product-type.framework.static", "com.apple.product-type.library.static"}
UNIT_TESTS, UI_TESTS = "com.apple.product-type.bundle.unit-test", "com.apple.product-type.bundle.ui-testing"
TESTS = {UNIT_TESTS, UI_TESTS}
RESOURCES = {".plist", ".entitlements", ".strings", ".stringsdict", ".xcstrings", ".md", ".txt", ".json",
             ".png", ".jpg", ".jpeg", ".pdf", ".svg", ".gif", ".csv", ".xml", ".html", ".css", ".geojson",
             ".ttf", ".otf", ".mp3", ".m4a", ".wav", ".mp4", ".mov", ".storekit", ".xcprivacy"}


def parse(text):
    """Read the OpenStep subset used here: dictionaries, strings and lists of strings."""
    pos = 0

    def take():
        nonlocal pos
        while match := TOKEN.match(text, pos):
            pos = match.end()
            token = match[0]
            if not token.isspace() and not token.startswith(("//", "/*")):
                return token
        if pos != len(text):
            raise ValueError(f"unsupported project.pbxproj syntax at character {pos}")
        return None

    def string(token):
        if not token or token in "{}()=;,":
            raise ValueError(f"expected a string in project.pbxproj at character {pos}")
        return json.loads(token) if token.startswith('"') else token

    def expect(delimiter):
        if take() != delimiter:
            raise ValueError(f"expected {delimiter!r} in project.pbxproj at character {pos}")

    def value(depth):
        token = take()
        if token == "{":
            if depth > 32:
                raise ValueError("project.pbxproj is nested too deeply")
            result = {}
            while (key := take()) != "}":
                key = string(key)
                if key in result:
                    raise ValueError(f"duplicate project.pbxproj key: {key!r}")
                expect("=")
                result[key] = value(depth + 1)
                expect(";")
            return result
        if token == "(":
            items = []
            while (item := take()) != ")":
                items.append(string(item))
                separator = take()
                if separator == ")":
                    break
                if separator != ",":
                    raise ValueError(f"expected a comma in project.pbxproj at character {pos}")
            return items
        return string(token)

    data = value(0)
    if not isinstance(data, dict) or take() is not None:
        raise ValueError("expected one project.pbxproj dictionary")
    return data


def field(node, key, kind=str):
    if not isinstance(node.get(key), kind):
        raise ValueError(f"missing or invalid {key} in project.pbxproj")
    return node[key]


def optional_refs(node, key):
    return field(node, key, list) if key in node else []


def reject(node, *keys):
    for key in keys:
        if node.get(key):
            raise ValueError(f"unsupported {key} in {node['isa']}")


def within(name):
    """`View/../Main.swift` is `Main.swift`. A path that climbs out of its folder keeps its `..`, which is refused."""
    parts = []
    for part in name.split("/"):
        if part == ".." and parts and parts[-1] != "..":
            parts.pop()
        else:
            parts.append(part)
    return "/".join(parts)


def other_case(base, parts):
    """The same path in other upper and lower case, as a Mac finds it. Folders that differ only in case are one there."""
    if not parts:
        return base
    if base.is_symlink() or not base.is_dir():
        return None
    names = sorted(path for path in base.iterdir() if path.name.casefold() == parts[0].casefold())
    return next(filter(None, (other_case(path, parts[1:]) for path in names)), None)


def local_path(base, name, observe):
    name = within(name)
    if (not name or not name.isprintable() or any(c in name for c in "$\\~")
            or any(part in ("", ".", "..") for part in name.split("/"))):
        raise ValueError(f"unsafe project path: {name!r}")
    path = base
    for part in name.split("/"):
        path /= part
        observe(path)
        if path.is_symlink():
            raise ValueError(f"symlink in project path: {path}")
    if not path.exists() and (found := other_case(base, name.split("/"))):
        return local_path(base, str(found.relative_to(base)), observe)
    return path


def synchronized_files(folder, excluded, observe, skip):
    pending = [folder]
    while pending:
        directory = pending.pop()
        observe(directory)
        for path in directory.iterdir():
            if path.is_symlink():
                raise ValueError(f"symlink in synchronized folder: {path}")
            if path in excluded or path.name == ".DS_Store":
                continue
            if not path.name.isprintable() or path.name.startswith("."):
                raise ValueError(f"unsupported synchronized path: {str(path)!r}")
            if path.is_dir():
                if path.suffix in (".xcassets", ".xcdatamodeld", ".xcdatamodel", ".icon"):
                    continue
                if "." in path.name and path.suffix != ".lproj":
                    raise ValueError(f"unsupported synchronized folder: {path}")
                pending.append(path)
            elif path.suffix == ".swift":
                yield path
            elif path.suffix not in RESOURCES:
                skip(f"{path.name}: not Swift")


class Project:
    def __init__(self, base, data, observe):
        self.base = base
        self.observe = observe
        self.objects = field(data, "objects", dict)
        self.root = self.obj(field(data, "rootObject"), "PBXProject")
        reject(self.root, "projectDirPath", "projectRoot", "projectReferences")
        self.packages = self.entries(self.root, "packageReferences", ("XCRemoteSwiftPackageReference", "XCLocalSwiftPackageReference"))
        self.main = field(self.root, "mainGroup")
        self.obj(self.main, "PBXGroup")
        self.parents = {}
        self.models = []
        self.left_out = []
        for ref in self.objects:
            node = self.obj(ref)
            kind = field(node, "isa")
            if kind == "PBXGroup":
                for child in field(node, "children", list):
                    if child in self.parents or child == self.main:
                        raise ValueError(f"invalid or multiple parent groups for {child}")
                    self.parents[child] = ref

    def skip(self, what):
        if what not in self.left_out:
            self.left_out.append(what)

    def obj(self, ref, kind=None):
        node = field(self.objects, ref, dict)
        if kind and field(node, "isa") != kind:
            raise ValueError(f"expected {kind} for {ref!r}, got {node['isa']}")
        return node

    def entries(self, owner, key, kinds):
        nodes = [self.objects.get(ref) for ref in optional_refs(owner, key)]
        if any(not isinstance(node, dict) or node.get("isa") not in kinds for node in nodes):
            raise ValueError(f"unsupported {key} in {owner['isa']}")
        return nodes

    def cocoapods(self, config):
        """Whether CocoaPods wrote these settings. They only say where its frameworks are; fetch.py reads the Podfile."""
        node = self.objects.get(config.get("baseConfigurationReference"))
        name = node.get("path", "").rsplit("/", 1)[-1] if isinstance(node, dict) else ""
        return re.fullmatch(r"Pods-.+\.xcconfig", name)

    def linked(self, item):
        """Name a linked file unless it is Apple's, a Swift package or the framework that CocoaPods makes of its pods.

        An app that imports what is missing here says so when it is compiled."""
        node = self.objects.get(item)
        if not isinstance(node, dict):
            raise ValueError("missing linked framework or library")
        if self.objects.get(node.get("productRef"), {}).get("isa") == "XCSwiftPackageProductDependency":
            return
        file = self.objects.get(node.get("fileRef"), {})
        path, tree = str(file.get("path", "")), file.get("sourceTree")
        if path and tree not in ("SDKROOT", "DEVELOPER_DIR") and not (tree == "BUILT_PRODUCTS_DIR" and re.fullmatch(r"Pods_\w+\.framework|libPods-.+\.a", path)):
            self.skip(f"linked {path.rsplit('/', 1)[-1]}")

    def runs_on_iphone(self, app):
        """Whether any configuration builds the app for an iPhone. An app that names no system does."""
        def settings(owner):
            if "buildConfigurationList" not in owner:
                return {}
            refs = self.obj(field(owner, "buildConfigurationList"), "XCConfigurationList")["buildConfigurations"]
            return {self.obj(ref).get("name"): self.obj(ref).get("buildSettings", {}) for ref in refs}

        project = settings(self.root)
        for name, own in (settings(app) or {None: {}}).items():
            merged = {**project.get(name, {}), **own}
            # Without a list of systems, the SDK is the only one.
            if "iphoneos" in merged.get("SUPPORTED_PLATFORMS", merged.get("SDKROOT", "iphoneos")) or merged.get("SDKROOT") == "auto":
                return True
        return False

    def app_target(self, wanted=None, project=""):
        """Choose the iPhone app, and of several the one named like the project. The other targets are left out."""
        apps, beside = {}, []
        for ref in field(self.root, "targets", list):
            target = self.obj(ref)
            product, name = target.get("productType", ""), target.get("name", "")
            if product == APP:
                apps[ref] = name
            elif product not in TESTS:
                beside.append(name)
        if wanted is not None:
            chosen = [ref for ref, name in apps.items() if name == wanted]
        else:
            chosen = list(apps)
            if len(chosen) > 1:
                chosen = [ref for ref in chosen if self.runs_on_iphone(self.obj(ref))] or chosen
            if len(chosen) > 1:
                chosen = [ref for ref in chosen if apps[ref] == project] or chosen
        if len(chosen) != 1:
            names = ", ".join(sorted(map(repr, apps.values()))) or "none"
            raise ValueError(f"expected exactly one app target{'' if wanted is None else f' named {wanted!r}'}, "
                             f"found {len(chosen)}. Choose one with --target: {names}")
        for name in sorted([*beside, *(name for ref, name in apps.items() if ref != chosen[0])]):
            self.skip(f"target {name}")
        return chosen[0]

    def test_targets(self, app, wanted=()):
        """The unit test targets that test this app, and the names of those with UI tests."""
        units, others = {}, []
        for ref in field(self.root, "targets", list):
            target = self.obj(ref)
            if target.get("productType") not in TESTS:
                continue
            tested = {self.obj(item).get("target") for item in optional_refs(target, "dependencies")}
            if app not in tested and any(self.objects.get(other, {}).get("productType") == APP for other in tested):
                continue
            if target["productType"] == UI_TESTS:
                others.append(field(target, "name"))
            else:
                units[field(target, "name")] = ref
        if missing := set(wanted) - set(units):
            raise ValueError(f"no unit test target named {', '.join(map(repr, sorted(missing)))}. The project has: {', '.join(map(repr, units)) or 'none'}")
        if not units:
            raise ValueError("the project has no unit test target for this app" + (f", only UI tests: {', '.join(others)}" if others else ""))
        return [ref for name, ref in units.items() if not wanted or name in wanted], others

    def conditions(self, target):
        """What `#if` finds set in a Debug build, which is what Xcode tests."""
        found = []
        for owner in (self.root, target):
            refs = self.obj(field(owner, "buildConfigurationList"))["buildConfigurations"]
            config = min(map(self.obj, refs), key=lambda config: config.get("name") != "Debug")
            value = config["buildSettings"].get("SWIFT_ACTIVE_COMPILATION_CONDITIONS")
            if value is not None:
                names = (value if isinstance(value, str) else " ".join(value)).split()
                found = [*(found if "$(inherited)" in names else []), *(name for name in names if re.fullmatch(r"\w+", name))]
        return list(dict.fromkeys(found))

    @staticmethod
    def module(settings):
        """The name by which tests import a target."""
        name = settings.get("PRODUCT_MODULE_NAME") or settings["PRODUCT_NAME"]
        for _ in range(4):
            name = re.sub(r"\$[({](\w+)[^)}]*[)}]", lambda match: settings.get(match[1], ""), name)
        return re.sub(r"^(?=\d)|\W", "_", name)

    def dependencies(self, target):
        """Other targets are not built. An app that imports one says so when it is compiled."""
        for ref in optional_refs(self.obj(target), "dependencies"):
            node = self.objects.get(ref)
            if not isinstance(node, dict) or node.get("target") == target:
                raise ValueError("unsupported dependencies in PBXNativeTarget")

    def frameworks(self, target, found=None):
        """The project's own frameworks that a target needs, each after those that it needs itself."""
        found = {} if found is None else found
        owner = self.obj(target)
        needed = [self.objects[ref].get("target") for ref in optional_refs(owner, "dependencies")]
        files = {self.objects.get(item, {}).get("fileRef") for ref in optional_refs(owner, "buildPhases")
                 if self.obj(ref)["isa"] == "PBXFrameworksBuildPhase" for item in optional_refs(self.obj(ref), "files")}
        products = {self.obj(ref).get("productReference"): ref for ref in field(self.root, "targets", list)}
        for ref in dict.fromkeys([*needed, *(products[file] for file in files if file in products)]):
            node = self.objects.get(ref, {})
            if node.get("productType") not in FRAMEWORKS or "buildPhases" not in node or ref in found:
                continue
            found[ref] = None  # Two frameworks that need each other don't build in Xcode either.
            self.frameworks(ref, found)
            models, name = self.models, field(node, "name")
            try:
                paths = self.sources(ref)
                made = {"name": re.sub(r"\W", "_", name), "sources": paths, "models": self.models, **self.language(node)}
            except ValueError as error:
                self.left_out = [f"target {name}: {error}" if item == f"target {name}" else item for item in self.left_out]
                continue
            finally:
                self.models = models
            file = self.objects.get(node.get("productReference"), {}).get("path", "")
            self.left_out = [item for item in self.left_out if item not in (f"target {name}", f"linked {file}")]
            if paths:
                del found[ref]  # After those it needs.
                found[ref] = made
        return {ref: made for ref, made in found.items() if made}

    def check_configs(self, owner):
        configs = self.obj(field(owner, "buildConfigurationList"), "XCConfigurationList")
        refs = field(configs, "buildConfigurations", list)
        if not refs:
            raise ValueError("missing build configurations")
        for ref in refs:
            config = self.obj(ref, "XCBuildConfiguration")
            if (file := config.get("baseConfigurationReference")) and not self.cocoapods(config):
                if not isinstance(self.objects.get(file), dict):
                    raise ValueError(f"missing baseConfigurationReference in {config['isa']}")
                self.skip(f"settings in {self.objects[file].get('path', file)}")
            reject(config, "baseConfigurationReferenceAnchor")
            for key, value in field(config, "buildSettings", dict).items():
                if key.partition("[")[0] in UNSUPPORTED_SETTINGS:
                    raise ValueError(f"unsupported project setting: {key}")
                values = [item for item in ([value] if isinstance(value, str) else value) if item not in ("", "$(inherited)")]
                if key.partition("[")[0] == "SWIFT_ACTIVE_COMPILATION_CONDITIONS":
                    # A Release build has no DEBUG, and neither has this one.
                    values = [item for value in values for item in value.split() if item not in ("DEBUG", "$(inherited)")]
                if key.partition("[")[0] in UNUSED_SETTINGS and values:
                    self.skip(f"setting {key} = {' '.join(values)}")

    def setting(self, app, key):
        """Return the value every app configuration agrees on, or None."""
        def configs(owner):
            configs = self.obj(owner["buildConfigurationList"])["buildConfigurations"]
            return {field(self.obj(ref), "name"): self.obj(ref)["buildSettings"] for ref in configs}

        project = configs(self.root)
        values = set()
        for name, settings in configs(app).items():
            inherited = project.get(name, {})
            if conditional := next((k for k in (*settings, *inherited) if k.startswith(f"{key}[")), None):
                raise ValueError(f"unsupported project setting: {conditional}")
            values.add(settings.get(key, inherited.get(key)))
        if len(values) != 1:
            raise ValueError(f"build configurations disagree on {key}")
        return values.pop()

    def language(self, app):
        version = self.setting(app, "SWIFT_VERSION") or "6"
        # From 5 on, Xcode takes the language mode from the first number.
        later = re.fullmatch(r"([56])(\.\d+)*", version) if isinstance(version, str) else None
        if not later and (not isinstance(version, str) or version not in SWIFT_VERSIONS):
            raise ValueError(f"unsupported SWIFT_VERSION: {version}")
        if later and later[2] not in (None, ".0"):
            self.skip(f"SWIFT_VERSION {version}, for language mode {later[1]}")
        isolation = self.setting(app, "SWIFT_DEFAULT_ACTOR_ISOLATION") or "nonisolated"
        if isolation not in ("MainActor", "nonisolated"):
            raise ValueError(f"unsupported SWIFT_DEFAULT_ACTOR_ISOLATION: {isolation}")
        return {"swift_version": later[1] if later else SWIFT_VERSIONS[version], "default_isolation": isolation}

    def source_phase(self, app):
        sources = None
        for ref in field(app, "buildPhases", list):
            phase = self.obj(ref)
            kind = field(phase, "isa")
            if kind == "PBXSourcesBuildPhase" and sources is None:
                if phase.get("buildActionMask", "2147483647") != "2147483647":
                    raise ValueError("unsupported Sources buildActionMask")
                if phase.get("runOnlyForDeploymentPostprocessing", "0") != "0":
                    raise ValueError("unsupported deployment-only Sources phase")
                reject(phase, "platformFilter", "platformFilters")
                sources = field(phase, "files", list)
            elif kind == "PBXFrameworksBuildPhase":
                for item in field(phase, "files", list):
                    self.linked(item)
            elif kind == "PBXShellScriptBuildPhase" and str(phase.get("name", "")).startswith("[CP] "):
                continue  # CocoaPods checks its lock file and copies its frameworks.
            elif kind in ("PBXShellScriptBuildPhase", "PBXCopyFilesBuildPhase", "PBXHeadersBuildPhase"):
                noun = {"PBXShellScriptBuildPhase": "script", "PBXCopyFilesBuildPhase": "copy phase"}.get(kind, "headers phase")
                self.skip(f"{noun} {phase['name']}" if phase.get("name") else f"{noun} without a name")
            elif kind != "PBXResourcesBuildPhase":
                raise ValueError(f"unsupported or duplicate app build phase: {kind}")
        if sources is None:
            raise ValueError("missing app Sources phase")
        return sources

    def path_for(self, ref, kind):
        parts = []
        seen = set()
        while ref not in seen:
            seen.add(ref)
            node = self.obj(ref, kind)
            tree = field(node, "sourceTree")
            if tree not in ("<group>", "SOURCE_ROOT"):
                raise ValueError(f"expected a group-relative path for {ref}")
            if kind != "PBXGroup" or "path" in node:
                parts.append(field(node, "path"))
            if ref == self.main or tree == "SOURCE_ROOT":
                return local_path(self.base, "/".join(reversed(parts)), self.observe)
            if ref not in self.parents:
                raise ValueError(f"missing parent group for {ref}")
            ref, kind = self.parents[ref], "PBXGroup"
        raise ValueError("cycle in project groups")

    def exceptions(self, root):
        """What each target takes from a synchronized folder besides, or for the folder's own target instead of, the rest."""
        folder = self.path_for(root, SYNC_GROUP)
        for ref in optional_refs(self.obj(root), "exceptions"):
            entry = self.obj(ref)
            if entry["isa"] != "PBXFileSystemSynchronizedBuildFileExceptionSet":
                self.skip(f"rules for one build phase in {folder.name}")
                continue
            if set(entry) != {"isa", "target", "membershipExceptions"}:
                raise ValueError("unsupported synchronized membership exception")
            yield entry["target"], [local_path(folder, name, self.observe) for name in field(entry, "membershipExceptions", list)]

    def excluded(self, root, target):
        return {path for owner, paths in self.exceptions(root) if owner == target for path in paths}

    def synchronized(self, root, target):
        folder = self.path_for(root, SYNC_GROUP)
        for ref, node in self.objects.items():
            if ref != root and node["isa"] == SYNC_GROUP:
                other = self.path_for(ref, SYNC_GROUP)
                if folder.is_relative_to(other) or other.is_relative_to(folder):
                    raise ValueError(f"overlapping synchronized folders: {folder}, {other}")
        reject(self.obj(root), "explicitFolders", "explicitFileTypes")
        excluded = self.excluded(root, target)
        for path in excluded:
            if path.suffix == ".swift" and not path.is_file():
                raise ValueError(f"invalid membership exception: {path}")
        return sorted(synchronized_files(folder, excluded, self.observe, self.skip))

    def borrowed(self, groups, target):
        """Files that the app takes from the folders of other targets."""
        for ref, node in self.objects.items():
            if node["isa"] == SYNC_GROUP and ref not in groups:
                yield from sorted(path for path in self.excluded(ref, target) if path.suffix == ".swift")

    def is_model(self, ref):
        """Xcode lists a Core Data model among the sources, because it generates classes from it."""
        source = self.obj(ref, "PBXBuildFile").get("fileRef")
        return source is not None and self.obj(source)["isa"] == "XCVersionGroup"

    def explicit_file(self, ref):
        """The Swift file of an entry, or None for one that is left out."""
        item = self.obj(ref, "PBXBuildFile")
        if "productRef" in item or "fileRef" not in item:
            self.skip("a source without a file")
            return None
        source = field(item, "fileRef")
        entry = self.obj(source)
        name = str(entry.get("path", entry.get("name", source)))
        systems = item.get("platformFilters", [item["platformFilter"]] if item.get("platformFilter") else ["ios"])
        if "ios" not in systems:
            self.skip(f"{name}: for {', '.join(systems)}")
            return None
        if extra := set(item) - {"isa", "fileRef", "platformFilter", "platformFilters"}:
            raise ValueError(f"unsupported source attributes: {', '.join(sorted(extra))}")
        if entry["isa"] != "PBXFileReference" or entry.get("explicitFileType", entry.get("lastKnownFileType")) != "sourcecode.swift":
            self.skip(f"{name}: not Swift")
            return None
        path = self.path_for(source, "PBXFileReference")
        if not path.exists():
            self.skip(f"{path.relative_to(self.base)}: missing file")
            return None
        return path

    def sources(self, target):
        app = self.obj(target)
        reject(app, "buildRules")
        self.dependencies(target)
        self.entries(app, "packageProductDependencies", ("XCSwiftPackageProductDependency",))
        self.check_configs(self.root)
        self.check_configs(app)
        listed = self.source_phase(app)
        self.models = [ref for ref in listed if self.is_model(ref)]
        groups = optional_refs(app, "fileSystemSynchronizedGroups")
        found = [path for ref in listed if ref not in self.models and (path := self.explicit_file(ref))]
        for group in groups:
            found += self.synchronized(group, target)
        return [*found, *self.borrowed(groups, target)]


def checked(paths, observe):
    """The paths, if they can be the files of one Swift module."""
    names, files = set(), set()
    for path in paths:
        observe(path)
        if path.suffix != ".swift" or path.name == "Package.swift" or not path.is_file():
            raise ValueError(f"expected a regular Swift source: {path}")
        stat = path.stat()
        identity = stat.st_dev, stat.st_ino
        if identity in files or path.name in names:
            raise ValueError(f"duplicate Swift source or filename: {path}")
        names.add(path.name)
        files.add(identity)
    return paths


def resolve(bundle, *, target=None, observe=lambda path: None, visit=lambda project, target: None):
    """Report paths before inspecting them so a watcher can invalidate the selection."""
    base = bundle.parent.resolve(strict=True)
    file = local_path(base, f"{bundle.name}/project.pbxproj", observe)
    if not file.is_file() or file.stat().st_size > 2_000_000:
        raise ValueError(f"expected a regular project.pbxproj up to 2 MB in {bundle}")
    project = Project(base, parse(file.read_text(encoding="utf-8")), observe)
    target = project.app_target(target, bundle.stem)
    paths = project.sources(target)
    project.own = project.frameworks(target)
    visit(project, target)
    if not paths:
        raise ValueError(": ".join(["no Swift sources in app target", *([", ".join(project.left_out)] if project.left_out else [])]))
    checked(paths, observe)
    app = project.obj(target)
    language = project.language(app)
    return paths, {
        "target": field(app, "name"),
        "sources": [str(p.relative_to(base)) for p in paths],
        **language,
        **({"frameworks": [made["name"] for made in project.own.values()]} if project.own else {}),
        **({"left_out": project.left_out} if project.left_out else {}),
    }
