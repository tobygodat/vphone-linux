"""Read an Xcode project for `--engine web`, more loosely than tools/xcode_sources.py. Never runs a build phase."""

import json
import re
import sys
from pathlib import Path

HOST = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(HOST), str(HOST / "coverage")]

from resources import CODE  # noqa: E402
from sample import VENDORED, Xcode  # noqa: E402

INFO = {
    "CFBundleIdentifier": "PRODUCT_BUNDLE_IDENTIFIER", "CFBundleShortVersionString": "MARKETING_VERSION",
    "CFBundleVersion": "CURRENT_PROJECT_VERSION",
}


def normal(url):
    """One spelling for a repository address."""
    url = re.sub(r"^git@([^:]+):", r"https://\1/", url.strip())
    return url.rstrip("/").removesuffix(".git")


def pins(root):
    """The package revisions that the project's Package.resolved files record."""
    found = {}
    for path in sorted(root.rglob("Package.resolved")):
        try:
            data = json.loads(path.read_text())
        except ValueError:
            continue
        for pin in data.get("pins") or data.get("object", {}).get("pins", []):
            url = pin.get("location") or pin.get("repositoryURL")
            if url and pin["state"].get("revision"):
                found.setdefault(normal(url).lower(), pin["state"]["revision"])
    return found


class Reader:
    def __init__(self, bundle, name=None):
        self.root = bundle.parent.resolve(strict=True)
        files = [path for path in self.root.rglob("*") if path.is_file() and not path.is_symlink()
                 and not VENDORED & set(path.relative_to(self.root).parts)]
        text = (self.root / bundle.name / "project.pbxproj").read_text(encoding="utf-8", errors="replace")
        self.xcode = Xcode(bundle.name, text, [str(path.relative_to(self.root)) for path in files])
        found = self.target(name)
        if not found:
            raise ValueError(f"no app target with Swift sources in {bundle}")
        self.ref, self.sources = found
        self.app = self.xcode.objects[self.ref]
        self.members = self.membership()

    def target(self, name):
        apps = [ref for ref in self.xcode.root.get("targets", [])
                if self.xcode.objects.get(ref, {}).get("productType") == "com.apple.product-type.application"]
        if name is None:
            # A project need not say that its only app is for iOS.
            return self.xcode.app() or next(((ref, self.xcode.sources(ref)) for ref in apps[:1] if self.xcode.sources(ref)), None)
        for ref in apps:
            if self.xcode.objects[ref].get("name") == name:
                return ref, self.xcode.sources(ref)
        raise ValueError(f"no app target named {name!r}")

    def membership(self):
        """Every file and catalog the target copies or compiles, relative to the project's folder."""
        objects, found = self.xcode.objects, set()

        def add(ref):
            node = objects.get(ref, {})
            if node.get("isa") == "PBXVariantGroup":
                for child in node.get("children", []):
                    add(child)
            elif path := self.xcode.path(ref):
                found.add(path)

        for phase in self.app.get("buildPhases", []):
            node = objects.get(phase, {})
            if node.get("isa") in ("PBXResourcesBuildPhase", "PBXSourcesBuildPhase"):
                for item in node.get("files", []):
                    if ref := objects.get(item, {}).get("fileRef"):
                        add(ref)
        for group in self.app.get("fileSystemSynchronizedGroups", []):
            folder = self.xcode.path(group)
            if folder and (self.root / folder).is_dir():
                found |= self.synchronized(group, folder)
        return sorted(path for path in found if (self.root / path).exists())

    def synchronized(self, group, folder):
        skipped = set()
        for ref in self.xcode.objects[group].get("exceptions", []):
            node = self.xcode.objects.get(ref, {})
            if node.get("target") == self.ref:
                skipped |= {Path(folder) / name for name in node.get("membershipExceptions", [])}
        found = set()
        for path in (self.root / folder).rglob("*"):
            relative = path.relative_to(self.root)
            if any(part.startswith(".") for part in relative.parts) or skipped & {relative, *relative.parents}:
                continue
            package = next((p for p in (*reversed(relative.parents), relative)
                            if p.suffix in (".xcassets", ".xcdatamodeld")), None)
            if package or path.is_file():
                found.add(str(package or relative))
        return found

    def resources(self):
        entries = {}
        for member in self.members:
            path = self.root / member
            if path.suffix in CODE or path.name == "Info.plist" or "LaunchScreen" in path.name:
                continue
            if path.suffix == ".xcassets":
                entries[str(path)] = path, path.name
            elif path.is_dir():
                for file in sorted(path.rglob("*")):
                    if file.is_file():
                        name = str(file.relative_to(path.parent))
                        entries.setdefault(name, (file, name))
            else:
                parent = path.parent.name
                name = f"{parent}/{path.name}" if parent.endswith(".lproj") else path.name
                entries.setdefault(name, (path, name))
        return list(entries.values())

    def settings(self):
        return {**self.xcode.settings(self.xcode.root), **self.xcode.settings(self.app)}

    def packages(self):
        """The remote packages the project names, with recorded revisions, and the folders of local ones."""
        remote, local = [], []
        for ref in self.xcode.root.get("packageReferences", []):
            node = self.xcode.objects.get(ref, {})
            if url := node.get("repositoryURL"):
                remote.append({"url": normal(url), "requirement": node.get("requirement") or {}})
        for manifest in sorted(self.root.rglob("Package.swift")):
            if not VENDORED & set(manifest.relative_to(self.root).parts):
                local.append(manifest.parent)
        problems = {name: "is not supported; only Swift packages are" for name, file in
                    (("CocoaPods", "Podfile"), ("Carthage", "Cartfile")) if (self.root / file).exists()}
        return {"remote": remote, "local": local, "pins": pins(self.root), "problems": problems}


def read(bundle, name=None):
    """Return the sources to compile and the description the command reports."""
    reader = Reader(bundle, name)
    settings = reader.settings()
    info = {key: settings[setting] for key, setting in INFO.items() if setting in settings}
    info["CFBundleName"] = reader.app["name"]
    version = settings.get("SWIFT_VERSION", "5")
    isolation = settings.get("SWIFT_DEFAULT_ACTOR_ISOLATION", "nonisolated")
    return reader, info, {
        "target": reader.app["name"],
        "sources": reader.sources,
        "swift_version": "6" if version.startswith("6") else "5",
        "default_isolation": "MainActor" if isolation == "MainActor" else "nonisolated",
    }
