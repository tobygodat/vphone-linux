#!/usr/bin/env python3
"""Choose and pin real SwiftUI projects by RULE.md. Reads archives as data and never runs or builds them."""

import argparse
import hashlib
import io
import json
import re
import subprocess
import tarfile
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path, PurePosixPath

HERE = Path(__file__).resolve().parent
TOPICS = ["todo", "expense", "weather", "recipe", "workout", "music", "news", "game", "chat", "notes"]
SIZES = ["1..300", "301..3000", "3001..60000"]
PERIODS = ["2019-06-03..2021-06-30", "2021-07-01..2023-06-30", "2023-07-01..2026-12-26"]
LICENSES = {
    "mit": "permission is hereby granted, free of charge",
    "apache-2.0": "apache license",
    "bsd-2-clause": "redistribution and use in source and binary forms",
    "bsd-3-clause": "redistribution and use in source and binary forms",
    "unlicense": "this is free and unencumbered software",
    "isc": "permission to use, copy, modify, and/or distribute this software",
}
EARLIER = {
    "tobygodat", "yahiaangelo", "2019342a", "isw200", "nikaestu", "swifttemplates", "swiftiedev", "antranapp",
    "birtandeveloper", "cjalberto", "donatogomez", "isacmoura", "mariaelenasilveira", "pushpendra996",
}
VENDORED = {"Pods", "Carthage", ".build", "DerivedData", "SourcePackages", "node_modules"}
MAX_ARCHIVE = 80_000_000
TOKEN = re.compile(r'\s+|//[^\n]*|/\*.*?\*/|"(?:[^"\\]|\\.)*"|[^\s{}()=;,"]+|[{}()=;,]', re.S)


def draw(prefix, name):
    return hashlib.sha256(f"{prefix}:{name}".encode()).hexdigest()


def plist(text):
    tokens = [t for t in TOKEN.findall(text) if not t.isspace() and not t.startswith(("//", "/*"))]
    pos = 0

    def value():
        nonlocal pos
        token = tokens[pos]
        pos += 1
        if token == "{":
            result = {}
            while tokens[pos] != "}":
                key = value()
                pos += 1
                result[key] = value()
                pos += 1
            pos += 1
            return result
        if token == "(":
            items = []
            while tokens[pos] != ")":
                items.append(value())
                if tokens[pos] == ",":
                    pos += 1
            pos += 1
            return items
        return re.sub(r"\\(.)", r"\1", token[1:-1]) if token.startswith('"') else token

    return value()


class Xcode:
    """Follow target membership without the strict limits of tools/xcode_sources.py."""

    def __init__(self, project, text, files):
        self.base = PurePosixPath(project).parent
        self.objects = plist(text)["objects"]
        self.files = {str(f).lower(): f for f in files}
        self.root = next(o for o in self.objects.values() if o.get("isa") == "PBXProject")
        self.parents = {}
        for ref, node in self.objects.items():
            for child in node.get("children") or []:
                self.parents.setdefault(child, ref)

    def settings(self, owner):
        configs = self.objects.get(owner.get("buildConfigurationList"), {}).get("buildConfigurations", [])
        merged = {}
        for ref in configs:
            for key, value in self.objects.get(ref, {}).get("buildSettings", {}).items():
                merged.setdefault(key.partition("[")[0], " ".join(value) if isinstance(value, list) else value)
        return merged

    def ios(self, target):
        s = {**self.settings(self.root), **self.settings(target)}
        if "SUPPORTED_PLATFORMS" in s:
            return "iphoneos" in s["SUPPORTED_PLATFORMS"]
        if s.get("SDKROOT") not in (None, "auto"):
            return "iphoneos" in s["SDKROOT"]
        return "IPHONEOS_DEPLOYMENT_TARGET" in s

    def path(self, ref):
        parts = []
        for _ in range(64):
            node = self.objects.get(ref, {})
            tree = node.get("sourceTree", "<group>")
            if tree not in ("<group>", "SOURCE_ROOT"):
                return None
            if node.get("path"):
                parts.append(node["path"])
            if tree == "SOURCE_ROOT" or ref not in self.parents:
                break
            ref = self.parents[ref]
        out = list(self.base.parts)
        for part in "/".join(reversed(parts)).split("/"):
            if part == ".." and out:
                out.pop()
            elif part not in ("", "."):
                out.append(part)
        return "/".join(out)

    def sources(self, ref):
        target = self.objects[ref]
        found = set()
        for phase in target.get("buildPhases", []):
            node = self.objects.get(phase, {})
            if node.get("isa") == "PBXSourcesBuildPhase":
                for item in node.get("files", []):
                    path = self.path(self.objects.get(item, {}).get("fileRef"))
                    if path and path.lower() in self.files:
                        found.add(self.files[path.lower()])
        for group in target.get("fileSystemSynchronizedGroups", []):
            folder = (self.path(group) or "\0").lower().rstrip("/") + "/"
            skipped = set()
            for exception in self.objects[group].get("exceptions", []):
                node = self.objects.get(exception, {})
                if node.get("target") == ref:
                    skipped |= {folder + name.lower() for name in node.get("membershipExceptions", [])}
            found |= {f for key, f in self.files.items() if key.startswith(folder) and key not in skipped}
        return sorted(f for f in found if f.endswith(".swift"))

    def app(self):
        best = None
        for ref in self.root.get("targets", []):
            target = self.objects.get(ref, {})
            if target.get("productType") != "com.apple.product-type.application" or not self.ios(target):
                continue
            sources = self.sources(ref)
            rank = (-len(sources), target.get("name", ""))
            if best is None or rank < best[0]:
                best = rank, ref, sources
        return best and best[1:]


def bare(source):
    source = re.sub(r"/\*.*?\*/", " ", source, flags=re.S)
    return re.sub(r"//[^\n]*", " ", source)


def unpack(data):
    names, text, commit = [], {}, None
    with tarfile.open(fileobj=io.BytesIO(data), mode="r:gz") as archive:
        commit = archive.pax_headers.get("comment")
        for member in archive:
            commit = commit or member.pax_headers.get("comment")
            if len(names) > 20_000:
                raise ValueError("more than 20,000 entries")
            name = member.name.partition("/")[2]
            if not member.isfile() or not name:
                continue
            names.append(name)
            base = name.rpartition("/")[2]
            if member.size < 5_000_000 and (
                name.endswith((".swift", ".xcodeproj/project.pbxproj"))
                or "/" not in name and re.match(r"(?i)(un)?licen[sc]e|copying", base)
            ):
                text[name] = archive.extractfile(member).read().decode("utf-8", "replace")
    if not re.fullmatch("[0-9a-f]{40}", commit or ""):
        raise ValueError("archive has no commit")
    return names, text, commit


def judge(data, license_id):
    """Return the pinned facts for an eligible archive or raise with the reason."""
    names, text, commit = unpack(data)
    notices = " ".join(" ".join(v.lower().split()) for k, v in text.items() if "/" not in k and not k.endswith(".swift"))
    if LICENSES[license_id] not in notices:
        raise ValueError("license text not confirmed")
    if ".library(" in bare(text.get("Package.swift", "")):
        raise ValueError("library")
    projects = sorted(
        (n for n in text if n.endswith(".xcodeproj/project.pbxproj") and not VENDORED & set(n.split("/"))),
        key=lambda n: (n.count("/"), n),
    )
    if not 1 <= len(projects) <= 3:
        raise ValueError(f"{len(projects)} Xcode projects")
    for name in projects:
        bundle = name.removesuffix("/project.pbxproj")
        try:
            xcode = Xcode(bundle, text[name], [n for n in names if n.endswith(".swift")])
            app = xcode.app()
        except (IndexError, KeyError, StopIteration, AttributeError, TypeError, RecursionError):
            continue
        if app:
            break
    else:
        raise ValueError("no iOS app target")
    ref, sources = app
    code = {s: bare(text.get(s, "")) for s in sources}
    lines = sum(bool(line.strip()) for s in sources for line in text.get(s, "").splitlines())
    if len(sources) < 3 or lines < 150:
        raise ValueError(f"too small: {len(sources)} files, {lines} lines")
    views = sum(len(re.findall(r"\b(?:struct|class|enum|extension)\s+[\w.]+[^{\n]*:[^{]*?\bView\b[^{]*\{", c))
                for c in code.values())
    if views < 2:
        raise ValueError("fewer than 2 views")
    swiftui = sum(bool(re.search(r"\bimport\s+SwiftUI\b", c)) for c in code.values())
    either = sum(bool(re.search(r"\bimport\s+(SwiftUI|UIKit)\b", c)) for c in code.values())
    if swiftui * 2 < either or not swiftui:
        raise ValueError(f"mostly UIKit: {swiftui} of {either} files import SwiftUI")
    return {
        "commit": commit, "project": bundle, "target": xcode.objects[ref].get("name"),
        "files": len(sources), "lines": lines, "sources": sources,
    }


def search(topic, size, period):
    query = " ".join([
        topic, "swiftui in:name,description,topics,readme language:Swift", *(f"license:{x}" for x in LICENSES),
        "fork:false archived:false is:public", f"size:{size} created:{period}",
    ])
    for attempt in range(6):
        result = subprocess.run(
            ["gh", "api", "-X", "GET", "search/repositories", "-f", f"q={query}", "-f", "sort=stars",
             "-f", "order=desc", "-F", "per_page=100"], capture_output=True, text=True, check=False)
        if result.returncode == 0:
            time.sleep(2.1)
            return json.loads(result.stdout)
        time.sleep(15 * (attempt + 1))
    raise SystemExit(result.stderr)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("work", type=Path, help="private directory for archives and the screening record, outside Git")
    work = parser.parse_args().work.resolve()
    archives = work / "archives"
    archives.mkdir(parents=True, exist_ok=True)
    verdicts, record, sample, owners = {}, [], [], set()

    def screen(item):
        name, license_id = item["full_name"], (item.get("license") or {}).get("key")
        if item["owner"]["login"].lower() in EARLIER or license_id not in LICENSES:
            return "excluded owner or license"
        url = f"https://codeload.github.com/{name}/tar.gz/HEAD"
        got = subprocess.run(["curl", "-fsSL", "--proto", "=https", "--retry", "3", "--max-filesize", str(MAX_ARCHIVE),
                              "--max-time", "120", url], capture_output=True, check=False)
        if got.returncode or len(got.stdout) > MAX_ARCHIVE:
            return f"download failed or over 80 MB (curl {got.returncode})"
        try:
            facts = judge(got.stdout, license_id)
        except (ValueError, tarfile.TarError, EOFError, OSError) as error:
            return str(error)
        (archives / (name.replace("/", "__") + ".tar.gz")).write_bytes(got.stdout)
        return {"repo": name, "license": license_id, "created": item["created_at"][:10], "stars": item["stargazers_count"],
                "size_kb": item["size"], "archive_sha256": hashlib.sha256(got.stdout).hexdigest(), **facts}

    with ThreadPoolExecutor(6) as pool:
        for topic in TOPICS:
            for size in SIZES:
                for period in PERIODS:
                    found = search(topic, size, period)
                    items = found["items"]
                    starred = items[:6]
                    row = {"topic": topic, "size": size, "created": period, "total": found["total_count"], "screened": []}
                    for how, candidates in (("starred", starred), ("drawn", None)):
                        if candidates is None:
                            seen = {r[0] for r in row["screened"]}
                            candidates = sorted(items, key=lambda i: draw("vphone-coverage-v1", i["full_name"]))
                            candidates = [i for i in candidates if i["full_name"] not in seen][:6]
                        fresh = [i for i in candidates if i["full_name"] not in verdicts]
                        for item, verdict in zip(fresh, pool.map(screen, fresh)):
                            verdicts[item["full_name"]] = verdict
                        for item in candidates:
                            verdict = verdicts[item["full_name"]]
                            owner = item["owner"]["login"].lower()
                            reason = verdict if isinstance(verdict, str) else None
                            if not reason and owner in owners:
                                reason = "owner already in the sample"
                            row["screened"].append([item["full_name"], how, reason or "eligible"])
                            if not reason:
                                owners.add(owner)
                                sample.append({**verdict, "topic": topic, "size": size, "period": period, "how": how})
                                break
                    record.append(row)
                    print(len(record), topic, size, period, found["total_count"], len(sample), flush=True)
    held = sorted(sample, key=lambda p: draw("vphone-holdout-v1", p["repo"]))[: len(sample) // 3]
    for project in sample:
        project["holdout"] = project in held
    (work / "screening.json").write_text(json.dumps(record, indent=1) + "\n")
    (work / "projects.json").write_text(json.dumps(sample, indent=1) + "\n")


if __name__ == "__main__":
    main()
