#!/usr/bin/env python3
"""Count the SwiftUI forms in projects pinned by sample.py. Parses source as data; never compiles or runs it."""

import argparse
import hashlib
import json
import os
import re
import subprocess
import sys
import tarfile
from collections import Counter, defaultdict
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from needs import needs  # noqa: E402

INDEX = "https://developer.apple.com/tutorials/data/index/"
FRAMEWORKS = ["uikit", "combine", "avfoundation", "coredata", "corelocation", "mapkit", "charts", "os",
              "uniformtypeidentifiers", "webkit", "foundation"]
# Observation and Combine names a file sees by importing SwiftUI. Without that import, the last two need Combine itself.
MODEL = {"Observable", "ObservationIgnored", "ObservableObject", "Published"}
WRAPPERS = {"State", "Binding", "StateObject", "ObservedObject", "EnvironmentObject", "Bindable"}
LINUX = {
    "SwiftUI", "Swift", "Foundation", "Observation", "Dispatch", "RegexBuilder", "Synchronization", "Glibc",
    "FoundationNetworking", "FoundationEssentials", "FoundationXML", "CoreFoundation", "Testing", "XCTest",
}
# Checked against swift:6.2.3 on Linux: these need more than `import Foundation` there.
NETWORK = {"URLSession", "URLRequest", "HTTPURLResponse", "URLSessionConfiguration", "URLCache", "HTTPCookieStorage"}
COLOR_SLOTS = {
    "foregroundColor", "foregroundStyle", "tint", "accentColor", "background", "fill", "stroke", "strokeBorder", "border",
    "shadow", "listRowBackground", "overlay", "Gradient", "LinearGradient", "colorMultiply", "Color",
}
FAMILIES = {
    "font": "Font", "fontWeight": "Font.Weight", "animation": "Animation", "withAnimation": "Animation",
    "transition": "AnyTransition",
}
STATIC_OWNERS = {"Color", "Font", "Animation", "AnyTransition", "Angle", "Image", "UnitPoint", "Edge", "Alignment", "Material",
                 "Font.Weight", "Gradient", "EdgeInsets", "GridItem", "HorizontalAlignment", "VerticalAlignment"}
# Names that Swift's own collections and optionals share with rarely used SwiftUI members.
STDLIB = {"map", "forEach", "contains", "filter", "union", "intersection", "subtracting", "reversed", "init", "insert", "remove"}
# SwiftUI names whose declarations need another framework's types. They count as that framework, not as a SwiftUI gap.
BRIDGES = (
    (r"(: |type )?(UIHostingController|UIHostingConfiguration|UIView(Controller)?Representable\w*|UIApplicationDelegateAdaptor)\b", "UIKit"),
    (r"@UIApplicationDelegateAdaptor|Image\(uiImage:|Color\(uiColor:", "UIKit"),
    (r"(type )?@?(Sectioned)?Fetch(Request|edResults)\b|.*managedObjectContext", "CoreData"),
    (r"\.modelContainer|\.modelContext|.*\\\.modelContext|(type )?@?Query\b", "SwiftData"),
    (r"\.photosPicker", "PhotosUI"), (r"\.chart\w+", "Charts"), (r"\.fileImporter|\.fileExporter|\.fileMover|\.onDrop", "UniformTypeIdentifiers"),
    (r"\.(productView|storeButton|refundRequest|manageSubscriptions)\w*", "StoreKit"), (r"\.mapStyle", "MapKit"),
    (r"\.signInWithApple\w*", "AuthenticationServices"), (r"\.popoverTip|\.tipViewStyle", "TipKit"),
    (r"\.quickLookPreview", "QuickLook"), (r"\.translationPresentation", "Translation"),
)
# Types apps and packages often extend with their own initializers, such as Color(hex:).
EXTENDED = {"Color", "Font", "Image", "Text", "Binding"}
VIEWS = {"Text", "Image", "VStack", "HStack", "ZStack", "GeometryReader", "Group", "Button", "NavigationLink", "EmptyView", "Label"}
SHAPES = {"Rectangle", "RoundedRectangle", "Circle", "Capsule", "Ellipse", "UnevenRoundedRectangle", "ContainerRelativeShape"}
# Receivers for which a lowercase root can be a SwiftUI value.
VALUE_OWNERS = {
    "view", "shape", "insettableshape", "text", "image", "dynamicviewcontent", "gesture", "path", "geometryproxy",
    "scrollviewproxy", "scene", "shapestyle", "viewmodifier", "tabcontent", "toolbarcontent", "animation",
}


def fetch(work, module):
    """Read one module's public documentation index, kept outside Git."""
    path = work / f"{module}-index.json"
    if not path.exists():
        subprocess.run(["curl", "-fsS", "--proto", "=https", "-o", path, INDEX + module], check=True)
    return json.loads(path.read_bytes())


def public_types(index):
    names = set()

    def walk(nodes):
        for node in nodes:
            if node.get("type") in ("struct", "class", "enum", "protocol", "typealias") and "." not in node["title"]:
                names.add(node["title"].partition("<")[0])
            walk(node.get("children", []))

    walk(index["interfaceLanguages"]["swift"])
    return names


class Vocabulary:
    """Public names, argument labels and named values from Apple's documentation index."""

    def __init__(self, index):
        self.types, self.functions = set(MODEL), defaultdict(list)
        self.methods, self.values = defaultdict(list), defaultdict(set)
        self.inits = defaultdict(list)

        def walk(nodes):
            for node in nodes:
                path, kind, title = node.get("path") or "", node.get("type"), node.get("title", "")
                parts = path.removeprefix("/documentation/").split("/")
                if parts[0] == "swiftui" and len(parts) > 1:
                    self.add(kind, title, parts[1:])
                walk(node.get("children", []))

        walk(index["interfaceLanguages"]["swift"])

    def add(self, kind, title, parts):
        if kind in ("struct", "class", "enum", "protocol", "typealias") and len(parts) == 1:
            self.types.add(title)
        elif kind == "macro":
            self.types.add(re.sub(r"macro |[<(].*", "", title))
        elif kind == "init" and len(parts) == 2 and "(" in parts[-1]:
            labels = parts[-1][parts[-1].index("(") + 1:].partition(")")[0].split(":")[:-1]
            self.inits[parts[0]].append(labels)
        elif kind in ("method", "func") and "(" in parts[-1]:
            name = re.search(r"func (\w+)", title)
            labels = parts[-1][parts[-1].index("(") + 1:].partition(")")[0].split(":")[:-1]
            if name:
                owner = parts[0] if kind == "method" else ""
                (self.methods if owner else self.functions)[name[1]].append((owner, labels))
        elif kind in ("property", "case") and len(parts) >= 2:
            name = re.search(r"(?:static (?:var|let)|case) (\w+)", title)
            if name:
                self.values[name[1]].add("/".join(parts[:-1]).partition("-swift.")[0])


def fits(used, trailing, documented):
    """True when the written labels are an ordered subset of a documented signature, ignoring label case."""
    rest = iter([label.lower() for label in documented])
    if not all(any(label.lower() == other for other in rest) for label in used):
        return False
    return len(used) + trailing <= len(documented)


class Project:
    def __init__(self, vocabulary, records, frameworks):
        self.v = vocabulary
        self.frameworks = frameworks
        self.records = records
        kinds = defaultdict(list)
        for record in records:
            kinds[record["k"]].append(record)
        self.kinds = kinds
        self.top_types = {r["n"] for r in kinds["type"] if not r.get("in")}
        self.inner_types = defaultdict(set)
        for r in kinds["generic"] + [r for r in kinds["type"] if r.get("in")]:
            self.inner_types[r["f"]].add(r["n"])
        self.own_views = {r["n"] for r in kinds["type"] if "View" in r["i"]}
        self.file = None
        self.own_functions = defaultdict(list)
        for r in kinds["func"]:
            self.own_functions[r["n"]].append(r["a"])
        self.own_inits = defaultdict(list)
        for r in kinds["init"]:
            self.own_inits[r["n"].removeprefix("SwiftUI.")].append(r["a"])
        self.own_values = {r["n"] for r in kinds["var"] if r["static"]}
        self.own_members = {r["n"] for r in kinds["var"] if r["on"]}
        self.swiftui_files = {r["f"] for r in kinds["import"] if r["n"] == "SwiftUI"}
        self.wrappers = {(r["f"], r["v"]): r["n"].partition("<")[0] for r in kinds["wrapper"]}
        self.uses, self.odd, self.trace, self.bridges = Counter(), Counter(), [], defaultdict(Counter)

    @property
    def own_types(self):
        """App types that hide a public name in the current file. Nested and generic ones hide it only where they are written."""
        return self.top_types | self.inner_types[self.file]

    def type(self, name):
        return name in self.v.types and name not in self.own_types

    def use(self, form, record):
        for pattern, framework in BRIDGES:
            if re.match(pattern, form):
                self.bridges[framework][form] += 1
                return
        self.uses[form] += 1
        self.trace.append((form, record["f"], record["l"]))

    def content(self, argument):
        """What is written into .background() and .foregroundStyle(), which take very different kinds of value."""
        root = argument.get("r")
        if root in self.own_types:
            return "view" if root in self.own_views else ""
        if not root or root == "Color" or not self.type(root):
            return ""
        return "gradient" if "Gradient" in root else "shape" if root in SHAPES else "view" if root in VIEWS else ""

    def key_path(self, path):
        first = path[2:].split(".")[0]
        return "\\.custom" if first in self.own_members else "\\." + first

    def labels(self, record):
        shape = "".join(
            f"{a['n']}: {self.content(a)}, " if record["n"] in ("background", "foregroundStyle") and a["n"] == "_"
            and "base" in record and self.content(a)
            else f"{a['n']}: {{{a['c']}}}, " if a.get("c") not in (None, "0")
            else f"{a['n']}: {self.key_path(a['v'])}, " if a.get("v", "").startswith("\\.")
            and record["n"] in ("environment", "transformEnvironment")
            else f"{a['n']}: \"{a['s']}:\", " if a.get("s") and record["n"] == "Text"
            else f"{a['n']}:, " for a in record["a"]
        ).removesuffix(", ")
        shape = f"({shape})" if record["a"] or not record["t"] else ""
        for closure in record["t"]:
            label = f" {closure['n']}:" if closure["n"] else ""
            count = "" if closure["p"] == "0" else closure["p"]
            shape += f"{label} {{{count}}}"
        return shape

    def value(self, name, slot):
        """Name a leading-dot value by the type of the slot it fills."""
        if name in self.own_values or name not in self.v.values:
            return None
        owners = self.v.values[name]
        call, label = slot[0], slot[1]
        if not call:
            owner = label.rstrip("?")
            return f"{owner}.{name}" if self.type(owner) and owner.lower() in owners else None
        if call in FAMILIES and label in ("_", "weight"):
            return f"{FAMILIES[call]}.{name}"
        if call in ("Image", "Color") and label == "_":
            return None  # a generated asset symbol or a UIKit color, counted by the call itself
        if call in ("constant", "color", "init"):
            return None
        if call == "system" and label == "_":
            return f"Font.TextStyle.{name}"
        if label == "weight" or call == "weight":
            return f"Font.Weight.{name}"
        if label == "design":
            return f"Font.Design.{name}"
        if call in COLOR_SLOTS and "color" in owners:
            return f"Color.{name}"
        if label != "_" and any(label in labels for labels in self.own_inits.get(call, [])) and not any(
            label.lower() in map(str.lower, labels) for labels in self.v.inits.get(call.lower(), [])
        ):
            return None
        index = f"{label}: " if label != "_" else "_ " * int(slot[2] or 0)
        owner = call if call[:1].isupper() else f".{call}"
        methods = {o for o, labels in self.v.methods.get(call, []) if label in (*labels, "_")}
        for documented, named in (("anytransition", "AnyTransition"), ("animation", "Animation")):
            if methods and methods <= {documented, "transition", "view"} - ({"view"} if call != "move" else set()):
                owner = f"{named}().{call}" if call in ("combined", "delay", "speed") else f"{named}.{call}"
        return f"{owner}({index}.{name})"

    def known_slot(self, slot):
        if not slot:
            return False
        call, label = slot[0], slot[1]
        if not call:
            return True
        return self.type(call) or call in self.v.functions or call in self.v.methods and call not in self.own_functions \
            or call in ("system", "custom", "init")

    def call(self, r):
        name, base = r["n"], r.get("base")
        used, trailing = [a["n"] for a in r["a"]], len(r["t"])
        shape = self.labels(r)
        if base is None or base == "SwiftUI":
            if self.type(name):
                if any(label != "_" for label in used) and any(fits(used, trailing, own) for own in self.own_inits.get(name, [])):
                    return
                known = self.v.inits.get(name.lower())
                if used and known and not any(fits(used, trailing, labels) for labels in known):
                    self.odd[name + shape] += 1
                    if name in EXTENDED:
                        return
                if name == "ZStack" and r["t"]:
                    body = r["t"][0]["b"]
                    if len(body) == 2 and body[0] in ("Color", "LinearGradient"):
                        shape += " over a fill"
                self.use(name + shape, r)
                if r["stmt"] and self.fill(name):
                    self.use(f"{name} as a view", r)
            elif name in self.v.functions and name not in self.own_functions and any(
                fits(used, trailing, labels) for _, labels in self.v.functions[name]
            ):
                self.use(name + shape, r)
            return
        root_kind, root = r["r"]
        if name in STDLIB and base != ".":
            return
        documented = [owner for owner, labels in self.v.methods.get(name, []) if fits(used, trailing, labels)]
        own = [labels for labels in self.own_functions.get(name, []) if fits(used, trailing, labels)]
        if root_kind == "implicit":
            if base == "." and self.known_slot(r["slot"]) and documented:
                slot = r["slot"]
                family = FAMILIES.get(slot[0]) if slot[1] == "_" else None
                family = family or ("Color" if slot[0] in COLOR_SLOTS and "color" in documented else None)
                if name in self.own_functions:
                    return
                if family:
                    self.use(f"{family}.{name}{shape}", r)
                elif slot[0]:
                    owner = slot[0] if slot[0][:1].isupper() else f".{slot[0]}"
                    label = "" if slot[1] == "_" else f"{slot[1]}: "
                    self.use(f"{owner}({label}.{name}{shape})", r)
                return
            if base != "." and documented:
                owner = next((o for o in ("color", "animation", "font", "anytransition") if o in documented), None)
                if owner:
                    named = {"color": "Color", "animation": "Animation", "font": "Font", "anytransition": "AnyTransition"}[owner]
                    self.use(f"{named}().{name}{shape}", r)
            return
        if base in STATIC_OWNERS and self.type(base.partition(".")[0]):
            if base.lower().replace(".", "/") in documented or base.partition(".")[0].lower() in documented:
                self.use(f"{base}.{name}{shape}", r)
            return
        if not documented or any(len(labels) == len(used) + trailing for labels in own):
            if not own and name in self.v.methods and root_kind == "name" and root[:1].isupper():
                self.odd[f"{root}.{name}{shape}"] += 1
            return
        if root_kind == "name" and root[:1].isupper():
            if not self.type(root) and root not in self.own_types:
                return
            if root in ("Color", "Font", "Animation", "AnyTransition") and root.lower() in documented and "view" not in documented:
                self.use(f"{root}().{name}{shape}", r)
                return
            if root == "Color" and name == "opacity":
                self.use(f"Color().{name}{shape}", r)
                return
        elif not VALUE_OWNERS & set(documented):
            return
        elif root_kind == "name" and root in ("self", "super", "URLSession", "FileManager") and base == root \
                and r["f"] not in self.swiftui_files:
            return
        self.use(f".{name}{shape}", r)

    @staticmethod
    def fill(name):
        return name in ("Color", "LinearGradient", "RadialGradient", "AngularGradient", "Rectangle", "RoundedRectangle",
                        "Circle", "Capsule", "Ellipse", "UnevenRoundedRectangle")

    def scan(self):
        imports = defaultdict(set)
        for r in self.kinds["import"]:
            imports[r["f"]].add(r["n"])
        for r in self.kinds["name"] + self.kinds["ref"]:
            self.file = r["f"]
            if imports[r["f"]] == {"SwiftUI"} and r["n"] not in self.own_types and r["n"] not in self.v.types and (
                r["n"] in self.frameworks["foundation"] or r["n"].startswith(("CG", "Dispatch"))
            ):
                self.use("Foundation names through SwiftUI", r)
                break
        for r in self.records:
            kind, name = r["k"], r["n"].partition("<")[0]
            self.file = r["f"]
            if name in ("Observable", "ObservationIgnored") and "Observation" in imports[r["f"]]:
                continue
            if r["f"] not in self.swiftui_files:
                if name in ("ObservableObject", "Published") and kind in ("conform", "wrapper", "ref") and name not in self.top_types:
                    self.bridges["Combine"][name] += 1
                continue
            if kind == "call":
                self.call(r)
            elif kind == "wrapper" and self.type(name):
                target = r["w"] if not r["w"].startswith("\\.") else self.key_path(r["w"])
                target = f"({target})" if target else ""
                self.use(f"@{name}{target}" + (f" {r['s']}" if name in ("State", "Published") else ""), r)
            elif kind == "attribute" and (self.type(name)):
                self.use(f"@{name}", r)
            elif kind == "conform" and self.type(name):
                self.use(f": {name}", r)
            elif kind == "ref" and self.type(name) and name not in ("View", "App", "Scene"):
                self.use(f"type {name}", r)
            elif kind == "implicit" and self.known_slot(r["slot"]):
                if form := self.value(name, r["slot"]):
                    self.use(form, r)
            elif kind == "member" and self.type(r["base"]) and name in self.v.values and name not in self.own_values:
                if r["base"].lower() in self.v.values[name]:
                    self.use(f"{r['base']}.{name}", r)
                    if r["stmt"] and self.fill(r["base"]):
                        self.use(f"{r['base']} as a view", r)
            elif kind == "projection":
                wrapper = self.wrappers.get((r["f"], name))
                if wrapper in WRAPPERS and wrapper not in self.own_types:
                    self.use(f"${wrapper}" + (".member" if r["path"] else ""), r)
            elif kind == "macro" and name == "Preview":
                self.use("#Preview", r)
            elif kind == "join":
                self.use("Text + Text", r)
        return self.uses

    def framework_uses(self):
        """Count public type names of each framework in files that can see it."""
        found = defaultdict(Counter)
        imports = defaultdict(set)
        for r in self.kinds["import"]:
            imports[r["f"]].add(r["n"].lower())
        for r in self.kinds["name"] + self.kinds["ref"] + self.kinds["conform"]:
            name = r["n"].partition("<")[0]
            self.file = r["f"]
            if name in self.own_types or name in self.v.types:
                continue
            seen = imports[r["f"]] | ({"uikit"} if "swiftui" in imports[r["f"]] else set())
            for module, names in self.frameworks.items():
                if module != "foundation" and module in seen and name in names and name not in self.frameworks["foundation"]:
                    found[module][name] += 1
        return {module: dict(names.most_common()) for module, names in found.items()}

    def outside(self):
        """Reasons a Linux build fails that no SwiftUI work can remove."""
        found = defaultdict(set)
        for r in self.kinds["import"]:
            if r["n"] not in LINUX:
                found["import"].add(r["n"])
        for r in self.kinds["name"] + self.kinds["ref"]:
            name, self.file = r["n"], r["f"]
            if name in self.own_types:
                continue
            if name in self.frameworks["uikit"] and re.match(r"UI[A-Z]", name) and name not in self.v.types:
                found["uikit"].add(name)
            elif name in NETWORK:
                found["network"].add(name)
        for r in self.kinds["call"]:
            first = r["a"][0] if r["a"] else {}
            if r["n"] in ("Image", "Color") and "base" not in r and first.get("n") == "_" and first.get("v") == '""':
                found["assets"].add(r["n"])
        if any(r["n"] == "main" and r["base"] == "Bundle" for r in self.kinds["member"]) or any(
            r.get("base") == "Bundle.main" for r in self.kinds["call"]
        ):
            found["assets"].add("Bundle.main")
        return {k: sorted(v) for k, v in sorted(found.items()) if v}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("work", type=Path, help="the private directory sample.py filled")
    parser.add_argument("--scanner", type=Path, required=True, help="scan.swift, built")
    parser.add_argument("--image", required=True, help="pinned Swift image that has SwiftSyntax")
    parser.add_argument("--output", type=Path, default=HERE / "usage.json")
    args = parser.parse_args()
    work = args.work.resolve()
    vocabulary = Vocabulary(fetch(work, "swiftui"))
    frameworks = {module: public_types(fetch(work, module)) for module in FRAMEWORKS}
    projects = json.loads((work / "projects.json").read_bytes())
    listing, sources = [], work / "sources"
    for number, project in enumerate(projects):
        folder = sources / str(number)
        archive = work / "archives" / (project["repo"].replace("/", "__") + ".tar.gz")
        listing += [f"/in/{number}/{i}.swift" for i in range(len(project["sources"]))]
        done = folder / project["archive_sha256"]
        if done.exists():
            continue
        data = archive.read_bytes()
        if hashlib.sha256(data).hexdigest() != project["archive_sha256"]:
            raise SystemExit(f"{archive} changed")
        wanted = {name: f"{i}.swift" for i, name in enumerate(project["sources"])}
        folder.mkdir(parents=True, exist_ok=True)
        with tarfile.open(archive) as tar:
            for member in tar:
                if name := wanted.get(member.name.partition("/")[2]):
                    (folder / name).write_bytes(tar.extractfile(member).read())
        done.touch()
    result = subprocess.run(
        ["docker", "run", "--rm", "-i", "--pull=never", "--network=none", "--cap-drop=ALL", "--read-only",
         "--security-opt=no-new-privileges", "--user", f"{os.getuid()}:{os.getgid()}", "--memory=4g", "--pids-limit=64",
         "-v", f"{sources}:/in:ro", "-v", f"{args.scanner.resolve()}:/scan:ro", args.image, "/scan"],
        input="\n".join(listing) + "\n", capture_output=True, text=True, check=True)
    grouped = defaultdict(list)
    for line in result.stdout.splitlines():
        record = json.loads(line)
        grouped[int(record["f"].split("/")[2])].append(record)
    forms, rows, trace, odd = {}, [], [], Counter()
    for number, project in enumerate(projects):
        scan = Project(vocabulary, grouped[number], frameworks)
        uses = scan.scan()
        odd.update(scan.odd)
        trace += [(form, project["repo"], project["sources"][int(Path(f).stem)], line) for form, f, line in scan.trace]
        rows.append({
            **{k: project[k] for k in ("repo", "commit", "license", "archive_sha256", "created", "stars", "size_kb", "topic",
                                       "how", "project", "target", "files", "lines", "holdout")},
            "outside": scan.outside(),
            **needs(work / "archives" / (project["repo"].replace("/", "__") + ".tar.gz"), project),
            "frameworks": scan.framework_uses(),
            "bridges": {name: dict(found) for name, found in sorted(scan.bridges.items())},
            "uses": uses,
        })
    for form in sorted({form for row in rows for form in row["uses"]}):
        forms[form] = len(forms)
    for row in rows:
        row["uses"] = [[forms[form], count] for form, count in sorted(row["uses"].items())]
    header = json.dumps({
        "rule_sha256": hashlib.sha256((HERE / "RULE.md").read_bytes()).hexdigest(),
        "vocabulary": INDEX + "swiftui",
        "vocabulary_sha256": hashlib.sha256((work / "swiftui-index.json").read_bytes()).hexdigest(),
    })[1:-1]
    body = ",\n".join(json.dumps(row, separators=(",", ":")) for row in rows)
    args.output.write_text(f'{{{header},\n"forms":{json.dumps(list(forms), ensure_ascii=False, indent=0)},\n"projects":[\n{body}\n]}}\n')
    (work / "trace.json").write_text(json.dumps(trace))
    (work / "odd.json").write_text(json.dumps(odd.most_common(), indent=0))
    print(f"{len(rows)} projects, {len(forms)} forms, {len(trace)} uses")


if __name__ == "__main__":
    main()
