"""Mesh gradients for `paint.py`. The colors and curves are fitted to the MeshPixels recordings of Apple's simulator."""

import base64
import math
import struct
import zlib

STEPS = 12
MOST = 160


def tangents(line):
    """How a curve leaves and enters each point of a row or column: along the middle direction, as far as the next point is."""
    parts = [(b[0] - a[0], b[1] - a[1]) for a, b in zip(line, line[1:])]
    result = [(parts[0], parts[0])]
    for a, b in zip(parts, parts[1:]):
        long, next_long = math.hypot(*a), math.hypot(*b)
        x, y = (a[i] / (long or 1) + b[i] / (next_long or 1) for i in (0, 1))
        size = math.hypot(x, y) or 1
        result.append(((x / size * long, y / size * long), (x / size * next_long, y / size * next_long)))
    return [*result, (parts[-1], parts[-1])]


def curve(start, leave, end, enter):
    """Points at even steps of a curve between two points."""
    result = []
    for step in range(STEPS + 1):
        t = step / STEPS
        a, b, c = (1 + 2 * t) * (1 - t) ** 2, t * (1 - t) ** 2, t * t * (t - 1)
        result.append(tuple(a * start[i] + b * leave[i] + (1 - a) * end[i] + c * enter[i] for i in (0, 1)))
    return result


def cells(paint, colors):
    """Small quads in the order they are drawn, as four corners with a place and a color of red, green, blue and alpha."""
    wide, high = paint["grid"]
    points = [paint["points"][row * wide:(row + 1) * wide] for row in range(high)]
    spots = [[(p[0], p[1]) for p in row] for row in points]
    if len(paint["points"][0]) == 2:
        across = [tangents(row) for row in spots]
        down = [list(line) for line in zip(*(tangents(column) for column in zip(*spots)))]
    else:
        # Every point has its own handles: leading, top, trailing and bottom, a third of a tangent away.
        def handle(p, at, sign):
            return tuple(3 * sign * (p[at + i] - p[i]) for i in (0, 1))
        across = [[(handle(p, 2, -1), handle(p, 6, 1)) for p in row] for row in points]
        down = [[(handle(p, 4, -1), handle(p, 8, 1)) for p in row] for row in points]
    steps = [step / STEPS for step in range(STEPS + 1)]
    ease = [t * t * (3 - 2 * t) if paint["smooth"] else t for t in steps]
    for j in range(high - 1):
        for i in range(wide - 1):
            corners = spots[j][i], spots[j][i + 1], spots[j + 1][i], spots[j + 1][i + 1]
            top = curve(corners[0], across[j][i][1], corners[1], across[j][i + 1][0])
            bottom = curve(corners[2], across[j + 1][i][1], corners[3], across[j + 1][i + 1][0])
            left = curve(corners[0], down[j][i][1], corners[2], down[j + 1][i][0])
            right = curve(corners[1], down[j][i + 1][1], corners[3], down[j + 1][i + 1][0])
            shades = colors[j * wide + i], colors[j * wide + i + 1], colors[(j + 1) * wide + i], colors[(j + 1) * wide + i + 1]
            lattice = []
            for b, v in enumerate(steps):
                line = []
                for a, u in enumerate(steps):
                    shares = (1 - u) * (1 - v), u * (1 - v), (1 - u) * v, u * v
                    place = [(1 - v) * top[a][d] + v * bottom[a][d] + (1 - u) * left[b][d] + u * right[b][d]
                             - sum(share * corner[d] for share, corner in zip(shares, corners)) for d in (0, 1)]
                    s, t = ease[a], ease[b]
                    shares = (1 - s) * (1 - t), s * (1 - t), (1 - s) * t, s * t
                    line.append((place, [sum(share * shade[c] for share, shade in zip(shares, shades)) for c in range(4)]))
                lattice.append(line)
            for upper, lower in zip(lattice, lattice[1:]):
                for a in range(STEPS):
                    yield upper[a], upper[a + 1], lower[a], lower[a + 1]


def triangle(rows, wide, high, corners):
    """Fills a triangle with colors between those of its corners."""
    (ax, ay, one), (bx, by, two), (cx, cy, three) = corners
    area = (bx - ax) * (cy - ay) - (cx - ax) * (by - ay)
    if abs(area) < 1e-9:
        return
    for y in range(max(0, math.ceil(min(ay, by, cy) - 0.5)), min(high, math.floor(max(ay, by, cy) - 0.5) + 1)):
        for x in range(max(0, math.ceil(min(ax, bx, cx) - 0.5)), min(wide, math.floor(max(ax, bx, cx) - 0.5) + 1)):
            px, py = x + 0.5 - ax, y + 0.5 - ay
            v, w = (px * (cy - ay) - (cx - ax) * py) / area, ((bx - ax) * py - px * (by - ay)) / area
            if v >= -1e-6 and w >= -1e-6 and v + w <= 1 + 1e-6:
                rows[y][x] = [p + (q - p) * v + (r - p) * w for p, q, r in zip(one, two, three)]


def picture(paint, colors, ground, w, h):
    """The mesh as a PNG of at most 160 pixels a side, which a browser enlarges smoothly."""
    scale = min(1, MOST / max(w, h))
    wide, high = max(1, math.ceil(w * scale)), max(1, math.ceil(h * scale))

    def ready(color):
        return [*(part * color[3] / 255 for part in color[:3]), color[3]]

    rows = [[ready(ground)] * wide for _ in range(high)]
    for quad in cells(paint, [ready(color) for color in colors]):
        a, b, c, d = ((place[0] * wide, place[1] * high, color) for place, color in quad)
        triangle(rows, wide, high, (a, b, c))
        triangle(rows, wide, high, (b, d, c))
    data = bytearray()
    for row in rows:
        data.append(0)
        for *color, alpha in row:
            data += bytes(min(255, max(0, round(part * 255 / alpha if alpha else 0))) for part in color) + bytes((round(alpha),))

    def chunk(name, body):
        return struct.pack(">I", len(body)) + name + body + struct.pack(">I", zlib.crc32(name + body))

    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", wide, high, 8, 6, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(bytes(data), 6)) + chunk(b"IEND", b""))


def pattern(paint, colors, ground, name, box, spill=0):
    """An SVG definition for what a mesh fills. Only this box has color."""
    x, y, w, h = box
    if w <= 0 or h <= 0:
        return None
    data = base64.b64encode(picture(paint, colors, ground, w, h)).decode()
    x, y, wide, high = x - spill, y - spill, w + 2 * spill, h + 2 * spill
    return (f'<pattern id="{name}" patternUnits="userSpaceOnUse" x="{x:g}" y="{y:g}" width="{wide:g}" height="{high:g}">'
            f'<image x="{spill:g}" y="{spill:g}" width="{w:g}" height="{h:g}" preserveAspectRatio="none" '
            f'href="data:image/png;base64,{data}"/></pattern>')
