"""Pictures that an app made with `ImageRenderer`. They hold a view's layout, and are drawn here."""

import base64
import json
import re
from pathlib import Path

import layout

VIEW = re.compile(rb'<metadata data-view="([\d.]+) ([\d.]+) ([\d.]+) ([01])">([A-Za-z0-9+/=]*)</metadata>')
INSIDE = re.compile(rb'(?<=data:image/svg\+xml;base64,)[A-Za-z0-9+/=]+')
FILE = re.compile(r'\.\./assets/([0-9a-f]{24}\.(png|jpg|svg|ttf|otf))')
TYPES = {"png": "image/png", "jpg": "image/jpeg", "svg": "image/svg+xml", "ttf": "font/ttf", "otf": "font/otf"}


def drawn(data, folders, typefaces=None):
    """The picture as a browser can show it. `folders` hold the files that the views in it name."""
    data = INSIDE.sub(lambda match: base64.b64encode(drawn(base64.b64decode(match[0]), folders, typefaces)), data)
    return VIEW.sub(lambda match: draw(*map(float, match.groups()[:3]), match[4] == b"1", json.loads(base64.b64decode(match[5])), folders, typefaces), data)


def draw(width, height, scale, opaque, tree, folders, typefaces):
    canvas = layout.Canvas(True, typefaces=typefaces)
    canvas.width, canvas.height, canvas.screen = width, height, height
    canvas.top = canvas.bottom = 0
    canvas.start()
    layout.scene(canvas, tree)

    def embedded(match):
        """A picture inside a page can't load files of its own."""
        for folder in folders:
            if (path := Path(folder) / match[1]).is_file():
                data = drawn(path.read_bytes(), folders, typefaces) if match[2] == "svg" else path.read_bytes()
                return f"data:{TYPES[match[2]]};base64,{base64.b64encode(data).decode()}"
        return match[0]

    back = f'<rect width="{width:g}" height="{height:g}"/>' if opaque else ""
    faces = "".join(f'<style>@font-face{{font-family:"f{file[:24]}";src:url("../assets/{file}")}}</style>' for file in sorted(canvas.faces))
    lines = re.sub(r' data-hit="[^"]*"', "", "\n".join(canvas.lines))
    return FILE.sub(embedded, f'<g transform="scale({scale:g})" font-family="Inter, Liberation Sans, sans-serif">{faces}{back}{lines}</g>').encode()
