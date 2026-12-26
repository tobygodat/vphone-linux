"""Draw an approximate, vertically fitting SVG from a Swift host frame."""

from functools import lru_cache
from html import escape

COLORS = {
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
}
SIZES = {
    "caption": 12,
    "subheadline": 14,
    "body": 16,
    "headline": 17,
    "title2": 22,
    "title": 27,
    "largeTitle": 32,
}


@lru_cache(maxsize=256)
def text_width(label):
    return sum(0.34 if c in " i.,l!I" else 0.69 for c in label)


def measure(node, parent):
    kind = node["kind"]
    pad = node.get("padding", 0)
    for key in ("font", "bold", "foreground", "tint", "style"):
        if key in parent:
            node.setdefault(key, parent[key])
    if parent.get("disabled"):
        node["disabled"] = True
    if kind == "overlay":
        child, = node["children"]
        measure(child, node)
        w, h = child["w"], child["h"]
    elif kind in ("row", "column"):
        children = node["children"]
        for child in children:
            measure(child, node)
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
        size = SIZES[node.get("font", "body")]
        label = node.get("value") if kind == "field" else None
        node["label"] = label or node["title"]
        w = size * text_width(node["label"])
        h = size * 1.3
        if kind == "button" and "value" in node:
            w += 16 + 14 * text_width(node["value"])
        if "labelBackground" in node:
            w, h = max(w, 44 - 2 * pad), max(h, 44 - 2 * pad)
        elif kind != "text":
            w = max(w + (66 if kind == "toggle" else 32), 44)
            h = max(h + 16, 44)
    node["w"] = w + pad * 2
    node["h"] = h + pad * 2


def rect(x, y, w, h, color, radius=0, shadow=0):
    effect = ""
    if shadow > 0:
        effect = f' filter="drop-shadow(0px 2px {min(16, shadow):g}px rgba(0,0,0,0.3))"'
    return f'<rect x="{x:g}" y="{y:g}" width="{w:g}" height="{h:g}" rx="{radius:g}" fill="{color}"{effect}/>'


def printable(label):
    if not label.isprintable():
        label = "".join(c if c.isprintable() else "\ufffd" for c in label)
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


def draw(node, x, y, width, emit):
    kind, h = node["kind"], node["h"]
    if "background" in node:
        emit(rect(x, y, width, h, COLORS[node["background"]], node.get("radius", 0), node.get("shadowRadius", 0)))
    pad = 0 if "labelBackground" in node else node.get("padding", 0)
    x, y, width, h = x + pad, y + pad, width - pad * 2, h - pad * 2
    if kind == "overlay":
        child, = node["children"]
        w = min(width, child["w"])
        draw(child, x + (width - w) / 2, y + (h - child["h"]) / 2, w, emit)
    elif kind == "column":
        align = {"leading": 0, "center": 0.5, "trailing": 1}[node["alignment"]]
        for child in node["children"]:
            w = min(child["w"], width) if child["kind"] == "text" else width
            draw(child, x + (width - w) * align, y, w, emit)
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
            draw(child, x, y + (h - child["h"]) / 2, w, emit)
            x += w + node["gap"]
    elif kind == "divider":
        emit(rect(x, y, width, 1, "#becac4"))
    elif kind != "spacer":
        size = SIZES[node.get("font", "body")]
        color = COLORS[node.get("foreground", "primary")]
        tint = COLORS[node.get("tint", "green")]
        weight = 700 if node.get("bold") or node.get("font") == "headline" else 400
        anchor = "start"
        if node.get("disabled"):
            emit('<g opacity="0.44">')
        if kind == "button":
            if "labelBackground" in node:
                emit(rect(x, y, width, h, COLORS[node["labelBackground"]], node.get("radius", 0),
                          node.get("shadowRadius", 0)))
            else:
                prominent = node.get("style") == "borderedProminent"
                emit(rect(x, y, width, h, tint if prominent else "#e6eee9", 12))
                color = "#fff" if prominent else tint
            weight = 700
            if "value" in node:
                emit(symbol_label(node["label"], node["value"], x, y + h / 2 + size * 0.35, width, size, color))
                if node.get("disabled"):
                    emit("</g>")
                return
            anchor, x = "middle", x + width / 2
            width -= 2 * node.get("padding", 0) if "labelBackground" in node else 16
        elif kind == "field":
            emit(rect(x, y, width, h, "#edf1ef", 10))
            color = color if node["value"] else COLORS["secondary"]
            x, width = x + 12, width - 24
        elif kind == "toggle":
            on = node["value"] == "on"
            emit(rect(x + width - 48, y + h / 2 - 14, 48, 28, tint if on else "#b9c5c1", 14))
            emit(f'<circle cx="{x + width - (14 if on else 34):g}" cy="{y + h / 2:g}" r="11" fill="white"/>')
            width -= 56
        fit = ""
        if len(node["label"]) * size * 0.58 > width:
            fit = f' textLength="{max(1, width):g}" lengthAdjust="spacingAndGlyphs"'
        emit(
            f'<text x="{x:g}" y="{y + h / 2 + size * 0.35:g}" fill="{color}" font-size="{size}" '
            f'font-weight="{weight}" text-anchor="{anchor}"{fit}>{printable(node["label"])}</text>'
        )
        if node.get("disabled"):
            emit("</g>")


def render(tree):
    root = {"kind": "column", "children": tree, "gap": 8, "alignment": "leading"}
    measure(root, {})
    height = max(680, round(root["h"]) + 1)
    if len(tree) == 1 and tree[0]["kind"] == "overlay":
        tree[0]["h"] = height
    lines = [
        (
            f'<svg xmlns="http://www.w3.org/2000/svg" width="390" height="{height}" '
            f'viewBox="0 0 390 {height}" font-family="Inter, DejaVu Sans, sans-serif">'
        ),
        rect(0, 0, 390, height, "#fffefa"),
    ]
    draw(root, 0, 0, 390, lines.append)
    lines.append("</svg>")
    return "\n".join(lines)
