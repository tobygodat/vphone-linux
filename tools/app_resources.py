"""Find the resources of an app: --resources paths, or what an Xcode project copies into its app target."""

import os
import plistlib
import re
import shutil
import sys
import tempfile
from contextlib import contextmanager
from pathlib import Path

from xcode_sources import SYNC_GROUP, field, local_path, optional_refs

HOST = Path(__file__).resolve().parents[1] / "swift-host"
if str(HOST) not in sys.path:
    sys.path.insert(0, str(HOST))

from resources import CODE, MODELS, collect, compile_resources, folder, read, watched  # noqa: E402

INFO = re.compile(r"\binfoDictionary\b|\bforInfoDictionaryKey\b|\bbundleIdentifier\b")


class Selection:
    def __init__(self, args):
        self.args = args
        self.responses = getattr(args, "responses", None)
        self.entries = collect(args.resource_paths)
        self.folders = [f for path in args.resource_paths if path.is_dir() for f in (path, *path.rglob("*")) if f.is_dir()]
        self.missing = []
        self.info = self.fonts = self.accent = None
        self.packages = None  # The plan that swift-host/thirdparty.py makes for an app that imports packages.
        self.project = None
        self.frameworks = []  # The project's own, which are built like packages.
        self.source = "en"

    def visit(self, project, target):
        """Read the target's resources from an already checked project."""
        self.project = project.base, project.packages
        app = project.obj(target)
        settings = self.settings(project, app)
        region = project.root.get("developmentRegion", "en")
        self.source = region if isinstance(region, str) else "en"
        plist = settings.get("INFOPLIST_FILE", "").replace("$(SRCROOT)/", "").replace("$(PROJECT_DIR)/", "")
        self.entries += self.owned(project, target, project.models)
        self.frameworks = list(project.own.values())
        for ref, made in project.own.items():
            # Everything is linked into the app, so Bundle(for:) is the app's bundle.
            taken = {name for _, name in self.entries if not name.endswith(".xcassets")}
            for path, name in self.owned(project, ref, made["models"]):
                if name in taken:
                    self.missing.append(f"{name} of {made['name']}: the app has a file with this name")
                else:
                    self.entries.append((path, name))
        skip = project.base / plist if plist else None
        self.entries = [(path, name) for path, name in self.entries if path != skip]
        for path, _ in self.entries:
            project.observe(path)
        self.info = self.information(project, settings, plist)
        self.accent = settings.get("ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME")

    def owned(self, project, target, models):
        """What a target copies into its bundle."""
        node, found = project.obj(target), []
        for group in optional_refs(node, "fileSystemSynchronizedGroups"):
            found += self.synchronized(project.path_for(group, SYNC_GROUP), project.excluded(group, target), project.observe)
        found += self.phase(project, node)
        for ref in models:
            path = project.path_for(project.obj(ref)["fileRef"], "XCVersionGroup")
            found.append((path, path.name))
        return found

    def adopt(self, reader, info):
        """Take the resources that swift-host/web/project.py found."""
        region = reader.xcode.root.get("developmentRegion", "en")
        self.source = region if isinstance(region, str) else "en"
        self.entries, self.info = reader.resources(), info

    def settings(self, project, app):
        """Merge project and target settings, preferring Release as an installed app would."""
        merged = {}
        for owner in (project.root, app):
            refs = field(project.obj(field(owner, "buildConfigurationList")), "buildConfigurations", list)
            configs = sorted((project.obj(ref) for ref in refs), key=lambda c: c.get("name") != "Release")
            merged.update((k, v) for k, v in configs[0]["buildSettings"].items() if isinstance(v, str))
        merged["TARGET_NAME"] = str(app.get("name", ""))
        merged.setdefault("PRODUCT_NAME", merged["TARGET_NAME"])
        return merged

    def synchronized(self, directory, excluded, observe, prefix=""):
        observe(directory)
        self.folders.append(directory)
        for path in sorted(directory.iterdir()):
            if path in excluded or path.name.startswith(".") or path.suffix == ".icon" or path.suffix in CODE and path.suffix not in MODELS:
                continue
            if not path.is_dir() or path.suffix == ".xcassets" or path.suffix in MODELS:
                yield path, prefix + path.name
            else:
                yield from self.synchronized(path, excluded, observe,
                                             f"{path.name}/" if path.suffix == ".lproj" else prefix)

    def phase(self, project, app):
        phases = [project.obj(ref) for ref in field(app, "buildPhases", list)]
        parents = {}
        for ref, node in project.objects.items():
            if isinstance(node, dict) and node.get("isa") in ("PBXGroup", "PBXVariantGroup"):
                parents.update((child, ref) for child in optional_refs(node, "children"))
        for phase in phases:
            if phase["isa"] != "PBXResourcesBuildPhase":
                continue
            for item in optional_refs(phase, "files"):
                ref = project.obj(item).get("fileRef")
                if not ref:
                    self.missing.append("a package or product resource")
                    continue
                node = project.obj(ref)
                refs = field(node, "children", list) if node["isa"] == "PBXVariantGroup" else [ref]
                for child in refs:
                    yield from self.reference(project, child, parents)

    def reference(self, project, ref, parents):
        node = project.obj(ref)
        name = str(node.get("path", node.get("name", ref)))
        if Path(name).suffix == ".xcprivacy" or re.search(r"Launch ?Screen\.\w+$", name):
            return
        if node["isa"] != "PBXFileReference" or Path(name).suffix in CODE:
            self.missing.append(f"{name}: not supported")
            return
        parts, tree, seen = [name], node.get("sourceTree"), {ref}
        while tree == "<group>" and ref != project.main:
            ref = parents.get(ref)
            if ref is None or ref in seen:
                raise ValueError(f"missing or cyclic parent group for {name}")
            seen.add(ref)
            group = project.obj(ref)
            tree = group.get("sourceTree")
            if "path" in group:
                parts.append(field(group, "path"))
        if tree not in ("<group>", "SOURCE_ROOT"):
            self.missing.append(f"{name}: outside the project")
            return
        try:
            path = local_path(project.base, "/".join(reversed(parts)), project.observe)
        except ValueError as error:
            self.missing.append(f"{name}: {error}")
            return
        if not path.exists():
            self.missing.append(f"{name}: missing file")
        elif not path.is_dir() or path.suffix == ".xcassets":
            parent = path.parent.name
            yield path, f"{parent}/{path.name}" if parent.endswith(".lproj") else path.name
        else:
            yield from folder(path, path.name)

    def information(self, project, settings, plist):
        """Build the few Info.plist values that source code reads."""
        info = {}
        if plist:
            try:
                info = plistlib.loads(read(local_path(project.base, plist, project.observe), 1 << 20))
            except FileNotFoundError:
                self.missing.append(f"{plist}: missing file")
            except (OSError, ValueError, plistlib.InvalidFileException) as error:
                self.missing.append(f"{plist}: {error}")
            if not isinstance(info, dict):
                info = {}

        def expand(value, depth=0):
            if isinstance(value, str) and depth < 8:
                known = re.sub(r"\$[({](\w+)[^)}]*[)}]", lambda m: settings.get(m[1], ""), value)
                return known if known == value else expand(known, depth + 1)
            if isinstance(value, dict):
                return {k: expand(v, depth) for k, v in value.items()}
            return [expand(v, depth) for v in value] if isinstance(value, list) else value

        for key, setting in (("CFBundleIdentifier", "PRODUCT_BUNDLE_IDENTIFIER"), ("CFBundleName", "PRODUCT_NAME"),
                             ("CFBundleShortVersionString", "MARKETING_VERSION"),
                             ("CFBundleVersion", "CURRENT_PROJECT_VERSION")):
            if setting in settings:
                info.setdefault(key, f"$({setting})")
        for name, value in settings.items():
            if name.startswith("INFOPLIST_KEY_") and "[" not in name:
                info.setdefault(name.removeprefix("INFOPLIST_KEY_"), value)
        return expand(info)

    def finish(self, sources):
        """Keep Info.plist only for apps that read it, so others build as they did."""
        if self.info is not None:
            listed = self.info.get("UIAppFonts")
            self.fonts = [name for name in listed if isinstance(name, str)] if isinstance(listed, list) else []
        if self.info and not any(INFO.search(p.read_text(encoding="utf-8", errors="replace")) for p in [*sources, *(p for made in self.frameworks for p in made["sources"])]):
            self.info = None
        if self.project:
            if str(HOST) not in sys.path:
                sys.path.insert(0, str(HOST))
            from thirdparty import prepare

            self.packages = prepare(*self.project, sources, package_folder(), read_manifest,
                                    update=getattr(self.args, "update_packages", False), own=self.frameworks)

    def files(self):
        found = [*self.folders, *watched(self.entries), *(path for made in self.frameworks for path in made["sources"])]
        if self.responses:
            from responses import files

            found += files(self.responses)
        return found

    @contextmanager
    def compiled(self, sources):
        """Yield a private compiled folder for run, or None, and what it holds."""
        if not (self.entries or self.info or self.responses):
            yield None, None
            return
        with tempfile.TemporaryDirectory(prefix="swift-resources-") as temp:
            out = Path(temp) / "resources"
            web = getattr(self.args, "engine", "host") == "web"
            report = compile_resources(
                self.entries, out, language=self.args.language or self.source, source=self.source,
                dark=self.args.dark if web else None, info=self.info, fonts=self.fonts, sources=sources, pdf=web, accent=self.accent,
            )
            report["skipped"] = [*self.missing, *report["skipped"]]
            if self.responses:
                from responses import compile_responses

                report["responses"] = compile_responses(self.responses, out / "bundle")
            yield out if any((out / "bundle").iterdir()) or (out / "models").exists() else None, report


def package_folder():
    return Path(os.getenv("XDG_CACHE_HOME") or Path.home() / ".cache").resolve() / "vphone-swift-packages"


def read_manifest(package):
    """A Package.swift is a program, so it runs without a network or anything of the user's to read."""
    if not shutil.which("docker"):
        raise ValueError("this app uses Swift packages. Reading a package's manifest needs a local Docker engine")
    from vphone_swift import IMAGE, mount

    return ["docker", "run", "--rm", "--init", "--network=none", "--cap-drop=ALL", "--security-opt=no-new-privileges", "--read-only",
            "--tmpfs", "/tmp:exec", "--user", f"{os.getuid()}:{os.getgid()}", "-e", "HOME=/tmp",
            *mount(package, target="/package", readonly=True), IMAGE]


def summary(report):
    parts = [f"{report[key]} {key}" for key in ("images", "colors", "strings", "files", "models", "responses") if report.get(key)]
    return ", ".join(parts) or "none"
