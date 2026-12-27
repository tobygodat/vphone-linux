#!/usr/bin/env python3
"""Fit the correction in fitted.json to recorded widths of whole strings, or say how close it is. Needs numpy to fit.

    python3 fit.py swiftui-reference            # fit to TextStyles and TextSizes, and to TextScripts for other scripts
    python3 fit.py swiftui-reference --check    # how close every text case is, by size

swiftui-reference is a checkout of github.com/tobygodat/swiftui-reference. TextCheck shares no string with the first two.
"""

import json
import re
import sys
from collections import Counter, defaultdict
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
sys.dont_write_bytecode = True

import text
from render import PHONE_TYPE

WEIGHTS = {"ultraLight": 100, "thin": 200, "light": 300, "regular": 400, "medium": 500, "semibold": 600, "bold": 700, "heavy": 800,
           "black": 900}
NAMES = sorted({name for name, *_ in text.SCRIPTS} | {"other"})
OTHER = 0.6
# Where digits, and all serif text, get their own values. In between, the values change evenly.
DIGITS = [22, 24]
SERIF_SIZES = [17, 28]
SCRIPT_FONTS = [text.Font(17), text.Font(17, 600), text.Font(12), text.Font(24)]


def font(code):
    style = re.search(r"\.(" + "|".join(PHONE_TYPE) + r")\b", code)
    size = float(re.search(r"size: ([\d.]+)", code)[1]) if "size:" in code else PHONE_TYPE[style[1]][0]
    weight = re.search(r"weight: \.(\w+)|\.weight\(\.(\w+)", code)
    weight = WEIGHTS[weight[1] or weight[2]] if weight else 600 if style and style[1] == "headline" else 400
    design = re.search(r"design: \.(\w+)", code)
    return text.Font(size, weight, design[1] if design else "default", ".italic()" in code)


def samples(reference, case):
    """Each string of a case with its font, width and height."""
    if case == "TextScripts":
        fonts = SCRIPT_FONTS
    else:
        fonts = [font(code) for code in re.findall(r"Page\(id: \d+, font: (.*), samples", (reference / f"cases/{case}.swift").read_text())]
    steps = json.loads((reference / f"recordings/{case}.main.json").read_text())["steps"]
    return [(style, node["label"], *node["frame"][2:]) for style, step in zip(fonts, steps) for node in step["nodes"]
            if node["kind"] == "text"]


def plain_parts(string, style):
    """The width in the open font, in ems, with the numbers of characters, digits and spaces."""
    font = text.advances(style)
    parts = [font[char] for char in string]
    kerning = sum(before[1][after[2]] for before, after in zip(parts, parts[1:])) / font.font.em
    return sum(part[0] for part in parts) + kerning, len(string), sum(map(str.isdigit, string)), string.count(" ")


def fit(reference):
    import numpy as np

    def solve(rows, wanted):
        return [float(value) for value in np.linalg.lstsq(np.array(rows, float), np.array(wanted), rcond=None)[0]]

    def places(points, at):
        """How much each known point counts at a place between them."""
        return [text.between([(point, float(point == other)) for point in points], at) for other in points]

    def fit_font(chosen, sizes, digits, space):
        """A scale for each weight, a spacing and a value for digits at each given size, and perhaps one value for spaces."""
        weights = sorted({style.weight for style, *_ in chosen})
        rows = []
        for style, string, _ in chosen:
            advance, count, numbers, spaces = plain_parts(string, style)
            rows.append([*(advance * (style.weight == weight) for weight in weights), *(count * part for part in places(sizes, style.size)),
                         *(numbers * part for part in places(digits, style.size)), *([spaces] if space else [])])
        values = iter(round(value, 4) for value in solve(rows, [wide for *_, wide in chosen]))
        named = {key: {f"{place:g}": next(values) for place in at} for key, at in (("scale", weights), ("spacing", sizes), ("digit", digits))}
        return {**named, "space": next(values, 0)}

    known = samples(reference, "TextStyles") + samples(reference, "TextSizes")
    # iOS rounds widths up to a pixel, which adds half of one on average.
    known = [(style, string, (wide - text.PIXEL / 2) / style.size) for style, string, wide, _ in known]
    chosen = {design: [item for item in known if ("italic" if item[0].italic else item[0].design) == design]
              for design in ("default", "italic", "rounded", "serif", "monospaced")}
    data = {"default": fit_font(chosen["default"], sorted({style.size for style, *_ in chosen["default"]}), DIGITS, True),
            "serif": fit_font(chosen["serif"], SERIF_SIZES, SERIF_SIZES[:1], False),
            "designs": {}, "monospaced": 0, "scripts": dict.fromkeys(NAMES, 0), "emoji": {"17": 0}}
    save(data)
    # What the other designs change in the numbers of the default one.
    default = text.fitted()["default"]
    rows, wanted = [], []
    for style, string, wide in chosen["rounded"]:
        advance, count, numbers, spaces = plain_parts(string, style)
        rows.append([advance * text.between(default["scale"], style.weight), count, numbers])
        wanted.append(wide - count * text.between(default["spacing"], style.size) - spaces * default["space"])
    data["designs"]["rounded"] = dict(zip(("scale", "spacing", "digit"), (round(value, 4) for value in solve(rows, wanted))))
    rows = [[len(string)] for _, string, _ in chosen["italic"]]
    wanted = [wide - text.width(string, style._replace(italic=False)) / style.size for style, string, wide in chosen["italic"]]
    data["designs"]["italic"] = {"spacing": round(solve(rows, wanted)[0], 4)}
    data["monospaced"] = round(sum(wide for *_, wide in chosen["monospaced"]) / sum(len(string) for _, string, _ in chosen["monospaced"]), 4)

    left, emoji = defaultdict(list), defaultdict(list)
    for style, string, wide, _ in samples(reference, "TextScripts"):
        lacking = Counter(kind for kind in text.kinds(string) if kind not in ("inter", "mark"))
        pictures = lacking.pop("emoji", 0)
        ems = (wide - text.PIXEL / 2 - text.width(string, style)) / style.size
        if pictures:
            emoji[style.size].append(ems / pictures)
        for name in lacking if len(lacking) == 1 else ():
            left[name].append(ems / lacking[name])
    data["scripts"] = {name: round(sum(left[name]) / len(left[name]), 3) if name in left else OTHER for name in NAMES}
    data["emoji"] = {str(size): round(sum(v) / len(v), 3) for size, v in sorted(emoji.items())}
    save(data)


def save(data):
    (HERE / "fitted.json").write_text(json.dumps(data, indent=1) + "\n")
    text.fitted.cache_clear()
    text.corrected.cache_clear()
    text.edges.cache_clear()


def check(reference):
    for case in ("TextStyles", "TextSizes", "TextCheck", "TextScripts"):
        groups = defaultdict(list)
        for style, string, wide, _ in samples(reference, case):
            error = text.up(text.width(string, style)) - wide
            kind = style.design if style.design != "default" else "italic" if style.italic else \
                "to 22 points" if style.size <= 22 else "above 22 points"
            for name in (kind, "all"):
                groups[name].append((abs(error), abs(error) / wide))
        print(case)
        for name, errors in sorted(groups.items()):
            near = sum(error <= 1 + 1e-9 for error, _ in errors)
            middle = sorted(share for _, share in errors)[len(errors) // 2]
            print(f"  {name:16} {near:4} of {len(errors):4} within 1 point ({near / len(errors):.0%}), median {middle:.2%} off")


if __name__ == "__main__":
    folder = Path(sys.argv[1])
    if "--check" not in sys.argv:
        fit(folder)
    check(folder)
