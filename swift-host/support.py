"""Add the small Swift modules and files that an app's own code asks for. Other apps build as before."""

import hashlib
import os
import re
import shutil
from pathlib import Path

HERE = Path(__file__).resolve().parent
NEEDS = {
    "VPhoneAssets": re.compile(r"\b(?:Color|Image)\(\s*(?:decorative\s*:|(?!\w+\s*:)[^\s)])|\b(?:Color|Image)Resource\b"),
    "VPhoneStrings": re.compile(r"\bLocalizedString(?:Key|Resource)\b|\bLocalizationValue\b|\bString\(\s*localized\s*:"),
    "VPhoneStorage": re.compile(r"\bAppStorage\b"),
    "FoundationNetworking": re.compile(
        r"\b(?:URLSession\w*|URLRequest|URLResponse|HTTPURLResponse|CachedURLResponse|URLCache|URLProtocol\w*"
        r"|URLCredential\w*|URLProtectionSpace|URLAuthenticationChallenge\w*|HTTPCookie\w*|NSURLRequest|NSMutableURLRequest)\b"
    ),
    "Foundation": re.compile(r"\bBundle\b|\bNSLocalizedString\b"),
}


class Support:
    """What one app needs beyond the plain host. Falsy, and without effect on its build, when it needs nothing."""

    def __init__(self, sources, compiled=None):
        text = "\n".join(p.read_text(encoding="utf-8", errors="replace") for p in sources)
        self.compiled = compiled
        self.modules = [name for name, pattern in NEEDS.items() if pattern.search(text)]
        if compiled:
            for name, file in (("VPhoneAssets", "vphone-assets.json"), ("VPhoneStrings", "vphone-strings.json"),
                               ("VPhoneResponses", "vphone-responses.json"), ("FoundationNetworking", "vphone-responses.json")):
                if (compiled / "bundle" / file).is_file() and name not in self.modules:
                    self.modules.append(name)
        self.flags = [flag for name in sorted(self.modules) if name != "VPhoneResponses" for flag in ("-Xfrontend", "-import-module", "-Xfrontend", name)]
        self.symbols = compiled and compiled / "AssetSymbols.swift"
        if not (self.symbols and self.symbols.is_file()):
            self.symbols = None
        self.symbols_digest = self.symbols and hashlib.sha256(self.symbols.read_bytes()).hexdigest()

    def __bool__(self):
        return bool(self.modules or self.compiled)

    def inputs(self):
        names = {"VPhoneAssets": "Assets.swift", "VPhoneStrings": "Strings.swift", "VPhoneStorage": "Storage.swift", "FoundationNetworking": "Offline.c",
                 "VPhoneResponses": "Responses.swift"}
        return [HERE / "support" / file for name, file in names.items() if name in self.modules]

    def identity(self):
        files = [(path.name, path) for path in self.inputs()]
        if self.compiled:
            files += [(str(p.relative_to(self.compiled)), p) for p in sorted(self.compiled.rglob("*")) if p.is_file()]
        return [(name, hashlib.sha256(path.read_bytes()).hexdigest()) for name, path in files]

    def build(self, run, flags, clang, library, target, work):
        """Compile the small modules this app imports, once for all apps that import the same ones."""
        if target.exists():
            return
        work.mkdir()
        for source in self.inputs():
            output = work / f"{source.stem}.o"
            if source.suffix == ".c":
                run([clang, "-O2", "-c", source, "-o", output])
            else:
                name = f"VPhone{source.stem}"
                run([*flags, "-swift-version", "6", "-Osize", "-wmo", "-I", library / "include", "-module-name", name,
                     "-emit-module", "-emit-module-path", work / f"{name}.swiftmodule", "-emit-object", source, "-o", output])
        work.rename(target)

    def link(self, built):
        return ["-I", built, *(built / f"{source.stem}.o" for source in self.inputs())]

    def install(self, target):
        """Put the executable beside its files, where Bundle.main looks, and leave a link in its usual place."""
        if self.compiled:
            shutil.copytree(self.compiled / "bundle", target / "App.app")
            (target / "app").rename(target / "App.app" / "app")
            (target / "app").symlink_to("App.app/app")


IMAGE_NAME = re.compile(rb'"file":"([0-9a-f]{24}\.(?:png|jpg|svg))"')


def copy_images(app, trace, output):
    """Copy the images one trace shows into the run's assets folder, once each."""
    names = {match.decode() for match in IMAGE_NAME.findall(trace)}
    for name in names:
        target = output / "assets" / name
        if not target.exists():
            target.parent.mkdir(exist_ok=True)
            part = target.with_name(f"{name}.{os.getpid()}.{id(trace)}")
            shutil.copyfile(Path(app).resolve().parent / "vphone-assets" / name, part)
            part.rename(target)
