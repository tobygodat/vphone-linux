"""Turn an app's asset catalogs, strings and data files into the folder a Linux Swift app reads.

Project files are data here. Nothing in them is executed, followed out of the project or fetched.
"""

import hashlib
import json
import math
import os
import plistlib
import re
import shutil
import stat
import struct
from pathlib import Path

import appfont

MIB = 1024 * 1024
FILE_LIMIT = 64 * MIB
TEXT_LIMIT = 32 * MIB
CATALOG_LIMIT = MIB
TOTAL_LIMIT = 512 * MIB
COUNT_LIMIT = 20000
IMAGE_SIDE = 16384
OWN_FONT = re.compile(r"\bcustom\b")
OWN_FILES = {"app", "vphone-accent", "vphone-assets", "vphone-assets.json", "vphone-strings.json", "vphone-responses", "vphone-responses.json"}
CODE = {
    ".swift", ".h", ".m", ".mm", ".c", ".cpp", ".metal", ".storyboard", ".xib", ".xcdatamodeld", ".xcdatamodel",
    ".entitlements", ".xcconfig", ".xcprivacy", ".mlmodel", ".intentdefinition",
}
MODELS = {".xcdatamodeld", ".xcdatamodel"}
SYSTEM_COLORS = {
    **{f"system{name}Color": name.lower() for name in ("Blue", "Red", "Orange", "Green", "Purple", "Yellow", "Indigo", "Mint")},
    "labelColor": "primary", "secondaryLabelColor": "secondary", "darkTextColor": "black", "lightTextColor": "#ffffff99",
    "systemBackgroundColor": "white", "opaqueSeparatorColor": "#e7e7e8", "systemGrayColor": "#8e8e93",
    "systemPinkColor": "#ff2d55", "systemTealColor": "#30b0c7", "systemCyanColor": "#32ade6", "systemBrownColor": "#a2845e",
}
DARK_SYSTEM_COLORS = {
    "labelColor": "white", "systemBackgroundColor": "black", "opaqueSeparatorColor": "#2a2a2c",
}
SWIFTUI_COLORS = {
    "red", "orange", "yellow", "green", "mint", "teal", "cyan", "blue", "indigo", "purple", "pink", "brown", "white",
    "gray", "black", "clear", "primary", "secondary", "accentColor",
}
KEYWORDS = {
    "as", "break", "case", "catch", "class", "continue", "default", "defer", "do", "else", "enum", "extension", "false",
    "for", "func", "guard", "if", "import", "in", "init", "internal", "is", "let", "nil", "operator", "private",
    "protocol", "public", "repeat", "return", "self", "static", "struct", "subscript", "super", "switch", "throw",
    "throws", "true", "try", "typealias", "var", "where", "while",
}


def entries_of(directory, prefix=""):
    """List a folder's files without following links. Localized and bundle folders keep their name, groups do not."""
    for path in sorted(Path(directory).iterdir()):
        if path.is_symlink():
            raise ValueError(f"symlink in resources: {path}")
        if path.name.startswith("."):
            continue
        if path.is_dir():
            if path.suffix == ".xcassets" or path.suffix in MODELS:
                yield path, path.name
            elif path.suffix not in CODE:
                yield from entries_of(path, f"{path.name}/" if path.suffix == ".lproj" else prefix)
        elif path.suffix not in CODE:
            yield path, prefix + path.name


def folder(directory, name):
    """List a folder reference, which keeps its whole structure."""
    for path in sorted(Path(directory).iterdir()):
        if path.is_symlink():
            raise ValueError(f"symlink in resources: {path}")
        if path.is_dir():
            yield from folder(path, f"{name}/{path.name}")
        elif not path.name.startswith("."):
            yield path, f"{name}/{path.name}"


def collect(paths):
    """Read --resources arguments: files, .xcassets, .lproj, .bundle or plain folders."""
    found = []
    for path in paths:
        if path.is_symlink():
            raise ValueError(f"symlink in resources: {path}")
        path = path.resolve(strict=True)
        if not path.is_dir():
            found.append((path, path.name))
        elif path.suffix == ".xcassets" or path.suffix in MODELS:
            found.append((path, path.name))
        elif path.suffix == ".bundle":
            found.extend(folder(path, path.name))
        else:
            found.extend(entries_of(path, f"{path.name}/" if path.suffix == ".lproj" else ""))
    return found


def watched(entries):
    """Every file and folder whose change makes a build stale."""
    for path, _ in entries:
        yield path
        if path.is_dir():
            for root, folders, files in os.walk(path):
                yield from (Path(root) / name for name in [*folders, *files])


def number(text, scale=255):
    """Xcode writes a component as 0xFF, 255 or 1.000."""
    text = str(text)
    value = int(text, 16) / 255 if text.lower().startswith("0x") else float(text)
    if not text.lower().startswith("0x") and "." not in text and scale:
        value /= scale
    if not math.isfinite(value):
        raise ValueError(f"invalid color component {text!r}")
    return value


def linear(v):
    return math.copysign(abs(v) / 12.92 if abs(v) <= 0.04045 else ((abs(v) + 0.055) / 1.055) ** 2.4, v)


def encoded(v):
    return math.copysign(abs(v) * 12.92 if abs(v) <= 0.0031308 else 1.055 * abs(v) ** (1 / 2.4) - 0.055, v)


def color_value(color, dark):
    if "reference" in color:
        name = color["reference"]
        value = DARK_SYSTEM_COLORS.get(name) if dark else None
        value = value or SYSTEM_COLORS.get(name)
        if not value:
            raise ValueError(f"uses the system color {name}, which the host does not know")
        return value
    parts, space = color["components"], color.get("color-space", "srgb")
    alpha = number(parts.get("alpha", "1.0"), scale=None)
    if space in ("gray-gamma-22", "extended-gray"):
        rgb = [number(parts["white"])] * 3
        if space == "gray-gamma-22":
            rgb = [encoded(max(0, v) ** 2.2) for v in rgb]
    else:
        rgb = [number(parts[key]) for key in ("red", "green", "blue")]
    if space == "display-p3":
        r, g, b = map(linear, rgb)
        rgb = [encoded(v) for v in (
            1.2249401 * r - 0.2249402 * g,
            -0.0420569 * r + 1.0420571 * g,
            -0.0196376 * r - 0.0786361 * g + 1.0982735 * b,
        )]
    elif space == "extended-linear-srgb":
        rgb = [encoded(v) for v in rgb]
    elif space not in ("srgb", "extended-srgb", "gray-gamma-22", "extended-gray"):
        raise ValueError(f"unsupported color space {space}")
    channels = [round(255 * min(1, max(0, v))) for v in (*rgb, alpha)]
    return "#" + "".join(f"{v:02x}" for v in (channels if channels[3] < 255 else channels[:3]))


def png_size(data):
    pos, size = 8, None
    while pos + 12 <= len(data):
        length, kind = struct.unpack(">I4s", data[pos : pos + 8])
        if kind == b"IHDR" and length == 13:
            size = struct.unpack(">II", data[pos + 8 : pos + 16])
        if kind == b"IEND" and size:
            return size
        pos += 12 + length
    raise ValueError("the PNG file is damaged or incomplete")


def jpeg_size(data):
    pos = 2
    while pos + 9 <= len(data) and data[pos] == 0xFF:
        marker = data[pos + 1]
        if marker == 0xFF:
            pos += 1
            continue
        length = int.from_bytes(data[pos + 2 : pos + 4], "big")
        if 0xC0 <= marker <= 0xCF and marker not in (0xC4, 0xC8, 0xCC):
            height, width = struct.unpack(">HH", data[pos + 5 : pos + 9])
            return width, height
        pos += 2 + max(2, length)
    raise ValueError("the JPEG file is damaged or incomplete")


def svg_size(data):
    root = re.search(rb"<(?:\w+:)?svg\b[^>]*>", data[:65536])
    if not root or b"</" not in data[root.end() :][-32:]:
        raise ValueError("the SVG file is damaged or incomplete")

    def attribute(name):
        found = re.search(rb"\s" + name + rb"\s*=\s*[\"']([^\"']*)[\"']", root[0])
        return found[1].decode("ascii", "replace") if found else ""

    sides = [re.fullmatch(r"\s*([0-9.]+)(?:px|pt)?\s*", attribute(name)) for name in (b"width", b"height")]
    box = re.findall(r"-?[0-9.]+(?:e-?\d+)?", attribute(b"viewBox"))
    if all(sides):
        return float(sides[0][1]), float(sides[1][1])
    if len(box) == 4:
        return float(box[2]), float(box[3])
    raise ValueError("the SVG file has no size")


PATH_PART = re.compile(r"([a-zA-Z])|(-?(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?)")
# How many numbers each path command takes, and where among them its points are.
PATH_POINTS = {"M": (2, [0]), "L": (2, [0]), "T": (2, [0]), "Q": (4, [0, 2]), "S": (4, [0, 2]), "C": (6, [0, 2, 4]), "A": (7, [5])}


def path_box(d):
    """The box around all points of an SVG path, control points included."""
    parts, at, now, start, command, xs, ys = PATH_PART.findall(d), 0, (0.0, 0.0), (0.0, 0.0), "", [], []
    while at < len(parts):
        if parts[at][0]:
            command, at = parts[at][0], at + 1
        kind, (dx, dy) = command.upper(), now if command.islower() else (0, 0)
        if kind == "Z":
            now = start
            continue
        count, points = PATH_POINTS.get(kind, (1, []))
        numbers = [float(number) for _, number in parts[at : at + count] if number]
        if len(numbers) != count or kind not in "MLTQSCAHV":
            raise ValueError("a path of the symbol can't be read")
        at += count
        found = [(numbers[i] + dx, numbers[i + 1] + dy) for i in points]
        if kind == "H":
            found = [(numbers[0] + dx, now[1])]
        elif kind == "V":
            found = [(now[0], numbers[0] + dy)]
        now = found[-1]
        if kind == "M":
            start, command = now, "l" if command == "m" else "L"
        xs += [x for x, _ in found]
        ys += [y for _, y in found]
    if not xs:
        raise ValueError("the symbol has an empty path")
    return min(xs), min(ys), max(xs), max(ys)


def custom_symbol(data):
    """The regular, medium-sized drawing of an SF Symbols template as an SVG at the size of body text."""
    from xml.etree import ElementTree

    if b"<!ENTITY" in data:
        raise ValueError("the symbol defines entities")
    try:
        root = ElementTree.fromstring(data)
    except ElementTree.ParseError as error:
        raise ValueError(f"the symbol can't be read: {error}") from None
    named = {item.get("id"): item for item in root.iter() if item.get("id")}
    name = next((name for name in ("Regular-M", "Regular-S") if name in named), None)
    if not name:
        raise ValueError("the symbol has no Regular-M or Regular-S drawing")
    paths = [item for item in named[name].iter() if item.tag.endswith("}path") and item.get("d")]
    if not paths or any(item.get("transform") for item in named[name].iter() if item is not named[name]):
        raise ValueError("the symbol is not made of plain paths")
    boxes = [path_box(item.get("d")) for item in paths]
    left, top, right, bottom = min(b[0] for b in boxes), min(b[1] for b in boxes), max(b[2] for b in boxes), max(b[3] for b in boxes)
    margins = [named.get(f"{side}-margin-{name}") for side in ("left", "right")]
    if all(line is not None for line in margins):
        middle, width = (left + right) / 2, float(margins[1].get("x1")) - float(margins[0].get("x1"))
        left, right = min(left, middle - width / 2), max(right, middle + width / 2)
    width, height = right - left, bottom - top
    if not (0 < width < 1e5 and 0 < height < 1e5):
        raise ValueError("the symbol has no size")
    shapes = "".join(f'<path d="{" ".join(a or b for a, b in PATH_PART.findall(item.get("d")))}"/>' for item in paths)
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{width * 0.17:.3f}" height="{height * 0.17:.3f}" '
            f'viewBox="{left:.3f} {top:.3f} {width:.3f} {height:.3f}">{shapes}</svg>').encode()


def image_info(data):
    if data.startswith(b"\x89PNG\r\n\x1a\n"):
        kind, size = ".png", png_size(data)
    elif data.startswith(b"\xff\xd8\xff"):
        kind, size = ".jpg", jpeg_size(data)
    elif data.startswith(b"%PDF"):
        raise ValueError("PDF images are not supported. Add an SVG or PNG")
    elif re.match(rb"\s*(?:\xef\xbb\xbf)?\s*<", data[:64]):
        kind, size = ".svg", svg_size(data)
    else:
        raise ValueError("expected a PNG, JPEG or SVG image")
    if not all(0 < side <= IMAGE_SIDE for side in size):
        raise ValueError(f"each image side must be 1 to {IMAGE_SIDE}")
    return kind, size


def read(path, limit):
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    with os.fdopen(fd, "rb") as file:
        info = os.fstat(fd)
        if not stat.S_ISREG(info.st_mode):
            raise ValueError("expected a regular file")
        if info.st_size > limit:
            raise ValueError(f"larger than {limit // MIB} MiB")
        data = file.read(limit + 1)
        if len(data) > limit:
            raise ValueError(f"larger than {limit // MIB} MiB")
        return data


def symbol(name):
    """Name an asset the way Xcode does: brand-primary becomes brandPrimary, HeroImage becomes hero."""
    words = re.findall(r"[^\W_]+", name)
    text = words[0] + "".join(w[0].upper() + w[1:] for w in words[1:]) if words else ""
    if (short := re.sub(r"(?:Color|Image)$", "", text)) and short != text:
        text = short
    if not text:
        return None
    if text[0].isupper():
        run = re.match(r"[A-Z]+", text)[0] if text[0].isascii() else text[0]
        size = len(run) if len(run) == 1 or len(run) == len(text) or not text[len(run)].islower() else len(run) - 1
        text = text[:size].lower() + text[size:]
    return f"_{text}" if text[0].isdigit() else text


class Catalogs:
    def __init__(self, out, dark, pdf=False):
        self.out = out
        self.dark = dark
        self.pdf = pdf
        self.colors, self.images = {}, {}
        self.problems = {"color": {}, "image": {}}

    def json(self, directory):
        file = directory / "Contents.json"
        try:
            data = json.loads(read(file, CATALOG_LIMIT).decode("utf-8-sig"))
        except FileNotFoundError:
            return {}
        except (ValueError, RecursionError) as error:
            raise ValueError(f"Contents.json is not usable: {error}") from None
        if not isinstance(data, dict):
            raise ValueError("Contents.json is not usable: expected an object")
        return data

    def walk(self, directory, prefix=""):
        for path in sorted(directory.iterdir()):
            if path.is_symlink():
                raise ValueError(f"symlink in resources: {path}")
            if not path.is_dir():
                continue
            name = prefix + path.stem
            kind = {".colorset": "color", ".imageset": "image", ".symbolset": "image"}.get(path.suffix)
            if not path.suffix or not kind and not path.suffix.endswith("set"):
                inside = prefix
                try:
                    if self.json(path).get("properties", {}).get("provides-namespace") is True:
                        inside = f"{prefix}{path.name}/"
                except (AttributeError, OSError, ValueError):
                    pass
                self.walk(path, inside)
            elif kind:
                known = self.colors if kind == "color" else self.images
                if name in known or name in self.problems[kind]:
                    continue
                try:
                    known[name] = getattr(self, kind)(path)
                except (OSError, ValueError, KeyError, TypeError, AttributeError) as error:
                    self.problems[kind][name] = describe(error)

    def pair(self, light, dark):
        """One value for light and dark mode, written as light|dark if they differ, unless the run is fixed to one mode."""
        if self.dark is not None:
            return dark if self.dark else light
        return light if light == dark else f"{light}|{dark}"

    def choose(self, entries, key, dark=False):
        """Pick the iPhone or universal variant for light or dark mode."""
        best = None
        for entry in entries:
            idiom = entry.get("idiom", "universal")
            looks = {a["appearance"]: a["value"] for a in entry.get("appearances", [])}
            if key not in entry or idiom not in ("universal", "iphone") or looks.keys() - {"luminosity"}:
                continue
            look = looks.get("luminosity")
            if look not in (None, "dark" if dark else "light"):
                continue
            scale = {"3x": 3, "2x": 2}.get(entry.get("scale"), 1)
            rank = look is not None, idiom == "iphone", entry.get("display-gamut", "sRGB") == "sRGB", scale
            if best is None or rank > best[0]:
                best = rank, entry, scale
        return best and best[1:]

    def color(self, directory):
        entries = self.json(directory).get("colors", [])
        found = [self.choose(entries, "color", dark) for dark in (False, True)]
        if any(found):
            return self.pair(*[color_value((own or other)[0]["color"], dark) for own, other, dark in
                          ((found[0], found[1], False), (found[1], found[0], True))])
        if directory.stem == "AccentColor":
            return "blue"
        raise ValueError("no color is set for iPhone")

    def image(self, directory):
        data = self.json(directory)
        if directory.suffix == ".symbolset":
            entry, _ = self.choose(data.get("symbols", []), "filename") or [None, None]
            if not entry:
                raise ValueError("no symbol file is set for iPhone")
            return self.picture(custom_symbol(self.content(directory, entry)), 1, True)
        found = [self.choose(data.get("images", []), "filename", dark) for dark in (False, True)]
        light, dark = [self.variant(directory, data, own or other) for own, other in (found, found[::-1])] if any(found) else (None, None)
        if not light:
            raise ValueError("no image file is set for iPhone")
        return {**(dark if self.dark else light), "file": self.pair(light["file"], dark["file"])}

    def content(self, directory, entry):
        name = entry["filename"]
        if not isinstance(name, str) or not name or "/" in name or name in (".", "..") or min(name) < " ":
            raise ValueError(f"unsafe file name {name!r}")
        return read(directory / name, FILE_LIMIT)

    def variant(self, directory, data, found):
        entry, scale = found
        template = data.get("properties", {}).get("template-rendering-intent") == "template"
        content = self.content(directory, entry)
        if self.pdf and content.startswith(b"%PDF-"):
            return {"file": self.store(content, ".pdf"), "scale": scale, "template": template}
        return self.picture(content, scale, template)

    def store(self, data, suffix):
        file = hashlib.sha256(data).hexdigest()[:24] + suffix
        store = self.out / "vphone-assets"
        store.mkdir(exist_ok=True)
        (store / file).write_bytes(data)
        return file

    def picture(self, data, scale, template=False):
        suffix, (width, height) = image_info(data)
        file = self.store(data, suffix)
        if suffix == ".svg":
            scale = 1
        return {"file": file, "width": width / scale, "height": height / scale, "template": template}

    def loose(self, name, data):
        """Image("photo") also finds photo.png in the bundle. Other types need their extension."""
        stem, _, suffix = name.rpartition(".")
        if "/" in name or suffix.lower() not in ("png", "jpg", "jpeg"):
            return
        base, _, scale = stem.rpartition("@")
        scale = {"2x": 2, "3x": 3}.get(scale, 1)
        base = base if scale > 1 else stem
        names = [f"{base}.{suffix}", *([base] if suffix.lower() == "png" else [])]
        if all(n in self.images and self.images[n].get("scale", 9) >= scale for n in names):
            return
        try:
            picture = {**self.picture(data, scale), "scale": scale}
        except ValueError as error:
            for n in names:
                self.problems["image"].setdefault(n, describe(error))
            return
        for n in names:
            if self.images.get(n, {}).get("scale", 9 if n in self.images else 0) < scale:
                self.images[n] = picture


def describe(error):
    if isinstance(error, FileNotFoundError):
        return f"missing file {Path(error.filename).name}"
    if isinstance(error, OSError):
        return error.strerror or "cannot read the file"
    if isinstance(error, KeyError):
        return f"Contents.json has no {error}"
    if isinstance(error, (TypeError, AttributeError)):
        return "Contents.json has an unexpected value"
    return str(error)[:300]


ESCAPE = re.compile(r'\\(?:U([0-9a-fA-F]{4})|([0-7]{1,3})|(.))', re.S)
LANGUAGE_FOLDERS = re.compile(r'\.localizations\b|"\.?lproj"')  # Code that lists the app's languages or opens one's folder.
TOKEN = re.compile(r'\s+|//[^\n]*|/\*.*?\*/|("(?:[^"\\]|\\.)*"|[\w.$/:-]+)|([=;])', re.S)


def parse_strings(data):
    """Read a .strings file, either Apple's text form or a property list."""
    if data.startswith((b"bplist00", b"<?xml")):
        table = plistlib.loads(data)
        if not isinstance(table, dict):
            raise ValueError("expected a dictionary of strings")
        return {str(k): v for k, v in table.items() if isinstance(v, str)}
    encoding = "utf-16" if data.startswith((b"\xff\xfe", b"\xfe\xff")) else "utf-8-sig"
    text = data.decode(encoding)

    def value(token):
        if not token.startswith('"'):
            return token
        plain = {"n": "\n", "t": "\t", "r": "\r"}
        body = ESCAPE.sub(
            lambda m: chr(int(m[1], 16)) if m[1] else chr(int(m[2], 8)) if m[2] else plain.get(m[3], m[3]), token[1:-1]
        )
        return body.encode("utf-16", "surrogatepass").decode("utf-16", "replace")

    tokens, pos = [], 0
    while pos < len(text):
        match = TOKEN.match(text, pos)
        if not match:
            raise ValueError(f"syntax error on line {text.count(chr(10), 0, pos) + 1}")
        if match[1] or match[2]:
            tokens.append((match[1] or match[2], bool(match[1]), pos))
        pos = match.end()
    table, i = {}, 0
    while i < len(tokens):
        shape = [t[0] if not t[1] else "s" for t in tokens[i : i + 4]]
        if shape == ["s", "=", "s", ";"]:
            table[value(tokens[i][0])] = value(tokens[i + 2][0])
            i += 4
        elif shape[:2] == ["s", ";"]:
            table[value(tokens[i][0])] = value(tokens[i][0])
            i += 2
        else:
            raise ValueError(f"syntax error on line {text.count(chr(10), 0, tokens[i][2]) + 1}")
    return table


def parse_plurals(data):
    """Read a .stringsdict file's plural rules."""
    table = {}
    for key, entry in plistlib.loads(data).items():
        counts = {}
        for name, rule in entry.items():
            if isinstance(rule, dict) and rule.get("NSStringFormatSpecTypeKey") == "NSStringPluralRuleType":
                forms = {k: v for k, v in rule.items() if k in ("zero", "one", "two", "few", "many", "other")}
                counts[name] = {"specifier": rule.get("NSStringFormatValueTypeKey", "d"), "forms": forms}
        table[key] = {"format": entry["NSStringLocalizedFormatKey"], "counts": counts}
    return table


def catalog_entry(node):
    """Read one language of one string catalog key: text, plural forms or a device variation."""
    if "stringUnit" in node and "substitutions" not in node:
        return node["stringUnit"]["value"]
    variations = node.get("variations", {})
    if "device" in variations:
        devices = variations["device"]
        choice = next((devices[k] for k in ("iphone", "other") if k in devices), None)
        return catalog_entry(choice) if choice else None
    if "plural" in variations:
        return {"plural": {form: unit["stringUnit"]["value"] for form, unit in variations["plural"].items()}}
    if "stringUnit" in node:
        counts = {}
        for name, item in node["substitutions"].items():
            counts[name] = {
                "argument": item.get("argNum"), "specifier": item.get("formatSpecifier", "lld"),
                "forms": catalog_entry(item)["plural"],
            }
        return {"format": node["stringUnit"]["value"], "counts": counts}
    return None


def language_order(language):
    """Prefer an exact match, then the same language without its region."""
    base = re.split(r"[-_]", language)[0]
    return list(dict.fromkeys([language, language.replace("_", "-"), base]))


class Strings:
    def __init__(self, language, source, folders=False):
        self.wanted = language_order(language)
        self.fallback = ["Base", *language_order(source)]
        self.language = language
        self.tables = {}
        self.folders = {} if folders else None

    def keep(self, language, table, entries):
        """Remember one language's own texts for its .lproj folder. A plural goes before a plain text of the same key."""
        known = self.folders.setdefault(language, {}).setdefault(table, {})
        known.update((k, v) for k, v in entries.items() if v is not None and not (isinstance(v, str) and k in known))

    def add(self, table, entries, rank):
        for key, value in entries.items():
            if value is not None:
                known = self.tables.setdefault(table, {})
                if key not in known or rank < known[key][0]:
                    known[key] = rank, value

    def rank(self, language):
        order = self.wanted + self.fallback
        return order.index(language) if language in order else None

    def file(self, name, data):
        """Add one strings file. Returns False when it belongs to another language."""
        path = Path(name)
        table, suffix = path.stem, path.suffix
        if suffix == ".xcstrings":
            catalog = json.loads(data)
            source = catalog["sourceLanguage"]
            order = list(dict.fromkeys([*self.wanted, source]))
            entries = {}
            for key, item in catalog["strings"].items():
                languages = item.get("localizations", {})
                found = (catalog_entry(languages[code]) for code in order if code in languages)
                entries[key] = next((entry for entry in found if entry is not None), None)
                if self.folders is not None:
                    for code, node in {source: {"stringUnit": {"value": key}}, **languages}.items():
                        self.keep(code, table, {key: catalog_entry(node)})
            self.add(table, entries, 0)
            return True
        parent = path.parent.name
        rank = self.rank(parent.removesuffix(".lproj")) if parent.endswith(".lproj") else len(self.wanted + self.fallback)
        if rank is None and self.folders is None:
            return False
        parsed = parse_strings(data) if suffix == ".strings" else parse_plurals(data)
        if self.folders is not None and parent.endswith(".lproj"):
            self.keep(parent.removesuffix(".lproj"), table, parsed)
        if rank is None:
            return False
        self.add(table, parsed, 2 * rank + (suffix == ".strings"))
        return True

    def write(self, out):
        for language, tables in (self.folders or {}).items():
            folder = out / f"{language}.lproj"
            folder.mkdir()
            self.save(folder, language, {table: entries for table, entries in tables.items() if table != "InfoPlist"})
        return self.save(out, self.language, {t: {k: v for k, (_, v) in e.items()} for t, e in self.tables.items() if t != "InfoPlist"})

    def save(self, out, language, tables):
        if not any(tables.values()):
            return 0
        write_json(out / "vphone-strings.json", {"language": language, "tables": tables})
        for table, entries in tables.items():
            plain = {k: v if isinstance(v, str) else (v.get("plural") or {}).get("other", v.get("format", k))
                     for k, v in entries.items()}
            (out / f"{table}.strings").write_bytes(plistlib.dumps(plain))
        return sum(map(len, tables.values()))


def write_json(path, data):
    path.write_text(json.dumps(data, sort_keys=True, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")


def color_members(text):
    """Static members of an app's Color or matching ShapeStyle extensions."""
    text = re.sub(r'//[^\n]*|/\*.*?\*/|""".*?"""|"(?:\\.|[^"\\\n])*"', " ", text, flags=re.S)
    extensions = r"\bextension\s+(?:SwiftUI\.)?(?:Color\b|ShapeStyle\s+where\s+Self\s*==\s*(?:SwiftUI\.)?Color\b)[^{]*\{"
    depth = 0
    for match in re.finditer(extensions + r"|[{}]|\bstatic\s+(?:let|var)\s+`?(\w+)", text):
        if match[0].startswith("extension"):
            depth = 1
        elif depth:
            if match[0] == "{":
                depth += 1
            elif match[0] == "}":
                depth -= 1
            elif depth == 1:
                yield match[1]


def swift_symbols(catalogs, declared):
    """Declare the names Xcode generates, such as Color(.brand) and Image(.logo)."""
    lines = []

    def emit(kind, names):
        tree = {}
        for name in sorted(names):
            *groups, leaf = name.split("/")
            node = tree
            for group in groups:
                part = symbol(group)
                node = node.setdefault((part[:1].upper() + part[1:]) if part else "_", {})
            if part := symbol(leaf):
                node.setdefault(part, name)

        def write(node, pad):
            for part, value in node.items():
                quoted = f"`{part}`" if part in KEYWORDS else part
                if isinstance(value, dict):
                    lines.append(f"{pad}nonisolated enum {quoted} {{")
                    write(value, pad + "    ")
                    lines.append(f"{pad}}}")
                else:
                    text = json.dumps(value, ensure_ascii=False)
                    lines.append(f"{pad}nonisolated static let {quoted} = {kind}(name: {text})")

        lines.append(f"extension {kind} {{")
        write(tree, "    ")
        lines.append("}")
        return tree

    colors = emit("ColorResource", [*catalogs.colors, *catalogs.problems["color"]])
    images = emit("ImageResource", [*catalogs.images, *catalogs.problems["image"]])
    for kind in ("Color", "ShapeStyle where Self == Color"):
        lines.append(f"extension {kind} {{")
        for part, value in colors.items():
            if isinstance(value, str) and part not in SWIFTUI_COLORS and part not in declared:
                lines.append(f"    nonisolated static var `{part}`: Color {{ Color(.{part}) }}")
        lines.append("}")
    # Only an app that uses UIKit gets the module. `Color(.name)` still means the resource.
    lines += ["#if canImport(UIKit)", "import UIKit"]
    for kind, resource, names in (("UIColor", "ColorResource", colors), ("UIImage", "ImageResource", images)):
        lines.append(f"extension {kind} {{")
        for part, value in names.items():
            if isinstance(value, str) and part not in declared and not (names is colors and part in SWIFTUI_COLORS):
                lines.append(f"    @_disfavoredOverload static var `{part}`: {kind} {{ {kind}(resource: {resource}.`{part}`) }}")
        lines.append("}")
    lines.append("#endif")
    return "\n".join(["import SwiftUI", *lines]) + "\n"


def save_fonts(bundle, names, wanted, sources):
    """Keep the app's own fonts where drawings find them, if its code names any. Returns why some were left out."""
    names = [name for name in names if wanted is None or name in wanted]
    if not names or not any(OWN_FONT.search(path.read_text(encoding="utf-8", errors="replace")) for path in sources):
        return []
    known, skipped = {}, []
    store = bundle / "vphone-assets"
    store.mkdir(exist_ok=True)
    for name in names:
        data = (bundle / name).read_bytes()
        try:
            face = appfont.Face(data)
        except ValueError as error:
            skipped.append(f"{name}: {error}")
            continue
        file = hashlib.sha256(data).hexdigest()[:24] + name[-4:].lower()
        (store / file).write_bytes(data)
        known[face.name] = face.entry(file)
    write_json(store / appfont.LIST, known)
    return skipped


def compile_resources(entries, out, *, language="en", source="en", dark=None, info=None, fonts=None, sources=(), pdf=False, accent=None):
    """Write out/bundle, the files beside the executable, and out/AssetSymbols.swift. Report what was left out.
    `fonts` names the font files that Info.plist lists. Without an Info.plist, every font file counts.
    `accent` names the color that controls without a tint are drawn in."""
    bundle = out / "bundle"
    bundle.mkdir(parents=True)
    folders = any(LANGUAGE_FOLDERS.search(path.read_text(encoding="utf-8", errors="replace")) for path in sources)
    catalogs, strings = Catalogs(bundle, dark, pdf), Strings(language, source, folders)
    skipped, loose, seen, total, models = [], [], {}, 0, 0
    if len(entries) > COUNT_LIMIT:
        raise ValueError(f"More than {COUNT_LIMIT} resource files")
    for path, name in entries:
        if path.suffix == ".xcassets":
            catalogs.walk(path)
            continue
        if path.suffix in MODELS:
            if any(part.is_symlink() for part in path.rglob("*")):
                raise ValueError(f"symlink in resources: {path}")
            shutil.copytree(path, out / "models" / path.name)
            models += 1
            continue
        if name.split("/")[0] in OWN_FILES:
            raise ValueError(f"Rename the resource {name}. The host uses this name.")
        try:
            data = read(path, TEXT_LIMIT if path.suffix in (".strings", ".stringsdict", ".xcstrings") else FILE_LIMIT)
        except (OSError, ValueError) as error:
            skipped.append(f"{name}: {describe(error)}")
            continue
        total += len(data)
        if total > TOTAL_LIMIT:
            raise ValueError(f"Resources exceed {TOTAL_LIMIT // MIB} MiB")
        if path.suffix in (".strings", ".stringsdict", ".xcstrings"):
            try:
                strings.file(name, data)
            except (ValueError, KeyError, TypeError, AttributeError, RecursionError, plistlib.InvalidFileException) as error:
                raise ValueError(f"Cannot read {name}: {error}") from None
            continue
        rank = 0
        if ".lproj/" in name:
            localization, name = name.split(".lproj/", 1)
            rank = strings.rank(localization)
            if rank is None:
                continue
        if name in seen and (rank == seen[name][1]):
            raise ValueError(f"Two resources are named {name}: {seen[name][0]} and {path}")
        if name in seen and rank > seen[name][1]:
            continue
        seen[name] = path, rank
        target = bundle / name
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(data)
        loose.append((name, data)) if path.suffix.lower() in (".png", ".jpg", ".jpeg") else None
    for name, data in loose:
        catalogs.loose(name, data)
    skipped += save_fonts(bundle, [name for name in seen if name.lower().endswith((".ttf", ".otf"))], fonts, sources)
    if info and "Info.plist" not in seen:
        (bundle / "Info.plist").write_bytes(plistlib.dumps(info))
    if catalogs.colors.get(accent, "blue") != "blue":
        (bundle / "vphone-accent").write_text(catalogs.colors[accent])
    problems = {kind: found for kind, found in catalogs.problems.items() if found}
    if catalogs.colors or catalogs.images or problems:
        write_json(bundle / "vphone-assets.json",
                   {"colors": catalogs.colors, "images": catalogs.images, "problems": catalogs.problems})
        declared = {name for p in sources for name in color_members(p.read_text(encoding="utf-8", errors="replace"))}
        (out / "AssetSymbols.swift").write_text(swift_symbols(catalogs, declared), encoding="utf-8")
    skipped += [f"{kind} {name}: {why}" for kind, found in problems.items() for name, why in found.items()]
    return {
        "files": len(seen), **({"models": models} if models else {}), "colors": len(catalogs.colors), "images": len(catalogs.images),
        "strings": strings.write(bundle), "skipped": skipped,
    }
