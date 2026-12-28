#!/usr/bin/env python3
"""Make metrics.json, serif.json, Inter.woff2 and SourceSerif.woff2 from two open fonts. Needs fonttools, brotli and uharfbuzz.

    python3 make.py Inter-4.1.zip SourceSerif4.ttf

Only the fonts' own numbers go in. The correction toward iOS comes from fit.py.
"""

import hashlib
import io
import json
import sys
import zipfile
from pathlib import Path

import uharfbuzz as hb
from fontTools.subset import Options, Subsetter
from fontTools.ttLib import TTFont
from fontTools.varLib.instancer import instantiateVariableFont

HERE = Path(__file__).resolve().parent
RELEASE = "9883fdd4a49d4fb66bd8177ba6625ef9a64aa45899767dde3d36aa425756b11e"
SERIF_FILE = "97b2d4da6e3cb494b5a1e66ae176914d852ccabef49e0c02c0df25f3e39aca0b"
OPTICAL_SIZE = 22
LARGE = 28
WEIGHTS = (100, 400, 700, 900)
SERIF_WEIGHTS = (200, 400, 700, 900)
RANGES = ((0x20, 0x7E), (0xA0, 0x17F), (0x192, 0x192), (0x1CD, 0x1DC), (0x218, 0x21B), (0x2C6, 0x2DD), (0x384, 0x3CE), (0x400, 0x45F),
          (0x490, 0x491), (0x1E80, 0x1E85), (0x1EA0, 0x1EF9), (0x2010, 0x2027), (0x202F, 0x203A), (0x2070, 0x208E), (0x20A0, 0x20BF),
          (0x2113, 0x2122), (0x2150, 0x215E), (0x2190, 0x2199), (0x2200, 0x2265), (0x25A0, 0x25CF), (0x2605, 0x2606), (0x2713, 0x2717))

# What Inter.woff2 and SourceSerif.woff2 draw. Every saved replay holds a copy of the first, so the rest of the text above is only measured with Inter.
DRAWN = ((0x20, 0x7E), (0xA0, 0x17F), (0x218, 0x21B), (0x2010, 0x203A), (0x20A0, 0x20BF), (0x2122, 0x2122), (0x2190, 0x2193),
         (0x2212, 0x2212), (0x25A0, 0x25CF), (0x2605, 0x2606), (0x2713, 0x2717))


def reduce(font, ranges, flavor=None):
    options = Options()
    options.layout_features = ["kern", "ccmp", "locl", "mark", "mkmk"]
    options.flavor, options.name_IDs = flavor, [0, 1, 2, 3, 4, 5, 6, 13, 14]
    subset = Subsetter(options)
    subset.populate(unicodes=[code for low, high in ranges for code in range(low, high + 1)])
    subset.subset(font)
    font.flavor = flavor


def classes(rows):
    """Number each distinct row, so that characters with equal rows share one."""
    found = {}
    return [found.setdefault(tuple(row), len(found)) for row in rows], list(found)


def pinned(path, digest):
    data = Path(path).read_bytes()
    if hashlib.sha256(data).hexdigest() != digest:
        raise SystemExit(f"{path} is not the pinned file")
    return data


def measure(data, weights, ranges, size, large=None):
    """The advance of each character at each weight, at one or two optical sizes, and the kerning between classes of characters."""
    face = hb.Face(data)
    shaper = hb.Font(face)
    chars = "".join(char for low, high in ranges for char in map(chr, range(low, high + 1)) if shaper.get_nominal_glyph(ord(char)))

    def width(text):
        buffer = hb.Buffer()
        buffer.add_str(text)
        buffer.guess_segment_properties()
        hb.shape(shaper, buffer, {"liga": False, "calt": False})
        return sum(position.x_advance for position in buffer.glyph_positions)

    def advances(size):
        found = {}
        for weight in weights:
            shaper.set_variations({"wght": weight, "opsz": size})
            found[weight] = [width(char) for char in chars]
        return found

    own = advances(size)
    result = {"em": face.upem, "chars": chars, "advances": own} | ({"large": advances(large)} if large else {})
    shaper.set_variations({"wght": 400, "opsz": size})
    pairs = [[width(a + b) - own[400][i] - own[400][j] for j, b in enumerate(chars)] for i, a in enumerate(chars)]
    first, rows = classes(pairs)
    second, columns = classes(zip(*rows))
    print(len(chars), "characters,", len(rows), "by", len(columns), "pair classes")
    return result | {"first": first, "second": second, "pairs": [list(row) for row in zip(*columns)]}


def save(name, data):
    (HERE / name).write_text(json.dumps(data, ensure_ascii=False, separators=(",", ":")) + "\n")


def main(release, serif):
    files = zipfile.ZipFile(io.BytesIO(pinned(release, RELEASE)))
    inter = files.read("InterVariable.ttf")
    serif = pinned(serif, SERIF_FILE)
    drawn = instantiateVariableFont(TTFont(io.BytesIO(inter), recalcTimestamp=False), {"opsz": OPTICAL_SIZE})
    reduce(drawn, DRAWN, "woff2")
    drawn.save(HERE / "Inter.woff2")
    # The subsetter can't read this font's variations until it has been saved and opened again.
    kept = io.BytesIO()
    instantiateVariableFont(TTFont(io.BytesIO(serif), recalcTimestamp=False), {"opsz": OPTICAL_SIZE}).save(kept)
    drawn = TTFont(kept, recalcTimestamp=False)
    reduce(drawn, DRAWN, "woff2")
    drawn.save(HERE / "SourceSerif.woff2")
    save("metrics.json", measure(inter, WEIGHTS, RANGES, OPTICAL_SIZE, LARGE))
    save("serif.json", measure(serif, SERIF_WEIGHTS, DRAWN, OPTICAL_SIZE))
    (HERE / "OFL.txt").write_bytes(files.read("LICENSE.txt"))


if __name__ == "__main__":
    main(*sys.argv[1:])
