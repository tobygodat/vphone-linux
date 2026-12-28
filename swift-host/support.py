"""Add the small Swift modules and files that an app's own code asks for. Other apps build as before."""

import hashlib
import json
import os
import re
import shutil
from pathlib import Path

HERE = Path(__file__).resolve().parent
NEEDS = {
    "VPhoneAssets": re.compile(r"\b(?:Color|Image)\(\s*(?:decorative\s*:|(?!\w+\s*:)[^\s)])|\b(?:Color|Image)Resource\b"),
    "VPhoneStrings": re.compile(r"\bLocalizedString(?:Key|Resource)\b|\bLocalizationValue\b|\bString\(\s*localized\s*:|\bAttributedString\b"),
    "VPhoneStorage": re.compile(r"\bAppStorage\b"),
    "VPhoneRelativeDates": re.compile(r"\bRelativeDateTimeFormatter\b"),
    "VPhoneDurations": re.compile(r"\bDateComponentsFormatter\b"),
    "FoundationNetworking": re.compile(
        r"\b(?:URLSession\w*|URLRequest|URLResponse|HTTPURLResponse|CachedURLResponse|URLCache|URLProtocol\w*"
        r"|URLCredential\w*|URLProtectionSpace|URLAuthenticationChallenge\w*|HTTPCookie\w*|NSURLRequest|NSMutableURLRequest)\b"
    ),
    "Foundation": re.compile(r"\bBundle\b|\bNSLocalizedString\b"),
    "CoreGraphics": re.compile(r"\bimport\s+(?:\w+\s+)?CoreGraphics\b"),
    "UIKit": re.compile(r"\bimport\s+(?:\w+\s+)?UIKit\b|\bUI(?!KeyboardType\b|TextAutocapitalizationType\b|TextContentType\b)[A-Z]\w+"
                        r"|\bui(?:Color|Image)\s*:|#(?:color|image)Literal\b|\b[cC][gG]Color\b|\bColor\(\s*\."),
    "SafariServices": re.compile(r"\bimport\s+(?:\w+\s+)?SafariServices\b"),
}
# What a module needs, and its source files if they are not one file in support/.
BUILT_ON = {"UIKit": ("CoreGraphics", "VPhoneAssets"), "SafariServices": ("UIKit", "CoreGraphics", "VPhoneAssets")}
SOURCES = {"VPhoneAssets": "support/Assets.swift", "VPhoneStrings": "support/*Strings.swift support/Title*.swift",
           "VPhoneNumbers": "support/Number*.swift support/ScreenStrings.swift support/Title*.swift", "VPhoneStorage": "support/Storage.swift",
           "VPhoneRelativeDates": "support/RelativeDates.swift", "VPhoneDurations": "support/Durations.swift",
           "FoundationNetworking": "support/Offline.c", "VPhoneResponses": "support/Responses.swift",
           "CoreGraphics": "CoreGraphics/*.swift", "UIKit": "UIKit/*.swift",
           "SafariServices": "frameworks/SafariServices/*.swift"}


COMMENT_OR_STRING = r'//[^\n]*|/\*.*?\*/|#+"""[^#].*?"""#+|""".*?"""|#+"[^\n]*?"#+|"(?:\\.|[^"\\\n])*"'
# A value in a string literal. Texts and titles write its numbers in another way than a String does.
INTERPOLATION = re.compile(r"\\#*\(")
# What a view may read as Markdown in a string literal. A match too many only makes the app larger.
MARKDOWN = re.compile(r"&#?\w+;|\*[^\s*].*\*|(?<!\w)_[^\s_].*_(?!\w)|~[^\s~].*~|`[^`]+`|\[[^\]]+\]\(|<\w[\w+.-]+:[^\s>]+>|\\\\[!-/:-@[-`{-~]")
# Swift on Linux has no Objective-C runtime. Each of these gets a replacement of the same length, so that every message
# from the compiler still points at the right place. Any other #selector fails to compile.
REWRITES = [
    (re.compile(r"@UIApplicationMain\b"), "@main"),
    (re.compile(r"@objc(?:Members)?(?:\([\w:]*\))?(?=\s)"), ""),
    (re.compile(r"#selector\(\s*(?:(?:UIKit\.)?UIResponder|UIView|UITextField)\.resignFirstResponder(?:\(\))?\s*\)"), '"resignFirstResponder"'),
    (re.compile(r"(?<=import )UIKit\.UI\w+"), "UIKit"),
    # The host's Button is not generic, because every label is a Group.
    (re.compile(r"\bButton<[\w.]+>(?=\()"), "Button"),
]


def rewrite(text):
    """The source as Linux can compile it, or the same text if nothing in it needs that."""
    if not any(pattern.search(text) for pattern, _ in REWRITES):
        return text
    masked = re.sub(COMMENT_OR_STRING, lambda match: re.sub(r"[^\n]", " ", match[0]), text, flags=re.S)
    parts, end = [], 0
    for start, stop, new in sorted((m.start(), m.end(), new) for pattern, new in REWRITES for m in pattern.finditer(masked)):
        gap = re.sub(r"[^\n]", " ", text[start + len(new):stop])
        parts += [text[end:start], new, gap]
        end = stop
    return "".join([*parts, text[end:]])


def needed(text):
    """The modules that this source asks for."""
    names = [name for name, pattern in NEEDS.items() if pattern.search(text)]
    if "VPhoneStrings" not in names and MARKDOWN.search(text):
        literals = (m[0].strip('"#') for m in re.finditer(COMMENT_OR_STRING, text, flags=re.S) if m[0][0] != "/")
        if any(map(MARKDOWN.search, literals)):
            names.append("VPhoneStrings")
    if "VPhoneStrings" not in names and INTERPOLATION.search(text):
        names.append("VPhoneNumbers")
    return names


def module_files(name):
    return sorted(path for part in SOURCES[name].split() for path in HERE.glob(part))


class Support:
    """What one app needs beyond the plain host. Falsy, and without effect on its build, when it needs nothing."""

    def __init__(self, sources, compiled=None):
        texts = {p: p.read_text(encoding="utf-8", errors="replace") for p in sources}
        text = "\n".join(texts.values())
        self.rewritten = {p: new for p, old in texts.items() if (new := rewrite(old)) != old}
        self.compiled = compiled
        self.modules = needed(text)
        self.view_locale = bool(re.search(r"\\(?:SwiftUI\.)?(?:EnvironmentValues)?\s*\.\s*locale\b", text))
        if compiled:
            for name, file in (("VPhoneAssets", "vphone-assets.json"), ("VPhoneStrings", "vphone-strings.json"),
                               ("VPhoneResponses", "vphone-responses.json"), ("FoundationNetworking", "vphone-responses.json")):
                if (compiled / "bundle" / file).is_file() and name not in self.modules:
                    self.modules.append(name)
        if "VPhoneStrings" in self.modules and "VPhoneNumbers" in self.modules:
            self.modules.remove("VPhoneNumbers")
        for name in [name for module in self.modules for name in BUILT_ON.get(module, ())]:
            if name not in self.modules:
                self.modules.append(name)
        self.flags = [flag for name in sorted(self.modules) if name != "VPhoneResponses" for flag in ("-Xfrontend", "-import-module", "-Xfrontend", name)]
        self.symbols = compiled and compiled / "AssetSymbols.swift"
        if not (self.symbols and self.symbols.is_file()):
            self.symbols = None
        self.symbols_digest = self.symbols and hashlib.sha256(self.symbols.read_bytes()).hexdigest()

    def __bool__(self):
        return bool(self.modules or self.compiled or self.rewritten)

    def built(self):
        """The modules to compile and their files, each after what it is built on."""
        return [(name, module_files(name)) for name in SOURCES if name in self.modules]

    def inputs(self):
        return [path for _, files in self.built() for path in files]

    def identity(self):
        files = [(str(path.relative_to(HERE)), path) for path in self.inputs()]
        if self.compiled:
            files += [(str(p.relative_to(self.compiled)), p) for p in sorted(self.compiled.rglob("*")) if p.is_file()]
        changed = [(str(path), hashlib.sha256(text.encode()).hexdigest()) for path, text in self.rewritten.items()]
        return [(name, hashlib.sha256(path.read_bytes()).hexdigest()) for name, path in files] + changed

    def overlay(self, folder):
        """Have the compiler read the rewritten text in place of the app's files. The files themselves stay as they are."""
        if not self.rewritten:
            return []
        roots = []
        for index, (path, text) in enumerate(self.rewritten.items()):
            copy = folder / f"rewritten-{index}.swift"
            copy.write_text(text, encoding="utf-8")
            roots.append({"type": "file", "name": str(path), "external-contents": str(copy)})
        (folder / "overlay.json").write_text(json.dumps({"version": 0, "case-sensitive": "true", "use-external-names": "false", "roots": roots}))
        return ["-vfsoverlay", folder / "overlay.json"]

    def build(self, run, flags, clang, library, work):
        """Compile the small modules this app imports, once for all apps that import the same ones."""
        work.mkdir()
        for name, files in self.built():
            if files[0].suffix == ".c":
                run([clang, "-O2", "-c", files[0], "-o", work / f"{name}.o"])
                continue
            options = [*flags, "-swift-version", "6", "-Osize", "-wmo", "-I", library / "include", "-I", work, "-module-name", name,
                       "-emit-module", "-emit-module-path", work / f"{name}.swiftmodule", "-emit-object", *files]
            if name == "VPhoneNumbers" and self.view_locale:
                options.extend(["-D", "VPHONE_VIEW_LOCALE"])
            if len(files) == 1:
                run([*options, "-o", work / f"{name}.o"])
                continue
            # One object per file, so that the linker takes only the files that the app uses.
            objects = [work / name / f"{path.stem}.o" for path in files]
            (work / name).mkdir()
            run([*options, "-num-threads", "2", "-working-directory", work / name])
            archiver = shutil.which("ar") or shutil.which("llvm-ar")
            if archiver:
                run([archiver, "rcs", work / f"{name}.a", *objects])
        return work

    def link(self, built, whole=False):
        """Newest first: the linker reads an archive once, so a module comes before those it is built on.
        A --hot patch may need any part of a module, so those apps get all of it."""
        found = ["-I", built]
        for name, files in reversed(self.built()):
            if len(files) == 1:
                found.append(built / f"{name}.o")
                if name == "VPhoneDurations":
                    found.append("-l_FoundationICU")
            elif not whole and (built / f"{name}.a").exists():
                found.append(built / f"{name}.a")
            else:
                found += [built / name / f"{path.stem}.o" for path in files]
        return found

    def install(self, target):
        """Put the executable beside its files, where Bundle.main looks, and leave a link in its usual place."""
        if self.compiled:
            shutil.copytree(self.compiled / "bundle", target / "App.app")
            (target / "app").rename(target / "App.app" / "app")
            (target / "app").symlink_to("App.app/app")


IMAGE_NAME = re.compile(rb'"file":"([0-9a-f]{24}\.(?:png|jpg|svg)(?:\|[0-9a-f]{24}\.(?:png|jpg|svg))?)"')


def copy_images(app, trace, directory):
    """Copy the images one trace shows into the run's assets folder, once each. The app wrote those it made itself."""
    output = directory.parent
    names = {name for match in IMAGE_NAME.findall(trace) for name in match.decode().split("|")}
    for name in names:
        target = output / "assets" / name
        if not target.exists():
            target.parent.mkdir(exist_ok=True)
            part = target.with_name(f"{name}.{os.getpid()}.{id(trace)}")
            made = directory / "vphone-assets" / name
            shutil.copyfile(made if made.is_file() else Path(app).resolve().parent / "vphone-assets" / name, part)
            part.rename(target)


def copy_fonts(typefaces, directory):
    """Copy the fonts that one trace was drawn with into the run's assets folder, with the list that names them."""
    for name in ("vphone-fonts.json", *typefaces.used):
        target = directory.parent / "assets" / name
        if not target.exists():
            target.parent.mkdir(exist_ok=True)
            part = target.with_name(f"{name}.{os.getpid()}.{id(typefaces)}")
            shutil.copyfile(typefaces.folder / name, part)
            part.rename(target)
