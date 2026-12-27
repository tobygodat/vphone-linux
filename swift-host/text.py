"""Measure text and break it into lines, as close to iOS as an open font gets.

Widths are Inter's own advances and kerning (font/metrics.json) with a small correction toward the widths of whole strings
recorded on an iPhone: a scale for each weight, a spacing for each size and one value for digits (font/fitted.json). See
font/README.md for how they were made, how close they are and what happens to text that Inter lacks.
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
PIXEL = 1 / 3
RATIO = 1.19336
ASCENT = 0.951
PITCH = {"largeTitle": 41, "title": 34, "title2": 28, "title3": 25, "headline": 22, "body": 22, "callout": 21, "subheadline": 20,
         "footnote": 18, "caption": 16, "caption2": 13}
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

Font = namedtuple("Font", "size weight design italic style", defaults=(400, "default", False, None))


def between(points, at):
    """The value at a place between known points, or that of the nearest one outside them."""
    places = [place for place, _ in points]
    index = bisect_left(places, at)
    if index == 0 or index == len(points):
        return points[min(index, len(points) - 1)][1]
    (low, before), (high, after) = points[index - 1 : index + 1]
    return before + (after - before) * (at - low) / (high - low)


class Metrics:
    """Inter's numbers, in units of the font."""

    def __init__(self):
        data = json.loads((HERE / "metrics.json").read_text())
        self.em, self.first, self.second, self.pairs = data["em"], data["first"], data["second"], data["pairs"]
        self.place = {char: index for index, char in enumerate(data["chars"])}
        self.weights = [(int(weight), advances) for weight, advances in data["advances"].items()]


@lru_cache(maxsize=1)
def metrics():
    return Metrics()


@lru_cache(maxsize=1)
def fitted():
    data = json.loads((HERE / "fitted.json").read_text())
    for key in ("scale", "spacing", "emoji"):
        data[key] = [(float(place), value) for place, value in data[key].items()]
    return data


class Inter(dict):
    """The advance and the two kerning classes of each character at one weight, in ems, worked out on first use."""

    def __init__(self, weight):
        inter = metrics()
        for (low, light), (high, heavy) in zip(inter.weights, inter.weights[1:]):
            if weight <= high:
                break
        self.light, self.heavy, self.part = light, heavy, max(0, min(1, (weight - low) / (high - low)))

    def __missing__(self, char):
        inter = metrics()
        index = inter.place[char]
        advance = self.light[index] + (self.heavy[index] - self.light[index]) * self.part
        self[char] = result = advance / inter.em, inter.pairs[inter.first[index]], inter.second[index]
        return result


class Corrected(dict):
    """The same for one font, in points and with the correction toward iOS."""

    def __init__(self, font):
        fit = fitted()
        size, design = font.size, "italic" if font.italic and font.design == "default" else font.design
        stretch, extra = fit["designs"].get(design, (1, 0))
        scale, spacing = between(fit["scale"], font.weight) * stretch, between(fit["spacing"], size) * stretch + extra
        digit = spacing + fit["digit"] * stretch
        if design == "monospaced":
            scale, spacing, digit = 0, fit["monospaced"], fit["monospaced"]
        self.inter, self.scale, self.spacing, self.digit = inter_at(font.weight), scale * size, spacing * size, digit * size
        self.kerning = self.scale / metrics().em
        self.added = {name: ems * size for name, ems in fit["scripts"].items()} | {"emoji": between(fit["emoji"], size) * size, "mark": 0}

    def __missing__(self, char):
        advance, after, second = self.inter[char]
        self[char] = result = advance * self.scale + (self.digit if char.isdigit() else self.spacing), after, second
        return result


inter_at = lru_cache(maxsize=16)(Inter)
corrected = lru_cache(maxsize=64)(Corrected)


def script(char):
    code = ord(char)
    return next((name for name, low, high in SCRIPTS if low <= code <= high), "other")


def kinds(text):
    """What each character is: in Inter, a mark that takes no room, the start of an emoji, or of a script that Inter lacks."""
    inter = metrics().place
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
    known = corrected(font)
    here, at, kerns, row = 0, [0], [], None
    if all(map(metrics().place.__contains__, text)):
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


@lru_cache(maxsize=1024)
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


def pitch(font):
    """The distance from one baseline to the next. Text styles keep lines further apart than other fonts of the same size."""
    return PITCH.get(font.style, font.size * RATIO)


def height(count, font):
    return up(font.size * RATIO + (count - 1) * pitch(font))


def ascent(font):
    """From the top of a line to its baseline."""
    return font.size * ASCENT
