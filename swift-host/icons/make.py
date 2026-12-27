#!/usr/bin/env python3
"""Make icons.json from names.txt and a pinned copy of the Phosphor icons. Needs fonttools.

    curl -fsSLO https://github.com/phosphor-icons/core/archive/2b75f3ad12b420c9504ef05df8d2564a28f8500e.tar.gz
    python3 make.py 2b75f3ad12b420c9504ef05df8d2564a28f8500e.tar.gz

Nothing here comes from Apple's artwork. frames.txt holds the frame sizes that iOS gives to whole symbols in a case of ours.
"""

import hashlib
import json
import math
import re
import sys
import tarfile
import xml.etree.ElementTree as ET
from pathlib import Path

from fontTools.misc.transform import Transform
from fontTools.pens.boundsPen import BoundsPen
from fontTools.pens.svgPathPen import SVGPathPen
from fontTools.pens.transformPen import TransformPen
from fontTools.svgLib.path import parse_path
from fontTools.svgLib.path.shapes import PathBuilder

HERE = Path(__file__).resolve().parent
SOURCE = "4a185fb04ed708d95cf0eca463bd6e1e56042dde087d130b3b60bb58d8e497c5"
# Mirrored icons and icons inside others are named with these marks in names.txt.
MARK = re.compile(r"[@>]")


def names():
    """Each symbol name with its icon, from names.txt."""
    lines = (HERE / "names.txt").read_text().splitlines()
    return dict(line.split(" ") for line in lines if line and not line.startswith("#"))


def frames():
    lines = (HERE / "frames.txt").read_text().splitlines()
    rows = (line.split(" ") for line in lines if line and not line.startswith("#"))
    return {name: [int(width), int(height)] for name, width, height in rows}


def short(text):
    """The numbers of a path with at most one decimal, which is finer than a pixel of a phone at any size an app uses."""
    text = re.sub(r"-?\d*\.\d+", lambda m: f"{float(m[0]):.1f}".removesuffix(".0"), text)
    return re.sub(r"(?<![\d.])(-?)0\.", r"\1.", text).replace("-0 ", "0 ").replace(" -", "-").replace(",-", "-")


def number(value):
    return f"{float(value):g}"


def path(element):
    """A shape as the `d` of a path. Arcs stay arcs, unless the shape is turned."""
    get = lambda key: number(element.get(key, 0))  # noqa: E731
    tag = element.tag.split("}")[1]
    if turn := element.attrib.pop("transform", None):
        matrix = Transform()
        for kind, values in re.findall(r"(\w+)\(([^)]*)\)", turn):
            values = [float(v) for v in re.split(r"[ ,]+", values.strip())]
            if kind == "rotate":
                x, y = values[1:] or (0, 0)
                matrix = matrix.translate(x, y).rotate(math.radians(values[0])).translate(-x, -y)
            else:
                matrix = {"translate": matrix.translate, "matrix": lambda *v: matrix.transform(v)}[kind](*values)
        pen = SVGPathPen(None)
        parse_path(path(element), TransformPen(pen, matrix))
        return pen.getCommands()
    if tag == "path":
        return element.get("d")
    if tag == "line":
        return f"M{get('x1')} {get('y1')}L{get('x2')} {get('y2')}"
    if tag in ("polyline", "polygon"):
        points = re.findall(r"-?[\d.]+", element.get("points"))
        pairs = [f"{x} {y}" for x, y in zip(points[::2], points[1::2])]
        return f"M{pairs[0]}L{' '.join(pairs[1:])}" + ("Z" if tag == "polygon" else "")
    if tag in ("circle", "ellipse"):
        across, down = (get("r"),) * 2 if tag == "circle" else (get("rx"), get("ry"))
        x, wide = float(get("cx")) - float(across), 2 * float(across)
        return f"M{x:g} {get('cy')}a{across} {down} 0 1 0 {wide:g} 0a{across} {down} 0 1 0 {-wide:g} 0Z"
    builder = PathBuilder()
    builder.add_path_from_element(element)
    return builder.paths[0]


def bounds(paths):
    pen = BoundsPen(None)
    for d in paths:
        parse_path(d, pen)
    return [round(v, 1) for v in pen.bounds]


def shapes(data):
    """The paths of one icon. A dot marks one that is solid rather than a line."""
    result = []
    for element in ET.fromstring(data).iter():
        tag = element.tag.split("}")[1]
        if tag in ("svg", "g") or tag == "rect" and element.get("width") == "256" and element.get("height") == "256":
            continue
        result.append(("" if element.get("stroke") else ".") + path(element))
    return result


def main(archive):
    table = names()
    wanted = sorted({MARK.split(value)[0] for value in table.values() if not value.startswith("=")} | {"info", "star-half"} | {
        f"number-{n}" for n in "zero one two three four five six seven eight nine".split()})
    with tarfile.open(archive) as files:
        source = {member.name.split("/", 1)[1]: files.extractfile(member).read() for member in files
                  if member.isfile() and re.search(r"/raw/(regular|fill)/|/LICENSE$", member.name)}
    digest = hashlib.sha256(b"".join(source[name] for name in sorted(source))).hexdigest()
    if digest != SOURCE:
        raise SystemExit(f"These are not the pinned icons: {digest}")
    icons = {}
    for name in wanted:
        lines, solid = shapes(source[f"raw/regular/{name}.svg"]), shapes(source[f"raw/fill/{name}-fill.svg"])
        fill = "".join(d.lstrip(".") for d in solid)
        icons[name] = {"box": bounds(d.lstrip(".") for d in lines), "lines": [short(d) for d in lines],
                       "fillBox": bounds([fill]), "fill": short(fill)}
    (HERE / "LICENSE.txt").write_bytes(source["LICENSE"])
    text = json.dumps({"names": table, "icons": icons, "sizes": frames()}, separators=(",", ":"))
    (HERE / "icons.json").write_text(text.replace('},"', '},\n"') + "\n")
    print(len(table), "names,", len(icons), "icons,", len(text), "bytes")


if __name__ == "__main__":
    main(*sys.argv[1:])
