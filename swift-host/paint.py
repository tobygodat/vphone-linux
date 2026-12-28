"""Outlines, gradients and styles for `layout.py`: what a shape's path is and what fills it."""

import math

from render import fade

CURVE = 0.5522847498
FADE = {1: 1, 2: 0.5, 3: 0.25, 4: 0.18, 5: 0.18}
LABELS = {1: "primary", 2: "secondary", 3: "#3c3c434d", 4: "#3c3c432e", 5: "#3c3c4316"}
SHAPES = {"rectangle", "rounded", "circle", "capsule", "ellipse", "uneven", "path", "container"}
KINDS = {
    "material": {"material", "color"},
    "color": {"color"}, "soft": {"color"}, "level": {"level"}, "tint": set(),
    "linear": {"stops", "from", "to"}, "radial": {"stops", "center", "radii"},
    "elliptical": {"stops", "center", "radii"}, "angular": {"stops", "center", "angles"},
    "mesh": {"grid", "points", "colors", "ground", "smooth"},
}
DETAILS = {"shape", "radius", "corners", "cornerSize", "inset", "trim", "stroke", "even", "path", "outer", "made"}
MARKS = {"M": 2, "L": 2, "Q": 4, "C": 6, "Z": 0}


def channels(color):
    color = fade(color, 1)
    return [int(color[i:i + 2] or "ff", 16) for i in (1, 3, 5, 7)]


def lab(color):
    """A color in OKLab, where SwiftUI mixes the colors of a gradient."""
    red, green, blue = [c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4 for c in (v / 255 for v in channels(color)[:3])]
    l, m, s = ((a * red + b * green + c * blue) ** (1 / 3) for a, b, c in (
        (0.4122214708, 0.5363325363, 0.0514459929), (0.2119034982, 0.6806995451, 0.1073969566),
        (0.0883024619, 0.2817188376, 0.6299787005)))
    return (0.2104542553 * l + 0.793617785 * m - 0.0040720468 * s, 1.9779984951 * l - 2.428592205 * m + 0.4505937099 * s,
            0.0259040371 * l + 0.7827717662 * m - 0.808675766 * s)


def unlab(l, a, b):
    l, m, s = (v ** 3 for v in (l + 0.3963377774 * a + 0.2158037573 * b, l - 0.1055613458 * a - 0.0638541728 * b,
                                l - 0.0894841775 * a - 1.291485548 * b))
    values = (4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s, -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
              -0.0041960863 * l - 0.7034186147 * m + 1.707614701 * s)
    return [min(255, max(0, round(255 * (12.92 * v if v <= 0.0031308 else 1.055 * v ** (1 / 2.4) - 0.055)))) for v in values]


def mix(a, b, share):
    """A color between two others. Color weighs as much as it is opaque, so red to clear stays red."""
    first, last = channels(a)[3], channels(b)[3]
    alpha = first + (last - first) * share
    if not alpha:
        return (a if share < 0.5 else b)[:7] + "00"
    mixed = [(p * first * (1 - share) + q * last * share) / alpha for p, q in zip(lab(a), lab(b))]
    return "#%02x%02x%02x%02x" % (*unlab(*mixed), round(alpha))


def corners(shape, x, y, w, h):
    """Radii of the top left, top right, bottom right and bottom left corners, across and down."""
    kind = shape["shape"]
    if kind == "uneven":
        radii = [(r, r) for r in shape["corners"]]
    else:
        across, down = shape.get("cornerSize", (min(shape.get("radius", 0), w / 2, h / 2),) * 2)
        if kind in ("circle", "ellipse"):
            across, down = w / 2, h / 2
        elif kind == "capsule":
            across = down = min(w, h) / 2
        radii = [(across, down)] * 4
    if kind == "rectangle":
        radii = [(0, 0)] * 4
    return [(max(0, min(a, w / 2)), max(0, min(d, h / 2))) for a, d in radii]


def outline(shape, box):
    """The path as lines and curves, clockwise. Trimming and dashes start where Apple's path starts."""
    x, y, w, h = box
    inset = shape.get("inset", 0)
    if shape["shape"] == "circle":
        x, y, w, h = x + (w - min(w, h)) / 2, y + (h - min(w, h)) / 2, min(w, h), min(w, h)
    x, y, w, h = x + inset, y + inset, max(0, w - 2 * inset), max(0, h - 2 * inset)
    if inset and shape.get("radius"):
        shape = {**shape, "radius": max(0, shape["radius"] - inset)}
    tl, tr, br, bl = corners(shape, x, y, w, h)
    r, b, k = x + w, y + h, 1 - CURVE
    if shape["shape"] == "rectangle":
        points = [(x, y), (r, y), (r, b), (x, b), (x, y)]
        return [pair for pair in zip(points, points[1:])]
    middle = (r, y + h / 2)
    parts = [
        (middle, (r, b - br[1])),
        ((r, b - br[1]), (r, b - br[1] * k), (r - br[0] * k, b), (r - br[0], b)),
        ((r - br[0], b), (x + bl[0], b)),
        ((x + bl[0], b), (x + bl[0] * k, b), (x, b - bl[1] * k), (x, b - bl[1])),
        ((x, b - bl[1]), (x, y + tl[1])),
        ((x, y + tl[1]), (x, y + tl[1] * k), (x + tl[0] * k, y), (x + tl[0], y)),
        ((x + tl[0], y), (r - tr[0], y)),
        ((r - tr[0], y), (r - tr[0] * k, y), (r, y + tr[1] * k), (r, y + tr[1])),
        ((r, y + tr[1]), middle),
    ]
    return [part for part in parts if part[0] != part[-1]]


def drawn(elements, x, y):
    """The parts of an app's own path as lines and curves, and whether each part is closed."""
    parts, start, at = [], (0, 0), (0, 0)
    for mark, *numbers in elements:
        points = [(x + a, y + b) for a, b in zip(numbers[::2], numbers[1::2])]
        if mark == "M":
            start = at = points[0]
            parts.append(([], False))
            continue
        if mark == "Z":
            if parts and at != start:
                parts[-1][0].append((at, start))
            if parts:
                parts[-1] = parts[-1][0], True
            at = start
            continue
        if mark == "Q":
            handle, end = points
            points = [tuple(a + (b - a) * 2 / 3 for a, b in zip(side, handle)) for side in (at, end)] + [end]
        parts[-1][0].append((at, *points))
        at = points[-1]
    return [(lines, closed) for lines, closed in parts if lines]


def point(part, t):
    points = list(part)
    while len(points) > 1:
        points = [(a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t) for a, b in zip(points, points[1:])]
    return points[0]


def cut(part, start, end):
    """The piece of a line or curve between two positions along it."""
    if len(part) == 2:
        return point(part, start), point(part, end)

    def blossom(*ts):
        points = list(part)
        for t in ts:
            points = [(a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t) for a, b in zip(points, points[1:])]
        return points[0]

    return blossom(start, start, start), blossom(start, start, end), blossom(start, end, end), blossom(end, end, end)


def trim(parts, start, end):
    """The share of a path from start to end, by length."""
    tables = []
    for part in parts:
        spots = [point(part, i / 24) for i in range(25)] if len(part) == 4 else [part[0], part[1]]
        lengths = [0]
        for a, b in zip(spots, spots[1:]):
            lengths.append(lengths[-1] + math.dist(a, b))
        tables.append(lengths)
    total = sum(table[-1] for table in tables)

    def position(table, length):
        for i, (a, b) in enumerate(zip(table, table[1:])):
            if length <= b:
                return (i + (length - a) / (b - a or 1)) / (len(table) - 1)
        return 1

    pieces, at = [], 0
    for part, table in zip(parts, tables):
        low, high = max(0, start * total - at), min(table[-1], end * total - at)
        if high > low:
            pieces.append(cut(part, position(table, low), position(table, high)))
        at += table[-1]
    return pieces


def path(shape, box):
    """The `d` of a shape's path."""
    subpaths = drawn(shape["path"], box[0], box[1]) if shape["shape"] == "path" else [(outline(shape, box), True)]
    # Dashes go on along the last side only if the path has that side and does not end with Z.
    whole = not any(shape.get("stroke", [0, 0, 0, ()])[3])
    if "trim" in shape and shape["trim"] != [0, 1]:
        kept = trim([part for parts, _ in subpaths for part in parts], *shape["trim"])
        subpaths, starts = [], {parts[0][0] for parts, _ in subpaths if parts}
        for part in kept:
            if not subpaths or subpaths[-1][0][-1][-1] != part[0] or shape["shape"] == "path" and part[0] in starts:
                subpaths.append(([], False))
            subpaths[-1][0].append(part)
    text = []
    for parts, closed in subpaths:
        if not parts:
            continue
        text.append(f"M{parts[0][0][0]:g} {parts[0][0][1]:g}")
        for part in parts:
            text.append(("L" if len(part) == 2 else "C") + " ".join(f"{x:g} {y:g}" for x, y in part[1:]))
        text.append("Z" if closed and whole else "")
    return "".join(text)


def even(stops):
    """Stops in order: each no earlier than the one before."""
    result, last = [], -math.inf
    for at, color in stops:
        last = max(last, at)
        result.append((last, color))
    return result


def stop_list(stops, place=lambda at: at, flat=False):
    """SVG stops. Many between two colors, because SVG mixes them in another way, unless it is the one of a Canvas."""
    result = []
    for (a, one), (b, two) in zip(stops, stops[1:]):
        result.append((a, one))
        if not flat and b > a and channels(one)[:3] != channels(two)[:3]:
            result += [(a + (b - a) * i / 24, mix(one, two, i / 24)) for i in range(1, 24)]
    result.append(stops[-1])
    return "".join(f'<stop offset="{place(at):g}" stop-color="{color}"/>' for at, color in result)


def color_at(stops, at, flat=False):
    before = after = stops[0]
    for stop in stops:
        after = stop
        if stop[0] >= at:
            break
        before = stop
    if after[0] <= at or after[0] <= before[0]:
        return after[1] if after[0] <= at else before[1]
    share = (at - before[0]) / (after[0] - before[0])
    if flat:
        return "#" + "".join(f"{round(a + (b - a) * share):02x}" for a, b in zip(channels(before[1]), channels(after[1])))
    return mix(before[1], after[1], share)


def gradient(paint, stops, name, box, spill=0):
    """An SVG definition for a gradient over this box, or None if it draws nothing.

    What it colors may reach `spill` points outside the box, as a stroke does.
    """
    x, y, w, h = box
    kind = paint["kind"]
    stops, flat = even(stops), paint.get("flat", False)
    if kind == "linear":
        (x1, y1), (x2, y2) = [(x + px * w, y + py * h) for px, py in (paint["from"], paint["to"])]
        if (x1, y1) == (x2, y2):
            return None
        length = math.hypot(x2 - x1, y2 - y1)
        low, high = min(0, stops[0][0]), max(1, stops[-1][0])
        ends = [(x1 + (x2 - x1) * t, y1 + (y2 - y1) * t) for t in (low, high)]
        spots = "x1=\"{:g}\" y1=\"{:g}\" x2=\"{:g}\" y2=\"{:g}\"".format(*ends[0], *ends[1])
        return (f'<linearGradient id="{name}" gradientUnits="userSpaceOnUse" {spots}>'
                f'{stop_list(stops, lambda at: (at - low) / (high - low), flat)}</linearGradient>') if length else None
    cx, cy = x + paint["center"][0] * w, y + paint["center"][1] * h
    if kind in ("radial", "elliptical"):
        start, end = paint["radii"]
        if start > end:
            start, end, stops = end, start, [(1 - at, color) for at, color in reversed(stops)]
        across, down = (w, h) if kind == "elliptical" else (1, 1)
        if end <= 0 or not across or not down:
            return None
        return (f'<radialGradient id="{name}" gradientUnits="userSpaceOnUse" cx="0" cy="0" r="{end:g}" '
                f'gradientTransform="translate({cx:g} {cy:g}) scale({across:g} {down:g})">'
                f'{stop_list(stops, lambda at: (start + (end - start) * at) / end, flat)}</radialGradient>')
    first, last = paint["angles"]
    reach = 2 * (w + h + 4 * spill) + 1
    pieces = []
    for step in range(180):
        turn = math.radians(first + 2 * step)
        next_turn = math.radians(first + min(360, 2 * step + 30))
        share = (2 * step + 1) / (last - first) if last > first else 1
        if share > 1:
            share = 1 if 2 * step + 1 < last - first + (360 - (last - first)) / 2 else 0
        ends = [f"{cx + reach * math.cos(a):.6g} {cy + reach * math.sin(a):.6g}" for a in (turn, next_turn)]
        pieces.append(f'<path d="M{cx:g} {cy:g}L{ends[0]}L{ends[1]}z" fill="{color_at(stops, share, flat)}"/>')
    if w <= 0 or h <= 0:
        return None
    x, y, w, h = x - spill, y - spill, w + 2 * spill, h + 2 * spill
    return (f'<pattern id="{name}" patternUnits="userSpaceOnUse" x="{x:g}" y="{y:g}" width="{w:g}" height="{h:g}" '
            f'viewBox="{x:g} {y:g} {w:g} {h:g}">{"".join(pieces)}</pattern>')


def shade_at(paint, stops, box, x, y):
    """The color of a gradient at one point, or None for one that turns."""
    if paint["kind"] == "linear":
        (x1, y1), (x2, y2) = [(box.x + px * box.w, box.y + py * box.h) for px, py in (paint["from"], paint["to"])]
        length = (x2 - x1) ** 2 + (y2 - y1) ** 2
        at = ((x - x1) * (x2 - x1) + (y - y1) * (y2 - y1)) / length if length else 1
    elif paint["kind"] in ("radial", "elliptical"):
        across, down = (box.w or 1, box.h or 1) if paint["kind"] == "elliptical" else (1, 1)
        far = math.hypot((x - box.x - paint["center"][0] * box.w) / across, (y - box.y - paint["center"][1] * box.h) / down)
        start, end = paint["radii"]
        at = (far - start) / (end - start) if end != start else 1
    else:
        return None
    return color_at(even(stops), min(1, max(0, at)))


def real(value, low=-1e6, high=1e6):
    return type(value) in (int, float) and low <= value <= high


def reals(value, count, low=-1e6, high=1e6):
    return isinstance(value, list) and len(value) == count and all(real(v, low, high) for v in value)


def valid_paint(paint, colors, depth=0):
    if not isinstance(paint, dict) or not isinstance(paint.get("kind"), str) or paint["kind"] not in KINDS or depth > 1:
        return False
    kind = paint["kind"]
    if paint.keys() - {"kind", "opacity", "shadow", "levels", "flat"} - ({"tint"} if kind == "material" else set()) != KINDS[kind]:
        return False

    def color(value):
        return isinstance(value, str) and value in colors

    for key, value in paint.items():
        if key == "kind":
            good = True
        elif key in ("color", "ground"):
            good = color(value)
        elif key == "grid":
            good = isinstance(value, list) and len(value) == 2 and all(type(v) is int and 2 <= v <= 64 for v in value)
        elif key == "points":
            grid = paint["grid"]
            good = (isinstance(value, list) and reals(grid, 2) and len(value) == grid[0] * grid[1]
                    and any(all(reals(v, count, -1000, 1000) for v in value) for count in (2, 10)))
        elif key == "colors":
            good = isinstance(value, list) and isinstance(paint["points"], list) and len(value) == len(paint["points"]) and all(map(color, value))
        elif key == "smooth":
            good = type(value) is bool
        elif key == "tint":
            good = value == "tint" or color(value)
        elif key == "material":
            good = value in ("ultraThin", "thin", "regular", "thick", "bar", "glass", "clear")
        elif key == "level":
            good = type(value) is int and value in FADE
        elif key == "flat":
            good = value is True
        elif key == "opacity":
            good = real(value, 0, 1)
        elif key == "shadow":
            good = isinstance(value, list) and len(value) == 4 and color(value[0]) and reals(value[1:], 3) and value[1] >= 0
        elif key == "levels":
            good = isinstance(value, list) and 1 <= len(value) <= 2 and all(valid_paint(v, colors, depth + 1) for v in value)
        elif key == "stops":
            good = isinstance(value, list) and 1 <= len(value) <= 256 and all(
                isinstance(stop, list) and len(stop) == 2 and real(stop[0]) and color(stop[1]) for stop in value)
        else:
            good = reals(value, 2)
        if not good:
            return False
    return True


def valid_detail(key, value):
    """The parts of an outline that `clip` steps and fill nodes share."""
    if key == "shape":
        return isinstance(value, str) and value in SHAPES
    if key == "radius":
        return real(value, 0)
    if key == "corners":
        return reals(value, 4)
    if key == "cornerSize":
        return reals(value, 2)
    if key == "made":
        return reals(value, 2, 0)
    if key == "inset":
        return real(value)
    if key == "trim":
        return reals(value, 2, 0, 1)
    if key == "even":
        return value is True
    if key == "path":
        return (isinstance(value, list) and len(value) <= 100_000 and (not value or value[0][:1] == ["M"]) and all(
            isinstance(part, list) and part and isinstance(part[0], str) and part[0] in MARKS and reals(part[1:], MARKS[part[0]])
            for part in value))
    if key == "outer":
        return isinstance(value, list) and 1 <= len(value) <= 2 and real(value[0], 0) and (len(value) == 1 or valid_detail("stroke", value[1]))
    return (key == "stroke" and isinstance(value, list) and len(value) == 5 and value[0] in ("butt", "round", "square")
            and value[1] in ("miter", "round", "bevel") and real(value[2], 0) and isinstance(value[3], list)
            and len(value[3]) <= 64 and all(real(v, 0) for v in value[3]) and real(value[4]))


def valid_shape(shape):
    return isinstance(shape, dict) and "shape" in shape and shape.keys() <= DETAILS and all(
        valid_detail(key, value) for key, value in shape.items()) and (shape["shape"] != "uneven" or "corners" in shape) and (shape["shape"] != "path" or "path" in shape)



RECOLORS = {"luminance", "multiply", "saturation", "brightness", "contrast", "hue"}
LIGHT = 0.213, 0.715, 0.072


def recolor(kind, values):
    """The SVG filter that changes the colors of a picture."""
    if kind == "luminance":
        return '<feColorMatrix type="luminanceToAlpha"/>'
    scale, add, alpha = [[float(i == j) for j in range(3)] for i in range(3)], 0, 1
    if kind == "multiply":
        *scales, alpha = (value / 255 for value in values)
        scale = [[scales[i] * (i == j) for j in range(3)] for i in range(3)]
    elif kind == "brightness":
        add = values[0]
    elif kind == "contrast":
        scale, add = [[values[0] * (i == j) for j in range(3)] for i in range(3)], (1 - values[0]) / 2
    elif kind == "saturation":
        scale = [[light * (1 - values[0]) + values[0] * (i == j) for j, light in enumerate(LIGHT)] for i in range(3)]
    else:
        cos, sin = math.cos(math.radians(values[0])), math.sin(math.radians(values[0]))
        turn = (-0.213, -0.715, 0.928), (0.143, 0.140, -0.283), (-0.787, 0.715, 0.072)
        scale = [[light + cos * ((i == j) - light) + sin * turn[i][j] for j, light in enumerate(LIGHT)] for i in range(3)]
    rows = [f"{r:.6g} {g:.6g} {b:.6g} 0 {add:.6g}" for r, g, b in scale]
    return f'<feColorMatrix values="{" ".join(rows)} 0 0 0 {alpha:.6g} 0"/>'


def turn(values, box):
    """The rows of the 3 by 3 matrix that shows a box turned about an axis. A side that comes closer looks larger."""
    degrees, *axis, across, down, depth, perspective = values
    length = math.hypot(*axis)
    cos, sin = (math.cos(math.radians(degrees)), math.sin(math.radians(degrees))) if length else (1, 0)
    x, y, z = (part / (length or 1) for part in axis)
    turned = [
        (cos + x * x * (1 - cos), x * y * (1 - cos) - z * sin, x * z * (1 - cos) + y * sin),
        (y * x * (1 - cos) + z * sin, cos + y * y * (1 - cos), y * z * (1 - cos) - x * sin),
        (z * x * (1 - cos) - y * sin, z * y * (1 - cos) + x * sin, cos + z * z * (1 - cos)),
    ]
    px, py = box.x + across * box.w, box.y + down * box.h
    # From the anchor, with the view at -depth before it turns and the axis at 0.
    across, down, (a, b, c) = [(a, b, -depth * c) for a, b, c in turned]
    near = -perspective / max(box.w, box.h, 1e-6)
    far = near * a, near * b, near * c + 1
    rows = [[value + place * share for value, share in zip(row, far)] for row, place in ((across, px), (down, py))]
    return [(a, b, c - a * px - b * py) for a, b, c in (*rows, far)]


def mapped(values, box):
    """The rows of a 3 by 3 matrix that counts from the box's corner, for points on the screen."""
    *rows, (g, h, i) = (values[n:n + 3] for n in (0, 3, 6))
    rows = [(a + place * g, b + place * h, c + place * i) for (a, b, c), place in zip(rows, (box.x, box.y))]
    return [(a, b, c - a * box.x - b * box.y) for a, b, c in (*rows, (g, h, i))]


def flat(map, x, y):
    """The affine map closest to a projective one around a point. They agree along the line where all is as far away as the point."""
    (a, c, e), (b, d, f), (g, h, i) = map
    far = g * x + h * y + i
    far = far if abs(far) > 1e-3 else 1e-3
    left, top = (a * x + c * y + e) / far, (b * x + d * y + f) / far
    a, b, c, d = (a - left * g) / far, (b - top * g) / far, (c - left * h) / far, (d - top * h) / far
    return a, b, c, d, left - a * x - c * y, top - b * x - d * y


def strips(map, box):
    """Cuts the plane into strips for `flat`: the outline of each and its matrix. None if one map is right for all of it.
    What is behind the eye is left out."""
    g, h, i = map[2]
    slope = math.hypot(g, h)
    x, y = box.x + box.w / 2, box.y + box.h / 2
    big = 3000
    if slope * max(box.w, box.h) < 1e-4:
        return []
    u, v = g / slope, h / slope
    reach = abs(u) * box.w / 2 + abs(v) * box.h / 2
    aside = abs(v) * box.w / 2 + abs(u) * box.h / 2
    nearest = max(0.1, g * x + h * y + i - slope * reach)
    # The map is off by most at the ends of a strip. This keeps that to about half a point.
    count = min(100, max(8, math.ceil(3 * slope * reach * (reach / 8 + aside) / nearest ** 2)))
    result = []
    # A quarter more on each side, for what is drawn outside of the box.
    for n in range(-(count // 4), count + count // 4):
        start, end = (-reach + 2 * reach * (n + k) / count for k in (0, 1))
        middle = (start + end) / 2
        if g * (x + u * start) + h * (y + v * start) + i <= 0.05:
            continue
        end += 1.2 * (n < count + count // 4 - 1)
        spots = [(x + u * s - v * t, y + v * s + u * t) for s, t in ((start, -big), (end, -big), (end, big), (start, big))]
        result.append(("M" + "L".join(f"{a:.6g} {b:.6g}" for a, b in spots) + "z", flat(map, x + u * middle, y + v * middle)))
    return result
