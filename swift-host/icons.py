"""Draw a stand-in for each Apple symbol from open icons, in the frame that iOS gives the symbol.

icons/names.txt says which icon stands for which name, and icons/README.md where the icons and the frames come from. An
icon is built on a square of 256 units: a base, then what goes around, across, inside or beside it. A later part can
erase what is under it, with a margin, as in a badge or a slash.
"""

import json
import math
import re
from collections import namedtuple
from functools import lru_cache
from html import escape
from pathlib import Path

HERE = Path(__file__).resolve().parent / "icons"
SIDE = 256
SPAN = SIDE * 2
EVERYWHERE = f'x="{-SIDE / 2:g}" y="{-SIDE / 2:g}" width="{SPAN}" height="{SPAN}"'
# The width of a line in ems, by the weight of the font.
LINE = {100: 0.028, 200: 0.04, 300: 0.06, 400: 0.08, 500: 0.092, 600: 0.106, 700: 0.12, 800: 0.136, 900: 0.152}
FADE = (1, 0.5, 0.25)
SCALES = {"small": 0.797, "medium": 1, "large": 1.286}
# How much wider and higher a symbol gets with the weight, in ems.
GROWTH = {100: -0.057, 200: -0.045, 300: -0.019, 400: 0, 500: 0.016, 600: 0.029, 700: 0.045, 800: 0.07, 900: 0.092}
# The room beside and above a symbol in its frame, on both sides together, in ems. `.resizable()` leaves it out.
ROOM = (0.2, 0.16)
# From the middle of a symbol down to the baseline of the text beside it, in ems: half the height of a capital letter.
DROP = 0.352
# The frame of a symbol that was not recorded, in thirds of a point at 17 points: in a circle or a square, and others.
ENCLOSED, USUAL = (59, 59), (62, 58)
GAP = 14

# Shapes of our own. The dots are solid in every name.
OWN = {
    "circle": ([28, 28, 228, 228], "M28 128a100 100 0 1 0 200 0a100 100 0 1 0-200 0Z"),
    "square": ([36, 36, 220, 220], "M72 36H184a36 36 0 0 1 36 36V184a36 36 0 0 1-36 36H72a36 36 0 0 1-36-36V72a36 36 0 0 1 36-36Z"),
    "app": ([28, 28, 228, 228], "M84 28H172a56 56 0 0 1 56 56V172a56 56 0 0 1-56 56H84a56 56 0 0 1-56-56V84a56 56 0 0 1 56-56Z"),
    "rectangle": ([16, 48, 240, 208], "M44 48H212a28 28 0 0 1 28 28V180a28 28 0 0 1-28 28H44a28 28 0 0 1-28-28V76a28 28 0 0 1 28-28Z"),
    "portrait": ([48, 16, 208, 240], "M76 16H180a28 28 0 0 1 28 28V212a28 28 0 0 1-28 28H76a28 28 0 0 1-28-28V44a28 28 0 0 1 28-28Z"),
    "capsule": ([16, 64, 240, 192], "M80 64H176a64 64 0 0 1 0 128H80a64 64 0 0 1 0-128Z"),
    "oval": ([16, 52, 240, 204], "M16 128a112 76 0 1 0 224 0a112 76 0 1 0-224 0Z"),
    "diamond": ([16, 16, 240, 240], "M140 24L232 116a17 17 0 0 1 0 24L140 232a17 17 0 0 1-24 0L24 140a17 17 0 0 1 0-24L116 24a17 17 0 0 1 24 0Z"),
    "zzz": ([40, 24, 216, 232], "M40 128h84L40 232h84M136 24h80L136 116h80"),
    "dots": ([14, 102, 242, 154], "".join(f"M{x} 128a26 26 0 1 0 52 0a26 26 0 1 0-52 0Z" for x in (14, 102, 190))),
    "dot": ([72, 72, 184, 184], "M72 128a56 56 0 1 0 112 0a56 56 0 1 0-112 0Z"),
}
AROUND = {"circle", "square", "app", "rectangle", "diamond", "octagon", "hexagon", "triangle", "shield", "capsule"}
# Symbols that are solid inside of another shape, even in names without `.fill`.
SOLID = set("""star heart bolt play pause stop backward forward backward.end forward.end person person.2 flame bell bookmark flag tag
location house moon video mic phone envelope drop leaf paperplane lock pin camera car airplane tram bus cart bag trophy crown key
circle square arrowtriangle.right shield cross.case ear hand.raised hand.thumbsup hand.thumbsdown fork.knife book.closed gift eye
speaker suit.heart suit.club suit.diamond suit.spade mappin building.2 creditcard record""".split())
# The layer of each line of an icon with more than one, for symbols that color their parts apart.
LAYERS = {
    "cloud-sun": "222212", "cloud-moon": "21", "cloud-rain": "221", "cloud-snow": "222221", "cloud-lightning": "12",
    "cloud-fog": "2221", "moon-stars": "22221",
}
# Where the middle of an icon's body is, for a symbol inside of it, and how wide that symbol may be.
MIDDLE = {"cloud": (150, 146, 84), "chat": (128, 120, 92), "chat-circle": (128, 128, 92), "file": (128, 156, 76), "shield": (128, 122, 96),
          "heart": (128, 122, 96), "folder-simple": (128, 138, 84), "corners-out": (128, 128, 116), "selection": (128, 128, 96),
          "arrow-clockwise": (124, 132, 84), "arrow-counter-clockwise": (132, 132, 84), "map-pin": (128, 104, 70), "octagon": (128, 128, 100),
          "shield-half": (128, 122, 96), "seal": (128, 128, 92), "circle-dashed": (128, 128, 100), "triangle": (128, 152, 80),
          "warning": (128, 156, 72)}
CLOUD = "white"
# The colors that iOS gives the parts of some symbols in `.multicolor`, as far as Apple documents or shows them.
COLORS = {
    "sun.max": ["yellow"], "sun.min": ["yellow"], "sun.haze": ["yellow"], "sun.horizon": ["yellow"], "sun.dust": ["yellow"],
    "sunrise": ["yellow"], "sunset": ["yellow"], "sparkles": ["yellow"], "star": ["yellow"], "bolt": ["yellow"], "bolt.circle": ["white", "yellow"],
    "cloud": [CLOUD], "cloud.sun": [CLOUD, "yellow"], "cloud.moon": [CLOUD, "yellow"], "cloud.fog": [CLOUD, "gray"],
    "cloud.rain": [CLOUD, "cyan"], "cloud.heavyrain": [CLOUD, "cyan"], "cloud.drizzle": [CLOUD, "cyan"], "cloud.snow": [CLOUD, "cyan"],
    "cloud.sleet": [CLOUD, "cyan"], "cloud.hail": [CLOUD, "cyan"], "cloud.bolt": [CLOUD, "yellow"], "cloud.bolt.rain": [CLOUD, "yellow"],
    "cloud.sun.rain": [CLOUD, "yellow"], "cloud.moon.rain": [CLOUD, "yellow"], "moon": ["yellow"], "moon.stars": ["yellow", "yellow"],
    "drop": ["cyan"], "heart": ["red"], "heart.circle": ["white", "red"], "trash": ["red"], "leaf": ["green"], "flag": ["red"],
    "checkmark.circle": ["white", "green"], "checkmark.seal": ["green"], "xmark.circle": ["white", "red"], "plus.circle": ["white", "green"],
    "minus.circle": ["white", "red"], "exclamationmark.triangle": ["yellow"], "exclamationmark.octagon": ["red"],
    "exclamationmark.circle": ["white", "red"], "bell.badge": [None, "red"], "app.badge": [None, "red"],
}

# `erase` takes away what is under the part: "around" with a margin, "hole" only itself, and then the part itself is
# not drawn unless its layer has a color of its own.
Part = namedtuple("Part", "shapes box scale x y layer erase faint", defaults=(1, 0, 0, 1, None, False))
Frame = namedtuple("Frame", "width height")


@lru_cache(maxsize=1)
def data():
    """The names, icons and frames. A packed worker has those of its app, and no file if the app has no symbols."""
    path = HERE / "icons.json"
    return json.loads(path.read_text()) if path.exists() else {"names": {}, "icons": {}, "sizes": {}}


def fitted(parts, x, y, width, height=None, **change):
    """The parts as one, scaled to fit a box around a point."""
    left, top, right, bottom = box_of(parts)
    scale = min(width / max(right - left, 1), (height or width) / max(bottom - top, 1))
    dx, dy = x - scale * (left + right) / 2, y - scale * (top + bottom) / 2
    return [part._replace(scale=part.scale * scale, x=part.x * scale + dx, y=part.y * scale + dy, **change) for part in parts]


def box_of(parts):
    boxes = [(p.box[0] * p.scale + p.x, p.box[1] * p.scale + p.y, p.box[2] * p.scale + p.x, p.box[3] * p.scale + p.y) for p in parts]
    return [min(b[0] for b in boxes), min(b[1] for b in boxes), max(b[2] for b in boxes), max(b[3] for b in boxes)]


# The names and icons that `build` looked up, for `subset`.
used = set()


def icon(name, solid):
    """The parts of an icon on its own. A shape is a pair of how to paint it and its path."""
    used.add(name)
    if name == "=info":
        return [Part(icon("info", False)[0].shapes[1:], [112, 72, 144, 184])]
    if name == "=halfstar":
        return icon("star-half", True)
    if name == "=half":
        return [*icon("=circle", False), Part([("solid", "M128 28a100 100 0 0 0 0 200Z")], [28, 28, 228, 228])]
    if name.startswith("="):
        box, d = OWN[name[1:]]
        return [Part([("solid" if name in ("=dot", "=dots") else "both" if solid else "line", d)], box)]
    found = data()["icons"].get(name)
    if found is None:
        return None
    lines = [("solid", d[1:]) if d[0] == "." else ("line", d) for d in found["lines"]]
    layers = LAYERS.get(name)
    if layers:
        parts = []
        for layer in "21":
            own = [shape for shape, number in zip(lines, layers) if number == layer]
            if solid:
                own = [("both" if how == "line" and re.search("[aACczZ]", d) else how, d) for how, d in own]
            if own:
                parts.append(Part(own, found["box"], layer=int(layer), erase="around" if solid and layer == "1" and parts else None))
        return parts
    if solid:
        return [Part([("solid", found["fill"])], found["fillBox"])]
    return [Part(lines, found["box"])]


def turned(parts, marks):
    """Mirrored or turned icons keep their paths and get a transform instead."""
    for mark in marks:
        for index, part in enumerate(parts):
            left, top, right, bottom = part.box
            if mark in ("x", "xy"):
                left, right = SIDE - right, SIDE - left
            if mark in ("y", "xy"):
                top, bottom = SIDE - bottom, SIDE - top
            if mark[0] == "r":
                corners = [turn(a, b, int(mark[1:])) for a in (left, right) for b in (top, bottom)]
                (left, right), (top, bottom) = [(min(side), max(side)) for side in zip(*corners)]
            parts[index] = part._replace(shapes=[(how, d, mark) for how, d, *_ in part.shapes], box=[left, top, right, bottom])
    return parts


def turn(x, y, degrees):
    sine, cosine = round(math.sin(math.radians(degrees))), round(math.cos(math.radians(degrees)))
    x, y = x - SIDE / 2, y - SIDE / 2
    return x * cosine - y * sine + SIDE / 2, x * sine + y * cosine + SIDE / 2


TURNS = {"x": f"matrix(-1 0 0 1 {SIDE} 0)", "y": f"matrix(1 0 0-1 0 {SIDE})", "xy": f"rotate(180 {SIDE / 2:g} {SIDE / 2:g})"}
TURN = "rotate(%s 128 128)"
DIGITS = "zero one two three four five six seven eight nine".split()


def digits(text):
    parts, x = [], 0
    for digit in text:
        (part,) = icon(f"number-{DIGITS[int(digit)]}", False)
        left, _, right, _ = part.box
        parts.append(part._replace(x=x - left))
        x += right - left + 34
    return parts


def around(name, inner, solid):
    """A symbol in a circle or another shape. In a solid shape the symbol is a hole, or has the first color."""
    if name in OWN:
        shape = icon("=" + name, solid)
    else:
        shape = icon(name, solid)
    x, y, room = MIDDLE.get(name, (128, 128, 104))
    if name == "rectangle":
        room = 88
    outer = [part._replace(layer=2, faint=solid) for part in shape]
    return outer + fitted(inner, x, y, room, room * 0.92, layer=1, erase="hole" if solid else None)


def slashed(parts):
    left, top, right, bottom = box_of(parts)
    parts = fitted(parts, 128, 128, 200)
    return parts + [Part([("line", "M40 32L216 224")], [40, 32, 216, 224], erase="around")]


def badged(parts, badge):
    """A small symbol at the lower corner, or a dot at the upper one."""
    if badge in ("circle.fill", ""):
        left, top, right, bottom = box_of(parts)
        dot = Part([("solid", OWN["dot"][1])], OWN["dot"][0], layer=2, erase="around")
        return parts + fitted([dot], right - 20, top + 24, 72)
    small = build(badge, True) if badge.endswith(".fill") else build(badge, badge in SOLID)
    if small is None:
        return None
    left, top, right, bottom = box_of(parts)
    return parts + fitted(small, right - 14, bottom - 22, 84, layer=2, erase="around")


def read(value, solid):
    """The parts for a value of names.txt."""
    base, mark, more = value.partition(">")
    base, *marks = base.split("@")
    if mark and more in AROUND and not base.startswith("="):
        return around(more, turned(icon(base, more not in ("square", "rectangle") or solid), marks), solid)
    parts = icon(base, solid)
    if parts is None:
        return None
    parts = turned(parts, marks)
    if more == "/":
        return slashed(parts)
    if more.startswith("+"):
        return badged(parts, more[1:])
    if more:
        name = more.removesuffix(".fill")
        inner = icon(more, more == "=dot") if more.startswith("=") else build(name, more.endswith(".fill") or name in SOLID)
        x, y, room = MIDDLE.get(base, (128, 128, 96))
        return inner and parts + fitted(inner, x, y, room, layer=1, erase="hole" if solid and base not in ("corners-out", "selection") else None)
    return parts


@lru_cache(maxsize=512)
def build(name, solid=False):
    """The parts that draw a symbol, or None if there is no icon for the name."""
    used.add(name)
    if name in data()["names"]:
        return read(data()["names"][name], solid)
    if re.fullmatch(r"\d{1,2}", name):
        return digits(name)
    if name.endswith(".fill"):
        return build(name[:-5], True)
    base, _, end = name.rpartition(".")
    if not base:
        return None
    if ".fill." in name and (found := build(name.replace(".fill.", ".", 1), True)):
        return found
    if end in AROUND:
        inner = build(base, base in SOLID)
        return inner and around(end, inner, solid)
    if end == "slash":
        parts = build(base, solid)
        return parts and slashed(parts)
    base, mark, badge = name.partition(".badge")
    if mark:
        parts = build(base, solid)
        return parts and badged(parts, badge[1:])
    return None


def has(name):
    return build(name) is not None


def lacking(name):
    """Whether iOS is known to have no symbol with this name. It then draws nothing, in a frame without a size."""
    return data()["sizes"].get(name) == [0, 0]


def varied(name, variant):
    """The name with a `.symbolVariant`. Each ending counts only if iOS has a symbol with exactly that name, or is likely to:
    most symbols have a form in a circle, and most of those a solid one."""
    for ending in sorted(variant.split("."), key=("none", "slash", "circle", "square", "rectangle", "fill").index):
        known = data()["sizes"].get(f"{name}.{ending}")
        likely = ending == "circle" and ".fill" not in name or ending == "fill" and name.endswith(".circle")
        if any(known) if known else likely and has(f"{name}.{ending}"):
            name = f"{name}.{ending}"
    return name


def paths(part, width, how=None, color=None):
    """The part's own drawing. `how` replaces the paint of every path, for the shape that a mask erases."""
    lines = []
    for paint, d, *mark in part.shapes:
        look = {"line": ' fill="none"', "solid": ' stroke="none"', "both": ""}[paint]
        if how == "around":
            look = {"line": ' fill="none"'}.get(paint, "")
        turning = f' transform="{TURNS.get(mark[0]) or TURN % mark[0][1:]}"' if mark else ""
        lines.append(f'<path d="{d}"{look}{turning}/>')
    place = "" if (part.scale, part.x, part.y) == (1, 0, 0) else f' transform="matrix({part.scale:.4g} 0 0 {part.scale:.4g} {part.x:.4g} {part.y:.4g})"'
    margin = 2 * GAP if how == "around" else 0
    return f'<g{place}{color or ""} stroke-width="{(width + margin) / part.scale:.4g}">{"".join(lines)}</g>'


def drawing(name, box, em, weight, colors, fades, label, stretch=1):
    """The SVG of a symbol in its frame. `colors` has one color, or one for each layer. `label` makes a new id. A picture
    that lost its proportions is `stretch` times too wide."""
    parts = build(name)
    left, top, right, bottom = box_of(parts)
    x, y, w, h = box
    w /= stretch
    line = LINE[weight] * em
    # Half a line lies outside of the box around the lines' middles.
    edge = line if any(how != "solid" for part in parts for how, *_ in part.shapes) else 0
    wide, high = right - left, bottom - top
    scale = min((w - edge) / wide if wide > 1 else math.inf, (h - edge) / high if high > 1 else math.inf)
    if scale <= 0 or scale == math.inf:
        scale = min(w, h) / SIDE
    width = line / scale
    layered = len(colors) > 1 or len(fades) > 1
    done = ""
    for part in parts:
        color = colors[min(part.layer, len(colors)) - 1]
        fade = fades[min(part.layer + part.faint, len(fades)) - 1]
        if part.erase and done and not (part.erase == "hole" and layered):
            mask = label()
            shape = paths(part, width, part.erase, ' fill="#000" stroke="#000"')
            done = (f'<mask id="{mask}" maskUnits="userSpaceOnUse" {EVERYWHERE}><rect {EVERYWHERE} fill="#fff"/>'
                    f'{shape}</mask><g mask="url(#{mask})">{done}</g>')
            if part.erase == "hole":
                continue
        look = f' fill="{color[0]}" stroke="{color[0]}"'
        if color[1] * fade < 1:
            look += f' opacity="{color[1] * fade:.3g}"'
        done += paths(part, width, None, look)
    dx, dy = x + stretch * (w / 2 - scale * (left + right) / 2), y + h / 2 - scale * (top + bottom) / 2
    return (f'<g transform="matrix({scale * stretch:.4g} 0 0 {scale:.4g} {dx:.5g} {dy:.5g})" stroke-linecap="round" stroke-linejoin="round">'
            f'{done}</g>')


def named(node, env):
    return varied(node["title"], env.get("symbolVariant", "none"))


def size(node, env, font, resizable=False):
    """The frame that iOS gives a symbol, by the font around it. A resizable one has less room around it."""
    name = named(node, env)
    if lacking(name):
        return 0, 0
    sizes = data()["sizes"]
    frame = sizes.get(name) or sizes.get(name.removesuffix(".fill")) or (ENCLOSED if re.search(r"\.(circle|square)\b", name) else USUAL)
    scale = font.size * SCALES[env.get("symbolScale", "medium")]
    less = ROOM if resizable else (0, 0)
    return tuple(round(max(side / 51 + GROWTH[font.weight] - room, 0.05) * scale * 3) / 3 for side, room in zip(frame, less))


def within(node, env, font, box):
    """The part of a symbol's frame that iOS fills, and reports as the place of the image."""
    width, height = size(node, env, font, True)
    return box._replace(x=box.x + (box.w - width) / 2, y=box.y + (box.h - height) / 2, w=width, h=height)


def draw(canvas, node, env, box):
    """Draw a symbol on the canvas, unless there is no icon for its name."""
    name = named(node, env)
    if lacking(name):
        canvas.lines.append(f'<text data-missing="{escape(node["title"])}" x="{box.x:g}" y="{box.y:g}" fill="none">{escape(node["title"])}</text>')
        return True
    if box.w <= 0 or box.h <= 0:
        return True
    if not has(name):
        return False
    font = canvas.type(env)
    weight, stretch = font.weight, 1
    em = font.size * SCALES[env.get("symbolScale", "medium")]
    if "stretch" in node:
        own = size(node, env, font, True)
        em, stretch = em * box.h / own[1], box.w / box.h * own[1] / own[0]
    else:
        box = within(node, env, font, box)
    style = env.get("paint") or {"kind": "color", "color": env.get("foreground", "primary")}
    levels = style.get("levels", ())
    mode = env.get("symbolMode") or ("palette" if levels else "monochrome")
    colors, fades = [canvas.solid(style, env)], (1,)
    if mode == "multicolor":
        found = COLORS.get(name.removesuffix(".fill"))
        colors = [canvas.color(color) if color else colors[0] for color in found] if found else colors
    elif mode in ("palette", "hierarchical") and levels:
        colors += [canvas.solid(level, env) for level in levels]
    elif mode != "monochrome":
        fades = FADE
    gradient = canvas.ink(env, box) if mode == "monochrome" and "stops" in style else ""
    if gradient.startswith("url("):
        mask = canvas.name()
        canvas.lines.append(f'<mask id="{mask}" style="mask-type:alpha" maskUnits="userSpaceOnUse" x="{box.x:g}" y="{box.y:g}" '
                            f'width="{box.w:g}" height="{box.h:g}">{drawing(name, box, em, weight, [("#000", 1)], (1,), canvas.name, stretch)}</mask>'
                            f'<rect x="{box.x:g}" y="{box.y:g}" width="{box.w:g}" height="{box.h:g}" fill="{gradient}" mask="url(#{mask})"/>')
    else:
        canvas.lines.append(drawing(name, box, em, weight, [split(color) for color in colors], fades, canvas.name, stretch))
    # Text that nobody sees, because the preview page and checks of a drawing look for a symbol by its name.
    canvas.lines.append(f'<text x="{box.x + box.w / 2:g}" y="{box.y + box.h / 2:g}" text-anchor="middle" fill="none">{escape(node["title"])}</text>')
    return True


def split(color):
    """A color without its opacity, and the opacity. Lines that cross must not show through each other."""
    return color[:7], int(color[7:9] or "ff", 16) / 255


def subset(texts):
    """The part of icons.json for an app, from its sources and data files, or None if it names no symbol.

    A name can be put together when the app runs, so every word in a string or a `case` counts, whatever it is for.
    """
    words = set()
    for text in texts:
        strings = re.findall(r'"(?:\\.|[^"\\\n])*"', text) + re.findall(r"\bcase\b[^\n:]*", text)
        words.update(word for string in strings for word in re.findall(r"[a-z0-9]+(?:\.[a-z0-9]+)*", string))
        if re.search(r"\)\.(circle|square)", text):
            words.update(map(str, range(10)))
    build.cache_clear()
    used.clear()
    found = {word for word in words if len(word) < 80 and build(word)}
    if not found:
        return None
    every, bases = data(), {base(word) for word in found}
    if any("symbolVariant" in text for text in texts):
        for name in every["names"]:
            if base(name) in bases:
                build(name)
    result = {"names": {name: value for name, value in every["names"].items() if name in used},
              "icons": {name: value for name, value in every["icons"].items() if name in used},
              "sizes": {name: value for name, value in every.get("sizes", {}).items() if base(name) in bases}}
    build.cache_clear()
    return json.dumps(result, separators=(",", ":")) + "\n"


def base(name):
    """The name without the endings that a variant can add."""
    return re.sub(r"(\.(fill|circle|square|rectangle|slash))+$", "", name)
