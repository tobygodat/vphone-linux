"""Set one text: its limits, alignment, spacing, scale, decoration and joined parts. text.py measures and breaks plain lines."""

import math
import re
from bisect import bisect_right
from collections import namedtuple
from functools import cached_property

import text as fonts

SIDES = {"leading": 0, "center": 0.5, "trailing": 1}
PATTERNS = {"solid": "", "dot": "1 2", "dash": "4 3", "dashDot": "4 2 1 2", "dashDotDot": "4 2 1 2 1 2"}
# What a text inherits from the views around it, apart from its font and color.
KEYS = {"lines", "textAlignment", "lineSpacing", "minimumScale", "truncation", "weight", "design", "slanted", "monospacedDigit",
        "underline", "strikethrough", "kerning", "tracking", "baselineOffset"}
SMALLEST = 0.01
ENDINGS = re.compile("\r\n|[\r\u2028\u2029]")

Run = namedtuple("Run", "text env font icon", defaults=[None])
# A symbol or picture in a line: its node, its width, and what of it is above the letters' line and below.
Icon = namedtuple("Icon", "node width up down")
MARK = "\ufffc"


def dressed(env):
    """The settings that change the font, put where the drawing reads the font."""
    if "slanted" in env:
        env = {**env, "italic": env["slanted"]}
    if "design" in env and "fontDesign" not in env:
        env = {**env, "fontDesign": env["design"]}
    return env


def spacing(env):
    return env.get("tracking", env.get("kerning", 0))


class Text:
    """The lines of a text at one scale. A line is a list of parts: the index of a run and its characters."""

    def __init__(self, runs, env, scale=1):
        runs = [run if run.text.isprintable() else run._replace(text=ENDINGS.sub("\n", run.text)) for run in runs]
        if scale != 1:
            runs = [run._replace(font=run.font._replace(size=run.font.size * scale, style=None),
                                 icon=run.icon and Icon(run.icon.node, *(length * scale for length in run.icon[1:]))) for run in runs]
        self.runs, self.env, self.scale = runs, env, scale
        self.font = max((run.font for run in runs), key=lambda font: font.size)
        self.title = "".join(run.text for run in runs)
        self.mode = env.get("truncation", "tail")
        self.plain = len(runs) == 1 and not runs[0].icon and not spacing(runs[0].env) and self.mode == "tail"
        self.line = fonts.height(1, self.font)
        self.pitch = fonts.pitch(self.font)
        if env.get("lineSpacing"):
            self.pitch = max(self.pitch, (fonts.tall(self.font) if self.font.face else self.line) + env["lineSpacing"])
        self.lift = max((run.env.get("baselineOffset", 0) for run in runs), default=0)
        self.drop = max((-run.env.get("baselineOffset", 0) for run in runs), default=0)
        self.up, self.down = max(0, self.lift), max(0, self.drop)
        icons, ascent = [run.icon for run in runs if run.icon], fonts.ascent(self.font)
        self.over = max([icon.up - ascent for icon in icons] + [0])
        self.under = max([icon.down - fonts.tall(self.font) + ascent for icon in icons] + [0])
        self.ascent = ascent + self.up + self.over

    def height(self, count):
        """Spacing that the app asked for starts from the height of a line, and not from the usual distance between them."""
        return fonts.up(fonts.tall(self.font) + self.over + self.under + (count - 1) * self.pitch) + self.up + self.down

    def fitting(self, height):
        """How many lines fit a height. There is always one."""
        return max(1, int((height + 0.5 - self.height(1)) / self.pitch) + 1)

    def width(self, line):
        return sum(self.length(self.runs[run], part) for run, part in line)

    def length(self, run, part):
        """The width of some characters of a run. An ellipsis can stand behind an icon."""
        icons = part.count(MARK) if run.icon else 0
        letters = part.replace(MARK, "") if icons else part
        return icons * (run.icon.width if icons else 0) + (fonts.width(letters, run.font) if letters else 0) + len(letters) * spacing(run.env)

    def lines(self, room, most):
        """The lines, and whether something had to be left out."""
        if self.plain:
            lines = fonts.lines(self.title, room, self.font, most)
            cut = most is not None and len(lines) == most and len(fonts.lines(self.title, room, self.font)) > most
            return [[(0, line)] for line in lines], cut
        return self.joined(room, most)

    def joined(self, room, most):
        at, owner = [0], []
        for index, run in enumerate(self.runs):
            if run.icon:
                at.append(at[-1] + run.icon.width)
                owner.append(index)
                continue
            extra = spacing(run.env)
            places, _ = fonts.edges(run.text.replace("\n", " "), run.font)
            for a, b in zip(places, places[1:]):
                at.append(at[-1] + b - a + extra)
            owner += [index] * len(run.text)
        spans, start = [], 0
        for paragraph in self.title.split("\n"):
            end = start + len(paragraph)
            stops = [*(start + stop for stop in fonts.breaks(paragraph)), end]
            while True:
                stop = start
                for index in range(bisect_right(stops, start), len(stops)):
                    ink = start + len(self.title[start : stops[index]].rstrip())
                    if at[ink] - at[start] > room + SMALLEST:
                        break
                    stop = stops[index]
                if stop == start < end:
                    stop = max(start + 1, bisect_right(at, at[start] + room + SMALLEST, start, end + 1) - 1)
                spans.append((start, stop))
                start = stop
                if start >= end:
                    break
            start = end + 1
        if most is None or len(spans) <= most:
            return [self.parts(owner, range(*span)) or [(0, "")] for span in spans], False
        first = spans[most - 1][0]
        last = self.shortened(at, owner, first, room)
        return [*(self.parts(owner, range(*span)) or [(0, "")] for span in spans[: most - 1]), last], True

    def shortened(self, at, owner, first, room):
        """What is left of the last line, with an ellipsis where the text was cut."""
        end = first + len(self.title[first:].split("\n")[0]) if self.mode == "tail" else len(self.title)
        dots = fonts.width("…", self.runs[owner[min(first, len(owner) - 1)]].font)
        left = room - dots + SMALLEST
        head = end - first
        tail = 0
        if at[end] - at[first] > left:
            share = {"tail": left, "middle": left / 2, "head": 0}[self.mode]
            head = max(0, bisect_right(at, at[first] + share, first, end + 1) - 1 - first)
            if self.mode != "tail":
                from_end = at[end] - (left - (at[first + head] - at[first]))
                tail = end - next((i for i in range(first + head, end + 1) if at[i] >= from_end), end)
        if self.mode == "tail":
            head = max(1, head)
        before = self.parts(owner, range(first, first + head))
        after = self.parts(owner, range(end - tail, end))
        if before:
            run, part = before[-1]
            before[-1] = run, part.rstrip() + "…"
        elif after:
            after[0] = after[0][0], "…" + after[0][1].lstrip()
        else:
            before = [(owner[first], "…")]
        if before and after and before[-1][0] == after[0][0]:
            after[0] = after[0][0], before.pop()[1] + after[0][1]
        return before + after

    def parts(self, owner, places):
        result = []
        for place in places:
            if result and result[-1][0] == owner[place]:
                result[-1][1].append(self.title[place])
            else:
                result.append((owner[place], [self.title[place]]))
        return [(run, "".join(chars)) for run, chars in result]


class Setting:
    """A text with everything around it that decides its size."""

    def __init__(self, runs, env, limit=None):
        self.runs, self.env = runs, env
        self.full = Text(runs, env)
        self.least, self.most = [limit, limit] if limit else env.get("lines") or (None, None)
        self.least = None if limit else self.least
        self.smallest = env.get("minimumScale", 1)
        self.side = env.get("textAlignment")
        self.done = {}

    @cached_property
    def single(self):
        """One plain line takes its natural size for any proposal that fits every prefix, regardless of height."""
        if self.full.plain and "\n" not in self.full.title:
            edges, _ = fonts.edges(self.full.title, self.full.font)
            wide = fonts.up(edges[-1])
            if max(edges) <= wide:
                return wide, self.full.height(self.least or 1)

    def set(self, width, height):
        """The text at its scale, and its lines."""
        if (size := self.single) and (width is None or width >= size[0]):
            return self.full, [[(0, self.full.title)]]
        key = width, height
        if key not in self.done:
            self.done[key] = self.fit(math.inf if width is None else max(0, width), height)
        return self.done[key]

    def attempt(self, text, room, height):
        most = self.most
        if height is not None and height != math.inf:
            fitting = text.fitting(height)
            most = fitting if most is None else min(most, fitting)
        lines, cut = text.lines(room, most)
        return text, lines, cut

    def fit(self, room, height):
        text, lines, cut = self.attempt(self.full, room, height)
        if cut and self.smallest < 1:
            low, high = self.smallest, 1
            text, lines, cut = self.attempt(Text(self.runs, self.env, low), room, height)
            for _ in range(0 if cut else 8):
                middle = (low + high) / 2
                tried = self.attempt(Text(self.runs, self.env, middle), room, height)
                if tried[2]:
                    high = middle
                else:
                    low, (text, lines, _) = middle, tried
        return text, lines

    def size(self, width, height):
        if (size := self.single) and (width is None or width >= size[0]):
            return size
        text, lines = self.set(width, height)
        widest = fonts.up(max(map(text.width, lines)))
        if width is not None:
            widest = min(widest, max(width, text.font.size * 0.2))
        return widest, text.height(max(len(lines), self.least or 1))

    def baseline(self, width, height, last):
        text, lines = self.set(width, height)
        return text.ascent + ((len(lines) - 1) * text.pitch if last else 0)


def color_or_none(value, colors):
    return value is None or isinstance(value, str) and value in colors


def valid(key, value, colors):
    """Whether a saved setting can be drawn safely."""
    def number(value, low, high):
        return type(value) in (int, float) and low <= value <= high

    if key == "lines":
        return isinstance(value, list) and len(value) == 2 and all(v is None or type(v) is int and 1 <= v <= 10_000 for v in value)
    if key in ("underline", "strikethrough"):
        return value is None or (isinstance(value, list) and len(value) == 2 and isinstance(value[0], str) and value[0] in PATTERNS
                                 and color_or_none(value[1], colors))
    if key in ("slanted", "monospacedDigit"):
        return type(value) is bool
    if key == "weight":
        return type(value) is int and value in range(100, 901, 100)
    if key == "design":
        return isinstance(value, str) and value in ("default", "serif", "rounded", "monospaced")
    if key == "textAlignment":
        return isinstance(value, str) and value in SIDES
    if key == "truncation":
        return isinstance(value, str) and value in ("head", "middle", "tail")
    low, high = {"lineSpacing": (0, 10_000), "minimumScale": (0, 1)}.get(key, (-10_000, 10_000))
    return number(value, low, high)
