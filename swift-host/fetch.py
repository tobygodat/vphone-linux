"""Fetch the Swift packages an app uses, at the revisions it pins, for both engines. Only their manifests run, offline in a container."""

import json
import os
import re
import shutil
import subprocess
import sys
import urllib.request
from hashlib import md5, sha256
from pathlib import Path

HERE = Path(__file__).resolve().parent
if str(HERE / "coverage") not in sys.path:
    sys.path.append(str(HERE / "coverage"))

from sample import VENDORED  # noqa: E402

# Packages that neither engine can use, found by hand. Binary targets and Objective-C sources are found by reading the package.
UNUSABLE = {
    "firebase-ios-sdk": "needs Google's binary and Objective-C libraries",
    "fluidaudio": "needs Core ML",
    "mlx-swift": "needs Metal",
    "mlx-swift-examples": "needs Metal",
    "purchases-ios": "needs StoreKit's Objective-C interface",
}
GOOGLE = re.compile(r"Firebase|Google|GTM|gRPC|abseil|BoringSSL|leveldb|nanopb")
PODS = "https://cdn.cocoapods.org"
# Used only by the tests and tools of other packages.
DEVELOPMENT = re.compile(r"swift-docc|swiftlint|swiftformat|/quick$|/nimble$|cwlprec|benchmark|snapshot-testing", re.I)
PERMISSIVE = re.compile(
    r"permission is hereby granted, free of charge|apache license|redistribution and use in source and binary"
    r"|permission to use, copy, modify|provided 'as-is', without any express or implied warranty"
    r"|this is free and unencumbered", re.I)


class Unusable(Exception):
    pass


def normal(url):
    """One spelling for a repository address."""
    url = re.sub(r"^git@([^:]+):|^http://", lambda match: f"https://{match[1]}/" if match[1] else "https://", url.strip())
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


def between(low, high=None):
    """The versions from `low` up to, but without, `high`."""
    return {"range": [{"lowerBound": low, "upperBound": high}]}


def raised(version, place):
    """The version where the number at `place` is one higher: 1.2.3 at 1 is 1.3."""
    parts = numbers(version)[:place + 1]
    return ".".join(map(str, [*parts[:-1], parts[-1] + 1]))


def pods(root):
    """The pods the project names, each with the versions it allows: from the first number up to the second, or one if they are the same."""
    named, problems = {}, {}
    lock, podfile = root / "Podfile.lock", root / "Podfile"
    if lock.exists():
        text = lock.read_text(encoding="utf-8", errors="replace")
        versions = {name.split("/")[0]: version for name, version in re.findall(r'^  - "?([^\s"(]+) \(([^)\s]+)\)', text, re.M)}
        direct = re.search(r"^DEPENDENCIES:\n((?:  .*\n)+)", text, re.M)
        for name, rest in re.findall(r'^  - "?([^\s"(]+)(.*)$', direct[1] if direct else "", re.M):
            name = name.split("/")[0]
            if "from `" in rest:
                problems[name] = "comes from outside the CocoaPods list"
            elif name in versions:
                named[name] = versions[name], versions[name]
    elif podfile.exists():
        text = podfile.read_text(encoding="utf-8", errors="replace")
        for name, rest in re.findall(r"""^\s*pod\s+['"]([^'"]+)['"](.*)$""", text, re.M):
            name = name.split("/")[0]
            if re.search(r":(git|path|podspec)\b|\b(git|path|podspec):", rest):
                problems[name] = "comes from outside the CocoaPods list"
                continue
            low, high = "0", None
            for sign, version in re.findall(r"""['"]\s*(~>|>=|<=|>|<|=|)\s*(\d[\w.-]*)\s*['"]""", rest):
                if sign in ("", "="):
                    low = high = version
                    break
                if sign in ("~>", ">=", ">"):
                    low = max(low, version, key=order)
                limit = {"~>": lambda: raised(version, max(0, version.split("-")[0].count(".") - 1)), "<": lambda: version,
                         "<=": lambda: ".".join(map(str, [*numbers(version)[:3], 1]))}.get(sign)
                if limit:
                    high = min((item for item in (high, limit()) if item), key=order)
            named[name] = low, high
    return [(name, *asked) for name, asked in named.items() if name not in problems], problems


def carthage(root):
    """The repositories the project's Cartfile names, at their recorded versions if it has any."""
    found, problems = [], {}
    file = next((path for path in (root / "Cartfile.resolved", root / "Cartfile") if path.exists()), None)
    text = file.read_text(encoding="utf-8", errors="replace") if file else ""
    for kind, place, asked in re.findall(r'^(github|git|binary)\s+"([^"]+)"[ \t]*([^#\n]*)', text, re.M):
        url = normal(place if "://" in place or place.startswith("git@") else f"https://github.com/{place}")
        name, rule = url.rsplit("/", 1)[-1].lower().removesuffix(".json"), re.search(r'^(~>|>=|==|)\s*"?(v?\d[\w.-]*)|"([^"]+)"', asked)
        if kind == "binary":
            problems[name] = "is a binary"
        elif not rule:
            found.append({"url": url, "requirement": between("0")})
        elif rule[3]:
            found.append({"url": url, "requirement": {"branch": rule[3]}})
        elif rule[1] in ("~>", ">="):
            high = raised(rule[2], 0 if numbers(rule[2])[0] else 1) if rule[1] == "~>" else None
            found.append({"url": url, "requirement": between(rule[2], high)})
        else:
            found.append({"url": url, "requirement": {"version": rule[2]}})
    return found, problems


def named(root, references):
    """The packages a project names, with recorded revisions, and the folders of local ones."""
    remote = [{"url": normal(node["repositoryURL"]), "requirement": node.get("requirement") or {}}
              for node in references if node.get("repositoryURL")]
    local = [path.parent for path in sorted(root.rglob("Package.swift")) if not VENDORED & set(path.relative_to(root).parts)]
    # The project may name others by their path, also beside its own folder.
    given = [Path(os.path.normpath(root / node["relativePath"])) for node in references if node.get("relativePath")]
    local += [folder for folder in dict.fromkeys(given) if folder not in local and (folder / "Package.swift").is_file()]
    listed, problems = pods(root)
    carts, refused = carthage(root)
    return {"root": str(root), "remote": remote + carts, "local": local, "pods": listed, "pins": pins(root), "problems": {**problems, **refused}}


def git(*arguments, cwd=None):
    """Run git, which may read from https addresses only, whatever a project, a redirect or a setting names."""
    return subprocess.run(["git", *arguments], cwd=cwd, capture_output=True, text=True, timeout=300, check=False,
                          env=dict(os.environ, GIT_TERMINAL_PROMPT="0", GIT_ALLOW_PROTOCOL="https"))


def address(url):
    if not re.fullmatch(r"https://(?:[\w.%-]+@)?[A-Za-z0-9][\w.-]*(?::\d+)?/[^\s\x00-\x1f]+", url):
        raise Unusable("has an address that isn't https")
    return url


def first(value):
    return value[0] if isinstance(value, list) else value


def span(requirement):
    """The lowest version a rule allows and the first one it doesn't, or None for a rule about something else."""
    if given := first(requirement.get("range")):
        return given["lowerBound"], given["upperBound"]
    if not (low := requirement.get("minimumVersion")):
        return None
    return low, requirement.get("maximumVersion") or raised(low, 1 if requirement.get("kind") == "upToNextMinorVersion" else 0)


def allows(low, high, version):
    """Whether a version is in the span. Prereleases are only for a rule that names one."""
    return (order(version) >= order(low) and (not high or numbers(version)[:4] < numbers(high)[:4])
            and ("-" not in version or "-" in low))


class Record:
    """The versions this command chose for a project, because no Package.resolved, Podfile.lock or Cartfile.resolved does.

    They stay as they are until `forget`, and need no network."""

    def __init__(self, cache, root):
        self.path = cache / f"versions-{sha256(root.encode()).hexdigest()[:24]}.json" if root else None
        self.chosen = json.loads(self.path.read_text()) if self.path and self.path.exists() else {}

    def get(self, name, rule):
        entry = self.chosen.get(name)
        return entry["is"] if entry and entry["rule"] == rule else None

    def put(self, name, rule, chosen, say=None):
        self.chosen[name] = {"rule": rule, "is": chosen}
        if self.path:
            self.path.parent.mkdir(parents=True, exist_ok=True)
            self.path.write_text(json.dumps(self.chosen, indent=1))
            if say:
                print(f"Package: {say}. Later runs keep it. --update-packages chooses again", file=sys.stderr)
        return chosen

    def forget(self):
        self.chosen = {}
        if self.path:
            self.path.unlink(missing_ok=True)


def revision(url, requirement, record=None):
    """The commit of a requirement that no Package.resolved records: the newest version it allows."""
    if exact := first(requirement.get("revision")):
        return exact
    address(url)
    record = record or Record(None, None)
    if known := record.get(url.lower(), requirement):
        return known["commit"]
    listing = git("ls-remote", "--", url)
    if listing.returncode:
        raise Unusable("cannot be read: " + listing.stderr.strip()[-200:])
    refs = dict(reversed(line.split("\t")) for line in listing.stdout.splitlines())
    name = url.rsplit("/", 1)[-1]

    def take(ref, version=None, say=None):
        commit = refs.get(f"{ref}^{{}}") or refs.get(ref)
        return commit and record.put(url.lower(), requirement, {"version": version, "commit": commit}, say and f"{say}, {commit[:12]}")["commit"]

    if branch := first(requirement.get("branch")):
        # A Cartfile gives branches and tags alike.
        return take(f"refs/heads/{branch}", say=f"{name} is at the end of its branch {branch}") or take(f"refs/tags/{branch}", branch)
    if limits := span(requirement):
        tags = {match[1]: ref for ref in refs if (match := re.fullmatch(r"refs/tags/v?(\d+(?:\.\d+){0,2}(?:-[\w.-]+)?)", ref))}
        if not (fitting := [version for version in tags if allows(*limits, version)]):
            return None
        version = max(fitting, key=order)
        return take(tags[version], version, f"{name} {version} is the newest from {limits[0]}{f' up to {limits[1]}' if limits[1] else ''}")
    if version := requirement.get("version") or first(requirement.get("exact")):
        full = ".".join((version.split(".") + ["0", "0"])[:3])
        for tag in (version, full, f"v{full}", full.removesuffix(".0"), "v" + full.removesuffix(".0")):
            if commit := take(f"refs/tags/{tag}", version):
                return commit
    return None


def follow(folder):
    """Put a copy in place of each link to something else in the package. Git leaves a link as a small file with its target."""
    whole = folder.resolve()
    for entry in git("ls-files", "-s", "-z", cwd=folder).stdout.split("\0"):
        if not entry.startswith("120000 "):
            continue
        link = folder / entry.split("\t", 1)[1]
        target = (link.parent / link.read_text()).resolve()
        if whole not in target.parents or whole / ".git" in (target, *target.parents) or target in link.resolve().parents or not target.exists():
            continue
        link.unlink()
        (shutil.copytree if target.is_dir() else shutil.copyfile)(target, link)


def checkout(cache, url, commit):
    address(url)
    if not re.fullmatch(r"[0-9a-f]{40}", commit):
        raise Unusable("names no full commit")
    folder = cache / f"{url.rsplit('/', 1)[-1].lower()}-{commit[:12]}"
    if (folder / ".linked").exists():
        return folder
    shutil.rmtree(folder, ignore_errors=True)
    folder.mkdir(parents=True)
    git("init", "-q", cwd=folder)
    for step in (["fetch", "-q", "--depth", "1", "--", url, commit], ["-c", "core.symlinks=false", "checkout", "-q", "FETCH_HEAD"]):
        result = git(*step, cwd=folder)
        if result.returncode:
            shutil.rmtree(folder)
            raise Unusable("cannot be fetched: " + result.stderr.strip()[-200:])
    if git("rev-parse", "HEAD", cwd=folder).stdout.strip() != commit:
        shutil.rmtree(folder)
        raise Unusable(f"did not return commit {commit}")
    follow(folder)
    shutil.rmtree(folder / ".git")
    (folder / ".linked").touch()
    return folder


def check_license(folder):
    names = [path for path in folder.iterdir() if path.is_file() and re.match(r"(?i)(un)?licen[sc]e|copying", path.name)]
    text = " ".join(" ".join(path.read_text(encoding="utf-8", errors="replace") for path in names).split())
    if not names:  # Some packages give the whole license in their README. Its name alone is not enough.
        readme = " ".join(" ".join(path.read_text(encoding="utf-8", errors="replace") for path in folder.glob("README*") if path.is_file()).split())
        text = " ".join(found[0] for found in PERMISSIVE.finditer(readme) if found[0].lower() != "apache license")
    if not PERMISSIVE.search(text):
        raise Unusable("has no permissive license this command recognizes")


def manifest(folder, saved, container):
    """Read Package.swift by running it in the engine's container without a network."""
    if not saved.exists():
        script = "cp -r /package /tmp/package && cd /tmp/package && swift package --disable-sandbox dump-package"
        result = subprocess.run([*container(folder), "sh", "-c", script], capture_output=True, text=True, check=False)
        if result.returncode:
            raise Unusable("has a manifest that doesn't load: " + result.stderr.strip()[-300:])
        saved.write_text(result.stdout)
    return json.loads(saved.read_text())


def dependencies(data):
    for item in data.get("dependencies", []):
        for source in item.get("sourceControl", []):
            remote = first(source.get("location", {}).get("remote"))
            url = remote.get("urlString") if isinstance(remote, dict) else remote
            if url and not DEVELOPMENT.search(normal(url)):
                yield {"url": normal(url), "requirement": source["requirement"]}


def beside(folder, data):
    """The folders of the packages that a local package names by their path. Its manifest was read as /tmp/package."""
    for item in data.get("dependencies", []):
        for source in item.get("fileSystem", []):
            other = Path(os.path.normpath(folder / os.path.relpath(source["path"], "/tmp/package")))
            if (other / "Package.swift").is_file():
                yield other


def read(url):
    try:
        request = urllib.request.Request(url, headers={"User-Agent": "vphone"})  # The list refuses Python's own name.
        with urllib.request.urlopen(request, timeout=60) as page:
            return page.read().decode()
    except OSError as error:
        raise Unusable(f"cannot be read from CocoaPods: {error}") from error


def numbers(version):
    return [int(part) for part in re.findall(r"\d+", version.split("-")[0])] + [0] * 4


def order(version):
    """A key that sorts versions, with 2.0-beta.2 before 2.0-beta.10 before 2.0."""
    _, dash, rest = version.partition("-")
    return numbers(version)[:4], not dash, [(not part.isdigit(), int(part) if part.isdigit() else 0, part) for part in rest.split(".")]


def pod(name, version, limit, cache, record=None):
    """What CocoaPods says about a version of a pod, or about the newest one before the limit."""
    if GOOGLE.match(name):
        raise Unusable(UNUSABLE["firebase-ios-sdk"])
    if not all(re.fullmatch(r"\w[\w.+-]*", text) for text in (name, version)):
        raise Unusable("has a name or version that CocoaPods doesn't allow")
    place = "/".join(md5(name.encode(), usedforsecurity=False).hexdigest()[:3])
    record = record or Record(None, None)
    if version != limit and (known := record.get(f"pod {name}", [version, limit])):
        version = known
    elif version != limit:
        listing = re.search(rf"^{re.escape(name)}/(.*)$", read(f"{PODS}/all_pods_versions_{place.replace('/', '_')}.txt"), re.M)
        known = [item for item in (listing[1].split("/") if listing else ()) if allows(version, limit, item)]
        if not known:
            raise Unusable(f"has no version from {version} on CocoaPods")
        newest = max(known, key=order)
        version = record.put(f"pod {name}", [version, limit], newest,
                             f"{name} {newest} is the newest from {version}{f' up to {limit}' if limit else ''}")
    saved = cache / f"pod-{module(name)}-{version}.json"
    if not saved.exists():
        saved.write_text(read(f"{PODS}/Specs/{place}/{name}/{version}/{name}.podspec.json"))
    spec = json.loads(saved.read_text())
    if not (url := spec["source"].get("git")):
        raise Unusable("has no source repository; it may be a binary")
    given = {"revision": spec["source"]["commit"]} if "commit" in spec["source"] else {"version": spec["source"].get("tag", version)}
    return {"url": normal(url), "requirement": given, "podspec": spec}


def module(name):
    return re.sub(r"\W", "_", name)


def pod_manifest(spec, folder):
    """A package manifest for a pod whose repository has none: one target of the podspec's sources."""
    chosen = spec.get("default_subspecs") or [item["name"] for item in spec.get("subspecs", [])]
    wanted = [chosen] if isinstance(chosen, str) else chosen
    parts = [spec, *(item for item in spec.get("subspecs", []) if item["name"] in wanted)]
    listed = [pattern for part in parts for group in (part, part.get("ios", {})) for pattern in
              ([group["source_files"]] if isinstance(group.get("source_files"), str) else group.get("source_files", []))]
    files = {str(path.relative_to(folder)) for pattern in listed for choice in choices(pattern) for path in folder.glob(choice)
             if path.is_file() and path.resolve().is_relative_to(folder.resolve())}
    if any(part.get("vendored_frameworks") or part.get("vendored_libraries") for part in parts):
        raise Unusable("is a binary")
    if needed := sorted({name.split("/")[0] for part in parts for name in part.get("dependencies", {})} - {spec["name"]}):
        raise Unusable(f"has no Package.swift, and needs other pods: {', '.join(needed)}")
    if not files:
        raise Unusable("has no sources in its podspec")
    name = module(spec.get("module_name") or spec["name"])
    language = spec.get("swift_version") or first(spec.get("swift_versions")) or "5"
    return {"name": name, "dependencies": [], "toolsVersion": {"_version": language},
            "products": [{"name": name, "targets": [name]}],
            "targets": [{"name": name, "type": "regular", "path": ".", "sources": sorted(files)}]}


def choices(pattern):
    """The patterns that `{a,b}` in a podspec stands for."""
    if not (match := re.search(r"\{([^{}]*)\}", pattern)):
        return [pattern]
    return [text for part in match[1].split(",") for text in choices(pattern[:match.start()] + part + pattern[match.end():])]


def resolve(wanted, cache, container):
    """Fetch the packages and what they need. Return their folders and manifests, and why others can't be used."""
    cache.mkdir(parents=True, exist_ok=True)
    packages, problems, record = {}, dict(wanted["problems"]), Record(cache, wanted.get("root"))
    folders = list(wanted["local"])
    for folder in folders:  # A package may add others by their path.
        saved = cache / f"local-{sha256((folder / 'Package.swift').read_bytes()).hexdigest()[:16]}.json"
        try:
            data = manifest(folder, saved, container)
            packages[f"{folder.name.lower()} (local)"] = folder, data
            folders += [other for other in beside(folder, data) if other not in folders]
        except Unusable as error:
            problems[folder.name] = str(error)
    asked = []
    for name, version, limit in wanted.get("pods", ()):
        try:
            asked.append(pod(name, version, limit, cache, record))
        except Unusable as error:
            problems[name] = str(error)
    pending = [*wanted["remote"], *asked, *(item for _, data in packages.values() for item in dependencies(data))]
    seen = set()
    while pending:
        item = pending.pop(0)
        name = item["url"].rsplit("/", 1)[-1].lower()
        if name in seen:
            continue
        seen.add(name)
        try:
            if name in UNUSABLE:
                raise Unusable(UNUSABLE[name])
            commit = wanted["pins"].get(item["url"].lower()) or revision(item["url"], item["requirement"], record)
            if not commit:
                raise Unusable("has no version that matches the project")
            folder = checkout(cache, item["url"], commit)
            check_license(folder)
            if (folder / "Package.swift").is_file():
                data = manifest(folder, cache / f"{folder.name}.json", container)
            elif "podspec" in item:
                data = pod_manifest(item["podspec"], folder)
            else:
                raise Unusable("has no Package.swift")
        except Unusable as error:
            problems[name] = str(error)
            continue
        packages[name] = folder, data
        pending += dependencies(data)
    return packages, problems
