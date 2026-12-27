#!/usr/bin/env python3
"""Find what pinned apps need besides SwiftUI: packages, pods and build inputs. Reads project files as data."""

import re
import tarfile
from collections import defaultdict

from sample import VENDORED, Xcode


def package_name(url):
    owner, _, name = re.sub(r"^(https?://|git@|ssh://git@)", "", url).replace(":", "/").rstrip("/").rpartition("/")
    return f"{owner.rpartition('/')[2]}/{name.removesuffix('.git')}".lower()


def named_assets(names, catalogs):
    """Images and colors in the target's catalogs beyond the template's icon and accent color."""
    found = set()
    for name in names:
        for catalog in catalogs:
            if name.startswith(catalog + "/"):
                for part in name.split("/"):
                    if part.endswith((".imageset", ".colorset", ".symbolset", ".dataset")) and part != "AccentColor.colorset":
                        found.add(part)
    return found


def read(archive, project):
    names, text = [], {}
    with tarfile.open(archive) as tar:
        for member in tar:
            name = member.name.partition("/")[2]
            if not member.isfile() or not name:
                continue
            names.append(name)
            if name.endswith((".pbxproj", "Podfile", "Cartfile", "Package.swift", "Package.resolved")) and member.size < 5e6:
                text[name] = tar.extractfile(member).read().decode("utf-8", "replace")
    return names, text


def needs(archive, project):
    names, text = read(archive, project)
    bundle = project["project"]
    xcode = Xcode(bundle, text[bundle + "/project.pbxproj"], names)
    objects = xcode.objects
    ref = next(r for r in xcode.root["targets"] if objects.get(r, {}).get("name") == project["target"]
               and objects[r].get("productType") == "com.apple.product-type.application")
    target = objects[ref]
    out = defaultdict(set)

    # Packages linked to the app target, then packages reached through local packages.
    products = list(target.get("packageProductDependencies", []))
    for phase in target.get("buildPhases", []):
        for item in objects.get(phase, {}).get("files", []):
            products.append(objects.get(item, {}).get("productRef"))
    for product in products:
        node = objects.get(product, {})
        package = objects.get(node.get("package"), {})
        if package.get("repositoryURL"):
            out["packages"].add(package_name(package["repositoryURL"]))
        elif node:
            out["local packages"].add(node.get("productName", "?"))
    for name, content in text.items():
        folder = name.rpartition("/")[0]
        if name.endswith("Package.swift") and not VENDORED & set(name.split("/")) and out["local packages"]:
            code = re.sub(r"//(?!\w).*|(?m:^\s*//.*)", "", content)
            if any(re.search(rf'"{re.escape(p)}"', code) for p in out["local packages"]):
                out["packages"] |= {package_name(u) for u in re.findall(r'\.package\([^)]*?url:\s*"([^"]+)"', code)}
        if name.endswith("Podfile") and not VENDORED & set(name.split("/")[:-1]):
            if folder == bundle.rpartition("/")[0]:
                code = re.sub(r"(?m)^\s*#.*", "", content)
                out["pods"] |= {p.partition("/")[0] for p in re.findall(r"""(?m)^\s*pod\s*\(?\s*['"]([^'"]+)""", code)}

    # Build inputs that are members of the app target.
    members = set()

    def member(item):
        node = objects.get(item, {})
        if node.get("isa") in ("PBXVariantGroup", "XCVersionGroup") and node.get("children"):
            for child in node["children"]:
                member(child)
        if path := xcode.path(item):
            members.add(path)

    for phase in target.get("buildPhases", []):
        node = objects.get(phase, {})
        if node.get("isa") == "PBXShellScriptBuildPhase":
            out["build"].add("run script phase")
        if node.get("isa") in ("PBXSourcesBuildPhase", "PBXResourcesBuildPhase"):
            for item in node.get("files", []):
                if objects.get(item, {}).get("fileRef"):
                    member(objects[item]["fileRef"])
    for group in target.get("fileSystemSynchronizedGroups", []):
        folder = (xcode.path(group) or "\0") + "/"
        for name in names:
            if name.startswith(folder):
                members.add(name)
    catalogs = {m[: m.index(".xcassets") + 9] for m in members if ".xcassets" in m}
    if named_assets(names, catalogs):
        out["build"].add("asset catalog with images or colors")
    for path in members:
        base = path.rpartition("/")[2]
        for suffix, label in (
            (".xcstrings", "string catalog"), (".strings", "strings files"), (".stringsdict", "strings files"),
            (".metal", "Metal shaders"), (".xib", "storyboard or xib"), (".intentdefinition", "intent definition"),
            (".mlmodel", "Core ML model"), (".m", "Objective-C or C sources"), (".mm", "Objective-C or C sources"),
            (".c", "Objective-C or C sources"), (".cpp", "Objective-C or C sources"), (".ttf", "bundled fonts"),
            (".otf", "bundled fonts"), (".json", "bundled data files"), (".plist", "bundled data files"),
            (".mp3", "bundled media"), (".wav", "bundled media"), (".mp4", "bundled media"), (".m4a", "bundled media"),
            (".sqlite", "bundled data files"), (".csv", "bundled data files"), (".txt", "bundled data files"),
        ):
            if base.lower().endswith(suffix) and ".xcassets/" not in path and base not in ("Info.plist", "Contents.json") \
                    and "InfoPlist.strings" != base:
                out["build"].add(label)
        if ".xcdatamodel" in path:
            out["build"].add("Core Data model")
        if base.endswith(".storyboard"):
            launch = re.match(r"(?i)launch", base)
            out["build"].add("launch storyboard only" if launch else "storyboard or xib")
    if "storyboard or xib" in out["build"]:
        out["build"].discard("launch storyboard only")
    settings = {**xcode.settings(xcode.root), **xcode.settings(target)}
    return {"swift": settings.get("SWIFT_VERSION", "?"), **{k: sorted(v) for k, v in sorted(out.items()) if v}}
