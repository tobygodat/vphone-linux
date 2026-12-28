"""Draw our screens at the iPhone's 3 pixels a point and read the colors that Apple's recorder read on its own."""

import base64
import html
import shutil
import struct
import subprocess
import tempfile
import zlib
from pathlib import Path

from render import picture

SCALE = 3
WIDTH, HEIGHT = 402, 874
# Chromium draws no page higher than 16384 pixels.
LIMIT = 5000
# It leaves the lowest part of a picture empty, as high as the bars of its window.
SPARE = 200
ALLOWED = {"color": 8, "ink": 16}
FONT = Path(__file__).resolve().parent.parent / "font/Inter.woff2"
PAGE = """<!doctype html><meta charset="utf-8"><style>@font-face {{ font-family: Inter; font-weight: 100 900;
src: url(data:font/woff2;base64,{font}) }} body {{ margin: 0; overflow: hidden }}
svg {{ position: absolute; left: {left}px; top: {top}px }}</style>{svg}"""
TILE = '<iframe style="left:0;top:{top}px;width:{width}px;height:{height}px" srcdoc="{page}"></iframe>'
SHEET = """<!doctype html><meta charset="utf-8"><style>body {{ margin: 0; overflow: hidden }}
iframe {{ position: absolute; border: 0 }}</style>{tiles}"""


def browser():
    return shutil.which("chromium")


def third(value):
    """The recordings round to hundredths, but iOS places views on pixels."""
    near = round(value * SCALE) / SCALE
    return near if abs(near - value) < 0.01 else value


def places(recording):
    """step -> the pixels that the recorder read there, as left, top, right and bottom."""
    found, nodes = {}, []
    for step in recording["steps"]:
        nodes = step["nodes"] or nodes
        command = step.get("command") or [""]
        if command[0] not in ("color", "ink") or not step.get("color", "").startswith("#"):
            continue
        x, y, width, height = 0, 0, 0, 0
        if command[1] != "screen":
            frames = [node["frame"] for node in nodes if node["label"] == command[1]]
            if len(frames) != 1:
                continue
            x, y, width, height = map(third, frames[0])
        if command[0] == "ink":
            box = [int(value * SCALE + 1e-6) for value in (x, y, x + width, y + height)]
        else:
            right, down = map(float, command[2].split()) if len(command) > 2 else (0, 0)
            left, top = (int(value * SCALE + 1e-6) for value in (x + width / 2 + right, y + height / 2 + down))
            box = [left, top, left + 1, top + 1]
        if box[0] < box[2] <= WIDTH * SCALE and box[1] < box[3] <= HEIGHT * SCALE and min(box) >= 0:
            found[step["step"]] = box
    return found


def pixels(data):
    """The width of a PNG file and its rows, each as bytes of red, green and blue."""
    at, body = 8, b""
    while at < len(data):
        size, kind = struct.unpack_from(">I4s", data, at)
        if kind == b"IHDR":
            width, height, depth, color, _, _, interlaced = struct.unpack_from(">IIBBBBB", data, at + 8)
        elif kind == b"IDAT":
            body += data[at + 8:at + 8 + size]
        at += size + 12
    if depth != 8 or color not in (2, 6) or interlaced:
        raise ValueError("Chromium wrote an unknown kind of PNG file")
    raw, step, rows = zlib.decompress(body), 3 if color == 2 else 4, []
    last = bytes(width * step)
    for start in range(0, len(raw), width * step + 1):
        how, row = raw[start], bytearray(raw[start + 1:start + 1 + width * step])
        for index in range(len(row) if how else 0):
            left = row[index - step] if index >= step else 0
            above, corner = last[index], last[index - step] if index >= step else 0
            if how == 1:
                guess = left
            elif how == 2:
                guess = above
            elif how == 3:
                guess = (left + above) // 2
            else:
                guess = min((left, above, corner), key=lambda value: abs(left + above - corner - value))
            row[index] = row[index] + guess & 255
        rows.append(bytes(row))
        last = row
    if len(rows) != height:
        raise ValueError("Chromium wrote an incomplete PNG file")
    return width, [row if step == 3 else b"".join(row[i:i + 3] for i in range(0, len(row), 4)) for row in rows]


def bitmap(rows, box):
    """Part of a picture as the BMP file that the recorder reads."""
    left, top, right, bottom = box
    head = struct.pack("<2sIHHIIiiHHIIiiII", b"BM", 0, 0, 0, 54, 40, right - left, top - bottom, 1, 32, 0, 0, 0, 0, 0, 0)
    return head + b"".join(bytes((row[i + 2], row[i + 1], row[i], 255)) for row in rows[top:bottom] for i in range(left * 3, right * 3, 3))


def shoot(tiles):
    """Show parts of screens below each other. Each tile is a page and its size."""
    top, parts = 0, []
    for page, width, height in tiles:
        parts.append(TILE.format(top=top, width=width, height=height, page=html.escape(page)))
        top += height
    with tempfile.TemporaryDirectory(prefix="swift-colors-") as temp:
        folder = Path(temp)
        (folder / "page.html").write_text(SHEET.format(tiles="".join(parts)))
        done = subprocess.run([
            browser(), "--headless", "--disable-gpu", "--disable-lcd-text", "--hide-scrollbars", f"--force-device-scale-factor={SCALE}", f"--window-size={WIDTH},{top + SPARE}",
            f"--user-data-dir={folder / 'profile'}", "--virtual-time-budget=2000", "--force-color-profile=srgb",
            f"--screenshot={folder / 'page.png'}", (folder / "page.html").as_uri()], capture_output=True, text=True, timeout=120, check=False)
        if done.returncode or not (folder / "page.png").is_file():
            raise ValueError(f"Chromium couldn't draw the screens: {done.stderr.strip()[-300:]}")
        width, rows = pixels((folder / "page.png").read_bytes())
    if (width, len(rows)) != (WIDTH * SCALE, (top + SPARE) * SCALE):
        raise ValueError(f"Chromium drew {width} by {len(rows)} pixels")
    return rows


def read(trace, recording, recorder):
    """step -> our color at the point where the recorder read Apple's, and those within a point of it, the nearest first.
    `recorder` has its two ways to read."""
    font = base64.b64encode(FONT.read_bytes()).decode()
    drawn, groups, high = {}, [[]], 0
    found, ways = {}, {step["step"]: step["command"][0] for step in recording["steps"] if step.get("command")}
    spots = places(recording)
    for step, (left, top, right, bottom) in spots.items():
        frame = max((frame for frame in trace["frames"] if frame["step"] <= step), key=lambda frame: frame["step"], default=None)
        if frame is None or trace.get("completed", 0) < step:
            continue
        if frame["step"] not in drawn:
            drawn[frame["step"]] = picture(frame, phone=True)
        if ways[step] == "color":
            left, top, right, bottom = max(left - SCALE, 0), max(top - SCALE, 0), min(right + SCALE, WIDTH * SCALE), min(bottom + SCALE, HEIGHT * SCALE)
        x, y = left // SCALE, top // SCALE
        width, height = -(-right // SCALE) - x, -(-bottom // SCALE) - y
        if high + height > LIMIT:
            groups.append([])
            high = 0
        page = PAGE.format(font=font, svg=drawn[frame["step"]], left=-x, top=-y)
        inside = (left - x * SCALE, (high - y) * SCALE + top, right - x * SCALE, (high - y) * SCALE + bottom)
        groups[-1].append((step, (page, width, height), inside))
        high += height
    for group in filter(None, groups):
        rows = shoot([tile for _, tile, _ in group])
        for step, _, box in group:
            part, width, height = bitmap(rows, box), box[2] - box[0], box[3] - box[1]
            if ways[step] == "ink":
                found[step] = [recorder.ink(part, 0, 0, width, height)]
            else:
                x, y = (at - max(at - SCALE, 0) for at in spots[step][:2])
                around = [(i, j) for j in range(height) for i in range(width)]
                found[step] = [recorder.color(part, i, j) for i, j in sorted(around, key=lambda at: (at[0] - x) ** 2 + (at[1] - y) ** 2)]
    return found


def wrong(command, ours, apple):
    """Whether Apple's color is neither one near the point nor a mix of two of them, as a pixel on an edge has. Glass gets a little
    darker towards its edges on iOS, and thin letters don't always reach their full color."""
    near = list(dict.fromkeys(ours))
    return min(distance(mix(a, b, apple), apple) for i, a in enumerate(near) for b in near[i:]) > ALLOWED[command]


def mix(a, b, apple):
    """The color between two others that is closest to Apple's."""
    a, b, apple = (bytes.fromhex(color[1:]) for color in (a, b, apple))
    length = sum((y - x) ** 2 for x, y in zip(a, b))
    share = min(max(sum((z - x) * (y - x) for x, y, z in zip(a, b, apple)) / length, 0), 1) if length else 0
    return "#" + "".join(f"{round(x + share * (y - x)):02x}" for x, y in zip(a, b))


def distance(a, b):
    """How far the most different of red, green and blue is off, of 255."""
    return max(abs(x - y) for x, y in zip(bytes.fromhex(a[1:]), bytes.fromhex(b[1:])))
