"""Draw an approximate, vertically fitting SVG from a Swift host frame."""

import re
import unicodedata
from functools import lru_cache
from html import escape
from pathlib import Path

import text as fonts


@lru_cache(maxsize=1)
def app_fonts(folder, load=None):
    """Share one set of font bytes across drawings of a build. Packs without fonts don't carry the reader."""
    if not Path(__file__).with_name("appfont.py").is_file():
        return None
    from appfont import Typefaces

    return Typefaces(folder, load)


class Palette(dict):
    """Named colors, those names with an opacity such as red@80, #rrggbb or #rrggbbaa values, and light|dark pairs of these."""

    def __init__(self, colors, dark=False):
        super().__init__(colors)
        self.dark = dark

    def __contains__(self, color):
        if "|" in color:
            light, _, dark = color.partition("|")
            return "|" not in dark and light in self and dark in self
        name, faded, alpha = color.partition("@")
        return super().__contains__(name) and (not faded or ALPHA.fullmatch(alpha) is not None) or HEX.fullmatch(color) is not None

    def __missing__(self, color):
        if color not in self:
            raise KeyError(color)
        if "|" in color:
            return self[color.split("|")[self.dark]]
        name, faded, alpha = color.partition("@")
        if not faded:
            return color
        return fade(self[name], int(alpha, 16) / 255)


@lru_cache(4096)
def fade(color, opacity):
    """A #rgb, #rrggbb or #rrggbbaa color with its opacity multiplied."""
    if len(color) == 4:
        color = "#" + "".join(2 * c for c in color[1:])
    alpha = round(int(color[7:] or "ff", 16) * opacity)
    return color[:7] + ("" if alpha == 255 else f"{alpha:02x}")


ALPHA = re.compile(r"[0-9a-f]{2}")
HEX = re.compile(r"#[0-9a-f]{6}(?:[0-9a-f]{2})?")
IMAGE_FILE = re.compile(r"[0-9a-f]{24}\.(?:png|jpg|svg)")
COLORS = Palette({
    "primary": "#182e28",
    "secondary": "#596b65",
    "green": "#14634a",
    "indigo": "#4846a9",
    "blue": "#075fc1",
    "red": "#bf3f26",
    "purple": "#773d93",
    "orange": "#ed8029",
    "mint": "#bcebcf",
    "yellow": "#ffda75",
    "white": "#fff",
    "black": "#000",
    "gray": "#8e8e93",
    "accentColor": "#14634a",
    "teal": "#1d7f8c",
    "cyan": "#1a86b0",
    "pink": "#c72c5b",
    "brown": "#8a6a45",
    "clear": "#00000000",
    "background": "#fff",
    "groupBox": "#f2f2f7",
})
SIZES = {
    "caption": 12,
    "subheadline": 14,
    "body": 16,
    "headline": 17,
    "caption2": 11,
    "footnote": 13,
    "callout": 15,
    "title3": 20,
    "title2": 22,
    "title": 27,
    "largeTitle": 32,
}
PHONE_COLORS = Palette({
    # Apple's own values in light mode, from the ColorValues recording in swiftui-reference.
    **COLORS,
    "primary": "#000",
    "secondary": "#3c3c4399",
    "green": "#34c759",
    "indigo": "#6155f5",
    "blue": "#0088ff",
    "red": "#ff383c",
    "orange": "#ff8d28",
    "purple": "#cb30e0",
    "mint": "#00c8b3",
    "yellow": "#ffcc00",
    "accentColor": "#0088ff",
    "teal": "#00c3d0",
    "cyan": "#00c0e8",
    "pink": "#ff2d55",
    "brown": "#ac7f5e",
})
PHONE_TYPE = {
    "caption": (12, 15),
    "subheadline": (15, 20),
    "body": (17, 22),
    "headline": (17, 22),
    "caption2": (11, 13),
    "footnote": (13, 18),
    "callout": (16, 21),
    "title3": (20, 25),
    "title2": (22, 28),
    "title": (28, 34),
    "largeTitle": (34, 41),
}
FAMILIES = {"serif": "'Source Serif 4', Liberation Serif, serif", "rounded": "ui-rounded, Inter, sans-serif", "monospaced": "Liberation Mono, monospace"}
DISCLOSURE_WIDTH = 24
DARK_SURFACES = {"primary", "secondary", "indigo", "black"}
CUSTOM_LINK_KEYS = {
    "style", "background", "labelBackground", "value", "border", "symbol", "frameWidth", "frameHeight"
}
POINTS = {
    "topLeading": (0, 0), "top": (0.5, 0), "topTrailing": (1, 0),
    "leading": (0, 0.5), "center": (0.5, 0.5), "trailing": (1, 0.5),
    "bottomLeading": (0, 1), "bottom": (0.5, 1), "bottomTrailing": (1, 1),
}


def is_dark(color):
    if color is None:
        return False
    color = color.partition("|")[0]
    if not color.startswith("#"):
        name, _, alpha = color.partition("@")
        return name in DARK_SURFACES and int(alpha or "ff", 16) >= 128
    if int(color[7:] or "ff", 16) < 128:
        return False
    red, green, blue = (int(color[i : i + 2], 16) for i in (1, 3, 5))
    return 0.299 * red + 0.587 * green + 0.114 * blue < 128


def valid_gradient(g):
    return (
        isinstance(g, dict) and g.keys() == {"startPoint", "endPoint", "colors"}
        and all(isinstance(g[k], str) and g[k] in POINTS for k in ("startPoint", "endPoint"))
        and g["startPoint"] != g["endPoint"]
        and isinstance(g["colors"], list) and 2 <= len(g["colors"]) <= 16
        and all(isinstance(c, str) and c in COLORS for c in g["colors"])
    )


def linear_gradient(g, index, palette):
    x1, y1 = POINTS[g["startPoint"]]
    x2, y2 = POINTS[g["endPoint"]]
    colors = g["colors"]
    stops = "".join(
        f'<stop offset="{i / (len(colors) - 1):g}" stop-color="{palette[c]}"/>' for i, c in enumerate(colors)
    )
    return (
        f'<linearGradient id="g{index}" x1="{x1}" y1="{y1}" x2="{x2}" y2="{y2}">'
        f'{stops}</linearGradient>'
    )


def font_weight(node, default=400):
    """The weight that the app chose, or that of the font. `.bold()` keeps a font that is heavier."""
    if "weight" in node:
        return node["weight"]
    own = node.get("fontWeight", 600 if node.get("font") == "headline" else default)
    return max(own, 700) if node.get("bold") else own


def typeface(node):
    family = FAMILIES.get(node.get("fontDesign"))
    if family and node.get("italic"):
        family = family.removeprefix("'Source Serif 4', ")
    return (f' font-family="{family}"' if family else "") + (' font-style="italic"' if node.get("italic") else "")


def phone_width(node):
    kind = node["kind"]
    if kind == "back":
        return 44
    size, line = PHONE_TYPE[node.get("font", "body")]
    if "fontSize" in node:
        size = node["fontSize"]
        line = size * 1.3
    weight = font_weight(node)
    font = fonts.Font(size, weight, node.get("fontDesign", "default"), node.get("italic", False))
    node.update(size=size, line=line, type=font, weight=weight)
    inset = 0
    if kind == "button" and "labelBackground" not in node and ("style" in node or "value" in node):
        inset = 12
    if kind == "field" and "textFieldStyle" in node:
        inset = 8
    node["inset"] = inset
    width = fonts.up(fonts.width(node["label"], font))
    if (
        kind == "button"
        and node.get("navigationLink")
        and not node.keys() & CUSTOM_LINK_KEYS
    ):
        node["disclosure"] = True
        width += DISCLOSURE_WIDTH
    if kind == "toggle":
        width += 70
    if "symbol" in node:
        box = node["symbol"]
        return box["width"] + (8 + width if "value" in node else 0)
    if kind == "button" and "value" in node:
        width += 16 + 14 * text_width(node["value"])
    return max(44 if kind != "text" else 0, width + 2 * inset)


def has_navigation_bar(node):
    if node.get("navigationBar") not in ("inline", "large") or node["kind"] != "column":
        return False
    children = node["children"]
    if not children or children[0]["kind"] != "row":
        return False
    kinds = [item["kind"] for item in children[0]["children"]]
    return kinds in (["button", "spacer"], ["text", "spacer"], ["button", "text", "spacer"])


def navigation_content(node):
    if "children" not in node:
        return node
    children = [navigation_content(child) for child in node["children"]]
    if not node.get("navigationList"):
        return {**node, "children": children}
    rows = {
        "kind": "column",
        "alignment": "leading",
        "maxWidth": "infinity",
        "padding": 36,
        "gap": 32,
        "children": children,
    }
    return {**node, "children": [rows], "flex": True}


def phone_navigation(stack):
    bar, *content = stack["children"]
    items = bar["children"][:-1]
    controls = []
    if items[0]["kind"] == "button":
        controls.append({**items.pop(0), "kind": "back"})
    toolbar = {"kind": "row", "children": controls, "gap": 0, "maxWidth": "infinity", "minHeight": 52}
    header = [toolbar]
    if items and stack["navigationBar"] == "inline":
        controls.append({**items[0], "maxWidth": "infinity"})
        if len(controls) == 2:
            controls.append({"kind": "spacer", "padding": 22})
    else:
        controls.append({"kind": "spacer"})
        if items:
            header.append({**items[0], "font": "largeTitle"})
    body = {
        "kind": "column",
        "children": [navigation_content(node) for node in content],
        "alignment": stack["alignment"],
        "gap": stack["gap"],
    }
    return {
        **stack,
        "gap": 0,
        "children": [
            {"kind": "column", "children": header, "alignment": "leading", "gap": 12, "padding": 16},
            {"kind": "overlay", "children": [body], "flex": True},
        ],
    }


@lru_cache(maxsize=256)
def text_width(label):
    return sum(0.34 if c in " i.,l!I" else 0.69 for c in label)


def measure(node, parent, phone, gradients):
    kind = node["kind"]
    pad = node.get("padding", 0)
    if "font" not in node:
        node.update((key, parent[key]) for key in ("fontSize", "fontWeight", "fontDesign", "italic") if key in parent)
    if phone and not (node.get("navigationList") and node.get("flex")):
        node["surface"] = parent.get("background", parent.get("surface"))
    for key in ("font", "bold", "foreground", "tint", "style"):
        if key in parent:
            node.setdefault(key, parent[key])
    if node.get("tint") == "automatic":
        del node["tint"]
    if parent.get("disabled"):
        node["disabled"] = True
    if kind == "overlay":
        if "gradient" in node:
            if not valid_gradient(node["gradient"]):
                raise ValueError("Invalid linear gradient")
            node["gradientIndex"] = len(gradients)
            colors = node["gradient"]["colors"]
            node["surface"] = colors[len(colors) // 2]
            gradients.append(linear_gradient(node["gradient"], len(gradients), PHONE_COLORS if phone else COLORS))
        (child,) = node["children"]
        measure(child, node, phone, gradients)
        w, h = child["w"], child["h"]
    elif kind in ("row", "column"):
        children = node["children"]
        for child in children:
            measure(child, node, phone, gradients)
        gap = node.get("gap", 0) * max(0, len(children) - 1)
        width = [c["w"] for c in children]
        height = [c["h"] for c in children]
        if kind == "row":
            w, h = sum(width) + gap, max(height, default=0)
        else:
            w, h = max(width, default=0), sum(height) + gap
    elif kind == "spacer":
        w = h = 0
    elif kind == "divider":
        w, h = 0, 1
    else:
        label = node.get("value") if kind == "field" else None
        node["label"] = label or node["title"]
        if phone:
            w, h = phone_width(node), 0
        else:
            size = node.get("fontSize", SIZES[node.get("font", "body")])
            w = size * text_width(node["label"])
            h = size * 1.3
            if "symbol" in node:
                box = node["symbol"]
                w = box["width"] + (8 + w if "value" in node else 0)
                h = max(h, box["height"])
            elif kind == "button" and "value" in node:
                w += 16 + 14 * text_width(node["value"])
            if "labelBackground" in node:
                w, h = max(w, 44 - 2 * pad), max(h, 44 - 2 * pad)
            elif kind != "text":
                w = max(w + (66 if kind == "toggle" else 32), 44)
                h = max(h + 16, 44)
    if phone:
        node["fill"] = "frameWidth" not in node and (
            kind in ("field", "toggle", "divider", "overlay")
            or "disclosure" in node
            or (kind == "button" and "value" in node)
            or node.get("maxWidth") == "infinity"
            or any(c["fill"] or (kind == "row" and c["kind"] == "spacer") for c in node.get("children", []))
        )
    node["w"] = node.get("frameWidth", w + pad * 2)
    node["h"] = node.get("frameHeight", h + pad * 2)
    if not phone and "maxHeight" in node:
        limit_height(node)


def limit_height(node):
    if node["h"] > node["maxHeight"]:
        node["overflow"] = node["h"] - node["maxHeight"]
        node["h"] = node["maxHeight"]


def row_widths(children, room):
    widths = [c["w"] for c in children]
    extra = room - sum(widths)
    if extra < 0:
        for index, i in enumerate(sorted(range(len(widths)), key=widths.__getitem__)):
            widths[i] = min(widths[i], room / (len(widths) - index))
            room -= widths[i]
    else:
        flexible = [i for i, c in enumerate(children) if c["fill"]]
        for i in flexible:
            widths[i] += extra / len(flexible)
    return widths


def has_disclosure(node):
    return node.get("disclosure") or any(has_disclosure(child) for child in node.get("children", ()))


def fit(node, width):
    kind = node["kind"]
    node["w"] = width
    pad = min(width / 2, node.get("padding", 0))
    width -= 2 * pad
    if kind == "overlay":
        (child,) = node["children"]
        fit(child, width if child["fill"] else min(width, child["w"]))
        h = child["h"]
        node["springs"] = [child] if child.get("springs") else []
    elif kind in ("column", "row"):
        children = node["children"]
        if (
            node.get("navigationList")
            and node.get("flex")
            and "background" not in node
            and has_disclosure(node)
        ):
            node["grouped"] = True
            children[0]["gap"] = 26
        gap = max(0, len(children) - 1) * node["gap"]
        if kind == "row":
            for child, w in zip(children, row_widths(children, max(0, width - gap))):
                fit(child, w)
            h = max(node.get("minHeight", 0), max((c["h"] for c in children), default=0))
        else:
            for child in children:
                fit(child, width if child["fill"] else min(width, child["w"]))
            h = sum(c["h"] for c in children) + gap
            node["springs"] = [
                c
                for c in children
                if c["kind"] == "spacer" or c.get("springs") or (c.get("flex") and "frameHeight" not in c)
            ]
    elif kind == "back":
        h = 44
    elif kind == "spacer":
        h = 0
    elif kind == "divider":
        h = 0.5
    else:
        room = width - 2 * node["inset"] - (70 if kind == "toggle" else 0)
        if node.get("disclosure") and width >= 46:
            node["gutter"] = DISCLOSURE_WIDTH
            room -= DISCLOSURE_WIDTH
        if "frameHeight" in node and kind != "field":
            node["lines"] = [node["label"]]
        else:
            node["lines"] = fonts.lines(node["label"], max(node["size"], room), node["type"], 1 if kind == "field" else None)
        h = len(node["lines"]) * node["line"]
        if "symbol" in node:
            h = max(h if "value" in node else 0, node["symbol"]["height"])
        elif "labelBackground" in node:
            h = max(h, 44 - 2 * pad)
        elif kind == "button" and "value" in node:
            h = max(44, node["line"] + 12)
        elif node["inset"]:
            h += 12
        elif kind == "toggle":
            h = max(h, 28)
    node["h"] = node.get("frameHeight", h + 2 * pad)
    if "frameHeight" in node:
        node.pop("springs", None)
    if "maxHeight" in node:
        limit_height(node)


def expand(node, extra):
    if "maxHeight" in node:
        extra = min(extra, node["maxHeight"] - node["h"])
    node["h"] += extra
    springs = node.get("springs", [])
    for child in springs:
        expand(child, extra / len(springs))


def rect(x, y, w, h, color, radius=0, shadow=0):
    effect = ""
    if shadow > 0:
        effect = f' filter="drop-shadow(0px 2px {min(16, shadow):g}px rgba(0,0,0,0.3))"'
    return f'<rect x="{x:g}" y="{y:g}" width="{w:g}" height="{h:g}" rx="{radius:g}" fill="{color}"{effect}/>'


def background(node, key, palette, x, y, width, h):
    return rect(x, y, width, h, palette[node[key]], node.get("radius", 0), node.get("shadowRadius", 0))


def printable(label):
    """The label for SVG. Spaces of any width stay, and so do characters without a shape, such as those that join emoji."""
    if not label.isprintable():
        label = label.replace("\r", "")
        label = "".join(c if c.isprintable() or unicodedata.category(c) in ("Zs", "Cf") else "\ufffd" for c in label)
    return escape(label)


def symbol_label(title, symbol, x, y, width, size, color):
    room = max(2, width - 40)
    value_width = min(room * 0.55, 14 * text_width(symbol))

    def span(text, at, anchor, weight, font, available):
        fit = ""
        if text_width(text) * font > available:
            fit = f' textLength="{available:g}" lengthAdjust="spacingAndGlyphs"'
        return (
            f'<tspan x="{at:g}" text-anchor="{anchor}" font-size="{font}" '
            f'font-weight="{weight}"{fit}>{printable(text)}</tspan>'
        )

    return (
        f'<text y="{y:g}" fill="{color}">'
        + span(title, x + 14, "start", 700, size, room - value_width)
        + span(symbol, x + width - 14, "end", 400, 14, value_width)
        + "</text>"
    )


def name_tag(name, cx, cy, w, h):
    parts = name.split(".") if 6 < len(name) <= 64 else [name]
    lines = [s + "." for s in parts[:-1]] + parts[-1:]
    em = 0.9 * min(w / max(1, max(map(len, lines))) / 0.61, h / len(lines))
    if len(lines) == 1:
        return f'x="{cx:g}" y="{cy + 0.35 * em:g}" font-size="{em:g}"'
    xs, ys = [], []
    for row, line in enumerate(lines):
        for col in range(len(line)):
            xs.append(f"{cx + (col - (len(line) - 1) / 2) * 0.61 * em:g}")
            ys.append(f"{cy + (row - (len(lines) - 1) / 2 + 0.35) * em:g}")
    return f'x="{" ".join(xs)}" y="{" ".join(ys)}" font-size="{em:g}"'


def image_tag(box, x, y, w, h, color):
    """Draw an asset. The run keeps its file in assets/, next to the numbered folders."""
    file = box["file"].partition("|")[0]
    if not IMAGE_FILE.fullmatch(file):
        raise ValueError("Invalid image file")
    fit = {"fill": "xMidYMid slice", "stretch": "none"}.get(box.get("fit"), "xMidYMid meet")
    tint = ""
    if box.get("template"):
        name = f"tint-{color[1:]}"
        tint = f' filter="url(#{name})"'
    tag = (
        f'<image href="../assets/{file}" x="{x:g}" y="{y:g}" width="{w:g}" height="{h:g}" '
        f'preserveAspectRatio="{fit}"{tint}/>'
    )
    if tint:
        tag = (
            f'<filter id="{name}"><feFlood flood-color="{color}"/>'
            f'<feComposite operator="in" in2="SourceAlpha"/></filter>{tag}'
        )
    return tag


def sized_symbol(node, x, y, width, h, emit, phone):
    palette = PHONE_COLORS if phone else COLORS
    box = node["symbol"]
    size = node["size"] if phone else node.get("fontSize", SIZES[node.get("font", "body")])
    color = palette[node.get("foreground", "primary")]
    if node["kind"] == "button":
        dim = ' opacity=".5"' if node.get("disabled") else ""
        emit(f'<g data-hit="{x:g} {y:g} {width:g} {h:g}"{dim}>')
        if "labelBackground" in node:
            emit(background(node, "labelBackground", palette, x, y, width, h))
    center = y + h / 2
    w, height = min(width, box["width"]), min(h, box["height"])
    label = node["title"] if "value" in node else ""
    gap = min(8, width - w) if label else 0
    natural = size * text_width(label)
    title_width = min(width - w - gap, natural)
    left = x + (width - w - gap - title_width) / 2
    sx = left if box["leading"] else left + title_width + gap
    multi = box["mode"] == "multicolor"
    name = node.get("value", node["title"])
    ink = COLORS["indigo"] if multi else COLORS["primary"]
    if "file" in box:
        ink = "none"
        tint = node.get("foreground", node.get("tint", "blue") if node["kind"] == "button" else "primary")
        emit(image_tag(box, sx, center - height / 2, w, height, palette[tint]))
    else:
        fill = palette["yellow"] if multi else "#edf1ef"
        plate = rect(sx, center - height / 2, w, height, fill, min(w, height) / 5)
        emit(plate.replace("<rect", f'<rect data-symbol="{printable(name)}"', 1))
    position = name_tag(name, sx + w / 2, center, w, height)
    symbol = f'{position} fill="{ink}" font-family="monospace" text-anchor="middle"'
    if label:
        tx = left + (w + gap if box["leading"] else 0)
        fit = f' textLength="{title_width:g}" lengthAdjust="spacingAndGlyphs"' if title_width < natural else ""
        title = f'<tspan x="{tx:g}" y="{center + size * 0.35:g}"{fit}>{printable(label)}</tspan>'
        tag = f'<tspan {symbol}>{printable(name)}</tspan>'
        parts = tag + title if box["leading"] else title + tag
        emit(f'<text fill="{color}" font-size="{size}" font-weight="{font_weight(node)}">{parts}</text>')
    else:
        emit(f'<text {symbol}>{printable(name)}</text>')
    if node["kind"] == "button":
        emit("</g>")


def phone_label(node, x, y, width, h, margin, emit, frame):
    if node["kind"] == "back":
        cx, cy = x + width / 2, y + h / 2
        opacity = ".45" if node.get("disabled") else "1"
        emit(
            f'<g data-hit="{x:g} {y:g} {width:g} {h:g}" opacity="{opacity}">'
            f'<circle cx="{cx:g}" cy="{cy:g}" r="21.5" fill="#fafafa" stroke="#e5e5ea"/>'
            f'<path d="M{cx + 3:g} {cy - 8:g}l-8 8 8 8" fill="none" stroke="#000" '
            'stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round"/>'
            f'<text x="{cx:g}" y="{cy:g}" text-anchor="middle" fill="none">{printable(node["label"])}</text></g>'
        )
        return
    kind, size = node["kind"], node["size"]
    color = PHONE_COLORS[node.get("foreground", "primary")]
    center = y + h / 2
    anchor = "start"
    dim = ""
    if kind != "text":
        hit = max(h, min(44, h + 2 * margin))
        hit_width = width - 2 if node.get("gutter") else width
        if node.get("disabled"):
            if node.get("disclosure"):
                dim = ' opacity=".55"'
            elif kind == "toggle" or "labelBackground" in node:
                dim = ' opacity=".5"'
        box = frame or f"{x:g} {center - hit / 2:g} {hit_width:g} {hit:g}"
        emit(f'<g data-hit="{box}"{dim}>')
    if node.get("disclosure"):
        ink = "white" if is_dark(node.get("surface")) else "primary"
        color = PHONE_COLORS[node.get("foreground", node.get("tint", ink))]
        if node.get("gutter"):
            emit(
                f'<path d="M{x + hit_width - 6:g} {center - 5:g}l5 5 -5 5" fill="none" '
                f'stroke="{PHONE_COLORS[ink]}" stroke-opacity=".36" stroke-width="2" '
                'stroke-linecap="round" stroke-linejoin="round"/>'
            )
            width -= node["gutter"]
    elif kind == "button":
        if "labelBackground" in node:
            emit(background(node, "labelBackground", PHONE_COLORS, x, y, width, h))
        else:
            if not frame or "foreground" not in node:
                color = PHONE_COLORS[node.get("tint", "blue")]
            prominent = node.get("style") == "borderedProminent"
            if node["inset"]:
                fill = color if prominent and not node.get("disabled") else "#76768024"
                emit(rect(x, y, width, h, fill, 12 if "value" in node else h / 2))
                if prominent:
                    color = "#fff"
        if "value" in node:
            if node.get("disabled"):
                color = "#65656b"
            emit(symbol_label(node["label"], node["value"], x, center + size * 0.35, width, size, color))
            emit("</g>")
            return
        anchor, x = "middle", x + width / 2
        if "labelBackground" in node:
            width -= 2 * node.get("padding", 0)
    elif kind == "field":
        if node["inset"]:
            emit(rect(x, y, width, h, "#76768018", 8))
        if not node["value"]:
            color = "#20202880"
        x += node["inset"]
    elif kind == "toggle":
        on = node["value"] == "on"
        tint = PHONE_COLORS[node.get("tint", "green")]
        emit(rect(x + width - 62, center - 14, 62, 28, tint if on else "#30303840", 14))
        emit(rect(x + width - (38 if on else 60), center - 12, 36, 24, "#fff", 12))
        width -= 70
    elif node.get("maxWidth") == "infinity" or "frameWidth" in node:
        anchor, x = "middle", x + width / 2
    if node.get("disabled") and not dim:
        color = "#30303870"
    width = max(1, width - 2 * node["inset"])
    line = node["line"]
    baseline = center - (len(node["lines"]) - 1) * line / 2 + size * 0.35
    spans = []
    for i, text in enumerate(node["lines"]):
        length = min(width, fonts.width(text, node["type"]))
        fit = f' textLength="{length:g}" lengthAdjust="spacingAndGlyphs"'
        spans.append(f'<tspan x="{x:g}" y="{baseline + i * line:g}"{fit}>{printable(text)}</tspan>')
    emit(
        f'<text fill="{color}" font-size="{size}" font-weight="{node["weight"]}" '
        f'text-anchor="{anchor}"{typeface(node)} xml:space="preserve">{"".join(spans)}</text>'
    )
    if kind != "text":
        emit("</g>")


def draw_list(rows, x, y, width, emit):
    pad = min(width / 2, rows["padding"])
    inset = min(16, pad)
    top = max(0, pad - rows["gap"] / 2)
    emit(rect(x + inset, y + top, width - inset * 2, rows["h"] - top * 2, "#fff", 24))
    y += top
    for row in rows["children"][:-1]:
        y += row["h"] + rows["gap"]
        indent = min(row.get("padding", 0), width - pad * 2)
        emit(rect(x + pad + indent, y, width - pad * 2 - indent, 0.5, "#d8d8dc"))


def draw(node, x, y, width, emit, phone=False, margin=0):
    kind, h = node["kind"], node["h"]
    if "border" in node:
        content = node.copy()
        color = (PHONE_COLORS if phone else COLORS)[content.pop("border")]
        draw(content, x, y, width, emit, phone, margin)
        stroke = min(width, h, node["borderWidth"])
        if stroke > 0:
            emit(
                f'<rect x="{x + stroke / 2:g}" y="{y + stroke / 2:g}" width="{width - stroke:g}" '
                f'height="{h - stroke:g}" fill="none" stroke="{color}" stroke-width="{stroke:g}"/>'
            )
        return
    if "overflow" in node:
        y -= node["overflow"] / 2
        h += node["overflow"]
    if "background" in node:
        palette = PHONE_COLORS if phone else COLORS
        emit(background(node, "background", palette, x, y, width, h))
    frame = None
    if "frameWidth" in node or "frameHeight" in node:
        frame = f"{x:g} {y:g} {width:g} {h:g}"
    pad = 0 if "labelBackground" in node else node.get("padding", 0)
    if frame:
        pad = min(pad, width / 2, h / 2)
    if phone:
        pad = min(width / 2, pad)
        margin += pad
    x, y, width, h = x + pad, y + pad, width - pad * 2, h - pad * 2
    if kind == "overlay":
        if "gradient" in node:
            emit(rect(x, y, width, h, f'url(#g{node["gradientIndex"]})'))
        (child,) = node["children"]
        w = min(width, child["w"])
        draw(child, x + (width - w) / 2, y + (h - child["h"]) / 2, w, emit, phone, margin)
    elif kind == "column":
        if phone and node.get("grouped"):
            emit(rect(x, y, width, h, "#f2f2f7"))
        align = {"leading": 0, "center": 0.5, "trailing": 1}[node["alignment"]]
        if "frameHeight" in node:
            children = node["children"]
            y += (h - sum(c["h"] for c in children) - max(0, len(children) - 1) * node["gap"]) / 2
        if phone and node.get("grouped"):
            draw_list(node["children"][0], x, y, width, emit)
        for child in node["children"]:
            w = min(child["w"], width) if phone or child["kind"] == "text" or "frameWidth" in child else width
            draw(child, x + (width - w) * align, y, w, emit, phone, node["gap"] / 2)
            y += child["h"] + node["gap"]
    elif kind == "row":
        children = node["children"]
        room = max(0, width - max(0, len(children) - 1) * node["gap"])
        used = sum(c["w"] for c in children)
        spacers = sum(c["kind"] == "spacer" for c in children)
        if not spacers:
            x += max(0, room - used) / 2
        for child in children:
            w = child["w"] * min(1, room / used) if used else 0
            if child["kind"] == "spacer":
                w = max(0, room - used) / spacers
            offset = (h - child["h"]) / 2
            draw(child, x, y + offset, w, emit, phone, margin + offset)
            x += w + node["gap"]
    elif kind == "divider":
        emit(rect(x, y, width, 0.5, "#c6c6c8") if phone else rect(x, y, width, 1, "#becac4"))
    elif "symbol" in node:
        sized_symbol(node, x, y, width, h, emit, phone)
    elif phone and kind != "spacer":
        phone_label(node, x, y, width, h, margin, emit, frame)
    elif kind != "spacer":
        size = node.get("fontSize", SIZES[node.get("font", "body")])
        color = COLORS[node.get("foreground", "primary")]
        tint = COLORS[node.get("tint", "green")]
        weight = font_weight(node, 700 if kind == "button" else 400)
        anchor = "start"
        if node.get("disabled"):
            emit('<g opacity="0.44">')
        if frame and kind != "text":
            emit(f'<g data-hit="{frame}">')
        if kind == "button":
            if "labelBackground" in node:
                emit(background(node, "labelBackground", COLORS, x, y, width, h))
            elif not frame or "foreground" not in node:
                prominent = node.get("style") == "borderedProminent"
                emit(rect(x, y, width, h, tint if prominent else "#e6eee9", 12))
                color = "#fff" if prominent else tint
            if "value" in node:
                emit(
                    symbol_label(node["label"], node["value"], x, y + h / 2 + size * 0.35, width, size, color)
                )
                if frame:
                    emit("</g>")
                if node.get("disabled"):
                    emit("</g>")
                return
            anchor, x = "middle", x + width / 2
            width -= 2 * node.get("padding", 0) if "labelBackground" in node else 16
        elif kind == "field":
            if not frame or "background" not in node:
                emit(rect(x, y, width, h, "#edf1ef", 10))
                x, width = x + 12, width - 24
            color = color if node["value"] else COLORS["secondary"]
        elif kind == "toggle":
            on = node["value"] == "on"
            emit(rect(x + width - 48, y + h / 2 - 14, 48, 28, tint if on else "#b9c5c1", 14))
            emit(f'<circle cx="{x + width - (14 if on else 34):g}" cy="{y + h / 2:g}" r="11" fill="white"/>')
            width -= 56
        elif "frameWidth" in node:
            anchor, x = "middle", x + width / 2
        fit = ""
        if len(node["label"]) * size * 0.58 > width:
            fit = f' textLength="{max(1, width):g}" lengthAdjust="spacingAndGlyphs"'
        emit(
            f'<text x="{x:g}" y="{y + h / 2 + size * 0.35:g}" fill="{color}" font-size="{size}" '
            f'font-weight="{weight}" text-anchor="{anchor}"{typeface(node)}{fit}>{printable(node["label"])}</text>'
        )
        if frame and kind != "text":
            emit("</g>")
        if node.get("disabled"):
            emit("</g>")


def leaves(tree, disabled=False, taps=False):
    """Every text and control with whether it is disabled, in drawing order. A text that can be tapped counts as a button."""
    for node in tree:
        if node.get("hidden") or node.get("redacted"):
            continue
        blocked = disabled or node.get("disabled", False)
        steps, own = node.get("steps", []), taps or node.get("taps", False)
        count = node.get("labelSteps", 0) if node.get("taps") else len(steps)
        for index, step in reversed([*enumerate(steps)]):
            if step[0] == "behind":
                yield from leaves(step[2], blocked, own if index < count else taps)
        if "children" in node:
            yield from leaves(node["children"], blocked, own)
        elif node["kind"] == "slider" and "parts" in node:
            before, after = node["parts"]
            yield from leaves(before, blocked, own)
            yield node, blocked or node.get("touch") == []
            yield from leaves(after, blocked, own)
        elif "title" in node:
            hears = node.get("touch") and (node["kind"] == "text" or node.get("gesture"))
            disabled_here = node.get("touch") == [] or blocked and not hears
            yield {**node, "kind": "button"} if own and node["kind"] == "text" else node, disabled_here
            if "holdsOthers" in node:
                yield from (leaf for leaf in leaves(node["content"], blocked) if leaf[0]["kind"] != "text")
        for index, step in enumerate(steps):
            if step[0] == "front":
                yield from leaves(step[2], blocked, own if index < count else taps)


def render(tree, *, phone=False, typefaces=None):
    if tree and tree[0].get("ordered"):
        import layout

        return layout.draw(tree, phone=phone, typefaces=typefaces)
    if phone and len(tree) == 1 and has_navigation_bar(tree[0]):
        tree = [phone_navigation(tree[0])]
    root = {"kind": "column", "children": tree, "gap": 8, "alignment": "leading"}
    gradients = []
    measure(root, {}, phone, gradients)
    if phone:
        width, font, paper = 402, "Inter, Liberation Sans, sans-serif", "#fff"
        fit(root, width if root["fill"] else min(width, root["w"]))
        top, bottom = 52, 24
        height = max(874, round(root["h"]) + top + bottom + 1)
        if root["springs"]:
            expand(root, height - top - bottom - root["h"])
        x, y = (width - root["w"]) / 2, (height - bottom + top - root["h"]) / 2
    else:
        width, font, paper = 390, "Inter, DejaVu Sans, sans-serif", "#fffefa"
        height = max(680, round(root["h"]) + 1)
        root["w"], x, y = width, 0, 0
    if len(tree) == 1 and tree[0]["kind"] == "overlay":
        tree[0]["h"] = height
        y = 0
    lines = [
        (
            f'<svg xmlns="http://www.w3.org/2000/svg" width="{width}" height="{height}" '
            f'viewBox="0 0 {width} {height}" font-family="{font}">'
        ),
        rect(0, 0, width, height, paper),
    ]
    if gradients:
        lines.append("<defs>" + "".join(gradients) + "</defs>")
    draw(root, x, y, root["w"], lines.append, phone)
    lines.append("</svg>")
    return "\n".join(lines)


def picture(frame, *, phone=False, typefaces=None):
    """Draw one frame of a trace. A `pump` step can stop between two screens."""
    if "motion" not in frame:
        return render(frame["tree"], phone=phone, typefaces=typefaces)
    import motion

    return motion.draw(frame["motion"], phone=phone, typefaces=typefaces)
