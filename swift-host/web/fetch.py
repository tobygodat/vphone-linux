"""Fetch the Swift packages an app uses, at the revisions it pins. Only their manifests run, offline in the container."""

import json
import os
import re
import shutil
import subprocess
from pathlib import Path

from project import normal

# Packages this engine can't use, found by hand. Binary targets and Objective-C sources are found by reading the package.
UNUSABLE = {
    "firebase-ios-sdk": "needs Google's binary and Objective-C libraries",
    "fluidaudio": "needs Core ML",
    "mlx-swift": "needs Metal",
    "mlx-swift-examples": "needs Metal",
    "purchases-ios": "needs StoreKit's Objective-C interface",
}
# Used only by the tests and tools of other packages.
DEVELOPMENT = re.compile(r"swift-docc|swiftlint|swiftformat|/quick$|/nimble$|cwlprec|benchmark|snapshot-testing", re.I)
PERMISSIVE = re.compile(
    r"permission is hereby granted, free of charge|apache license|redistribution and use in source and binary"
    r"|permission to use, copy, modify|provided 'as-is', without any express or implied warranty"
    r"|this is free and unencumbered", re.I)


class Unusable(Exception):
    pass


def git(*arguments, cwd=None):
    return subprocess.run(["git", *arguments], cwd=cwd, capture_output=True, text=True, timeout=300, check=False,
                          env=dict(os.environ, GIT_TERMINAL_PROMPT="0"))


def first(value):
    return value[0] if isinstance(value, list) else value


def revision(url, requirement):
    """The commit of a requirement that no Package.resolved records: the lowest version it allows."""
    if exact := first(requirement.get("revision")):
        return exact
    listing = git("ls-remote", url)
    if listing.returncode:
        raise Unusable("cannot be read: " + listing.stderr.strip()[-200:])
    refs = dict(reversed(line.split("\t")) for line in listing.stdout.splitlines())
    if branch := first(requirement.get("branch")):
        return refs.get(f"refs/heads/{branch}")
    version = requirement.get("minimumVersion") or requirement.get("version") or first(requirement.get("exact"))
    if span := first(requirement.get("range")):
        version = span["lowerBound"]
    if version:
        version = ".".join((version.split(".") + ["0", "0"])[:3])
        for tag in (version, f"v{version}", version.removesuffix(".0"), "v" + version.removesuffix(".0")):
            if commit := refs.get(f"refs/tags/{tag}^{{}}") or refs.get(f"refs/tags/{tag}"):
                return commit
    return None


def checkout(cache, url, commit):
    folder = cache / f"{url.rsplit('/', 1)[-1].lower()}-{commit[:12]}"
    if (folder / ".complete").exists():
        return folder
    shutil.rmtree(folder, ignore_errors=True)
    folder.mkdir(parents=True)
    git("init", "-q", cwd=folder)
    for step in (["fetch", "-q", "--depth", "1", url, commit], ["-c", "core.symlinks=false", "checkout", "-q", "FETCH_HEAD"]):
        result = git(*step, cwd=folder)
        if result.returncode:
            shutil.rmtree(folder)
            raise Unusable("cannot be fetched: " + result.stderr.strip()[-200:])
    if git("rev-parse", "HEAD", cwd=folder).stdout.strip() != commit:
        shutil.rmtree(folder)
        raise Unusable(f"did not return commit {commit}")
    shutil.rmtree(folder / ".git")
    (folder / ".complete").touch()
    return folder


def check_license(folder):
    names = [path for path in folder.iterdir() if path.is_file() and re.match(r"(?i)(un)?licen[sc]e|copying", path.name)]
    text = " ".join(" ".join(path.read_text(encoding="utf-8", errors="replace") for path in names).split())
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


def resolve(wanted, cache, container):
    """Fetch the packages and what they need. Return their folders and manifests, and why others can't be used."""
    from hashlib import sha256

    cache.mkdir(parents=True, exist_ok=True)
    packages, problems = {}, dict(wanted["problems"])
    for folder in wanted["local"]:
        saved = cache / f"local-{sha256((folder / 'Package.swift').read_bytes()).hexdigest()[:16]}.json"
        try:
            packages[f"{folder.name.lower()} (local)"] = folder, manifest(folder, saved, container)
        except Unusable as error:
            problems[folder.name] = str(error)
    pending = [*wanted["remote"], *(item for _, data in packages.values() for item in dependencies(data))]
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
            commit = wanted["pins"].get(item["url"].lower()) or revision(item["url"], item["requirement"])
            if not commit:
                raise Unusable("has no version that matches the project")
            folder = checkout(cache, item["url"], commit)
            check_license(folder)
            if not (folder / "Package.swift").is_file():
                raise Unusable("has no Package.swift")
            data = manifest(folder, cache / f"{folder.name}.json", container)
        except Unusable as error:
            problems[name] = str(error)
            continue
        packages[name] = folder, data
        pending += dependencies(data)
    return packages, problems
