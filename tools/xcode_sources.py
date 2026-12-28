"""Read Swift membership from a single local Xcode app target. Never run a build phase."""

import json
import re


TOKEN = re.compile(r'\s+|//[^\n]*|/\*.*?\*/|"(?:[^"\\]|\\["\\nrt])*"|(?:[\w.+-]|/(?![*/]))+|[{}()=;,]', re.S)
SYNC_GROUP = "PBXFileSystemSynchronizedRootGroup"
UNSUPPORTED_SETTINGS = {
    "EXCLUDED_SOURCE_FILE_NAMES", "INCLUDED_SOURCE_FILE_NAMES", "OTHER_SWIFT_FLAGS", "OTHER_LDFLAGS",
    "SWIFT_OBJC_BRIDGING_HEADER", "SWIFT_INCLUDE_PATHS", "SWIFT_EXEC",
}
SWIFT_VERSIONS = {"4": "4", "4.0": "4", "4.2": "4.2"}
APP = "com.apple.product-type.application"
TESTS = {"com.apple.product-type.bundle.unit-test", "com.apple.product-type.bundle.ui-testing"}
# These run beside the app or on another device, so the app compiles without them.
BESIDE = {"com.apple.product-type.app-extension", "com.apple.product-type.extensionkit-extension",
          "com.apple.product-type.watchkit2-extension", f"{APP}.watchapp2", f"{APP}.watchapp2-container"}
EMBEDDING = {"10", "13", "16"}  # Frameworks, extensions and watch apps.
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


def local_path(base, name, observe):
    name = within(name)
    if (not name or not name.isprintable() or any(c in name for c in "$\\~")
            or any(part in ("", ".", "..") for part in name.split("/"))):
        raise ValueError(f"unsafe project path: {name!r}")
    for part in name.split("/"):
        base /= part
        observe(base)
        if base.is_symlink():
            raise ValueError(f"symlink in project path: {base}")
    return base


def synchronized_files(folder, excluded, observe):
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
                if path.suffix in (".xcassets", ".xcdatamodeld", ".xcdatamodel"):
                    continue
                if "." in path.name and path.suffix != ".lproj":
                    raise ValueError(f"unsupported synchronized folder: {path}")
                pending.append(path)
            elif path.suffix == ".swift":
                yield path
            elif path.suffix not in RESOURCES:
                raise ValueError(f"unsupported non-Swift input: {path}")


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
        self.exceptions = set()
        self.models = []
        for ref in self.objects:
            node = self.obj(ref)
            kind = field(node, "isa")
            if kind == "PBXGroup":
                for child in field(node, "children", list):
                    if child in self.parents or child == self.main:
                        raise ValueError(f"invalid or multiple parent groups for {child}")
                    self.parents[child] = ref
            elif kind.startswith("PBXFileSystemSynchronized") and kind != SYNC_GROUP:
                self.exceptions.add(ref)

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
        """Whether a linked file is Apple's, a Swift package or the framework that CocoaPods makes of its pods."""
        node = self.objects.get(item, {})
        if "productRef" in node:
            return self.objects.get(node["productRef"], {}).get("isa") == "XCSwiftPackageProductDependency"
        file = self.objects.get(node.get("fileRef"), {})
        if file.get("sourceTree") in ("SDKROOT", "DEVELOPER_DIR") and "/System/Library/Frameworks/" in "/" + file.get("path", ""):
            return True
        return re.fullmatch(r"Pods_\w+\.framework|libPods-.+\.a", file.get("path", "")) and file.get("sourceTree") == "BUILT_PRODUCTS_DIR"

    def runs_on_iphone(self, app):
        """Whether any configuration builds the app for an iPhone. A project that names no system does."""
        def settings(owner):
            refs = self.obj(field(owner, "buildConfigurationList"), "XCConfigurationList")["buildConfigurations"]
            return {self.obj(ref).get("name"): self.obj(ref).get("buildSettings", {}) for ref in refs}

        project = settings(self.root)
        for name, own in settings(app).items():
            merged = {**project.get(name, {}), **own}
            # Without a list of systems, the SDK is the only one.
            if "iphoneos" in merged.get("SUPPORTED_PLATFORMS", merged.get("SDKROOT", "iphoneos")) or merged.get("SDKROOT") == "auto":
                return True
        return False

    def app_target(self, wanted=None):
        """Choose the iPhone app. Targets beside it are left out and listed in `beside`."""
        apps, self.beside = {}, {}
        for ref in field(self.root, "targets", list):
            target = self.obj(ref, "PBXNativeTarget")
            product = field(target, "productType")
            if product == APP:
                apps[ref] = target.get("name", "")
            elif product in BESIDE:
                self.beside[ref] = target.get("name", "")
            elif product not in TESTS:
                raise ValueError(f"unsupported target type: {product}")
        chosen = {ref: name for ref, name in apps.items() if name == wanted} if wanted is not None else apps
        if wanted is None and len(apps) > 1:
            chosen = {ref: name for ref, name in apps.items() if self.runs_on_iphone(self.obj(ref))}
        if len(chosen) != 1:
            names = ", ".join(sorted(map(repr, apps.values())))
            if wanted is not None:
                raise ValueError(f"no single app target {wanted!r}; the project has {names or 'none'}")
            raise ValueError(f"expected exactly one app target, found {len(chosen) or len(apps)}"
                             + (f": {names}. Choose one with --target" if apps else ""))
        self.beside.update((ref, name) for ref, name in apps.items() if ref not in chosen)
        return next(iter(chosen))

    def dependencies(self, app):
        """The app may wait for targets that are left out, but not for one whose code it uses."""
        for ref in optional_refs(app, "dependencies"):
            node = self.objects.get(ref)
            if not isinstance(node, dict) or node.get("target") not in self.beside:
                raise ValueError(f"unsupported dependencies in {app['isa']}")

    def check_configs(self, owner):
        configs = self.obj(field(owner, "buildConfigurationList"), "XCConfigurationList")
        refs = field(configs, "buildConfigurations", list)
        if not refs:
            raise ValueError("missing build configurations")
        for ref in refs:
            config = self.obj(ref, "XCBuildConfiguration")
            reject(config, "baseConfigurationReferenceAnchor", *(() if self.cocoapods(config) else ("baseConfigurationReference",)))
            for key in field(config, "buildSettings", dict):
                if key.partition("[")[0] in UNSUPPORTED_SETTINGS:
                    raise ValueError(f"unsupported project setting: {key}")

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
        isolation = self.setting(app, "SWIFT_DEFAULT_ACTOR_ISOLATION") or "nonisolated"
        if isolation not in ("MainActor", "nonisolated"):
            raise ValueError(f"unsupported SWIFT_DEFAULT_ACTOR_ISOLATION: {isolation}")
        return {"swift_version": later[1] if later else SWIFT_VERSIONS[version], "default_isolation": isolation}

    def only_lints(self, phase):
        """Whether a script only looks for SwiftLint, sets PATH and runs it."""
        text = re.sub(r"\\\n", " ", str(phase.get("shellScript", "")))
        lines = [line.strip() for line in re.split(r"[\n;]", text)]
        lines = [line for line in lines if line and not line.startswith("#")]
        allowed = (r"(if|elif) .*(which|command -v|uname -m).*", r"(then|else|fi)", r"(export )?PATH=[^`$]*(\$\{?PATH\}?)?[^`$]*",
                   r"(then |else )?swiftlint( lint)?( --(quiet|strict|config [\w./-]+))*", r"(else )?echo [^`$>|&]*")
        return any("swiftlint" in line for line in lines) and all(any(re.fullmatch(p, line) for p in allowed) for line in lines)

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
                if not all(map(self.linked, field(phase, "files", list))):
                    raise ValueError("linked frameworks or libraries are unsupported")
            elif kind == "PBXShellScriptBuildPhase" and str(phase.get("name", "")).startswith("[CP] "):
                continue  # CocoaPods checks its lock file and copies its frameworks.
            elif kind == "PBXShellScriptBuildPhase" and self.only_lints(phase):
                continue
            elif kind == "PBXCopyFilesBuildPhase" and phase.get("dstSubfolderSpec") in EMBEDDING:
                continue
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
            if field(node, "sourceTree") != "<group>":
                raise ValueError(f"expected a group-relative path for {ref}")
            if kind != "PBXGroup" or "path" in node:
                parts.append(field(node, "path"))
            if ref == self.main:
                return local_path(self.base, "/".join(reversed(parts)), self.observe)
            if ref not in self.parents:
                raise ValueError(f"missing parent group for {ref}")
            ref, kind = self.parents[ref], "PBXGroup"
        raise ValueError("cycle in project groups")

    def synchronized(self, root, target):
        folder = self.path_for(root, SYNC_GROUP)
        for ref, node in self.objects.items():
            if ref != root and node["isa"] == SYNC_GROUP:
                other = self.path_for(ref, SYNC_GROUP)
                if folder.is_relative_to(other) or other.is_relative_to(folder):
                    raise ValueError(f"overlapping synchronized folders: {folder}, {other}")
        group = self.obj(root)
        reject(group, "explicitFolders", "explicitFileTypes")
        excluded = set()
        refs = optional_refs(group, "exceptions")
        if self.exceptions != set(refs) or len(refs) != len(self.exceptions):
            raise ValueError("unsupported synchronized exceptions outside the app folder")
        for ref in refs:
            entry = self.obj(ref, "PBXFileSystemSynchronizedBuildFileExceptionSet")
            if entry.get("target") != target or set(entry) != {"isa", "target", "membershipExceptions"}:
                raise ValueError("unsupported synchronized membership exception")
            for name in field(entry, "membershipExceptions", list):
                path = local_path(folder, name, self.observe)
                if not path.is_file() or path in excluded:
                    raise ValueError(f"invalid membership exception: {name}")
                excluded.add(path)
        return sorted(synchronized_files(folder, excluded, self.observe))

    def is_model(self, ref):
        """Xcode lists a Core Data model among the sources, because it generates classes from it."""
        source = self.obj(ref, "PBXBuildFile").get("fileRef")
        return source is not None and self.obj(source)["isa"] == "XCVersionGroup"

    def explicit_file(self, ref):
        item = self.obj(ref, "PBXBuildFile")
        if extra := set(item) - {"isa", "fileRef"}:
            raise ValueError(f"unsupported source attributes: {', '.join(sorted(extra))}")
        source = field(item, "fileRef")
        path = self.path_for(source, "PBXFileReference")
        entry = self.obj(source)
        if entry.get("explicitFileType", entry.get("lastKnownFileType")) != "sourcecode.swift":
            raise ValueError(f"expected a Swift source reference: {path}")
        return path

    def sources(self, target):
        app = self.obj(target)
        reject(app, "buildRules")
        self.dependencies(app)
        self.entries(app, "packageProductDependencies", ("XCSwiftPackageProductDependency",))
        self.check_configs(self.root)
        self.check_configs(app)
        sources = self.source_phase(app)
        groups = optional_refs(app, "fileSystemSynchronizedGroups")
        if groups:
            if sources or len(groups) != 1:
                raise ValueError("mixed sources or multiple synchronized app folders are unsupported")
            return self.synchronized(groups[0], target)
        if self.exceptions:
            raise ValueError("synchronized exceptions with explicit app sources are unsupported")
        self.models = [ref for ref in sources if self.is_model(ref)]
        return [self.explicit_file(ref) for ref in sources if ref not in self.models]


def resolve(bundle, *, target=None, observe=lambda path: None, visit=lambda project, target: None):
    """Report paths before inspecting them so a watcher can invalidate the selection."""
    base = bundle.parent.resolve(strict=True)
    file = local_path(base, f"{bundle.name}/project.pbxproj", observe)
    if not file.is_file() or file.stat().st_size > 2_000_000:
        raise ValueError(f"expected a regular project.pbxproj up to 2 MB in {bundle}")
    project = Project(base, parse(file.read_text(encoding="utf-8")), observe)
    target = project.app_target(target)
    paths = project.sources(target)
    visit(project, target)
    if not paths:
        raise ValueError("no Swift sources in app target")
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
    app = project.obj(target)
    return paths, {
        "target": field(app, "name"),
        "sources": [str(p.relative_to(base)) for p in paths],
        **project.language(app),
        **({"left_out": sorted(project.beside.values())} if project.beside else {}),
    }
