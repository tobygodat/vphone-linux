"""Measure text and break it into lines, as close to iOS as an open font gets.

Widths are an open font's own advances and kerning with a small correction toward the widths of whole strings recorded on an
iPhone: a scale for each weight, a spacing for each size, and values for digits and word spaces (font/fitted.json). The font is
Inter (font/metrics.json), or Source Serif for the serif design (font/serif.json). See font/README.md for how these were made,
how close they are and what happens to text that Inter lacks.
"""

import json
import math
import re
import unicodedata
from bisect import bisect_left, bisect_right
from collections import namedtuple
from functools import lru_cache
from pathlib import Path

HERE = Path(__file__).resolve().parent / "font"
INTER, SERIF = "metrics.json", "serif.json"
PIXEL = 1 / 3
# How much of Inter's cut for large text goes into its advances, by text size.
CUT = ((22, 0), (24, 1))
RATIO = 1.19336
ASCENT = 0.951
PITCH = {"largeTitle": 41, "title": 34, "title2": 28, "title3": 25, "headline": 22, "body": 22, "callout": 21, "subheadline": 20,
         "footnote": 18, "caption": 16, "caption2": 13}
# The size of each text style and the distance between its lines at every Dynamic Type size but the usual one.
TYPE_SIZES = ("xSmall", "small", "medium", "large", "xLarge", "xxLarge", "xxxLarge",
              "accessibility1", "accessibility2", "accessibility3", "accessibility4", "accessibility5")
SCALES = {
    "largeTitle": "31/38 32/39 33/40 34/41 36/43 38/46 40/48 44/52 48/57 52/61 56/66 60/70",
    "title": "25/31 26/32 27/33 28/34 30/37 32/39 34/41 38/46 43/51 48/57 53/62 58/68",
    "title2": "19/24 20/25 21/26 22/28 24/30 26/32 28/34 34/41 39/47 44/52 50/59 56/66",
    "title3": "17/22 18/23 19/24 20/25 22/28 24/30 26/32 31/38 37/44 43/51 49/58 55/65",
    "headline": "14/19 15/20 16/21 17/22 19/24 21/26 23/29 28/34 33/40 40/48 47/56 53/62",
    "body": "14/19 15/20 16/21 17/22 19/24 21/26 23/29 28/34 33/40 40/48 47/56 53/62",
    "callout": "13/18 14/19 15/20 16/21 18/23 20/25 22/28 26/32 32/39 38/46 44/52 51/60",
    "subheadline": "12/16 13/18 14/19 15/20 17/22 19/24 21/28 25/31 30/37 36/43 42/50 49/58",
    "footnote": "12/16 12/16 12/16 13/18 15/20 17/22 19/24 23/29 27/33 33/40 38/46 44/52",
    "caption": "11/13 11/13 11/13 12/16 14/19 16/21 18/23 22/28 26/32 32/39 37/44 43/51",
    "caption2": "11/13 11/13 11/13 11/13 13/18 15/20 17/22 20/25 24/29 29/35 34/41 40/48",
}
SCRIPTS = (
    ("hangul", 0x1100, 0x11FF), ("hebrew", 0x590, 0x5FF), ("arabic", 0x600, 0x7FF), ("indic", 0x900, 0xDFF), ("thai", 0xE00, 0xEFF),
    ("wide", 0x2E80, 0xABFF), ("hangul", 0xAC00, 0xD7FF), ("wide", 0xF900, 0xFAFF), ("arabic", 0xFB50, 0xFDFF),
    ("arabic", 0xFE70, 0xFEFE), ("wide", 0xFF00, 0xFF60), ("wide", 0x20000, 0x3FFFF),
)
# Compiled on first use, because most screens have only ASCII text and compiling these takes longer than drawing one.
PICTURE = (
    "[\U0001F1E6-\U0001F1FF]{2}|(?:[\U0001F000-\U0001FAFF]|[\u2300-\u27BF\u2B00-\u2BFF]\ufe0f)[\ufe0f\U0001F3FB-\U0001F3FF]*"
    "(?:\u200d[\u2300-\u2BFF\U0001F000-\U0001FAFF][\ufe0f\U0001F3FB-\U0001F3FF]*)*")
WIDE = "\u2E80-\u2FFF\u3041-\u30FF\u3400-\u9FFF\uF900-\uFAFF"
# After spaces, slashes, question marks and the hyphen of a word with only one.
ASCII_BREAK = r"[ \t]+(?=[^ \t])|(?<![-\w])\w+-(?=[^\W\d]+(?![-\w]))|[/?](?=\w)"
# The same with other dashes, and between characters written without spaces.
BREAK = (rf"[ \t]+(?=[^ \t])|(?<![-\w])\w+[-\u2010\u2013](?=[^\W\d]+(?![-\w]))|[/?\u2014](?=\w)"
         rf"|(?<=[{WIDE}\u3001\u3002\uFF0C\uFF01\uFF1F])(?=[{WIDE}])")
SLACK = 0.01
SHORT = 1 / 6

# `face` is a font of the app's own (appfont.py), and `style` the text style if the font has the size of one.
Font = namedtuple("Font", "size weight design italic style face", defaults=(400, "default", False, None, None))


def between(points, at):
    """The value at a place between known points, or that of the nearest one outside them."""
    places = [place for place, _ in points]
    index = bisect_left(places, at)
    if index == 0 or index == len(points):
        return points[min(index, len(points) - 1)][1]
    (low, before), (high, after) = points[index - 1 : index + 1]
    return before + (after - before) * (at - low) / (high - low)


class Metrics:
    """The numbers of an open font, in units of the font."""

    def __init__(self, name):
        data = json.loads((HERE / name).read_text())
        self.em, self.first, self.second, self.pairs = data["em"], data["first"], data["second"], data["pairs"]
        self.place = {char: index for index, char in enumerate(data["chars"])}
        self.cuts = [[(int(weight), advances) for weight, advances in data[key].items()] for key in ("advances", "large") if key in data]


@lru_cache(maxsize=2)
def metrics(name):
    return Metrics(name)


@lru_cache(maxsize=1)
def fitted():
    data = json.loads((HERE / "fitted.json").read_text())
    for part in (data["default"], data["serif"], data):
        for key in {"scale", "spacing", "digit", "emoji"} & part.keys():
            part[key] = [(float(place), value) for place, value in part[key].items()]
    return data


class Advances(dict):
    """The advance and the two kerning classes of each character in one design, weight and cut, in ems, worked out on first use."""

    def __init__(self, design, weight, cut):
        self.font = font = metrics(SERIF if design == "serif" else INTER)
        weights = [place for place, _ in font.cuts[0]]
        index = max(1, min(bisect_left(weights, weight), len(weights) - 1))
        low, high = weights[index - 1 : index + 1]
        part = max(0, min(1, (weight - low) / (high - low)))
        shares = [(font.cuts[0], 1 - cut)] + ([(font.cuts[1], cut)] if cut else [])
        self.parts = [(table[place][1], share * side / font.em)
                      for table, share in shares for place, side in ((index - 1, 1 - part), (index, part)) if share * side]
        self.other = Advances("default", weight, cut) if design == "serif" else None

    def __missing__(self, char):
        font, index = self.font, self.font.place.get(char)
        if index is None:
            result = self.other[char][0], font.pairs[font.first[font.place[" "]]], font.second[font.place[" "]]
        else:
            result = sum(table[index] * share for table, share in self.parts), font.pairs[font.first[index]], font.second[index]
        self[char] = result
        return result


class Corrected(dict):
    """The same for one font, in points and with the correction toward iOS."""

    def __init__(self, font):
        fit, size = fitted(), font.size
        self.plain = advances(font)
        if font.design == "monospaced":
            scale, spacing, digit, space = 0, fit["monospaced"], 0, 0
        else:
            own = fit.get(font.design, fit["default"])
            scale, spacing = between(own["scale"], font.weight), between(own["spacing"], size)
            digit, space = between(own["digit"], size), own["space"]
            design = fit["designs"].get("italic" if font.italic and font.design == "default" else font.design)
            if design:
                scale, spacing, digit = scale * design.get("scale", 1), spacing + design["spacing"], design.get("digit", digit)
        self.scale, self.spacing, self.digit, self.space = scale * size, spacing * size, digit * size, space * size
        self.kerning = self.scale / self.plain.font.em
        self.added = {name: ems * size for name, ems in fit["scripts"].items()} | {"emoji": between(fit["emoji"], size) * size, "mark": 0}

    def __missing__(self, char):
        advance, after, second = self.plain[char]
        extra = self.digit if char.isdigit() else self.space if char == " " else 0
        self[char] = result = advance * self.scale + self.spacing + extra, after, second
        return result


advances_of = lru_cache(maxsize=16)(Advances)
corrected = lru_cache(maxsize=64)(Corrected)


def advances(font):
    """The advances to use for a font. The rounded design is closest to Inter's cut for large text at every size."""
    if font.design == "serif":
        return advances_of("serif", font.weight, 0)
    return advances_of("default", font.weight, 1 if font.design == "rounded" else between(CUT, font.size))


def script(char):
    code = ord(char)
    return next((name for name, low, high in SCRIPTS if low <= code <= high), "other")


def kinds(text):
    """What each character is: in Inter, a mark that takes no room, the start of an emoji, or of a script that Inter lacks."""
    inter = metrics(INTER).place
    pictures = {found.start(): found.end() for found in re.finditer(PICTURE, text)}
    end = 0
    for index, char in enumerate(text):
        if index in pictures:
            end = pictures[index]
            yield "emoji"
        elif index < end:
            yield "mark"
        elif char in inter:
            yield "inter"
        else:
            yield "mark" if unicodedata.category(char) in ("Mn", "Me", "Cf", "Cc") else script(char)


@lru_cache(maxsize=1024)
def edges(text, font):
    """Where each character starts, with the kerning before it apart, and where the last one ends, in points."""
    if font.face:
        return own_edges(text, font)
    known = corrected(font)
    here, at, kerns, row = 0, [0], [], None
    if all(map(metrics(INTER).place.__contains__, text)):
        for char in text:
            wide, after, second = known[char]
            kern = row[second] * known.kerning if row else 0
            here += kern + wide
            kerns.append(kern)
            at.append(here)
            row = after
        return at, kerns
    for char, kind in zip(text, kinds(text)):
        kern, after = 0, None
        if kind == "inter":
            wide, after, second = known[char]
            kern = row[second] * known.kerning if row else 0
        else:
            wide = known.added[kind]
        here += kern + wide
        kerns.append(kern)
        at.append(here)
        row = after
    return at, kerns


def own_edges(text, font):
    """The same in a font of the app's own. The system font stands in for characters that it lacks."""
    face, plain = font.face, font._replace(face=None)
    at, kerns, before = [0], [], ""
    for char in text:
        wide = face.advance(char)
        kern = face.kern(before, char) * font.size if before and wide is not None else 0
        wide = width(char, plain) if wide is None else wide * font.size
        kerns.append(kern)
        at.append(at[-1] + kern + wide)
        before = char
    return at, kerns


def width(text, font):
    """The width of one line in points, before it is rounded up to a pixel."""
    return edges(text, font)[0][-1]


def size(broken, room, font):
    """The size of broken lines. A space may hang over the end of the room."""
    widest = up(max(width(line, font) for line in broken))
    return widest if room is None else min(widest, room), height(len(broken), font)


def breaks(text):
    """The places where a new line may start: after spaces, slashes and the hyphen of a word with one, and around Chinese and
    Japanese characters."""
    return [found.end() for found in re.finditer(ASCII_BREAK if text.isascii() else BREAK, text)]


@lru_cache(maxsize=8192)
def lines(text, room, font, most=None):
    """Break the text into lines that fit the room. A word longer than the room breaks anywhere, and text beyond the last
    allowed line ends in an ellipsis. Lines keep their trailing spaces, which take no room."""
    result = []
    first = 0
    paragraphs = text.split("\n")
    for number, paragraph in enumerate(paragraphs):
        at, kerns = edges(paragraph, font)
        start, length = 0, len(paragraph)
        stops = [*breaks(paragraph), length]
        while True:
            left = at[start] + (kerns[start] if start < length else 0)
            end = start
            for index in range(bisect_right(stops, start), len(stops)):
                ink = stop = stops[index]
                while ink > start and paragraph[ink - 1].isspace():
                    ink -= 1
                if at[ink] - left > room + SLACK:
                    break
                end = stop
            if end == start < length:
                end = start + 1
                while end < length and at[end + 1] - left <= room + SLACK:
                    end += 1
            if len(result) + 1 == most and (end < length or number + 1 < len(paragraphs)):
                return (*result, shorten(paragraph[start:], room, font))
            result.append(paragraph[start:end])
            start = end
            if start >= length:
                break
        push_out(result, first, room, font)
        first = len(result)
    return tuple(result)


def push_out(result, first, room, font):
    """Move a word down to a paragraph's last line if that line is a single short word, as iOS does."""
    if len(result) - first < 2 or " " in result[-1].strip() or width(result[-1], font) > room * SHORT:
        return
    words = re.match(r"(.*\S\s+)(\S+\s+)$", result[-2])
    if words and width(words[2] + result[-1].rstrip(), font) <= room + SLACK:
        result[-2:] = words[1], words[2] + result[-1]


def shorten(text, room, font):
    """As much of the text as fits with an ellipsis after it."""
    at, _ = edges(text, font)
    left = room + SLACK - width("…", font)
    count = max(1, bisect_left(at, left) - 1)
    return text[:count].rstrip() + "…"


def up(value):
    """Round up to a pixel of the phone, as iOS does with text sizes."""
    return math.ceil(value * 3 - 1e-6) / 3


@lru_cache(maxsize=None)
def scaled(style, size):
    """The size and the pitch of a text style at a Dynamic Type size."""
    return tuple(map(int, SCALES[style].split()[TYPE_SIZES.index(size)].split("/")))


def pitch(font):
    """The distance from one baseline to the next. Text styles keep lines further apart than other fonts of the same size."""
    if font.face:
        return tall(font) + font.size * font.face.gap
    if type(font.style) is tuple:
        return scaled(*font.style)[1]
    return PITCH.get(font.style, font.size * RATIO)


def tall(font):
    """The height of one line, before it is rounded up to a pixel."""
    return font.size * (font.face.ascent + font.face.descent if font.face else RATIO)


def beside(font):
    """The default gaps above and below a text beside something else, as recorded in FontGaps and StyleGaps: from its letters to the end
    of its line, and a tenth of a line in whole pixels."""
    above, below = (font.face.descent, font.face.ascent + font.face.descent - font.face.cap) if font.face else (0.2412, 0.48875)
    more = up(tall(font) / 10)
    return above * font.size + more, below * font.size + more


def height(count, font):
    return up(tall(font) + (count - 1) * pitch(font))


def ascent(font):
    """From the top of a line to its baseline."""
    return font.size * (font.face.ascent if font.face else ASCENT)
