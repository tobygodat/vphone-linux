"""Place and draw a screen whose modifiers keep their order, by the layout rules Apple's recordings show.

Each view gets a proposed size, answers with its own size and is placed by its parent. None in a proposal asks for the
ideal size. Recorded frames are in tests/fixtures/layout. text.py measures the text.
"""

import math
import re
from collections import namedtuple
from contextlib import contextmanager, nullcontext

import icons
import mesh
import paint
import shades
import text as fonts
import typeset
from render import (
    FAMILIES, IMAGE_FILE, PHONE_COLORS, PHONE_TYPE, POINTS, SIZES, font_weight, printable, rect, sized_symbol,
    typeface, valid_gradient,
)

INHERITED = ("font", "fontSize", "fontWeight", "fontDesign", "fontName", "fontScale", "typeSize", "italic", "bold", "foreground", "paint", "tint", "style", "disabled",
             "progressStyle", "gaugeTint", "gaugeAlong", "controlSize", "buttonShape", "buttonRadius", "symbolMode", "symbolScale", "symbolVariant", *typeset.KEYS)
SYMBOL_MODES = {"monochrome", "hierarchical", "palette", "multicolor"}
SYMBOL_VARIANTS = {"none", "circle", "square", "rectangle", "fill", "slash"}
REDACTED = "#0000002e"
CHROME = {"bordered", "borderedProminent"}
# The titles of disabled buttons, as recorded: on their own, on a gray button, in a row of a list and in a tool bar.
DISABLED, DISABLED_CHROME, DISABLED_ROW = "#3c3c434d|#ebebf54d", "#3c3c4339|#ebebf539", "#00000040|#ffffff40"
DISABLED_BAR = "#3c3c4370|#ffffff3a"
PLACES = {"leading": 0, "top": 0, "center": 0.5, "trailing": 1, "bottom": 1}
MAX_HEIGHT = 20000
# How much of the screen the keyboard takes, as recorded in KeyboardScrolls and KeyboardToolbar, and how much more a bar above it.
KEYBOARD, KEYBOARD_BAR = 328, 14

Rect = namedtuple("Rect", "x y w h")


def number(value):
    return math.inf if value == "infinity" else value


def symbol_size(node, env, font):
    """The frame of a symbol or picture."""
    if "symbol" in node:
        return node["symbol"]["width"], node["symbol"]["height"]
    return icons.size(node, env, font)


def joined(inner, outer):
    """The symbol variants of a view inside of another with its own. They add up, unless the inner one is none."""
    return inner if inner == "none" else ".".join(dict.fromkeys(f"{outer}.{inner}".split(".")))


BOX, TEXT, SYMBOL = (frozenset([kind]) for kind in ("box", "text", "symbol"))
# The default gaps of a column that iOS 27.2 gives with the body font, by what is above and below. Other pairs with a symbol have none.
GAPS = {("text", "text"): 2, ("text", "box"): 10.66, ("box", "text"): 6.43, ("symbol", "box"): 3, ("box", "symbol"): 2}


def edge_gap(above, below):
    """FontGaps: the lower text supplies the leading. Beside a box an app font adds 0.13 or 0.40 em to its descent."""
    if isinstance(below, fonts.Font):
        if below.face:
            return below.size * (below.face.descent + 0.13) if above == "box" else 0
        if isinstance(above, fonts.Font):
            return fonts.up(max(0, fonts.pitch(below) - fonts.tall(below)))
        below = "text"
    if isinstance(above, fonts.Font):
        if below == "box":
            return above.size * (above.face.descent + 0.40)
        above = "text"
    return GAPS.get((above, below), 0)


class View:
    """A view with nothing inside. Subclasses answer `measure` and draw themselves in `place`."""

    priority = 0
    depth = 0
    # What stands at the top and at the bottom. It decides the default gaps to the views above and below.
    ends = BOX, BOX

    def __init__(self):
        self.sizes = {}

    def size(self, width, height):
        key = width, height
        if key not in self.sizes:
            self.sizes[key] = self.measure(width, height)
        return self.sizes[key]

    def measure(self, width, height):
        return 10 if width is None else width, 10 if height is None else height

    def place(self, x, y, width, height, draw):
        pass

    def baseline(self, width, height, last):
        """From the top to the baseline of the first or last text inside, or None without one."""
        return None

    # Whether this view or one inside has a guide of the app's own.
    guided = False

    def guide(self, name, axis, width, height):
        """Where the app put a line of this view, from the top or the leading edge, or None without a guide for it."""
        return None

    def find_line(self, name, axis, width, height):
        """Where a line of this view is. Measure.swift has the same rules."""
        found = self.guide(name.split("|", 1)[0], axis, width, height) if self.guided else None
        if found is not None:
            return found
        long = self.size(width, height)[axis]
        if name[0] == "@":
            return answer(name, *self.size(width, height))
        if name in BASELINES:
            base = self.baseline(width, height, BASELINES[name])
            return long if base is None else base
        return long * PLACES.get(name, 0.5)


BASELINES = {"firstTextBaseline": False, "lastTextBaseline": True}


def answer(name, width, height):
    """What the app's code said for the nearest size. The name of a line of its own ends with the sizes and answers."""
    known = [tuple(map(float, part.split())) for part in name.split("|")[1:]]
    return min(known, key=lambda one: abs(one[0] - width) + abs(one[1] - height))[2] if known else 0


def met(name, places):
    """Where a container has a line, by the guides in it. The middle of several is a guess."""
    if not places:
        return None
    return (max if BASELINES[name] else min)(places) if name in BASELINES else sum(places) / len(places)


class Blank(View):
    """The box around an aligned view, for the usual place of a line in it."""

    def __init__(self, width, height):
        super().__init__()
        self.own = width, height

    def measure(self, width, height):
        return self.own


def starts(child, own, inner, alignment, host=None, offer=()):
    """Where a view starts in a box, so that their lines meet. `host` is the view that the box belongs to, if it may have guides."""
    size, result = child.size(*inner), []
    for axis, name in enumerate(alignment):
        if child.guided or host and host.guided or name[0] == "@":
            base = host.find_line(name, axis, *offer) if host else Blank(*own).find_line(name, axis, None, None)
            result.append(base - child.find_line(name, axis, *inner))
        else:
            result.append((own[axis] - size[axis]) * PLACES.get(name, 0.5))
    return result


class Spacer(View):
    """Takes what the other views leave, and only along its stack."""

    priority = -math.inf
    ends = frozenset(), frozenset()

    def __init__(self, axis=None, least=8):
        super().__init__()
        self.axis, self.least = axis, least

    def measure(self, width, height):
        along = [max(self.least, v or 0) for v in (width, height)]
        return (along[0], 0) if self.axis == 0 else (0, along[1]) if self.axis == 1 else tuple(along)


class Divider(View):
    def __init__(self, axis):
        super().__init__()
        self.axis = axis

    def measure(self, width, height):
        return (1 / 3, 10 if height is None else height) if self.axis == 0 else (10 if width is None else width, 1 / 3)

    def place(self, x, y, width, height, draw):
        draw.rect(Rect(x, y, *self.size(width, height)), draw.shade("#c6c6c8"))


class Fill(View):
    def __init__(self, node, env):
        super().__init__()
        self.node, self.env = node, env

    def measure(self, width, height):
        width, height = super().measure(width, height)
        return (min(width, height),) * 2 if self.node.get("shape") == "circle" else (width, height)

    def place(self, x, y, width, height, draw):
        draw.fill(self.node, self.env, Rect(x, y, *self.size(width, height)))


class Label(View):
    """A text or symbol, or the text of a control."""

    DOT = 0.6  # how far apart the dots of a secure field are, as a share of the font size

    def __init__(self, node, env, draw, *, color=None, lines=None):
        super().__init__()
        self.node, self.env, self.color, self.limit = node, env, color, lines
        self.type = draw.type(env)
        self.font, self.weight, self.line = self.type.size, self.type.weight, fonts.height(1, self.type)
        self.title = node.get("value") or node["title"] if node["kind"] == "field" else node["title"]
        self.dots = len(node.get("value") or "") if node.get("fieldForm") == "secure" else 0
        if self.dots:
            self.title = "•" * self.dots
        self.icon = symbol_size(node, env, self.type) if node.get("isSymbol") and node["kind"] == "text" else None
        end = TEXT if not node.get("isSymbol") else SYMBOL if self.icon is not None and "file" not in node.get("symbol", {}) else BOX
        if end == TEXT and self.type.face:
            self.ends = (frozenset([self.type]),) * 2
        elif end == TEXT and draw.phone and draw.typefaces:
            self.ends = frozenset([self.type]), TEXT
        else:
            self.ends = end, end
        runs = [typeset.Run(self.title, env, self.type)]
        if "parts" in node:
            joined, = node["parts"]
            inner = [Builder.surroundings(run, env) for run in joined]
            runs = [self.run(run, around, draw.type(around)) for run, around in zip(joined, inner) if run["title"]] or runs
        self.setting = typeset.Setting(runs, env, lines)

    @staticmethod
    def run(node, env, font):
        if not node.get("isSymbol"):
            return typeset.Run(node["title"], env, font)
        wide, high = symbol_size(node, env, font)
        is_file = "file" in node.get("symbol", {})
        up = high if is_file else high / 2 + icons.DROP * font.size
        # SymbolRows has a line that is a point higher than its text and its star need at 17 points.
        return typeset.Run(typeset.MARK, env, font, typeset.Icon(node, wide, up, high - up + (0 if is_file else font.size / 17)))

    def measure(self, width, height):
        if self.icon:
            return self.icon
        if self.dots:
            wide = self.dots * self.DOT * self.font
            return wide if width is None else min(wide, width), self.line
        return self.setting.size(width, height)

    def baseline(self, width, height, last):
        if self.icon:
            return self.icon[1] if "file" in self.node.get("symbol", {}) else self.icon[1] / 2 + icons.DROP * self.font
        return self.setting.baseline(width, height, last)

    def place(self, x, y, width, height, draw):
        box = Rect(x, y, *self.size(width, height))
        if self.icon:
            draw.symbol(self.node, self.env, box)
        else:
            draw.label(self, self.setting.set(width, height), box)


class Picture(View):
    """A resizable image: any size, or its own when nobody proposes one."""

    def __init__(self, node, env, draw):
        super().__init__()
        self.node, self.env = node, env
        self.own = node["stretch"] if "file" in node.get("symbol", {}) else icons.size(node, env, draw.type(env), True)

    def measure(self, width, height):
        own = self.own
        return own[0] if width is None else width, own[1] if height is None else height

    def place(self, x, y, width, height, draw):
        draw.symbol(self.node, self.env, Rect(x, y, *self.size(width, height)))


class Pair(View):
    """The symbol and title of a `Label` in a button."""

    ends = TEXT, TEXT

    def __init__(self, label, node, env):
        super().__init__()
        self.label, self.node, self.env = label, node, env
        self.icon = symbol_size({**node, "title": node["value"]}, env, label.type)

    def measure(self, width, height):
        w, h = self.label.size(None if width is None else max(0, width - self.icon[0] - 8), height)
        return w + self.icon[0] + 8, max(h, self.icon[1])

    def place(self, x, y, width, height, draw):
        w, h = self.size(width, height)
        label = self.label.size(None if width is None else max(0, width - self.icon[0] - 8), height)
        leads = self.node.get("symbol", {}).get("leading", True)
        icon = Rect(x if leads else x + w - self.icon[0], y + (h - self.icon[1]) / 2, *self.icon)
        text = Rect(x + self.icon[0] + 8 if leads else x, y + (h - label[1]) / 2, *label)
        draw.pair(self.label, self.node, self.env, icon, text)

    def baseline(self, width, height, last):
        room = None if width is None else max(0, width - self.icon[0] - 8)
        return (self.size(width, height)[1] - self.label.size(room, height)[1]) / 2 + self.label.baseline(room, height, last)


class Switch(View):
    def __init__(self, label, node, env):
        super().__init__()
        self.label, self.node, self.env = label, node, env
        self.tall = 22 if env.get("row") else 28

    def measure(self, width, height):
        if self.node.get("unlabeled"):
            return 62, self.tall
        w, h = self.label.size(None if width is None else max(0, width - 70), None)
        return w + 70 if width is None else width, max(self.tall, h)

    def place(self, x, y, width, height, draw):
        w, h = self.size(width, height)
        with draw.faded(0.5) if self.env.get("disabled") else nullcontext():
            draw.switch(self.node, self.env, Rect(x + w - 62, y + h / 2 - 14, 62, 28))
        if self.node.get("unlabeled"):
            draw.lines.append("<text />")
            return
        label = self.label.size(max(0, w - 70), None)
        self.label.place(x, y + (h - label[1]) / 2, max(0, w - 70), None, draw)

    def baseline(self, width, height, last):
        w, h = self.size(width, height)
        room = max(0, w - 70)
        return (h - self.label.size(room, None)[1]) / 2 + self.label.baseline(room, None, last)


class Input(View):
    def __init__(self, label, node):
        super().__init__()
        self.label, self.pad, self.form = label, 7 if "textFieldStyle" in node else 0, node.get("fieldForm")
        self.empty = not node.get("value")

    def measure(self, width, height):
        natural = self.label.size(None, None)[0] + 2 * self.pad
        w = natural if width is None else width
        if self.form == "editor":
            return w, self.label.size(max(1, w - 10), None)[1] + 16 if height is None else height
        if self.form == "search":
            return w, 44 if height is None else height
        high = max(22, math.ceil(self.label.line - 1e-6))
        if self.form == "secure" and not self.pad:
            high = 21 if self.empty else self.label.line
        elif self.form == "tall":
            high = self.label.size(w - 2 * self.pad, None)[1] + 5 / 3
        return w, high + (12 if self.pad else 0)

    def place(self, x, y, width, height, draw):
        w, h = self.size(width, height)
        if self.pad:
            draw.rect(Rect(x, y, w, h), "#000" if draw.dark else "#fff", 6)  # on a dark sheet too
            draw.outline(Rect(x, y, w, h), draw.shade("#cccccc"), 1 / 3, 6)
        room = max(1, w - 2 * self.pad)
        if self.form == "search":
            if h > 28:
                draw.rect(Rect(x, y, w, h), draw.shade("#76768018"), h / 2)
            icon = Label({"kind": "text", "title": "magnifyingglass", "isSymbol": True}, {"foreground": "secondary"}, draw)
            iw, ih = icon.size(None, None)
            with draw.aside():
                draw.symbol(icon.node, icon.env, Rect(x + 12, y + (h - ih) / 2, iw, ih))
            self.label.place(x + 38, y + (h - self.label.line) / 2, max(1, w - 50), self.label.line, draw)
            return
        if self.form == "editor":
            draw.rect(Rect(x, y, w, h), draw.shade("#ffffff"))
            with draw.clip(Rect(x, y, w, h), 0):
                self.label.place(x + 5, y + 8, max(1, w - 10), None, draw)
            return
        if self.form == "tall":
            self.label.place(x + self.pad, y + (h - self.label.size(room, None)[1]) / 2, room, None, draw)
            return
        self.label.place(x + self.pad, y + (h - self.label.line) / 2, room, self.label.line, draw)

    def baseline(self, width, height, last):
        return (self.size(width, height)[1] - self.label.line) / 2 + fonts.ascent(self.label.type)


class Wrapper(View):
    def __init__(self, child):
        super().__init__()
        self.child = child
        self.priority, self.ends, self.depth, self.guided = child.priority, child.ends, child.depth, child.guided

    def guide(self, name, axis, width, height):
        at = self.child.guide(name, axis, *self.inner(width, height))
        return None if at is None else at + (self.above(width, height) if axis else self.aside(width, height))

    def measure(self, width, height):
        return self.child.size(width, height)

    def place(self, x, y, width, height, draw):
        self.child.place(x, y, width, height, draw)

    def inner(self, width, height):
        return width, height

    def above(self, width, height):
        """How far the child starts below the top."""
        return 0

    def aside(self, width, height):
        """How far the child starts from the leading edge."""
        return 0

    def baseline(self, width, height, last):
        at = self.child.baseline(*self.inner(width, height), last)
        return None if at is None else at + self.above(width, height)


class Control(Wrapper):
    """What a person taps. It holds the control's one label."""

    def __init__(self, child, node, env):
        super().__init__(child)
        self.node, self.env = node, env
        self.chrome = (12, 7) if node["kind"] == "button" and not node.keys() & {"gesture", "picker"} and env.get("style") in CHROME else (0, 0)
        if self.chrome[1]:
            self.ends = BOX, BOX
        self.full = env.get("row") and not self.chrome[0] and (node.get("navigationLink") or node.get("picker") == "row")

    def inner(self, width, height):
        pad = [2 * p for p in self.chrome]
        pad[0] += 20 if self.full else 0
        return [None if v is None else max(0, v - p) for v, p in zip((width, height), pad)]

    def above(self, width, height):
        return (self.size(width, height)[1] - self.child.size(*self.inner(width, height))[1]) / 2 if self.chrome[1] else 0

    def measure(self, width, height):
        w, h = self.child.size(*self.inner(width, height))
        w, h = w + 2 * self.chrome[0], h + 2 * self.chrome[1]
        if self.chrome[0] and self.env.get("buttonShape") == "circle":
            w = h = max(w, h)
        return max(w + 20, width or 0) if self.full else w, h

    def place(self, x, y, width, height, draw):
        box = Rect(x, y, *self.size(width, height))
        if self.node.get("picker") == "menu" and self.env.get("row"):
            # The button is a little higher than its value, and it does not fill the row.
            high = max(box.h, self.child.value.size(None, None)[1] + 14) if isinstance(self.child, Choice) else box.h + 14
            draw.cell, box = None, Rect(x, y - (high - box.h) / 2, box.w, high)
        with draw.control(self.node, self.env, box, bool(self.chrome[0])):
            with draw.untitled("holdsOthers" in self.node) if "content" in self.node else nullcontext():
                inner = self.inner(width, height)
                w, h = self.child.size(*inner)
                self.child.place(x + (box.w - w) / 2 if self.chrome[0] else x, y + (box.h - h) / 2 if self.chrome[1] else y, *inner, draw)
            if self.full and (self.node.get("navigationLink") or self.node.get("selected")):
                draw.chevron(box) if self.node.get("navigationLink") else draw.check(box, self.env)


class Padding(Wrapper):
    def __init__(self, child, top, leading, bottom, trailing):
        super().__init__(child)
        self.edges = top, leading, bottom, trailing
        self.ends = tuple(BOX if pad else end for pad, end in zip((top, bottom), child.ends))

    def inner(self, width, height):
        top, leading, bottom, trailing = self.edges
        return (None if width is None else max(0, width - leading - trailing),
                None if height is None else max(0, height - top - bottom))

    def above(self, width, height):
        return self.edges[0]

    def aside(self, width, height):
        return self.edges[1]

    def measure(self, width, height):
        top, leading, bottom, trailing = self.edges
        w, h = self.child.size(*self.inner(width, height))
        return max(0, w + leading + trailing), max(0, h + top + bottom)

    def place(self, x, y, width, height, draw):
        self.child.place(x + self.edges[1], y + self.edges[0], *self.inner(width, height), draw)


class Guide(Wrapper):
    """A view with a line where the app put it."""

    def __init__(self, child, name, axis, answers):
        super().__init__(child)
        self.guided, self.name, self.axis, self.answers = True, name, axis, answers

    def guide(self, name, axis, width, height):
        if (name, axis) == (self.name, self.axis):
            return answer(self.answers, *self.child.size(width, height))
        return self.child.guide(name, axis, width, height)


class Aligned(Wrapper):
    """Puts its child in a box of another size."""

    def __init__(self, child, alignment):
        super().__init__(child)
        self.alignment = alignment

    def starts(self, width, height):
        return starts(self.child, self.size(width, height), self.inner(width, height), self.alignment)

    def above(self, width, height):
        return self.starts(width, height)[1]

    def aside(self, width, height):
        return self.starts(width, height)[0]

    def place(self, x, y, width, height, draw):
        left, top = self.starts(width, height)
        self.child.place(x + left, y + top, *self.inner(width, height), draw)


class Frame(Aligned):
    def __init__(self, child, width, height, alignment):
        super().__init__(child, alignment)
        self.fixed = width, height
        if height is not None:
            self.ends = BOX, BOX

    def inner(self, width, height):
        return tuple(proposed if own is None else own for own, proposed in zip(self.fixed, (width, height)))

    def measure(self, width, height):
        return tuple(own if own is not None else size for own, size in zip(self.fixed, self.child.size(*self.inner(width, height))))


class Limits(Aligned):
    """A flexible frame. A given maximum makes it greedy up to that size, a given minimum lets it shrink that far."""

    def __init__(self, child, limits, alignment):
        super().__init__(child, alignment)
        self.limits = limits[:3], limits[3:]

    def inner(self, width, height):
        proposals = [width, height]
        for axis, (low, ideal, high) in enumerate(self.limits):
            own = None
            if proposals[axis] is None:
                if ideal is None and (low or high is not None):
                    # As recorded, a child whose ideal length is outside the limits gets the nearest one inside.
                    own = self.child.size(*proposals)[axis]
                proposals[axis] = own if ideal is None else ideal
            if proposals[axis] is not None:
                proposals[axis] = max(low or 0, min(proposals[axis], math.inf if high is None else high))
                if proposals[axis] == own:
                    proposals[axis] = None
        return tuple(proposals)

    def measure(self, width, height):
        sizes = self.child.size(*self.inner(width, height))
        result = []
        for proposed, child, (low, ideal, high) in zip((width, height), sizes, self.limits):
            if proposed is None:
                proposed = child if ideal is None else ideal
                result.append(max(low or 0, min(proposed, math.inf if high is None else high)))
                continue
            least = child if low is None else low
            most = child if high is None else high
            result.append(max(least, min(proposed, max(most, least))))
        return tuple(result)


class Aspect(Aligned):
    def __init__(self, child, ratio, mode):
        super().__init__(child, ("center", "center"))
        self.ratio, self.fits = ratio, mode == "fit"

    def inner(self, width, height):
        own = self.child.size(None, None)
        ratio = self.ratio or (own[0] / own[1] if own[1] else 1)
        if width is None and height is None:
            return (own[0], own[0] / ratio) if self.ratio else own
        if width is None or height is not None and (width > height * ratio) == self.fits:
            return height * ratio, height
        return width, width / ratio

    def measure(self, width, height):
        return self.child.size(*self.inner(width, height))


class Fixed(Wrapper):
    """Keeps its child at its ideal size along the given axes."""

    def __init__(self, child, *axes):
        super().__init__(child)
        self.axes = axes

    def inner(self, width, height):
        return tuple(None if fixed else size for fixed, size in zip(self.axes, (width, height)))

    def measure(self, width, height):
        return self.child.size(*self.inner(width, height))

    def place(self, x, y, width, height, draw):
        self.child.place(x, y, *self.inner(width, height), draw)


class Own(Wrapper):
    """A UIKit view: its own size along each axis, unless it may grow or shrink there to the size it is offered."""

    def __init__(self, child, *flags):
        super().__init__(child)
        self.grows, self.shrinks = flags[:2], flags[2:]
        self.ends = BOX, BOX

    def fit(self, axis, proposed, own):
        if proposed is None or not (self.grows if proposed > own else self.shrinks)[axis]:
            return own
        return proposed

    def inner(self, width, height):
        own = self.child.size(None, None)
        width = self.fit(0, width, own[0])
        return width, self.fit(1, height, self.child.size(width, None)[1] if width < own[0] else own[1])

    def measure(self, width, height):
        return self.inner(width, height)

    def place(self, x, y, width, height, draw):
        self.child.place(x, y, *self.inner(width, height), draw)


# The numbers each effect takes, and their lowest and highest values.
EFFECTS = {
    "opacity": (1, 0, 1), "shadow": (3, -1e6, 1e6), "blur": (1, 0, 1e6), "solidBlur": (1, 0, 1e6), "offset": (2, -1e6, 1e6), "position": (2, -1e6, 1e6),
    "scale": (4, -1e6, 1e6), "rotate": (3, -1e6, 1e6), "z": (1, -1e6, 1e6), "clip": (0, 0, 0),
    "multiply": (0, 0, 0), "saturation": (1, -1e6, 1e6), "brightness": (1, -1e6, 1e6), "contrast": (1, -1e6, 1e6), "hue": (1, -1e6, 1e6),
    "luminance": (0, 0, 0), "turn": (8, -1e6, 1e6), "map": (9, -1e6, 1e6), "blend": (0, 0, 0), "group": (0, 0, 0), "draw": (0, 0, 0),
}


class Behind(Wrapper):
    """A view with others behind it, which get its size and never change it."""

    def __init__(self, child, back, alignment):
        super().__init__(child)
        self.back, self.alignment = back, alignment

    def place_back(self, x, y, width, height, draw):
        own = self.size(width, height)
        left, top = starts(self.back, own, own, self.alignment, self.child, (width, height))
        self.back.place(x + left, y + top, *own, draw)

    def place(self, x, y, width, height, draw):
        self.place_back(x, y, width, height, draw)
        self.child.place(x, y, width, height, draw)


class Front(Behind):
    """A view with others in front of it."""

    def place(self, x, y, width, height, draw):
        self.child.place(x, y, width, height, draw)
        self.place_back(x, y, width, height, draw)


class Mask(Behind):
    """Shows its child only as far as the other view is opaque."""

    def place(self, x, y, width, height, draw):
        with draw.masked() as put_child:
            self.place_back(x, y, width, height, draw)
            put_child()
            self.child.place(x, y, width, height, draw)


class Match(Wrapper):
    """A view that shares its place with others of the same name. Those that are no source stand where the source does and take no
    other room than before."""

    def __init__(self, child, name, position, size, across, down, is_source):
        super().__init__(child)
        self.name, self.position, self.sized, self.anchor, self.is_source = name, position, size, (across, down), is_source

    def place(self, x, y, width, height, draw):
        w, h = self.size(width, height)
        if self.is_source:
            draw.shared.setdefault(self.name, (Rect(x, y, w, h), self.anchor))
            self.child.place(x, y, width, height, draw)
            return
        if self.name not in draw.shared and self.name not in draw.places:
            draw.places[self.name] = None  # Another pass finds a source that comes later.
        source, anchor = draw.shared.get(self.name) or draw.places[self.name] or (None, None)
        if source:
            if self.sized:
                width, height = source.w, source.h
                w, h = self.child.size(width, height)
            if self.position:
                x, y = source.x + source.w * anchor[0] - w * self.anchor[0], source.y + source.h * anchor[1] - h * self.anchor[1]
        self.child.place(x, y, width, height, draw)


class Position(Wrapper):
    """Takes all the room there is and centers its child on a point."""

    def __init__(self, child, x, y):
        super().__init__(child)
        self.center = x, y

    def above(self, width, height):
        return self.center[1] - self.child.size(width, height)[1] / 2

    def measure(self, width, height):
        return tuple(own if size is None else size for own, size in zip(self.child.size(width, height), (width, height)))

    def place(self, x, y, width, height, draw):
        w, h = self.child.size(width, height)
        self.child.place(x + self.center[0] - w / 2, y + self.center[1] - h / 2, width, height, draw)


class Spot(Wrapper):
    """Takes all the room there is and puts its child's anchor at a fraction of it."""

    def __init__(self, child, x, y, *more):
        super().__init__(child)
        self.point, self.anchor, self.share = (x, y), more[:2], more[2:]

    def held(self, width, height):
        return self.child.size(*((v * share for v, share in zip((width, height), self.share)) if self.share else (None, None)))

    def above(self, width, height):
        h = self.held(width or 0, height or 0)[1]
        return (height or h) * self.point[1] - h * self.anchor[1]

    def measure(self, width, height):
        return tuple(own if size is None else size for own, size in zip(self.child.size(None, None), (width, height)))

    def place(self, x, y, width, height, draw):
        size = self.held(width, height)
        at = (start + room * point - own * anchor for start, room, point, own, anchor in zip((x, y), (width, height), self.point, size, self.anchor))
        self.child.place(*at, *size, draw)


class Effect(Wrapper):
    """Changes how its child is drawn, and never the layout."""

    def __init__(self, child, kind, *values):
        super().__init__(child)
        self.kind, self.values = kind, values

    def place(self, x, y, width, height, draw):
        kind, values = self.kind, self.values
        if kind == "offset":
            self.child.place(x + values[0], y + values[1], width, height, draw)
            return
        box = Rect(x, y, *self.size(width, height))
        with draw.effect(kind, values, box):
            self.child.place(x, y, width, height, draw)


class Paint(Wrapper):
    def __init__(self, child, step):
        super().__init__(child)
        self.step = step

    def place(self, x, y, width, height, draw):
        box = Rect(x, y, *self.size(width, height))
        kind, *values = self.step
        if kind == "fill":
            color, radius, shadow = values
            draw.rect(box, draw.ink({"foreground": color}, box) if color == "groupBox" else draw.color(color), radius, shadow)
            if not (radius or shadow):
                draw.spill(box, draw.color(color))
        if kind == "corners":
            with draw.clip(box, values[0]):
                self.child.place(x, y, width, height, draw)
            return
        self.child.place(x, y, width, height, draw)
        if kind == "border":
            draw.outline(box, draw.color(values[0]), values[1])


class Scheme(Wrapper):
    """Draws its child in light or dark mode."""

    def __init__(self, child, name):
        super().__init__(child)
        self.dark = name == "dark"

    def place(self, x, y, width, height, draw):
        with draw.scheme(self.dark):
            self.child.place(x, y, width, height, draw)


class Container(Wrapper):
    """Gives the shapes inside that ask for it the corners of this one."""

    def __init__(self, child, shape):
        super().__init__(child)
        self.shape = shape

    def place(self, x, y, width, height, draw):
        before, draw.container = draw.container, (self.shape, Rect(x, y, *self.size(width, height)))
        self.child.place(x, y, width, height, draw)
        draw.container = before


class Accent(Wrapper):
    """Draws its child with another accent color."""

    def __init__(self, child, color):
        super().__init__(child)
        self.accent = color

    def place(self, x, y, width, height, draw):
        before, draw.accent = draw.accent, draw.own_accent if self.accent == "accentColor" else self.accent
        self.child.place(x, y, width, height, draw)
        draw.accent = before


class Backing(Wrapper):
    """Draws its child with another background style."""

    def __init__(self, child, style):
        super().__init__(child)
        self.style = style

    def place(self, x, y, width, height, draw):
        before, draw.backing = draw.backing, self.style
        self.child.place(x, y, width, height, draw)
        draw.backing = before


class SafeArea(Wrapper):
    """Lets its child grow to the screen's edges where it already reaches the safe area. With "kept", a gradient does not grow with it."""

    def __init__(self, child, edges):
        super().__init__(child)
        self.edges = edges

    def place(self, x, y, width, height, draw):
        box = Rect(x, y, *self.size(width, height))
        grown = draw.bleed(box, self.edges)
        if {"top", "bottom"} <= set(self.edges) and box.y < draw.edge - 0.5 and box.y + box.h > draw.height - draw.bottom + 0.5:
            # As recorded, a view that is longer than the safe area is centered on the screen instead.
            return self.child.place(x, (draw.roof + draw.height - box.h) / 2, width, height, draw)
        draw.covers = draw.covers or grown.y < box.y
        draw.kept = box if "kept" in self.edges else None
        self.child.place(grown.x, grown.y, *((width, height) if grown == box else grown[2:]), draw)
        draw.kept = None


def default_gap(first, second):
    """The default gap in a column, as recorded in EdgeSpacing and SymbolStacks. Two edges with several kinds take the largest gap
    of a pair. Two boxes count only when there is no other pair."""
    above, below = first.ends[1], second.ends[0]
    gaps = [edge_gap(a, b) for a in above for b in below if (a, b) != ("box", "box")]
    return max(gaps) if gaps else 8 if above and below else 0


class Inset(Wrapper):
    """The view beside a bar of `safeAreaInset`. If the bar touches the safe area, the view reaches the edge of the screen behind it."""

    def __init__(self, child, bar, gap, top):
        super().__init__(child)
        self.bar, self.gap, self.top = bar, gap, top
        self.depth = bar.depth - 1

    def place(self, x, y, width, height, draw):
        w, h = self.size(width, height)
        taken = self.bar.size(width, None)[1] + self.gap
        before = draw.edge, draw.bottom
        if self.top:
            draw.edge = y if abs(y - taken - draw.edge) < 0.5 else draw.edge
        elif draw.ends(Rect(x, y, w, h + taken)):
            draw.bottom += taken
        self.child.place(x, y, width, height, draw)
        draw.edge, draw.bottom = before


def together(children):
    """The top and bottom of views that stand side by side or on each other."""
    return tuple(frozenset().union(*(child.ends[i] for child in children)) for i in (0, 1))


class Stack(View):
    """A row (axis 0) or column (axis 1). A row may align the first or last baselines of its texts instead of a side."""

    def __init__(self, axis, children, gap, alignment):
        super().__init__()
        self.axis, self.children = axis, children
        self.guided = any(child.guided for child in children)
        # The line on which the children meet, if one of them may have it anywhere. Otherwise a part of the spare room.
        named = isinstance(alignment, str)
        self.meets = alignment if named and (self.guided or alignment[0] == "@" or alignment in BASELINES) else None
        self.alignment = PLACES.get(alignment, 0.5) if named else alignment
        self.gaps = [self.spacing(a, b) if gap is None else gap for a, b in zip(children, children[1:])]
        self.plan, self.order = {}, {}
        if children:
            self.ends = (children[0].ends[0], children[-1].ends[1]) if axis else together(children)

    def spacing(self, first, second):
        if self.axis == 0:
            return 8 if first.ends[1] and second.ends[0] else 0
        return default_gap(first, second)

    def split(self, size):
        return size if self.axis == 0 else size[::-1]

    def ask(self, child, along, across):
        return child.size(across, along)[::-1] if self.axis else child.size(along, across)

    def groups(self, across):
        """At a given cross size, priority and flexibility decide the same order for every length."""
        if across not in self.order:
            least = [self.ask(child, 0, across)[0] for child in self.children]
            spread = [self.ask(child, math.inf, across)[0] - low for child, low in zip(self.children, least)]
            waiting = sum(least)
            groups = []
            for priority in sorted({child.priority for child in self.children}, reverse=True):
                group = [i for i, child in enumerate(self.children) if child.priority == priority]
                waiting -= sum(least[i] for i in group)
                groups.append((sorted(group, key=spread.__getitem__), waiting))
            self.order[across] = groups
        return self.order[across]

    def proposals(self, along, across):
        """Keep both the shares offered to the children and the sizes they chose for this proposal."""
        key = along, across
        if key in self.plan:
            return self.plan[key]
        if along is None or along == math.inf:
            shares = [along] * len(self.children)
            sizes = [self.ask(child, along, across) for child in self.children]
        else:
            left = along - sum(self.gaps)
            shares = [0] * len(self.children)
            sizes = [None] * len(self.children)
            for group, waiting in self.groups(across):
                left -= waiting
                for done, i in enumerate(group):
                    shares[i] = max(0, left / (len(group) - done))
                    sizes[i] = self.ask(self.children[i], shares[i], across)
                    left -= sizes[i][0]
                left += waiting
        self.plan[key] = shares, sizes
        return shares, sizes

    def measure(self, width, height):
        along, across = self.split((width, height))
        _, sizes = self.proposals(along, across)
        most = max((s[1] for s in sizes), default=0)
        if self.meets and sizes:
            bases = self.bases(along, across)
            most = max(bases) + max(size[1] - base for size, base in zip(sizes, bases))
        return self.split((sum(s[0] for s in sizes) + sum(self.gaps), most))

    def bases(self, along, across):
        """Where the line is in each child."""
        shares, _ = self.proposals(along, across)
        return [child.find_line(self.meets, 1 - self.axis, *self.split((share, across))) for child, share in zip(self.children, shares)]

    def tops(self, width, height, sizes):
        """How far each child starts from the top of a row or the leading edge of a column."""
        if not self.meets:
            room = self.split(self.size(width, height))[1]
            return [(room - size[1]) * self.alignment for size in sizes]
        bases = self.bases(*self.split((width, height)))
        return [max(bases) - base for base in bases]

    def guide(self, name, axis, width, height):
        along, across = self.split((width, height))
        shares, sizes = self.proposals(along, across)
        found, at = [], 0
        for child, share, size, top, gap in zip(self.children, shares, sizes, self.tops(width, height, sizes), [*self.gaps, 0]):
            inside = child.guide(name, axis, *self.split((share, across)))
            if inside is not None:
                found.append(inside + self.split((at, top))[axis])
            at += size[0] + gap
        return met(name, found)

    def baseline(self, width, height, last):
        """The highest first baseline, or the lowest last one."""
        along, across = self.split((width, height))
        shares, sizes = self.proposals(along, across)
        starts, at = [], 0
        for size, gap in zip(sizes, [*self.gaps, 0]):
            starts.append(at)
            at += size[0] + gap
        if self.axis == 0:
            starts = self.tops(width, height, sizes)
        inside = [child.baseline(*self.split((share, across)), last) for child, share in zip(self.children, shares)]
        found = [start + base for start, base in zip(starts, inside) if base is not None]
        return (max if last else min)(found) if found else None

    def place(self, x, y, width, height, draw):
        along, across = self.split((width, height))
        if across is None:  # Views that grow then fill the row or column, as recorded in ScrollCards.
            across = self.split(self.size(width, height))[1]
            width, height = self.split((along, across))
        at, start = self.split((x, y))
        shares, sizes = self.proposals(along, across)
        spots = []
        for child, share, size, top, gap in zip(self.children, shares, sizes, self.tops(width, height, sizes), [*self.gaps, 0]):
            spots.append((child, self.split((at, start + top)), self.split((share, across))))
            at += size[0] + gap
        for child, spot, room in sorted(spots, key=lambda spot: spot[0].depth):
            child.place(*spot, *room, draw)


class Layers(View):
    def __init__(self, children, alignment):
        super().__init__()
        self.children, self.alignment = children, alignment
        self.guided = any(child.guided for child in children)
        # Whether the views may meet elsewhere than at a part of their size.
        self.meets = self.guided or any(name[0] == "@" or name in BASELINES for name in alignment)
        if children:
            self.ends = together(children)

    def plan(self, width, height):
        """The size, and where each child starts."""
        sizes, places = [child.size(width, height) for child in self.children], []
        own = [max(side, default=0) for side in zip(*sizes)] or [0, 0]
        for axis, name in enumerate(self.alignment):
            if self.meets:
                lines = [child.find_line(name, axis, width, height) for child in self.children]
                most = max(lines, default=0)
                own[axis] = most + max((size[axis] - line for size, line in zip(sizes, lines)), default=0)
                places.append([most - line for line in lines])
            else:
                places.append([(own[axis] - size[axis]) * PLACES.get(name, 0.5) for size in sizes])
        return tuple(own), list(zip(*places))

    def measure(self, width, height):
        return self.plan(width, height)[0]

    def guide(self, name, axis, width, height):
        found = [(child.guide(name, axis, width, height), start[axis]) for child, start in zip(self.children, self.plan(width, height)[1])]
        return met(name, [inside + start for inside, start in found if inside is not None])

    def baseline(self, width, height, last):
        found = [(child.baseline(width, height, last), start[1]) for child, start in zip(self.children, self.plan(width, height)[1])]
        found = [base + start for base, start in found if base is not None]
        return (max if last else min)(found) if found else None

    def place(self, x, y, width, height, draw):
        for child, (left, top) in sorted(zip(self.children, self.plan(width, height)[1]), key=lambda one: one[0].depth):
            child.place(x + left, y + top, width, height, draw)


class Mark(Wrapper):
    """Gives one place to a view that is a single element for checks."""

    def __init__(self, child, node):
        super().__init__(child)
        self.node = node

    def place(self, x, y, width, height, draw):
        draw.mark(self.node, Rect(x, y, *self.size(width, height)))
        with draw.single("title" in self.node):
            self.child.place(x, y, width, height, draw)


class Bar(View):
    """How much of a task is done."""

    def __init__(self, node, env):
        super().__init__()
        self.node, self.env = node, env

    def measure(self, width, height):
        return 100 if width is None else width, 4

    def place(self, x, y, width, height, draw):
        draw.bar(self.node, self.env, Rect(x, y, *self.size(width, height)))


class Slide(View):
    """The track and knob of a slider."""

    def __init__(self, node, env):
        super().__init__()
        self.node, self.env = node, env

    def measure(self, width, height):
        return width or 0, 31

    def place(self, x, y, width, height, draw):
        box = Rect(x, y, *self.size(width, height))
        with draw.control(self.node, self.env, box, False):
            draw.slide(self.node, self.env, box)


class Spinner(View):
    def __init__(self, node, env):
        super().__init__()
        self.node, self.env, self.side = node, env, 37 if env.get("controlSize") in ("large", "extraLarge") else 20

    def measure(self, width, height):
        return self.side, self.side

    def place(self, x, y, width, height, draw):
        draw.spinner(self.node, self.env, Rect(x, y, self.side, self.side))


# How far the items of a bar start below its top at least when other views are above it, as recorded. A sheet's start lower anyway.
LOW = 10


class Screen(View):
    """A navigation or tool bar at the top, and the rest of the screen centered below it."""

    def __init__(self, bars, content):
        super().__init__()
        self.bars, self.content = bars, content

    def place(self, x, y, width, height, draw):
        w, h = self.size(width, height)
        start, bars = y, []
        first = self.bars[0] if self.bars else None
        while isinstance(first, (BarFill, Scheme)):
            first = first.child
        if isinstance(first, (TopBar, SearchRow, ScopeRow)) and abs(y - draw.edge) >= 0.5:
            first.drop = max(first.drop, LOW)
        for bar in self.bars:
            bars.append((bar, y))
            tall = bar.size(w, None)[1]
            y, h = y + tall, h - tall
        h = max(0, h)
        cw, ch = self.content.size(w, h)
        with draw.below(y, start) as put_bars:
            self.content.place(x + (w - cw) / 2, y + (h - ch) / 2, w, h, draw)
            put_bars(lambda: [bar.place(x, top, w, None, draw) for bar, top in bars])


class TopBar(View):
    """The top row of a navigation screen. Its middle keeps clear of both sides. A sheet's starts lower."""

    def __init__(self, leading, middle, trailing, drop):
        super().__init__()
        self.sides, self.middle, self.drop = (leading, trailing), middle, drop

    def measure(self, width, height):
        return 0 if width is None else width, 54 + self.drop

    def place(self, x, y, width, height, draw):
        y += self.drop
        ends = [x + 16, x + width - 16]
        for side, views in enumerate(self.sides):
            for view in views if side == 0 else reversed(views):
                w, h = view.size(None, None)
                view.place(ends[0] if side == 0 else ends[1] - w, y, None, None, draw)
                ends[side] += -w - 8 if side else w + 8
        if self.middle:
            if isinstance(self.middle, Names) and self.sides[1]:
                ends[1] -= 4
            room = max(0, ends[1] - ends[0])
            w, h = self.middle.size(room, None)
            at = max(ends[0], min(x + (width - w) / 2, ends[1] - w))
            self.middle.place(at, y + 22 - h / 2, room, None, draw)


class Names(Stack):
    """A title with a subtitle in the middle of a bar, as recorded in Subtitles. If they need all the room, both start at its left."""

    def __init__(self, names):
        super().__init__(1, names, 0, 0.5)

    def measure(self, width, height):
        # A text that is cut off may leave a little of its room.
        return width if width is not None and self.size(None, None)[0] > width else super().measure(width, height)[0], super().measure(width, height)[1]

    def place(self, x, y, width, height, draw):
        self.alignment = 0 if width is not None and self.size(None, None)[0] > width else 0.5
        super().place(x, y, width, height, draw)


class BarFill(Wrapper):
    """The row of a bar with a background, which goes on to the top of the screen, and below it over the rows that it covers.
    As recorded, a large title is not on it unless the app covers it.
    What is behind the background is drawn here, before it."""

    def __init__(self, child, paint, covered=(), behind=None):
        super().__init__(child)
        self.paint, self.covered, self.behind = paint, covered, behind

    def place(self, x, y, width, height, draw):
        w, h = self.size(width, height)
        if self.behind:
            self.behind.place(x, y + h, w, self.behind.size(w, None)[1], draw)
        box = Rect(x, draw.roof, w, y + h + sum(row.size(w, None)[1] for row in self.covered) - draw.roof)
        draw.rect(box, draw.ink({"paint": self.paint}, box))
        self.child.place(x, y, width, height, draw)


class Room(Wrapper):
    """The room of a view that another view draws."""

    def place(self, x, y, width, height, draw):
        pass


class SearchRow(View):
    """A search field below the title or, while someone searches, in place of the whole bar with a button that closes it."""

    def __init__(self, parts, drop, field):
        super().__init__()
        self.parts, self.drop, self.field = parts, drop, field
        self.is_away = "isAway" in field

    def measure(self, width, height):
        return 0 if width is None else width, 0 if self.is_away else 54 + self.drop

    def place(self, x, y, width, height, draw):
        if self.is_away:
            return draw.away(self.field, Rect(x + 16, y, width - 32, 0))
        y += self.drop
        room = width - 32 - (55 if len(self.parts) == 2 else 0)
        self.parts[0].place(x + 16, y, room, 44, draw)
        if len(self.parts) == 2:
            draw.glass(Rect(x + width - 60, y, 44, 44), 22, 6)
            self.parts[1].place(x + width - 60, y, 44, 44, draw)


class ScopeRow(View):
    """The scopes of an open search, below its field or at the top. The segments are higher than those of a picker, as recorded."""

    def __init__(self, segments, drop):
        super().__init__()
        self.segments, self.drop = segments, drop
        segments.HIGH = 35

    def measure(self, width, height):
        return 0 if width is None else width, 36 + self.drop

    def place(self, x, y, width, height, draw):
        self.segments.place(x + 16, y + self.drop, width - 32, None, draw)


class Middle(Wrapper):
    """Fills the given room, with the view in the middle."""

    def measure(self, width, height):
        return 44 if width is None else width, 44 if height is None else height

    def place(self, x, y, width, height, draw):
        w, h = self.size(width, height)
        cw, ch = self.child.size(None, None)
        self.child.place(x + (w - cw) / 2, y + (h - ch) / 2, None, None, draw)


class LowSearch(View):
    """A search field at the bottom of the screen or, while someone searches, above the keyboard with a button that closes it.
    The glass around the field is an estimate, since recordings only have the field itself."""

    def __init__(self, content, parts):
        super().__init__()
        self.content, self.parts = content, parts

    def place(self, x, y, width, height, draw):
        w, h = self.size(width, height)
        opened, phone = len(self.parts) == 2, draw.bottom
        room = 52 if phone else 66
        draw.bottom += room
        cw, ch = self.content.size(w, h - room)
        self.content.place(x + (w - cw) / 2, y + (h - room - ch) / 2, w, h - room, draw)
        draw.bottom -= room
        middle = y + h - (326 if opened else 18) if phone else y + h - 32
        left, wide = (x + 8, w - 76) if opened else (x + 28, w - 56)
        draw.glass(Rect(left, middle - 24, wide, 48), 24, 6)
        self.parts[0].place(left, middle - 14, wide, 28, draw)
        if opened:
            draw.glass(Rect(x + w - 51, middle - 19, 38, 38), 19, 6)
            self.parts[1].place(x + w - 51, middle - 19, 38, 38, draw)


class Dock(View):
    """A bar at the bottom of the screen, over what is left for the content. The keyboard covers it, and has a bar of its own above."""

    def __init__(self, content, bar, tabs, free, over=None):
        super().__init__()
        self.content, self.bar, self.tabs, self.free, self.over = content, bar, tabs, free, over

    def place(self, x, y, width, height, draw):
        w, h = self.size(width, height)
        if draw.typing:
            cw, ch = self.content.size(w, h)
            self.content.place(x + (w - cw) / 2, y + (h - ch) / 2, w, h, draw)
            if self.over:
                bw = self.over.size(w - 32, None)[0]
                self.over.place(x + (w - bw) / 2, y + h - 32, w - 32, None, draw)
            return
        close = self.free or not self.tabs and draw.bottom > 34
        above = getattr(self.bar, "above", None)
        room = 48 if close else (49 if self.tabs else 52) if draw.bottom else 66
        over = 56 if above else 0
        draw.bottom += room + over
        cw, ch = self.content.size(w, h - room - over)
        self.content.place(x + (w - cw) / 2, y + (h - room - over - ch) / 2, w, h - room - over, draw)
        draw.bottom -= room + over
        bw, bh = self.bar.size(w - 32, None)
        top = y + h - room + (0 if self.tabs else 2 if close else 12)
        if self.tabs and self.bar.paint:
            strip = Rect(x, top, w, draw.height - top)
            draw.rect(strip, draw.ink({"paint": self.bar.paint}, strip))
        self.bar.place(x + (w - bw) / 2, top, w - 32, None, draw)
        if above:
            box = Rect(x + 21, top - 56, w - 42, 48)
            draw.glass(box, 24, 8)
            aw, ah = above.size(box.w, box.h)
            above.place(box.x + (box.w - aw) / 2, box.y + (box.h - ah) / 2, box.w, box.h, draw)


class Choice(View):
    """A closed picker: the chosen value, and in a row the title before it."""

    ARROWS = 49 / 3
    # What an icon takes beside its own width, also without a text.
    GAP = 7

    def __init__(self, title, value, icon, node, env):
        super().__init__()
        self.title, self.value, self.env = title if env.get("row") and not node.get("unlabeled") else None, value, env
        self.icon = icon
        self.arrows = self.ARROWS if node["picker"] == "menu" else 0
        self.pad = (0, 0) if self.title or not self.arrows else (12, 7)

    def chosen(self):
        """The room of the icon and of the text of the chosen option, and of both together."""
        text = self.value.size(None, None)
        if not self.icon:
            return (0, 0), text, text
        icon = self.icon.size(None, None)
        if self.icon.node["title"] == self.value.node["title"]:
            text = 0, text[1]
        return icon, text, (icon[0] + self.GAP + text[0], text[1])

    def measure(self, width, height):
        w, h = self.chosen()[2]
        w += self.arrows + 2 * self.pad[0]
        if self.title:
            wide, high = self.title.size(None, None)
            w, h = max(w + 8 + wide, width or 0), max(h, high)
        return w, h + 2 * self.pad[1]

    def place(self, x, y, width, height, draw):
        w, h = self.size(width, height)
        icon, text, value = self.chosen()
        end, middle = x + w - self.pad[0], y + h / 2
        with draw.single(True):
            if self.title:
                room = self.title.size(max(0, w - value[0] - self.arrows - 8), None)
                if isinstance(self.title, Label):
                    draw.label(self.title, self.title.setting.set(room[0], None), Rect(x, y + (h - room[1]) / 2, *room))
                else:
                    self.title.place(x, y + (h - room[1]) / 2, room[0], None, draw)
            if self.icon:
                with draw.aside():
                    draw.symbol(self.icon.node, self.icon.env, Rect(end - self.arrows - value[0], middle - icon[1] / 2, *icon))
            if text[0]:
                draw.label(self.value, self.value.setting.set(None, None), Rect(end - self.arrows - text[0], middle - text[1] / 2, *text))
            if self.arrows:
                draw.arrows(end - 5, middle, self.env)


class Badged(Wrapper):
    """A row with its badge at the end."""

    def __init__(self, child, badge):
        super().__init__(child)
        self.badge = badge

    def inner(self, width, height):
        room = self.badge.size(None, None)[0] + 8
        return None if width is None else max(0, width - room), height

    def measure(self, width, height):
        w, h = self.child.size(*self.inner(width, height))
        bw, bh = self.badge.size(None, None)
        return max(w + bw + 8, width or 0), max(h, bh)

    def above(self, width, height):
        return (self.size(width, height)[1] - self.child.size(*self.inner(width, height))[1]) / 2

    def place(self, x, y, width, height, draw):
        w, h = self.size(width, height)
        bw, bh = self.badge.size(None, None)
        self.child.place(x, y + self.above(width, height), *self.inner(width, height), draw)
        with draw.aside():
            draw.label(self.badge, self.badge.setting.set(None, None), Rect(x + w - bw, y + (h - bh) / 2, bw, bh))


class Segments(View):
    """Segments share the width that the picker gets, and are a point higher than the room it takes, as recorded.
    The width without one, and the size of the text, are estimates."""

    HIGH = 31

    def __init__(self, options, env):
        super().__init__()
        self.options, self.env = options, env

    def measure(self, width, height):
        ideal = len(self.options) * (max((view.size(None, None)[0] for _, view in self.options), default=0) + 20)
        return ideal if width is None else width, self.HIGH

    def place(self, x, y, width, height, draw):
        w, h = self.size(width, height)[0], self.HIGH + 1
        texts = draw.texts[:]
        draw.rect(Rect(x, y, w, h), draw.shade("#7676801f"), h / 2)
        wide = w / max(1, len(self.options))
        for index, (node, view) in enumerate(self.options):
            box = Rect(x + index * wide, y, wide, h)
            with draw.control(node, {"disabled": view.env.get("disabled")}, box, False):
                if node.get("selected"):
                    draw.rect(Rect(box.x + 2, y + 2, wide - 4, h - 4), draw.shade("#ffffffff"), h / 2, 2)
                vw, vh = view.size(max(0, wide - 8), None)
                view.place(box.x + (wide - vw) / 2, y + (h - vh) / 2, max(0, wide - 8), None, draw)
        draw.texts = texts


class Wheel(View):
    """The chosen row is in the middle. The next one is where it was recorded, and those after it are an estimate."""

    HIGH, AWAY = 216, (0, 31.6, 59, 79)

    def __init__(self, options):
        super().__init__()
        self.options = options

    def measure(self, width, height):
        return 320 if width is None else width, self.HIGH

    def place(self, x, y, width, height, draw):
        w, h = self.size(width, height)
        draw.rect(Rect(x + 9, y + h / 2 - 16, max(0, w - 18), 32), draw.shade("#7676801f"), 16)
        chosen = next((i for i, (node, _) in enumerate(self.options) if node.get("selected")), 0)
        for index, (node, view) in enumerate(self.options):
            far = abs(index - chosen)
            if far >= len(self.AWAY):
                continue
            vw, vh = view.size(max(0, w - 36), None)
            middle = y + h / 2 + (self.AWAY[far] if index > chosen else -self.AWAY[far])
            with draw.control(node, {"disabled": view.env.get("disabled")}, Rect(x + (w - vw) / 2, middle - vh / 2, vw, vh), False):
                with draw.faded((1, 0.5, 0.3, 0.15)[far]), draw.untitled() if "content" in node else nullcontext():
                    view.place(x + (w - vw) / 2, middle - vh / 2, max(0, w - 36), None, draw)
        for _ in range(sum(abs(i - chosen) >= len(self.AWAY) for i in range(len(self.options)))):
            draw.lines.append(f'<g data-hit="{x:g} {y + h:g} 0 0"><text/></g>')


class PageView(View):
    """The page on show in the middle of the whole, with the dots over its bottom."""

    HIGH, HIGH_WITH_SYMBOLS, UNDER = 77 / 3, 29, 12

    def __init__(self, page, dots):
        super().__init__()
        self.page, self.dots = page, dots

    def measure(self, width, height):
        ideal = self.page.size(width, height)
        return tuple(own if size is None else size for size, own in zip((width, height), ideal))

    def place(self, x, y, width, height, draw):
        w, h = self.size(width, height)
        pw, ph = self.page.size(w, h)
        self.page.place(x + (w - pw) / 2, y + (h - ph) / 2, w, h, draw)
        if self.dots:
            high = self.HIGH_WITH_SYMBOLS if self.dots.get("isSymbol") else self.HIGH
            draw.dots(self.dots, Rect(x, y + h - self.UNDER - high, w, high))


class Glass(View):
    """The shared background of neighboring bar items, recorded for titles, and for a title or symbol beside the "More" menu."""

    def __init__(self, items, is_bare=False):
        super().__init__()
        # Without glass, as recorded in ToolbarGroups, an item reaches the margin.
        self.items, self.is_bare, self.edge = items, is_bare, 0 if is_bare else 4
        self.gaps = [16] * (len(items) - 1)

    def measure(self, width, height):
        return sum(item.size(None, None)[0] for item in self.items) + sum(self.gaps) + 2 * self.edge, 44

    def place(self, x, y, width, height, draw):
        box = Rect(x, y, *self.size(width, height))
        if not self.is_bare:
            draw.glass(box, 22, 6)
        at = x + self.edge
        for item, gap in zip(self.items, [*self.gaps, 0]):
            w, h = item.size(None, None)
            item.place(at, y + (44 - h) / 2, None, None, draw)
            at += w + gap


class Back(View):
    """The button to the previous screen, recorded 44 by 44. It shows no text."""

    def __init__(self, node):
        super().__init__()
        self.node = node

    def measure(self, width, height):
        return 44, 44

    def place(self, x, y, width, height, draw):
        with draw.control(self.node, {"disabled": self.node.get("disabled")}, Rect(x, y, 44, 44), False):
            draw.back(self.node, x, y)


class TabBar(View):
    """Tabs as wide as recorded for three. With more than fit, they share the width of the screen, as recorded for five. Below another view, a few share it too."""

    TAB, STEP, HIGH, OVER, ROOM, LONGEST = 94, 86, 54, 20, 41, 360

    def __init__(self, tabs, tint, paint=None, above=None):
        super().__init__()
        self.tabs, self.tint, self.paint, self.above = tabs, tint, paint, above

    def widths(self, width):
        """How wide each tab is, and how far it reaches over the next one. A long name gets its room if the others have some to spare."""
        count, over, room = len(self.tabs), self.TAB - self.STEP, min(width, self.LONGEST) - 8
        if self.above and count < 4:
            return [room / count] * count, 0
        if self.STEP * (count - 1) + self.TAB <= room:
            return [self.TAB] * count, over
        needs = [(name.size(None, None)[0] if name else 0) + self.ROOM for _, _, name, _ in self.tabs]
        left, widths = room + self.OVER * (count - 1), [0] * count
        fits = sum(needs) <= left
        for rank, index in enumerate(sorted(range(count), key=needs.__getitem__, reverse=fits)):
            share = left / (count - rank)
            widths[index] = max(share, needs[index]) if fits else min(share, needs[index])
            left -= widths[index]
        return widths, self.OVER

    def measure(self, width, height):
        widths, over = self.widths(width)
        return sum(widths) - over * (len(widths) - 1) + 8, self.HIGH + 8

    def place(self, x, y, width, height, draw):
        (widths, over), places, left = self.widths(width), [], x + 4
        for wide in widths:
            places.append(Rect(left, y + 4, wide, self.HIGH))
            left += wide - over
        chosen = next((box for (node, *_), box in zip(self.tabs, places) if node.get("selected")), None)
        if chosen:
            plate, back, ink = draw.through("chosen", chosen, draw.shade("#76768024")), draw.behind(chosen), self.tint
            if back:
                ink = shades.vivid(paint.channels(draw.color(ink))[:3], draw.dark, average([color for row in back for color in row]))
        draw.glass(Rect(x, y, *self.size(width, height)), 31, 8)
        if chosen:
            # With five tabs, it can reach under the names beside it.
            draw.rect(chosen, plate, 27)
        for (node, icon, name, badge), box in zip(self.tabs, places):
            if node["kind"] != "button":
                continue
            with draw.control(node, {"disabled": node.get("disabled")}, box, False):
                if node.get("selected"):
                    for part in filter(None, (icon, name)):
                        part.env["foreground"] = ink
                top = box.y + (box.h - (28 if icon else 0) - (name.line if name else 0)) / 2
                if icon:
                    w, h = icon.size(None, None)
                    with draw.aside() if name else nullcontext():
                        draw.symbol(icon.node, icon.env, Rect(box.x + (box.w - w) / 2, top + (28 - h) / 2, w, h))
                    top += 28
                if name:
                    w = min(box.w - 8, name.size(None, None)[0])
                    draw.label(name, name.setting.set(None, None), Rect(box.x + (box.w - w) / 2, top, w, name.line))
                if badge:
                    with draw.aside():
                        w, h = badge.size(None, None)
                        wide = max(18, w + 10)
                        at = Rect(box.x + box.w / 2 + 11, box.y + 1, wide, 18)
                        draw.rect(at, draw.color("red"), 9)
                        draw.label(badge, badge.setting.set(None, None), Rect(at.x + (wide - w) / 2, at.y + (18 - h) / 2, w, h))


class Scroll(View):
    """Gives its content its ideal length along the scrolling axes and shows the start of it."""

    def __init__(self, node, children, draw):
        super().__init__()
        self.node, self.axes, self.offset = node, node["axes"], node.get("offset", (0, 0))
        self.skips = lists.skips([node])
        self.child = children[0] if len(children) == 1 else Stack(1, children, None, 0.5)
        self.above, self.before, self.below, self.after = (margin or 0 for margin in node.get("margins", (0,) * 4))
        self.spare = self.before + self.after, self.above + self.below

    def inner(self, width, height):
        return tuple(None if scrolls or size is None else max(0, size - spare)
                     for scrolls, size, spare in zip(self.axes, (width, height), self.spare))

    def content(self, width):
        return self.child.size(*self.inner(width, self.shown.h))[1] + self.spare[1] - self.offset[1] if self.axes[1] else 0

    def measure(self, width, height):
        own = self.child.size(*self.inner(width, height))
        return tuple(size if scrolls and size is not None else ideal + spare
                     for scrolls, size, ideal, spare in zip(self.axes, (width, height), own, self.spare))

    def place(self, x, y, width, height, draw):
        self.shown = box = Rect(x, y, *self.size(width, height))
        draw.lists.append(self)
        if "pan" in self.node:
            draw.scroller(self.node, box, [size + spare for size, spare in zip(self.child.size(*self.inner(box.w, box.h)), self.spare)])
        with draw.clip(draw.bleed(box), 0):
            self.child.place(x + self.before - self.offset[0], y + self.above - self.offset[1], *self.inner(width, height), draw)


class Anchor(Wrapper):
    """The view that a dialog, menu or popover points at."""

    def place(self, x, y, width, height, draw):
        draw.anchor = Rect(x, y, *self.size(width, height))
        super().place(x, y, width, height, draw)


class Message(View):
    """An alert or dialog, as recorded on iOS 27."""

    EDGE, INSET, BUTTON, FIELD = 16, 30, 48, 35

    def __init__(self, nodes, style, draw):
        super().__init__()
        self.style = style
        self.width = 320 if style == "alert" else 240
        texts = [n for n in nodes if n["kind"] == "text"]
        self.texts = [Label({**n, "font": n.get("font", "subheadline")}, {
            "font": n.get("font", "subheadline"), "foreground": "#878787|#6d6d6d" if index and style == "alert" else "primary",
        }, draw) for index, n in enumerate(texts)]
        self.fields = [(n, Label(n, {}, draw, lines=1)) for n in nodes if n["kind"] == "field"]
        self.fill, self.key, red = ("#e9ecee", "#cecece", "#eb2a2d|#ff686b") if style == "alert" else ("#fdfeff", "#dfdfdf", "#f22f32|#ff686b")
        self.buttons = [(n, Label(n, {"foreground": red if n.get("role") == "destructive" else "primary", "fontWeight": 500}, draw, lines=1))
                        for n in nodes if n["kind"] == "button"]
        room = (self.width - 2 * self.EDGE - 8) / 2
        self.paired = style == "alert" and len(self.buttons) == 2 and all(label.size(None, None)[0] + 24 <= room for _, label in self.buttons)

    def layout(self):
        """Each part with its box inside the panel, then None with the whole height."""
        y = 22 if self.texts else self.EDGE
        room = self.width - 2 * self.INSET
        for index, text in enumerate(self.texts):
            y += 7.33 if index else 0
            tall = text.size(room, None)[1]
            yield (text.node, text), Rect(self.INSET, y, room, tall)
            y += tall
        if len(self.texts) == 1:
            y += 18 if self.style == "dialog" else 20
        elif self.texts:
            y += 20.33
        full = self.width - 2 * self.EDGE
        for index, part in enumerate(self.fields):
            y += 13 if index else 3
            yield part, Rect(self.INSET, y, room, self.FIELD)
            y += self.FIELD
        y += 26 if self.fields else 0
        wide = (full - 8) / 2 if self.paired else full
        for index, part in enumerate(self.buttons):
            yield part, Rect(self.EDGE + (index * (wide + 8) if self.paired else 0), y, wide, self.BUTTON)
            if not self.paired or index:
                y += self.BUTTON + 8
        yield None, Rect(0, 0, self.width, y - 8 + self.EDGE)

    def measure(self, width, height):
        *_, (_, box) = self.layout()
        return box.w, box.h

    def place(self, x, y, width, height, draw):
        draw.rect(Rect(x, y, *self.size(width, height)), draw.shade(self.fill), 34, 16)
        for part, box in self.layout():
            if part is None:
                continue
            node, label = part
            box = Rect(x + box.x, y + box.y, box.w, box.h)
            if node["kind"] == "text":
                draw.label(label, label.setting.set(box.w, None), box)
                continue
            with draw.control(node, {"disabled": node.get("disabled")}, box, False):
                around = Rect(box.x - 14, box.y - 6, box.w + 28, box.h + 12) if node["kind"] == "field" else box
                draw.rect(around, draw.shade("#76768029" if node["kind"] == "field" else self.key), around.h / 2)
                high = label.line
                pad = 0 if node["kind"] == "field" else 12
                draw.label(label, label.setting.set(box.w - 2 * pad, high), Rect(box.x + pad, box.y + (box.h - high) / 2, box.w - 2 * pad, high))


class MenuPanel(View):
    """The items of a menu, as recorded on iOS 27. One that opens upwards lists them from the bottom."""

    WIDTH, EDGE, ITEM, PART, HEAD = 250, 10, 42, 21, 28.33

    def __init__(self, nodes, up, draw):
        super().__init__()
        parts = [[]]
        for node in nodes:
            if node["kind"] == "divider":
                parts.append([])
            else:
                parts[-1].append(node)
        parts = [part for part in parts if part]
        if up:
            parts = [[n for n in part if n["kind"] == "text"] + [n for n in part[::-1] if n["kind"] != "text"] for part in parts[::-1]]
        self.rows = []
        for index, part in enumerate(parts):
            for place, node in enumerate(part):
                button = node["kind"] == "button"
                color = "red" if node.get("role") == "destructive" else "primary" if button else "secondary"
                env = {"foreground": color} if button else {"foreground": color, "font": "footnote"}
                node = {key: value for key, value in node.items() if key != "parts" and key != "content"}
                self.rows.append((node, Label(node, env, draw, lines=1), env, bool(index and not place)))

    def layout(self):
        y = self.EDGE
        for node, label, env, parted in self.rows:
            y += self.PART if parted else 0
            high = self.ITEM if node["kind"] == "button" else self.HEAD
            yield node, label, env, parted, Rect(0, y, self.WIDTH, high)
            y += high

    def measure(self, width, height):
        *_, box = [*self.layout()][-1] if self.rows else (Rect(0, 0, 0, self.EDGE),)
        return self.WIDTH, box.y + box.h + self.EDGE

    def place(self, x, y, width, height, draw):
        draw.rect(Rect(x, y, *self.size(width, height)), draw.shade("#fbfbfd"), 30, 16)
        for node, label, env, parted, box in self.layout():
            box = Rect(x + box.x, y + box.y, box.w, box.h)
            if parted:
                draw.rect(Rect(box.x + 24, box.y - self.PART / 2, box.w - 48, 1 / 3), draw.shade("#c6c6c8"))
            room = box.w - 43 - 40
            if node["kind"] != "button":
                draw.label(label, label.setting.set(room + 1, None), Rect(box.x + 43, box.y + 2, room, label.line))
                continue
            with draw.control(node, {"disabled": node.get("disabled")}, box, False):
                draw.label(label, label.setting.set(room, None), Rect(box.x + 43, box.y + (box.h - label.line) / 2, label.size(room, None)[0], label.line))
                sign = "checkmark" if node.get("selected") else node.get("value")
                with draw.aside():
                    for name, at in ((sign, box.x + 15), ("chevron.right" if node.get("submenu") else None, box.x + box.w - 30)):
                        if name:
                            icon = Label({"kind": "text", "title": name, "isSymbol": True}, env, draw)
                            w, h = icon.size(None, None)
                            draw.symbol(icon.node, icon.env, Rect(at + (20 - w) / 2, box.y + (box.h - h) / 2, w, h))


class Pointer(Wrapper):
    def __init__(self, child, number, space, waits):
        super().__init__(child)
        self.number = number
        self.space = space
        self.waits = " ".join(map(str, waits))

    def place(self, x, y, width, height, draw):
        w, h = self.size(width, height)
        draw.lines.append(f'<rect data-pointer="{self.number}" data-space="{self.space}" data-waits="{self.waits}" x="{x:g}" y="{y:g}" '
                          f'width="{w:g}" height="{h:g}" fill="none" pointer-events="none"/>')
        super().place(x, y, width, height, draw)


class Pinched(Wrapper):
    def __init__(self, child, number):
        super().__init__(child)
        self.number = number

    def place(self, x, y, width, height, draw):
        w, h = self.size(width, height)
        draw.lines.append(f'<rect data-pinch="{self.number}" x="{x:g}" y="{y:g}" width="{w:g}" height="{h:g}" fill="none" pointer-events="none"/>')
        super().place(x, y, width, height, draw)


class Tapped(Wrapper):
    """A text in a view with a tap gesture."""

    def place(self, x, y, width, height, draw):
        with draw.tapped(Rect(x, y, *self.size(width, height))):
            super().place(x, y, width, height, draw)


class Builder:
    def __init__(self, draw):
        self.draw = draw

    @staticmethod
    def haunted(view, nodes):
        """For motion.py, which adds the views that are on their way out."""
        return view

    def views(self, nodes, env, axis=None):
        """Outside of a list, a section is only the views in it."""
        return [view for node in nodes for view in
                (self.views(node["children"], self.surroundings(node, env), axis) if node.get("section") else [self.view(node, env, axis)])]

    @staticmethod
    def surroundings(node, env):
        """What applies to this node: its own settings, and those of the views around it."""
        own = {key: node[key] for key in INHERITED if key in node}
        if "font" in own:
            env = {key: value for key, value in env.items() if not key.startswith("font") and key != "italic"}
        if "bold" in own and "weight" not in own:
            env = {key: value for key, value in env.items() if key != "weight"}
        disabled = env.get("disabled") or own.get("disabled")
        if "symbolVariant" in own and "symbolVariant" in env:
            own["symbolVariant"] = joined(own["symbolVariant"], env["symbolVariant"])
        if "paint" in own or "foreground" in own:
            own = Builder.style(own, env)
            env = {key: value for key, value in env.items() if key not in ("paint", "foreground")}
        return typeset.dressed({**env, **own, "disabled": disabled})

    def view(self, node, env, axis=None):
        if node.get("anchor"):
            return Anchor(self.view({**node, "anchor": False}, env, axis))
        kind = node["kind"]
        outer = env.get("taps")
        # What the views over and behind this one take, instead of this view's own color.
        beside = {key: env[key] for key in ("foreground", "paint") if key in env}
        env = {**self.surroundings(node, env), "redacted": node.get("redacted", False), "beside": beside}
        if env.get("tint") == "automatic":
            del env["tint"]
        steps = node.get("steps", [])
        if node.get("taps") and not outer:
            count = node.get("labelSteps", 0)
            inside = {**env, "taps": True}
            return self.steps(self.steps(self.tappable(node, inside, axis), steps[:count], inside), steps[count:], env)
        if "badge" in node and env.get("row") and not node.get("navigationLink"):
            return Badged(self.view({key: value for key, value in node.items() if key != "badge"}, env, axis), self.badge(node, env))
        if kind in ("button", "toggle", "field"):
            env = {key: value for key, value in env.items() if key != "taps"}
            count = node.get("labelSteps", 0)
            view = self.steps(self.label(node, env), steps[:count], env)
            if "badge" in node and env.get("row"):
                view = Badged(view, self.badge(node, env))
            if "keyboard" in node:
                self.draw.typing = True
            view = Switch(view, node, env) if kind == "toggle" else Input(view, node) if kind == "field" else view
            return self.steps(Control(view, node, env if self.fades(node, env) else {**env, "disabled": False}), steps[count:], env)
        return self.steps(self.tappable(node, env, axis), steps, env)

    @staticmethod
    def fades(node, env):
        """Whether iOS draws the whole control fainter when it is disabled. The others change parts of it, or nothing."""
        if "fades" in node or node["kind"] != "button" or node.get("gesture"):
            return node.get("fades", False)
        if node.get("picker") == "menu" and "style" not in env:
            return False
        return "picker" in node or env.get("style") in (*CHROME, "plain") or env.get("row") and (node.get("navigationLink") or node.get("disclosure"))

    def badge(self, node, env):
        env = {key: value for key, value in env.items() if key not in ("paint", "style")}
        return Label({"kind": "text", "title": node["badge"]}, {**env, "foreground": "secondary"}, self.draw, lines=1)

    def tappable(self, node, env, axis):
        view = self.plain(node, env, axis)
        return Tapped(view) if env.get("taps") and node["kind"] == "text" else view

    @staticmethod
    def style(own, env):
        """A color or a paint, never both. A level such as `.secondary` is a fainter form of the style around it."""
        if "paint" not in own:
            return own
        own = {key: value for key, value in own.items() if key != "foreground"}
        level = own["paint"].get("level")
        around = env.get("paint") or "foreground" in env and {"kind": "color", "color": env["foreground"]}
        if around and around.get("color") in (DISABLED, DISABLED_CHROME, DISABLED_ROW, DISABLED_BAR):
            around = None
        if level is None or not around or "level" in around:
            return own
        levels = around.get("levels", ())
        if 2 <= level < 2 + len(levels):
            return {**own, "paint": levels[level - 2]}
        opacity = around.get("opacity", 1) * own["paint"].get("opacity", 1) * paint.FADE[level]
        return {**own, "paint": {**around, "opacity": opacity}}

    def options(self, node, env, **look):
        env = {key: value for key, value in env.items() if key not in ("style", "row") and not key.startswith("font")}
        result = []
        for option in node["children"]:
            own = {"foreground": "primary", **self.surroundings(option, env), **look}
            if option.get("selected") and "fontWeight" in look:
                own["fontWeight"] = 600
            view = self.label({**option, "kind": "text"}, own)
            result.append((option, self.steps(view, option.get("steps", []), own)))
            result[-1][1].env = own
        return result

    def label(self, node, env):
        if node.get("picker") in ("menu", "link"):
            pale = {key: value for key, value in env.items() if key != "paint"}
            own = {"foreground": "primary", **env}
            views = self.views(node["content"], own, 0) if "content" in node else [Label({"kind": "text", "title": node["title"]}, own, self.draw, lines=1)]
            title = views[0] if len(views) == 1 else Stack(0, views, None, 0.5)
            tint = env.get("tint", "accentColor") if not env.get("disabled") or self.fades(node, env) else DISABLED
            # How pale the value in a row gets is an estimate. The recording only has the title, which stays.
            pale["foreground"] = ("secondary@80" if env.get("disabled") and not self.fades(node, env) else "secondary") if env.get("row") else tint
            value, icon = Label({"kind": "text", "title": node.get("value", "")}, pale, self.draw, lines=1), None
            if "parts" in node:
                icon = Label({**node["parts"][0][0], "kind": "text"}, pale, self.draw)
            return Choice(title, value, icon, node, pale)
        if node.get("picker") == "row":
            env = {"foreground": "primary", **env}
        elif node["kind"] == "button" and not node.get("gesture"):
            level = (env.get("paint") or {}).get("level")
            chrome, tint = env.get("style") in CHROME, env.get("tint", "accentColor")
            off = env.get("disabled") and (chrome or not self.fades(node, env))
            if off:
                tint = DISABLED_CHROME if chrome else DISABLED_ROW if env.get("row") else DISABLED
            if env.get("style") == "borderedProminent":
                # As recorded, only a label without a color of the app's own is white. The tint colors just the fill.
                env = {"foreground": tint if off else "white", **env, **({"paint": None} if level else {})}
            elif env.get("style") == "plain" or env.get("row") and (node.get("navigationLink") or node.get("disclosure")):
                env = {"foreground": "primary", **env}
            elif level and not off:
                env = {**env, "paint": {"kind": "color", "color": tint, "opacity": paint.FADE[level]}}
            else:
                env = {"foreground": tint, **env}
        if "content" in node:
            if node["kind"] == "button" and env.get("style") != "plain" and not node.get("gesture") and not (env.get("row") and node.get("navigationLink")):
                env = {"textAlignment": "center", **env}
            views = self.views(node["content"], env, 0)
            view = views[0] if len(views) == 1 else Stack(0, views, None, 0.5)
            return Padding(view, 4, 0, 4, 0) if node.get("disclosure") and not env.get("row") else view
        if node.get("isSymbol"):
            return Picture(node, env, self.draw) if "stretch" in node else Label({**node, "kind": "text"}, env, self.draw)
        label = Label(node, env, self.draw, lines=1 if node["kind"] == "field" and node.get("fieldForm") not in ("tall", "editor") else None)
        return Pair(label, node, env) if node["kind"] == "button" and "value" in node else label

    def plain(self, node, env, axis):
        kind = node["kind"]
        if kind == "text" and "content" in node:
            views = self.views(node["content"], env, axis)
            return Mark(views[0] if len(views) == 1 else Stack(0, views, None, 0.5), node)
        if kind == "text":
            return Picture(node, env, self.draw) if "stretch" in node else Label(node, env, self.draw)
        if kind == "fill":
            return Fill(node, env)
        if kind == "progress":
            return gauges.gauge(node, env, self) if "gauge" in node else Mark(self.progress(node, env), node)
        if kind == "slider":
            track = Slide(node, env)
            if "parts" not in node:
                return track
            before, after = node["parts"]
            return Stack(0, [*self.views(before, env, 0), track, *self.views(after, env, 0)], 8, 0.5)
        if kind == "spacer":
            return Spacer(axis, node.get("gap", 8))
        if kind == "divider":
            return Divider(axis)
        if kind == "skip":
            return lists.Skip(axis, node["length"])
        nodes = node["children"]
        alignment = node.get("alignment", ["center", "center"])
        if "arranged" in node:
            return cells.Arranged(node, self.views(nodes, env))
        if kind == "layers":
            return Layers(self.views(nodes, env), alignment)
        if kind == "scroll":
            return Scroll(node, self.views(nodes, env, 1), self.draw)
        if node.get("list"):
            return lists.Rows(node, self, env)
        if node.get("lazy"):
            return lists.Lazy(node, self, env)
        if node.get("picker") == "segmented":
            return Segments(self.options(node, env, fontSize=13, fontWeight=500), env)
        if node.get("picker") == "wheel":
            return Wheel(self.options(node, env, fontSize=21))
        if node.get("pages"):
            dots = next((child for child in nodes if child["kind"] == "dots"), None)
            views = self.views([child for child in nodes if child["kind"] != "dots"], env, 1)
            return PageView(views[0] if len(views) == 1 else Stack(1, views, None, 0.5), dots)
        if node.get("docked") or node.get("tabs"):
            *content, bar = nodes
            views = self.views(content, env, 1)
            content = views[0] if len(views) == 1 else Stack(1, views, None, 0.5)
            low = [item for group in bar["children"] if group.get("slot") == "lowSearch" for item in group["children"]]
            if low:
                return LowSearch(content, [self.search_part(item, env) for item in low])
            above = [group for group in bar["children"] if group.get("slot") == "keyboard"]
            if above:
                self.draw.typing_bar = True
            return Dock(content, self.tab_bar(bar, env) if node.get("tabs") else self.bottom_bar(bar, env), node.get("tabs"), node.get("free"),
                        self.bottom_bar({**bar, "children": above}, env) if above else None)
        if "navigationBar" in node or node.get("toolbar"):
            bar, *content = nodes
            content = self.views(content, env, 1)
            content = content[0] if len(content) == 1 else Stack(1, content, None, 0.5)
            bars = self.bars(bar, node, env)
            # As recorded, no space parts the first card from a large title or a search field.
            top = content
            while isinstance(top, (Layers, Stack)) and len(top.children) == 1:
                top = top.children[0]
            if isinstance(top, lists.Rows) and bars and not isinstance(bars[-1], (TopBar, BarFill, Scheme)) and "navigationBar" in node and not (isinstance(bars[-1], ScopeRow) or isinstance(bars[-1], SearchRow) and len(bars[-1].parts) == 2):
                top.top = 0
            return Screen(bars, content)
        if "grid" in node:
            return cells.Grid(node, env, self)
        across = {"row": alignment[1], "column": alignment[0]}[kind]
        views = self.views(nodes, env, 0 if kind == "row" else 1)
        if node.get("barEdge") in ("top", "bottom") and len(views) == 2:
            top = node["barEdge"] == "top"
            views[top] = Inset(views[top], views[not top], node.get("gap", 0), top)
        return Stack(0 if kind == "row" else 1, views, node.get("gap"), across)

    def progress(self, node, env):
        """The label of a bar is above it and its value below. A spinner has both below it."""
        label, current = node["parts"]
        pale = {key: value for key, value in env.items() if key != "paint"} | {"foreground": "secondary"}
        small = {key: value for key, value in pale.items() if not key.startswith("font")} | {"font": "caption"}
        style = env.get("progressStyle", "linear" if "fraction" in node else "circular")
        if style == "circular":
            return Stack(1, [Spinner(node, env), *self.views(label, pale, 1), *self.views(current, small, 1)], 6.39, 0.5)
        return Stack(1, [*self.views(label, env, 1), Bar(node, env), *self.views(current, small, 1)], 4, 0)

    def bars(self, bar, node, env):
        nodes = bar["children"]
        if node.get("toolbar"):
            row = Stack(0, self.views(nodes, env, 0), 8, 0.5)
            return [Limits(Padding(row, 0, 16, 0, 16), [None, None, math.inf, 44, None, None], ("center", "center"))]
        back = [Back(n) for n in nodes if n["kind"] == "button"]
        title = [n for n in nodes if n["kind"] == "text"]
        groups = {slot: [n for n in nodes if n.get("slot") == slot] for slot in ("leading", "title", "subtitle", "trailing", "search", "scopes")}
        if not back and not title and not any(groups[slot] for slot in groups if slot != "subtitle"):
            return []
        inline = node["navigationBar"] == "inline"
        search = [SearchRow([self.search_part(item, env) for item in group["children"]], 16 if self.draw.roof else 0, group["children"][0])
                  for group in groups["search"]]
        scopes = [ScopeRow(self.view(group["children"][0], env, 0), 16 if self.draw.roof and not search else 0) for group in groups["scopes"]]
        if scopes or any(len(row.parts) == 2 for row in search):
            return search + scopes
        for row in search:
            row.drop = 0
        middle = None
        if groups["title"]:
            shown = groups["title"][0]["children"]
            views = self.views(shown, {**env, "fontWeight": 500}, 0)
            middle = views[0] if len(views) == 1 else Stack(0, views, 8, 0.5)
        elif title and inline:
            middle = Label(title[0], {**env, "font": "headline", **self.titled(title[0])}, self.draw, lines=1)
        # As recorded in Subtitles, one without a title doesn't show.
        under = [Label(item, {**env, "fontSize": 12 if inline else 11, "foreground": "secondary"}, self.draw, lines=1)
                 for group in groups["subtitle"][:1] for item in group["children"][:1] if item.get("title") and title and not groups["title"]]
        if under and inline:
            name = Label(title[0], {**env, "fontSize": 15, "fontWeight": 600, **self.titled(title[0])}, self.draw, lines=1)
            middle = Names([name, *under])
        leading = back + [part for n in groups["leading"] for part in self.glasses(n, env)]
        trailing = groups["trailing"]
        bars = [TopBar(leading, middle, [part for n in trailing for part in self.glasses(n, env)], 16 if self.draw.roof else 0)]
        if title and not inline:
            usual = Label(title[0], {**env, "font": "largeTitle", "weight": 700}, self.draw, lines=1)
            own = self.titled(title[0])
            name = Label(title[0], {**env, "font": "largeTitle", **({} if "fontSize" in own else {"weight": 700}), **own}, self.draw, lines=1)
            # As recorded, a title of another size stands on the same line and leaves the bar as high as it was.
            (_, tall), (_, high) = usual.size(None, None), name.size(None, None)
            drop = usual.baseline(None, None, False) - name.baseline(None, None, False)
            bars.append(Limits(Padding(name, 11 / 3 + drop, 16, 23 / 3 + tall - high - drop, 16), [None, None, math.inf, None, None, None], ("leading", "center")))
            if under:
                name = Padding(name, 20 / 3 + drop, 16, 0, 16)
                bars[-1] = Limits(Stack(1, [name, Padding(under[0], 0, 16, 13, 16)], -7 / 3, 0), [None, None, math.inf, None, None, None], ("leading", "center"))
        bars += search
        if "paint" in bar:
            behind = bars[1] if bar.get("hidesTitle") and title and not inline else None
            bars[0] = BarFill(bars[0], bar["paint"], bars[1:] if bar.get("coversTitle") else (), behind)
            if behind:
                bars[1] = Room(behind)
        for _, name in bar.get("steps", []):
            bars[0] = Scheme(bars[0], name)
        return bars

    def titled(self, node):
        """The color and font that the app chose for the titles of its bars."""
        keys = ("foreground", *(("fontSize", "fontWeight", "fontDesign", "fontName", "italic") if "fontSize" in node else ()))
        own = {key: node[key] for key in keys if key in node}
        return {**own, "paint": None} if "foreground" in own else own

    def search_part(self, item, env):
        if item["kind"] == "field":
            return self.view(item, env, 0)
        cross = Label({"kind": "text", "title": "xmark", "isSymbol": True}, {**env, "foreground": "primary"}, self.draw)
        return Control(Middle(cross), item, {})

    def glasses(self, node, env):
        """The items that share a glass, and those that asked for none, each on its own."""
        runs, apart = [], False
        for item in node["children"]:
            if "isApart" in item:
                apart = bool(runs)
                continue
            if apart or "isBare" in item or not runs or "isBare" in runs[-1][1][0]:
                runs.append((apart, []))
            runs[-1][1].append(item)
            apart = False
        # As recorded in ToolbarPlaces, a ToolbarSpacer leaves 12 points between two glasses, which are 8 apart without one.
        glasses = [(apart, self.glass({**node, "children": run}, env)) for apart, run in runs]
        return [Padding(glass, 0, 4, 0, 0) if apart else glass for apart, glass in glasses]

    def glass(self, node, env):
        """Bar items as recorded: 36 high, with 12 points at the ends of a title and 2.25 beside another item. Symbols are large ones."""
        env = {"symbolScale": "large", **{key: value for key, value in env.items() if key not in ("style", "row")}}
        env["fontWeight"] = 600 if node.get("prominent") else 400 if node.get("slot") == "bottom" else 500
        shown = [item for item in node["children"] if item["kind"] != "spacer"]
        items = []
        for index, item in enumerate(shown):
            is_button, is_symbol = item["kind"] == "button", item.get("isSymbol", False)
            steps, count = item.get("steps", []), item.get("labelSteps", 0)
            own = {**env, **{key: item[key] for key in INHERITED if key in item and key != "style"}}
            if is_button:
                tint = DISABLED_BAR if own.get("disabled") else item.get("tint", env.get("tint", "primary"))
                own["foreground"] = item.get("foreground", tint)
                view = Label({**item, "kind": "text"}, own, self.draw, lines=1) if is_symbol else self.label(item, own)
                view = self.steps(view, steps[:count], own)
            else:
                view = self.view(item, env, 0)
            # As recorded in BarLabels, only a button in a bar's own style gets room beside its label, and no label makes the bar higher.
            is_plain = item.get("style") == "plain" if is_button else item["kind"] not in ("toggle", "field")
            if is_symbol:
                room = 2 if steps[:count] else 7
                view = Padding(view, 0, room, 0, room)
            elif not is_plain:
                end = 16 if "isBare" in item else 12
                view = Padding(view, 0, end if index == 0 else 2.25, 0, end if index == len(shown) - 1 else 2.25)
            view = Limits(view, [36 if is_symbol else None, None, None, 36, None, None], ("center", "center"))
            if not is_plain:
                view = Frame(view, None, 36, ("center", "center"))
            if is_button:
                view = self.steps(Control(view, item, {}), steps[count:], own)
            if item.get("anchor"):
                view = Anchor(view)
            view.titled = not is_symbol
            items.append(view)
        return Glass(items, any("isBare" in item for item in shown))

    def bottom_bar(self, bar, env):
        """Spacers part the groups. Without one, everything is in the middle."""
        parts = []
        for group in bar["children"]:
            run = []
            for item in [*group["children"], None]:
                if item is None or item["kind"] == "spacer" and not ("isApart" in item and "gap" in item):
                    if run:
                        parts += self.glasses({**group, "children": run}, env)
                    if item:
                        parts.append(Spacer(0))
                    run = []
                else:
                    run.append(item)
        return Stack(0, parts, 8, 0.5)

    def tab_bar(self, bar, env):
        tabs, tint = [], env.get("tint", bar.get("tint", "accentColor"))
        extra = [item for node in bar["children"] if node.get("slot") == "accessory" for item in node["children"]]
        for node in bar["children"]:
            if node.get("slot") == "accessory":
                continue
            color = tint if node.get("selected") else "primary"
            # A tab bar shows the solid form of a symbol that has one.
            own = {"foreground": color, "disabled": node.get("disabled"), "symbolVariant": "fill"}
            icon = Label({**node, "kind": "text", "title": node.get("value", node.get("title", "")), "isSymbol": True}, own, self.draw) \
                if node.get("isSymbol") or "value" in node else None
            name = None if node.get("isSymbol") or not node.get("title") else Label(
                node, {"foreground": color, "fontSize": 10, "fontWeight": 600}, self.draw, lines=1)
            badge = Label({"kind": "text", "title": node["badge"]}, {"foreground": "white", "fontSize": 13}, self.draw, lines=1) if "badge" in node else None
            tabs.append((node, icon, name, badge))
        above = self.views(extra, env, 0)
        return TabBar(tabs, tint, bar.get("paint"), (above[0] if len(above) == 1 else Stack(0, above, 8, 0.5)) if above else None)

    def layers(self, values, env):
        env = {key: value for key, value in env.items() if key not in ("row", "foreground", "paint")}
        return Layers(self.views(values[1], {**env, **env.get("beside", {})}), values[0])

    def steps(self, view, steps, env):
        if any(step[0] == "blend" for step in steps):
            steps = blended(steps)
        for step in steps:
            kind, *values = step
            if kind == "padding":
                view = Padding(view, *values)
            elif kind == "frame":
                view = Frame(view, *values)
            elif kind == "limits":
                view = Limits(view, [None if v is None else number(v) for v in values[:6]], values[6])
            elif kind == "aspect":
                view = Aspect(view, *values)
            elif kind == "fixed":
                view = Fixed(view, *values)
            elif kind == "pointer":
                view = Pointer(view, *values)
            elif kind == "pinch":
                view = Pinched(view, *values)
            elif kind == "guide":
                view = Guide(view, *values)
            elif kind == "own":
                inside = view
                while isinstance(inside, Wrapper) and not hasattr(inside, "node"):
                    inside = inside.child
                *flags, is_element = values
                view = Own(view, *flags)
                if is_element and hasattr(inside, "node"):
                    view = Mark(view, inside.node)
            elif kind == "behind":
                view = Behind(view, self.layers(values, env), values[0])
            elif kind in ("front", "mask"):
                view = (Front if kind == "front" else Mask)(view, self.layers(values, env), values[0])
            elif kind == "safeArea":
                view = SafeArea(view, values)
            elif kind == "container":
                view = Container(view, *values)
            elif kind == "accent":
                view = Accent(view, *values)
            elif kind == "back":
                view = Backing(view, *values)
            elif kind == "scheme":
                view = Scheme(view, *values)
            elif kind == "priority":
                view = Wrapper(view)
                view.priority = values[0]
            elif kind == "match":
                view = Match(view, *values)
            elif kind == "position":
                view = Position(view, *values)
            elif kind == "spot":
                view = Spot(view, *values)
            elif kind == "z":
                view.depth = values[0]
            elif kind in EFFECTS:
                view = Effect(view, *step)
            else:
                view = Paint(view, step)
        return view


def blended(steps):
    """Moves blending outside of the effects right after it. Apple fades, clips or shadows a view first, and then mixes the result."""
    result, held = [], []
    for step in steps:
        if step[0] == "blend":
            held.append(step)
            continue
        if step[0] == "group" or step[0] not in EFFECTS:
            result, held = result + held, []
        result.append(step)
    return result + held


def average(colors):
    return [sum(part) / len(colors) for part in zip(*colors)]


def alone(draw):
    def drawn(self, *args, **more):
        if not self.around:
            return draw(self, *args, **more)
        with self.leaf():
            return draw(self, *args, **more)

    return drawn


def unnamed(line):
    """The line with texts that stand for no element of their own."""
    return re.sub('<text (?!data-aside)', '<text data-aside="" ', line)


def joint(outer, inner):
    """The matrix that does the inner change first."""
    p, q, r, s, t, u = outer
    a, b, c, d, e, f = inner
    return p * a + r * b, q * a + s * b, p * c + r * d, q * c + s * d, p * e + r * f + t, q * e + s * f + u


class Canvas:
    """Turns placed views into SVG."""

    def __init__(self, phone, dark=False, typefaces=None, accent="accentColor"):
        self.phone, self.typefaces = phone, typefaces
        self.builder = lambda: Builder(self)
        self.dark, self.raised, self.backing = dark, False, None
        self.accent = self.own_accent = accent
        self.palette = shades.palette(phone, dark)
        self.page = "#000" if dark else "#fff" if phone else "#fffefa"
        self.width, self.height = (402, 874) if phone else (390, 680)
        self.top, self.bottom = (62, 34) if phone else (0, 0)
        self.screen = self.height
        self.roof = 0
        self.shift = 0, 0
        self.cell = None
        self.boxes = {}
        self.shrink = None
        self.places = {}
        self.start()

    def start(self):
        self.lines = []
        # Where the controls drawn so far start and end in `lines`.
        self.inner = []
        self.faces = set()
        self.around = []
        self.matrix = 1, 0, 0, 1, 0, 0
        self.names = 0
        self.fills, self.strength, self.gradients = [], 1, {}
        self.shared = {}
        self.open()

    def open(self):
        self.lists = []
        self.covers, self.kept, self.container = False, None, None
        self.typing = self.typing_bar = False
        self.edge = self.top
        self.texts = []
        self.under = None
        self.anchor = None

    @contextmanager
    def sheet(self, node, covered=False):
        """What is drawn inside goes on a sheet. iOS shrinks one below its full height, away from the screen's edges.
        One over a full sheet starts lower, and a sheet that another one covers is darker."""
        before = self.roof, self.top, self.raised, self.palette
        self.raised, self.palette = True, shades.palette(self.phone, self.dark, True)
        full = self.screen - (self.top or 40)
        below = node["backdrop"][0] if node["backdrop"] else {}
        if below.get("presentation") == "sheet" and below.get("detent", full) >= full:
            full -= 10
        top = self.screen - min(full, node.get("detent", full))
        self.roof = self.top = top
        start, scale = len(self.lines), (self.width - 16) / self.width
        partial = top > self.screen - full
        if partial:
            self.shrink = scale, 8, self.height * (1 - scale) - 8
        box = Rect(0, top, self.width, self.height - top)
        radius = node.get("radius", 38)
        with self.clip(Rect(*box[:3], box.h + radius), radius):
            self.rect(box, self.color(node["background"]) if "background" in node else self.shade("#e6e6e7" if partial else "#ffffff"))
            yield
            if node.get("indicator"):
                self.rect(Rect(self.width / 2 - 18, top + 5, 36, 5), self.shade("#3c3c434d"), 2.5)
            if covered:
                self.rect(box, self.shade("#0000001f"))
        if self.shrink:
            scale, x, y = self.shrink
            hits = [re.sub(r'data-hit="([^"]*)"', lambda m: 'data-hit="{:g} {:g} {:g} {:g}"'.format(*self.shrunk(Rect(*map(float, m[1].split())))), line)
                    for line in self.lines[start:]]
            self.lines[start:] = [f'<g transform="translate({x:g} {y:g}) scale({scale:g})">', *hits, "</g>"]
            self.shrink = None
        self.roof, self.top, self.raised, self.palette = before

    def shrunk(self, box):
        scale, x, y = self.shrink
        return Rect(x + box.x * scale, y + box.y * scale, box.w * scale, box.h * scale)

    def mark(self, node, box):
        box, self.cell = self.cell or box, None
        if "place" in node:
            self.boxes.setdefault(node["place"], self.shrunk(self.seen(box)) if self.shrink else self.seen(box))

    @property
    def safe(self):
        return Rect(0, self.top, self.width, self.height - self.top - self.bottom)

    def scroller(self, node, box, content):
        """Tells the page which scroll view is here, and how far it can go to the left, up, right and down on the phone."""
        number, pulls = node["pan"]
        x, y = node.get("offset", (0, 0))
        across, down = node.get("axes", (False, True))
        height = box.h - (self.height - self.screen if self.ends(box) else 0)
        room = x, 1 if pulls and down else y, (content[0] - box.w - x) * across, (content[1] - height - y) * down
        self.lines.append(f'<rect data-scroll="{number}" data-room="{" ".join(f"{max(0, way):g}" for way in room)}" x="{box.x:g}" y="{box.y:g}" '
                          f'width="{box.w:g}" height="{box.h:g}" fill="none" pointer-events="all"/>')

    def ends(self, box):
        return abs(box.y + box.h - (self.height - self.bottom)) < 1

    def name(self):
        self.names += 1
        return f"o{self.names}"

    def color(self, name):
        if name.partition("@")[0] == "accentColor" and self.accent != "accentColor":
            return paint.fade(self.palette[self.accent], int(name[12:] or "ff", 16) / 255)
        return self.palette[name]

    def painted(self, box, color, radius=0):
        """Remembers what is painted where, for the glass and materials over it. A color of None is not known."""
        if self.strength and box.w > 0 and box.h > 0:
            self.fills.append((box if self.matrix == (1, 0, 0, 1, 0, 0) else self.seen(box), color, radius, self.strength))

    @contextmanager
    def within(self, box):
        """What is painted inside shows only in this box."""
        start, box = len(self.fills), self.seen(box)
        yield
        kept = []
        for inner, *rest in self.fills[start:]:
            x, y = max(inner.x, box.x), max(inner.y, box.y)
            w, h = min(inner.x + inner.w, box.x + box.w) - x, min(inner.y + inner.h, box.y + box.h) - y
            if w > 0 and h > 0:
                kept.append((Rect(x, y, w, h), *rest))
        self.fills[start:] = kept

    @contextmanager
    def weaker(self, share):
        before, self.strength = self.strength, self.strength * share
        yield
        self.strength = before

    def seen_at(self, x, y):
        """The red, green and blue painted at a point so far, or None if a picture is there."""
        color = paint.channels(self.page)[:3]
        for box, fill, radius, strength in self.fills:
            dx = max(box.x + radius - x, x - box.x - box.w + radius, 0)
            dy = max(box.y + radius - y, y - box.y - box.h + radius, 0)
            if not (box.x <= x <= box.x + box.w and box.y <= y <= box.y + box.h) or dx and dy and dx * dx + dy * dy > radius * radius:
                continue
            if fill in self.gradients:
                fill = paint.shade_at(*self.gradients[fill], x, y)
            if color is None or fill is None:
                color = None if fill is None or paint.channels(fill)[3] * strength < 255 else paint.channels(fill)[:3]
                continue
            *over, alpha = paint.channels(fill)
            alpha *= strength / 255
            color = [a + (b - a) * alpha for a, b in zip(color, over)]
        return color

    def behind(self, box):
        """The colors at 5 by 5 points of a box, in rows, or None where pictures hide too many of them."""
        box = self.seen(box)
        spots = [[self.seen_at(box.x + box.w * i / 10, box.y + box.h * j / 10) for i in range(1, 10, 2)] for j in range(1, 10, 2)]
        known = [color for row in spots for color in row if color]
        return [[color or average(known) for color in row] for row in spots] if len(known) > 12 else None

    def through(self, name, box, unknown, opacity=1, tint=None):
        """What glass or a material shows in this box: what is behind it, blurred and changed as iOS does. A color, or a gradient."""
        tint = tint and paint.channels(tint)
        def changed(back):
            color = shades.through(name, self.dark, back)
            if tint:
                share = tint[3] / 255
                color = [part + (own - part) * share for part, own in zip(color, shades.stained(tint, back))]
            return paint.fade("#%02x%02x%02x" % tuple(map(round, color)), opacity)

        spots = self.behind(box)
        if spots is None:
            return paint.fade(unknown, opacity)
        lines = [[average(line) for line in spots], [average(line) for line in zip(*spots)]]
        middle = average(lines[0])
        down, across = (max(math.dist(color, middle) for color in line) for line in lines)
        if max(down, across) < 4:
            return changed(middle)
        style = {"kind": "linear", **({"from": [0.5, 0], "to": [0.5, 1]} if down > across else {"from": [0, 0.5], "to": [1, 0.5]})}
        stops = [((2 * index + 1) / 10, changed(color)) for index, color in enumerate(lines[across >= down])]
        url = self.name()
        self.lines.append(f"<defs>{paint.gradient(style, stops, url, box)}</defs>")
        self.gradients[f"url(#{url})"] = style, stops, box
        return f"url(#{url})"

    def shade(self, light):
        """A color of the host's own drawing, or what takes its place in dark mode."""
        if not self.dark:
            return light
        return self.raised and shades.RAISED.get(light) or shades.DARK.get(light, light)

    @contextmanager
    def scheme(self, dark):
        before = self.dark, self.palette
        self.dark, self.palette = dark, shades.palette(self.phone, dark, self.raised)
        yield
        self.dark, self.palette = before

    def ink(self, env, box, default="primary", spill=0):
        """An SVG color or gradient for the style of a text or shape, defined for this box."""
        style = env.get("paint") or {"kind": "color", "color": env.get("foreground", default)}
        if self.backing and style.get("color") in ("background", "groupBox"):
            style = {**style, **self.backing, "opacity": style.get("opacity", 1) * self.backing.get("opacity", 1)}
        solid = self.solid(style, env)
        if style["kind"] == "mesh":
            name = self.name()
            parts = [paint.channels(paint.fade(self.color(color), style.get("opacity", 1))) for color in (*style["colors"], style["ground"])]
            made = mesh.pattern(style, parts[:-1], parts[-1], name, box, spill)
            if made:
                self.lines.append(f"<defs>{made}</defs>")
            return f"url(#{name})" if made else "none"
        if style["kind"] == "material":
            tint = style.get("tint")
            tint = self.color(env.get("tint", "accentColor") if tint == "tint" else tint) if tint else None
            return self.through(style["material"], box, tint or self.color(style["color"]), style.get("opacity", 1), tint)
        if "stops" not in style and style["kind"] != "soft":
            return solid
        style, opacity = {"from": [0.5, 0], "to": [0.5, 1], **style}, style.get("opacity", 1)
        if style["kind"] == "soft":
            style["stops"] = [[0, "#ffffff"], [1, style["color"]]]
        stops = [(at, paint.fade(self.color(color), opacity)) for at, color in style["stops"]]
        if style["kind"] == "soft":
            style["kind"], stops[0] = "linear", (0, paint.mix(stops[1][1], stops[0][1], 0.2))
        name = self.name()
        made = paint.gradient(style, stops, name, box, spill) if len(stops) > 1 else None
        if not made:
            return solid
        self.lines.append(f"<defs>{made}</defs>")
        self.gradients[f"url(#{name})"] = style, stops, box
        return f"url(#{name})"

    def solid(self, style, env):
        """One color for a style: the last one of a gradient."""
        if style["kind"] == "level":
            name = self.shade(paint.LABELS[style["level"]])
        elif style["kind"] == "tint":
            name = env.get("tint", "accentColor")
        else:
            name = style["color"] if "color" in style else style["colors"][-1] if "colors" in style else style["stops"][-1][1]
        return paint.fade(self.color(name), style.get("opacity", 1))

    def seen(self, box):
        """The box around what a turned or scaled view covers on the screen."""
        a, b, c, d, e, f = self.matrix
        spots = [(a * x + c * y + e, b * x + d * y + f) for x in (box.x, box.x + box.w) for y in (box.y, box.y + box.h)]
        (left, right), (top, bottom) = [(min(side), max(side)) for side in zip(*spots)]
        return Rect(left, top, right - left, bottom - top)

    @contextmanager
    def turned(self, box, a, b, c, d, anchor, move=(0, 0)):
        x, y = box.x + anchor[0] * box.w, box.y + anchor[1] * box.h
        e, f = x - a * x - c * y + move[0], y - b * x - d * y + move[1]
        before = self.matrix
        self.matrix = joint(before, (a, b, c, d, e, f))
        self.lines.append(f'<g transform="matrix({a:.6g} {b:.6g} {c:.6g} {d:.6g} {e:.6g} {f:.6g})">')
        yield
        self.lines.append("</g>")
        self.matrix = before

    @contextmanager
    def space(self, map, box):
        """Shows what is inside through a projective map, in strips that each lie at one distance."""
        strips = paint.strips(map, box)
        middle = paint.flat(map, box.x + box.w / 2, box.y + box.h / 2)
        name, before = self.name(), self.matrix
        matrix = 'transform="matrix({:.6g} {:.6g} {:.6g} {:.6g} {:.6g} {:.6g})"'
        for outline, place in strips:
            clip = self.name()
            self.lines.append(f'<clipPath id="{clip}"><path d="{outline}"/></clipPath><g {matrix.format(*place)}>'
                              f'<g clip-path="url(#{clip})"><use href="#{name}"/></g></g>')
        hidden = ' opacity="0"' if strips else ""
        # The view itself lies unseen on top, or alone if one map is right for all of it. The preview page takes taps there.
        self.lines.append(f'<g {matrix.format(*middle)}{hidden}><g id="{name}">')
        self.matrix = joint(before, middle)
        yield
        self.matrix = before
        self.lines.append("</g></g>")

    @contextmanager
    def leaf(self):
        """Fades and shadows what is drawn here on its own. In Apple's drawing they apply to each view in a stack."""
        around, self.around = self.around, []
        self.lines += around
        yield
        self.lines += ["</g>"] * len(around)
        self.around = around

    @contextmanager
    def effect(self, kind, values, box):
        if kind == "scale":
            with self.turned(box, values[0], 0, 0, values[1], values[2:]):
                yield
            return
        if kind == "rotate":
            cos, sin = math.cos(math.radians(values[0])), math.sin(math.radians(values[0]))
            with self.turned(box, cos, sin, -sin, cos, values[1:]):
                yield
            return
        if kind == "draw":
            with self.leaf(), self.aside(), self.drawing(box, *values):
                yield
            return
        if kind in ("turn", "map"):
            with self.leaf(), self.space((paint.turn if kind == "turn" else paint.mapped)(values, box), box):
                yield
            return
        if kind in ("opacity", "shadow"):
            look = f'opacity="{values[0]:g}"' if kind == "opacity" else f'filter="url(#{self.filter(kind, values, box)})"'
            self.around = [*self.around, f"<g {look}>"]
            with self.weaker(values[0] if kind == "opacity" else 1):
                yield
            self.around = self.around[:-1]
            return
        if kind == "blend":
            self.around = [*self.around, f'<g style="mix-blend-mode:{values[0]}">']
            with self.weaker(0):
                yield
            self.around = self.around[:-1]
            return
        with self.leaf(), self.group(kind, values, box):
            yield

    @contextmanager
    def drawing(self, box, matrix, opacity, blend, filters, clips):
        """One drawing of a Canvas with the state that its context had."""
        lines = self.lines
        for shape, inverse in clips:
            name, d = self.name(), paint.path(shape, box)
            rule = "evenodd" if shape.get("even") else "nonzero"
            if inverse:
                lines.append(f'<mask id="{name}" maskUnits="userSpaceOnUse" x="{-self.width}" y="{-self.height}" width="{3 * self.width}" '
                             f'height="{3 * self.height}"><rect x="{-self.width}" y="{-self.height}" width="{3 * self.width}" '
                             f'height="{3 * self.height}" fill="#fff"/><path d="{d}" fill="#000" fill-rule="{rule}"/></mask><g mask="url(#{name})">')
            else:
                lines.append(f'<clipPath id="{name}"><path d="{d}" clip-rule="{rule}"/></clipPath><g clip-path="url(#{name})">')
        lines.append(f'<g opacity="{opacity:g}"' + (f' style="mix-blend-mode:{blend}">' if blend != "normal" else ">"))
        for kind, *values in reversed(filters):
            lines.append(f'<g filter="url(#{self.filter(kind, values, box)})">')
        a, b, c, d, e, f = matrix
        with self.turned(box, a, b, c, d, (0, 0), (e, f)):
            yield
        lines.append("</g>" * (len(clips) + 1 + len(filters)))

    @contextmanager
    def group(self, kind, values, box):
        """Draws everything inside as one picture and changes that."""
        if kind == "clip":
            name = self.name()
            rule = ' clip-rule="evenodd"' if values[0].get("even") else ""
            self.lines.append(f'<clipPath id="{name}"><path d="{paint.path(self.contained(values[0], box), box)}"{rule}/></clipPath><g clip-path="url(#{name})">')
        elif kind == "group":
            self.lines.append('<g style="isolation:isolate">')
        else:
            self.lines.append(f'<g filter="url(#{self.filter(kind, values, box)})">')
        with self.within(box) if kind == "clip" else nullcontext():
            yield
        self.lines.append("</g>")

    def filter(self, kind, values, box=None):
        """A blur, or a shadow of everything drawn together. The radius is the deviation of the blur."""
        name = self.name()
        area = Rect(-self.width, -self.height, 3 * self.width, 3 * self.height)
        if kind in ("blur", "solidBlur"):
            work = f'<feGaussianBlur stdDeviation="{values[0]:g}"/>'
            if kind == "solidBlur":
                work += '<feComponentTransfer><feFuncA type="linear" slope="255"/></feComponentTransfer>'
                area = box
        elif kind in paint.RECOLORS:
            work = paint.recolor(kind, paint.channels(self.color(*values)) if kind == "multiply" else values)
        else:
            radius, x, y, color = values
            work = (f'<feDropShadow dx="{x:g}" dy="{y:g}" stdDeviation="{radius:g}" flood-color="{self.color(color)[:7]}" '
                    f'flood-opacity="{paint.channels(self.color(color))[3] / 255:g}"/>')
        self.lines.append(
            f'<filter id="{name}" filterUnits="userSpaceOnUse" x="{area.x:g}" y="{area.y:g}" width="{area.w:g}" '
            f'height="{area.h:g}" color-interpolation-filters="sRGB">{work}</filter>'
        )
        return name

    @contextmanager
    def masked(self):
        with self.leaf():
            with self.masks() as put_child, self.weaker(0):
                yield put_child

    @contextmanager
    def masks(self):
        name = self.name()
        self.lines.append(f'<mask id="{name}" style="mask-type:alpha" maskUnits="userSpaceOnUse" x="{-self.width}" '
                          f'y="{-self.height}" width="{3 * self.width}" height="{3 * self.height}">')
        yield lambda: self.lines.append(f'</mask><g mask="url(#{name})">')
        self.lines.append("</g>")

    def typeface(self, env):
        style = env.get("font", "body")
        size = env.get("fontSize") or (PHONE_TYPE[style][0] if self.phone else SIZES[style])
        if "typeSize" in env:
            if "fontName" in env:
                if (style := env.get("fontScale", "body")) != "fixed":
                    size = math.floor(size * fonts.scaled(style, env["typeSize"])[1] / fonts.PITCH[style] + 0.5)
            elif "fontSize" not in env or size == PHONE_TYPE[style][0]:
                size = size * fonts.scaled(style, env["typeSize"])[0] / PHONE_TYPE[style][0]
        return size, font_weight(env)

    def type(self, env):
        size, weight = self.typeface(env)
        style = env.get("font", "body")
        named = self.phone and "fontName" not in env and env.get("fontSize", PHONE_TYPE[style][0]) == PHONE_TYPE[style][0]
        return fonts.Font(size, weight, env.get("fontDesign", "default"), bool(env.get("italic")),
                          ((style, env["typeSize"]) if "typeSize" in env else style) if named else None,
                          self.typefaces.find(env["fontName"], weight, bool(env.get("italic"))) if self.typefaces and "fontName" in env else None)

    def bleed(self, box, edges=("top", "bottom")):
        """The box, continued to the edge of the screen where it touches the safe area."""
        top = self.roof if "top" in edges and abs(box.y - self.edge) < 0.5 else box.y
        end = self.height if "bottom" in edges and self.ends(box) else box.y + box.h
        return Rect(box.x, top, box.w, end - top)

    def spill(self, box, color):
        """Continues a background to the edge of the screen."""
        full = self.bleed(box)
        for y, end in ((full.y, box.y), (box.y + box.h, full.y + full.h)):
            if end > y:
                self.painted(Rect(box.x, y, box.w, end - y), color)
                piece = f'<path d="M{box.x:g} {y:g}h{box.w:g}V{end:g}h-{box.w:g}z" fill="{color}"/>'
                (self.lines if self.under is None or y >= box.y else self.under).append(piece)

    @contextmanager
    def below(self, y, top):
        """Draws bars before the content, unless the content reaches under them. Bars can be inside the content of others."""
        before, outer, start = (self.edge, self.roof), (self.under, self.covers), len(self.lines)
        touches = abs(top - self.edge) < 0.5
        self.edge, self.roof = y, self.roof if touches else top
        self.under, self.covers = [], False

        def put_bars(draw):
            content = self.lines[start:]
            del self.lines[start:]
            draw()
            bars = self.lines[start:]
            under = self.under
            if touches and outer[0] is not None:
                # These backgrounds reach under the bars further out too.
                outer[0].extend(under)
                under = []
            self.lines[start:] = [*under, *(content + bars if self.covers else bars + content)]

        yield put_bars
        (self.edge, self.roof), self.under, self.covers = before, outer[0], outer[1] or touches and self.covers

    @contextmanager
    def clip(self, box, radius):
        with self.leaf():
            name = self.name()
            self.lines.append(f'<clipPath id="{name}">{rect(*box, "#000", min(radius, box.w / 2, box.h / 2))}</clipPath><g clip-path="url(#{name})">')
            with self.within(box):
                yield
            self.lines.append("</g>")

    @contextmanager
    def control(self, node, env, box, chrome):
        self.cell = None if chrome or "style" in env else self.cell
        box = self.cell or box
        self.mark(node, box)
        disabled = env.get("disabled")
        hit = self.seen(box)
        dim = ' opacity=".5"' if disabled and not chrome else ""
        self.lines.append(f'<g data-hit="{hit.x:g} {hit.y:g} {hit.w:g} {hit.h:g}"{dim}>')
        fainter = disabled and chrome and "picker" in node
        if chrome:
            prominent = env["style"] == "borderedProminent" and not disabled
            fill = self.color(env.get("tint", "accentColor")) if prominent else self.shade("#76768029")
            self.rect(box, fill, env.get("buttonRadius", 8) if env.get("buttonShape") == "rounded" else box.h / 2)
        if fainter:
            self.lines.append('<g opacity=".5">')
        start = len(self.lines)
        yield
        self.lines.append("</g></g>" if fainter else "</g>")
        self.inner.append((start, len(self.lines)))

    @alone
    def rect(self, box, color, radius=0, shadow=0):
        self.painted(box, color, min(radius, box.w / 2, box.h / 2))
        self.lines.append(rect(*box, color, min(radius, box.w / 2, box.h / 2), shadow))

    def glass(self, box, radius, shadow):
        """The glass of a bar, which takes on the color behind it."""
        self.rect(box, self.through("glass", box, self.shade("#fdfdfd")), radius, shadow)

    @alone
    def arc(self, line):
        self.lines.append(line)

    @alone
    def outline(self, box, color, width, radius=0):
        width = min(width, box.w, box.h)
        if width > 0:
            self.lines.append(
                f'<rect x="{box.x + width / 2:g}" y="{box.y + width / 2:g}" width="{box.w - width:g}" '
                f'height="{box.h - width:g}" rx="{max(0, radius - width / 2):g}" fill="none" stroke="{color}" '
                f'stroke-width="{width:g}"/>'
            )

    def contained(self, shape, box):
        """The same shape, unless it follows its container. Then every corner gets the container's radius less the distance to its nearest edge."""
        if shape.get("shape") != "container" or not self.container:
            return shape
        outer, around = self.container
        gap = min(box.x - around.x, box.y - around.y, around.x + around.w - box.x - box.w, around.y + around.h - box.y - box.h)
        radius = max(max(pair) for pair in paint.corners(outer, *around))
        return {**shape, "shape": "rounded", "radius": max(0, radius - max(0, gap))}

    @alone
    def fill(self, node, env, box):
        self.mark(node, box)
        node = self.contained(node, box)
        shape = node.get("shape")
        half = min(box.w, box.h) / 2
        radius = min(half, node.get("radius", 0)) if shape == "rounded" else half if shape in ("circle", "capsule") else 0
        if "gradient" in node:
            plain = node["gradient"]
            stops = [[i / (len(plain["colors"]) - 1), color] for i, color in enumerate(plain["colors"])]
            ends = {"from": POINTS[plain["startPoint"]], "to": POINTS[plain["endPoint"]]}
            env = {**env, "paint": {"kind": "linear", "stops": stops, **ends}}
        kept = self.kept or box
        color = self.ink(env, kept, spill=node.get("line", 0) + abs(node.get("inset", 0)) + max(kept.y - box.y, box.y + box.h - kept.y - kept.h))
        shadow = (env.get("paint") or {}).get("shadow")
        if shadow:
            self.lines.append(f'<g filter="url(#{self.filter("shadow", [*shadow[1:], shadow[0]])})">')
        if node.keys() & {"trim", "inset", "stroke", "corners", "cornerSize", "path"}:
            self.outlined(node, box, color)
        elif shape == "ellipse":
            line = node.get("line", node.get("innerLine"))
            inset = node.get("innerLine", 0) / 2
            paint = f'fill="{color}"' if line is None else f'fill="none" stroke="{color}" stroke-width="{line:g}"'
            self.lines.append(
                f'<ellipse cx="{box.x + box.w / 2:g}" cy="{box.y + box.h / 2:g}" rx="{max(0, box.w / 2 - inset):g}" '
                f'ry="{max(0, box.h / 2 - inset):g}" {paint}/>'
            )
        elif "innerLine" in node:
            self.outline(box, color, node["innerLine"], radius)
        elif "line" in node:
            out = node["line"] / 2
            grown = Rect(box.x - out, box.y - out, box.w + 2 * out, box.h + 2 * out)
            self.outline(grown, color, node["line"], radius + out if radius else 0)
        else:
            self.rect(box, color, radius)
        if shadow:
            self.lines.append("</g>")

    def outlined(self, node, box, color):
        """A shape that needs a path: trimmed, dashed, inset or with uneven corners."""
        width, pen = node.get("line", node.get("innerLine")), node.get("stroke")
        if "outer" in node:
            # The outline of a stroke, filled, looks like that stroke.
            width, pen = node["outer"][0], (node["outer"][1:] or [None])[0]
        shape = {key: node[key] for key in paint.DETAILS & node.keys()}
        shape["inset"] = shape.get("inset", 0) + node.get("innerLine", 0) / 2
        look = f'fill="{color}"' + (' fill-rule="evenodd"' if node.get("even") else "")
        if width is None:
            self.painted(box, color, max([0, *node.get("corners", ()), *node.get("cornerSize", ())]) if node.get("shape") != "path" else 0)
        else:
            if pen:
                shape["stroke"] = pen
            cap, join, miter, dash, phase = pen or ("butt", "miter", 10, [], 0)
            look = (f'fill="none" stroke="{color}" stroke-width="{width:g}" stroke-linecap="{cap}" stroke-linejoin="{join}" '
                    f'stroke-miterlimit="{max(1, miter):g}"')
            if any(dash):
                look += f' stroke-dasharray="{" ".join(map("{:g}".format, dash))}" stroke-dashoffset="{phase:g}"'
        self.lines.append(f'<path d="{paint.path(shape, box)}" {look}/>')

    @alone
    def symbol(self, node, env, box):
        own = "stretch" in node or "file" in node.get("symbol", {})
        self.mark(node, box if own else icons.within(node, env, self.type(env), box))
        if env.get("redacted"):
            self.lines.append(rect(*box, self.shade(REDACTED), 3))
            return
        look = {"mode": "monochrome", "leading": True, **node.get("symbol", {}), "width": box.w, "height": box.h}
        if "file" in look:
            look["file"] = look["file"].split("|")[-1 if self.dark else 0]
            self.painted(box, None)
        color = self.solid(env.get("paint") or {"kind": "color", "color": env.get("foreground", "primary")}, env)
        if "file" not in look and icons.draw(self, node, env, box) or box.w <= 0 or box.h <= 0:
            return
        drawn = {"kind": "text", "title": node["title"], "symbol": look, "size": self.typeface(env)[0], "foreground": color}
        sized_symbol(drawn, *box, self.lines.append, self.phone)

    @contextmanager
    def aside(self):
        """Marks text that is no element of its own. The preview page expects one other `<text>` for each element."""
        start = len(self.lines)
        yield
        self.lines[start:] = [unnamed(line) for line in self.lines[start:]]

    @contextmanager
    def untitled(self, holds_others=False):
        """Draws a label of many views as one element. Its first text stands for it, unless an effect holds that text.
        Controls in it are elements of their own, after it."""
        start, depth, title, known = len(self.lines), 0, None, len(self.inner)
        yield
        inner = self.inner[known:]
        del self.inner[known:]
        if holds_others:
            for index in range(start, len(self.lines)):
                if not any(a <= index < b for a, b in inner):
                    self.lines[index] = unnamed(self.lines[index])
            self.lines.insert(start, "<text />")
            return
        for index in range(start, len(self.lines)):
            line = self.lines[index]
            if title is None and depth == 0 and line.startswith("<text ") and 'xml:space="preserve"' in line:
                title = index
            else:
                self.lines[index] = unnamed(line)
            depth += len(re.findall(r"<g[ >]", line)) - line.count("</g>")
        if title is None:
            self.lines.append("<text />")

    @contextmanager
    def tapped(self, box):
        hit = self.seen(box)
        with self.aside():
            yield
        self.lines.append(f'<g data-hit="{hit.x:g} {hit.y:g} {hit.w:g} {hit.h:g}"><text /></g>')
        self.inner.append((len(self.lines) - 1, len(self.lines)))

    @contextmanager
    def single(self, titled):
        """Counts everything drawn inside as one element with a title, or as none."""
        start = len(self.lines)
        yield
        found = [index for index in range(start, len(self.lines)) if "<text " in self.lines[index] and "<text data-aside" not in self.lines[index]]
        for index in found[titled:]:
            self.lines[index] = unnamed(self.lines[index])
        if titled and not found:
            self.lines.append("<text />")

    @alone
    def pair(self, label, node, env, icon, text):
        with self.aside():
            self.symbol({**node, "title": node["value"]}, env, icon)
        self.label(label, label.setting.set(text.w, None), text)

    @alone
    def label(self, view, placed, box):
        node, env, (text, lines) = view.node, view.env, placed
        self.texts.append(box.x)
        self.mark(node, box)
        if view.dots and not env.get("redacted"):
            self.bullets(view, box)
            return
        if env.get("redacted"):
            for index, line in enumerate(lines):
                wide = min(box.w, text.width(line))
                self.lines.append(rect(box.x, box.y + index * text.pitch + 2, wide, max(1, text.ascent), self.shade(REDACTED), 3))
            return
        centered = node["kind"] == "button" and not (env.get("row") and node.get("navigationLink") and "style" not in env)
        side = typeset.SIDES[view.setting.side or ("center" if centered else "leading")]
        looks = []
        for run in text.runs:
            color = self.ink(run.env, box, spill=run.font.size / 2)
            if node["kind"] == "field" and not node.get("value"):
                color = self.shade("#3c3c434d")
            digits = ' font-variant-numeric="tabular-nums"' if run.env.get("monospacedDigit") else ""
            looks.append((color, f'font-size="{run.font.size:g}" {self.family(run)}{digits}'))
        spans, marks, pictures = [], [], []
        for index, line in enumerate(lines):
            line = [*line[:-1], (line[-1][0], line[-1][1].rstrip())]
            x = box.x + max(0, box.w - text.width(line)) * side
            y = box.y + index * text.pitch + text.ascent
            for part, characters in line:
                run = text.runs[part]
                if run.icon and typeset.MARK in characters:
                    high = symbol_size(run.icon.node, run.env, run.font)[1] * (text.scale if "symbol" in run.icon.node else 1)
                    pictures.append((run, Rect(x, y - run.icon.up - run.env.get("baselineOffset", 0), run.icon.width, high)))
                    x += run.icon.width
                    characters = characters.replace(typeset.MARK, "")
                    if not characters:
                        continue
                extra = typeset.spacing(run.env)
                width = min(box.x + box.w - x, text.width([(part, characters)]))
                base = y - run.env.get("baselineOffset", 0)
                how = "spacing" if extra else "spacingAndGlyphs"
                fit = f' textLength="{width - extra:g}" lengthAdjust="{how}"' if len(characters) > 1 and width > extra else ""
                look = f' fill="{looks[part][0]}" {looks[part][1]}' if len(looks) > 1 else ""
                spans.append(f'<tspan x="{x:g}" y="{base:g}"{fit}{look}>{printable(characters)}</tspan>')
                marks += self.decoration(run, looks[part][0], x, base, width)
                x += width
        self.lines.append(f'<text fill="{looks[0][0]}" {looks[0][1]} xml:space="preserve">{"".join(spans)}</text>')
        self.lines += marks
        with self.aside():
            for run, place in pictures:
                self.symbol(run.icon.node, run.env, place)

    def bullets(self, view, box):
        """The dots of a secure field as in the SecureDots recording. As many as fit show, and the last ones do."""
        size, color = view.font, self.ink(view.env, box)
        step, radius, middle = view.DOT * size, 0.206 * size, box.y + box.h / 2 + 0.026 * size
        shown = max(1, min(view.dots, int(box.w / step + 0.01)))
        self.lines.append(f'<text x="{box.x:g}" y="{middle:g}" fill="none">{"•" * shown}</text>')
        self.lines += [f'<circle cx="{box.x + (index + 0.5) * step:g}" cy="{middle:g}" r="{radius:g}" fill="{color}"/>' for index in range(shown)]

    def family(self, run):
        """The font of a run. A file of the app's own is drawn as it is, because iOS makes no bold or italic from it."""
        if not run.font.face:
            return f'font-weight="{run.font.weight}"{typeface(run.env)}'
        self.faces.add(run.font.face.file)
        return f'font-weight="400" font-family="f{run.font.face.file[:24]}, Inter, sans-serif"'

    def decoration(self, run, color, x, y, width):
        size = run.font.size
        for key, away in (("underline", 0.12), ("strikethrough", -0.27)):
            if run.env.get(key):
                pattern, own = run.env[key]
                dash = typeset.PATTERNS[pattern] and f' stroke-dasharray="{typeset.PATTERNS[pattern]}"'
                yield (f'<path d="M{x:g} {y + size * away:g}h{width:g}" stroke="{self.color(own) if own else color}" '
                       f'stroke-width="{max(0.5, size * 0.06):g}"{dash}/>')

    @alone
    def away(self, node, box):
        """An element that has no room, such as a search field above the content."""
        self.mark(node, box)
        self.lines.append("<text />")

    @alone
    def bar(self, node, env, box):
        fraction = node.get("fraction")
        self.rect(box, self.shade("#78788033"), 2)
        if fraction:
            self.rect(box._replace(w=max(box.h, box.w * fraction)), self.color(env.get("tint", "accentColor")), 2)

    @alone
    def slide(self, node, env, box):
        """The knob stays inside the ends. The text without words is there for the preview page."""
        fraction = node["fraction"]
        track, at = box._replace(y=box.y + box.h / 2 - 3, h=6), box.x + max(0, box.w - 38) * fraction
        self.lines.append("<text />")
        if not box.w:
            return
        self.rect(track, self.shade("#78788033"), 3)
        if fraction:
            self.rect(track._replace(w=at - box.x + 19), self.color(env.get("tint", "accentColor")), 3)
        self.rect(Rect(at, box.y + box.h / 2 - 12, 38, 24), "#fff", 12, 4)

    @alone
    def spinner(self, node, env, box):
        """Eight spokes, the brightest at the top."""
        color = self.color(env["tint"]) if "tint" in env else "#8e8e93"
        x, y, half = box.x + box.w / 2, box.y + box.h / 2, box.w / 2
        for turn in range(8):
            across, down = math.sin(math.radians(45 * turn)), -math.cos(math.radians(45 * turn))
            self.lines.append(
                f'<line x1="{x + across * half * 0.5:g}" y1="{y + down * half * 0.5:g}" x2="{x + across * half * 0.92:g}" '
                f'y2="{y + down * half * 0.92:g}" stroke="{paint.fade(color, 1 - 0.1 * turn)}" stroke-width="{half * 0.2:g}" stroke-linecap="round"/>'
            )

    @alone
    def switch(self, node, env, box, share=None):
        """`share` is how far the knob is on its way, for a moment in between."""
        if share is None:
            share = 1 if node["value"] == "on" else 0
        if share < 1:
            self.rect(box, self.shade("#30303848"), 14)
        if share > 0:
            self.rect(box, paint.fade(self.color(env.get("tint", "green")), share), 14)
        self.rect(Rect(box.x + 2 + 22 * share, box.y + 2, 36, 24), "#fff", 12)

    @alone
    def back(self, node, x, y):
        self.glass(Rect(x, y, 44, 44), 22, 6)
        self.lines.append(f'<path d="M{x + 25:g} {y + 14:g}l-8 8 8 8" fill="none" stroke="{self.shade("#000")}" stroke-width="2.5" '
                          'stroke-linecap="round" stroke-linejoin="round"/>')
        self.lines.append(f'<text x="{x + 22:g}" y="{y + 22:g}" text-anchor="middle" fill="none">{printable(node["title"])}</text>')

    def chevron(self, box):
        self.lines.append(
            f'<path d="M{box.x + box.w - 6:g} {box.y + box.h / 2 - 5:g}l5 5 -5 5" fill="none" stroke="{self.shade("#000")}" '
            'stroke-opacity=".36" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/>'
        )

    @alone
    def check(self, box, env):
        self.lines.append(
            f'<path d="M{box.x + box.w - 14:g} {box.y + box.h / 2:g}l4.5 5 8 -11" fill="none" stroke="{self.color(env.get("tint", "accentColor"))}" '
            'stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"/>'
        )

    @alone
    def rounded(self, mark, x, y, size):
        """The sign before a row in edit mode, around a middle."""
        if mark == "open":
            self.lines.append(f'<circle cx="{x:g}" cy="{y:g}" r="{size / 2 - 0.75:g}" fill="none" stroke="{self.shade("#c6c6c8")}" stroke-width="1.5"/>')
            return
        self.lines.append(f'<circle cx="{x:g}" cy="{y:g}" r="{size / 2:g}" fill="{self.color("red" if mark == "remove" else "accentColor")}"/>')
        path = f"M{x - 5:g} {y:g}h10" if mark == "remove" else f"M{x - 5:g} {y:g}l3.5 4 6.5 -8"
        self.lines.append(f'<path d="{path}" fill="none" stroke="#fffffe" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/>')

    @alone
    def arrows(self, x, y, env):
        self.lines.append(
            f'<path d="M{x - 3.5:g} {y - 2.5:g}l3.5 -3.5 3.5 3.5M{x - 3.5:g} {y + 2.5:g}l3.5 3.5 3.5 -3.5" fill="none" '
            f'stroke="{self.color(env["foreground"])}" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"/>'
        )

    @alone
    def dots(self, node, box):
        """White dots, which a white page hides unless they have a background, as on iOS."""
        self.mark(node, box)
        at, count = map(int, node["value"].split(" of "))
        shown = min(count, 20)
        wide, middle = 17 * shown - 9, box.x + box.w / 2
        if node.get("prominent"):
            self.rect(Rect(middle - wide / 2 - 12, box.y + 1.5, wide + 24, 26), "#7676803d", 13)
        for index in range(shown):
            color = "#ffffff" if index == min(at, shown) - 1 else "#ffffff4d"
            self.rect(Rect(middle - wide / 2 + 17 * index, box.y + box.h / 2 - 4, 8, 8), color, 4)

    @contextmanager
    def faded(self, opacity):
        self.lines.append(f'<g opacity="{opacity:g}">')
        yield
        self.lines.append("</g>")

    def svg(self):
        family = "Inter, Liberation Sans, sans-serif" if self.phone else "Inter, DejaVu Sans, sans-serif"
        return "\n".join([
            f'<svg xmlns="http://www.w3.org/2000/svg" width="{self.width}" height="{self.height}" '
            f'viewBox="0 0 {self.width} {self.height}" font-family="{family}">',
            *(f'<style>@font-face{{font-family:"f{file[:24]}";src:url("../assets/{file}")}}</style>' for file in sorted(self.faces)),
            rect(0, 0, self.width, self.height, self.page),
            *self.lines,
            "</svg>",
        ])


def more(view, phone):
    """How much of a list or scroll view the picture leaves out. Phone layout shows what a phone does once rows are skipped."""
    extra = view.content(view.shown.w) - view.shown.h
    return extra if not view.skips else 0 if phone else min(extra, 874)


def scene(canvas, nodes):
    """Draws a screen, and again if a view needs to know where a later one stands."""
    extra = layers(canvas, nodes)
    if None in canvas.places.values():
        canvas.places = {name: canvas.shared.get(name) for name in canvas.places} | canvas.shared
        canvas.boxes = {}
        canvas.start()
        extra = layers(canvas, nodes)
        canvas.places = {}
    return extra


def layers(canvas, nodes, covered=False):
    """Draws a screen over those behind it. Returns how much taller the picture must be to show all of it."""
    top = nodes[0] if nodes and nodes[0]["kind"] == "presentation" else None
    if top is None:
        return content(canvas, nodes)
    style = top["presentation"]
    dark = top["scheme"] == "dark" if "scheme" in top else canvas.dark
    if style == "cover":
        if "scheme" in top:
            canvas.page = "#000" if dark else "#fff"
        with canvas.scheme(dark):
            return content(canvas, top["children"])
    start = len(canvas.lines)
    stacked = style == "sheet" and bool(top["backdrop"]) and top["backdrop"][0].get("presentation") == "sheet"
    with canvas.aside():
        layers(canvas, top["backdrop"], stacked)
    canvas.lines[start:] = [re.sub(r' data-hit="[^"]*"', "", line) for line in canvas.lines[start:]]
    if style not in ("dialog", "menu", "popover") and not stacked:
        canvas.rect(Rect(0, 0, canvas.width, canvas.height), canvas.shade("#0003"))
    with canvas.scheme(dark):
        return over(canvas, top, style, covered)


def over(canvas, top, style, covered):
    if style == "sheet":
        with canvas.sheet(top, covered):
            return content(canvas, top["children"])
    anchor = canvas.anchor
    canvas.open()
    if style == "menu":
        anchor = anchor or Rect(canvas.width / 2, canvas.safe.y, 0, 0)
        up = anchor.y + anchor.h / 2 > canvas.height / 2
        panel = MenuPanel(top["children"], up, canvas)
        w, h = panel.size(None, None)
        x = max(16, min(anchor.x + (anchor.w - w) / 2, canvas.width - w - 16))
        y = anchor.y + anchor.h - h if up else anchor.y
        panel.place(x, max(canvas.safe.y, min(y, canvas.safe.y + canvas.safe.h - h)), None, None, canvas)
        return 0
    if style == "popover":
        pop(canvas, top, anchor)
        return 0
    message = Message(top["children"], style, canvas)
    safe = canvas.safe
    w, h = message.size(None, None)
    x, y = safe.x + (safe.w - w) / 2, safe.y + (safe.h - h) / 2
    if message.fields and canvas.top:
        y = max(safe.y, 304 - h / 2)
    if style == "dialog" and anchor:
        above, below = anchor.y - 13 - h, anchor.y + anchor.h + 13
        if above >= safe.y or below + h <= safe.y + safe.h:
            x = max(8, min(anchor.x + (anchor.w - w) / 2, safe.w - w - 8))
            y = above if above >= safe.y else below
    message.place(x, y, None, None, canvas)
    return 0


def pop(canvas, top, anchor):
    """Draws a popover above the view it points at, or else below or beside it, as recorded in PopoverPlaces. It is at
    least 68 high. How far its arrow stays from a corner is a guess. `pop` in Measure.swift places it the same way."""
    builder, safe = canvas.builder(), canvas.safe
    views = builder.views(top["children"], {}, 1)
    root = views[0] if len(views) == 1 else Stack(1, views, None, 0.5)
    anchor = anchor or Rect(safe.w / 2, safe.y, 0, 0)
    above, below = anchor.y - 13 - safe.y, safe.y + safe.h - anchor.y - anchor.h - 13
    w, h = root.size(None, None)
    if w > safe.w - 20:
        w, h = root.size(safe.w - 20, None)
    own, h = h, max(h, 68)
    middle = anchor.x + anchor.w / 2
    x = max(10, min(middle - w / 2, safe.w - w - 10))
    right, left = anchor.x + anchor.w + 13, anchor.x - 13 - w
    points = min(middle - x, x + w - middle) >= min(34, w / 2) - 0.01
    if not (points and max(above, below) >= h) and h <= safe.h and (right + w <= safe.w - 10 or left >= 10):
        y = max(safe.y, min(anchor.y + (anchor.h - h) / 2, safe.y + safe.h - h))
        box = Rect(right if right + w <= safe.w - 10 else left, y, w, h)
    else:
        up = above >= h or above >= below
        h = min(h, max(above if up else below, 0))
        box = Rect(x, anchor.y - 13 - h if up else anchor.y + anchor.h + 13, w, h)
    radius = min(top.get("radius", 34), h / 2)
    canvas.rect(box, canvas.color(top["background"]) if "background" in top else canvas.shade("#fdfeff"), radius, 16)
    with canvas.clip(box, radius):
        high = min(own, h)
        root.place(box.x, box.y + (h - high) / 2, box.w, high, canvas)


def content(canvas, nodes):
    canvas.open()
    builder = canvas.builder()
    views = builder.views(nodes, {}, 1)
    root = views[0] if len(views) == 1 else Stack(1, views, None, 0.5)
    root = builder.haunted(root, nodes)
    before = canvas.bottom
    typing = canvas.typing = canvas.typing and before > 0
    if typing:
        canvas.bottom = KEYBOARD + (KEYBOARD_BAR if canvas.typing_bar else 0)
    x, y, w, h = canvas.safe
    cw, ch = root.size(w, h)
    root.place(x + (w - cw) / 2, y + (h - ch) / 2, w, h, canvas)
    if typing:
        canvas.lines.append(f'<rect data-keyboard="" y="{canvas.height - KEYBOARD:g}" width="{canvas.width:g}" height="{KEYBOARD}" fill="{canvas.shade("#d5d7dd")}"/>')
    # A view as tall as the screen hangs out of the safe area on both sides, as recorded. Only a taller one makes the picture longer.
    longer = 0 if (y, h) == (canvas.top, canvas.height - canvas.top - canvas.bottom) and ch <= canvas.screen else ch - h
    return max(0, longer, *(more(view, canvas.phone) for view in canvas.lists if canvas.ends(view.shown)))


def look(tree, typefaces):
    """What the first view says about the whole screen."""
    first = tree[0] if tree else {}
    return first.get("dark", False) is True, typefaces, first.get("accent", "accentColor")


def draw(tree, *, phone=False, typefaces=None):
    """Draw the screen, taller than the phone if its content needs it, since nobody can scroll a picture."""
    canvas = Canvas(phone, *look(tree, typefaces))
    for _ in range(3):
        canvas.start()
        extra = scene(canvas, tree)
        if extra < 1 or canvas.height + extra > MAX_HEIGHT:
            break
        canvas.height += math.ceil(extra)
    return canvas.svg()


def positions(tree, typefaces=None):
    """The named elements of an ordered screen in an iPhone 17 Pro's window, each with its `rect`. Nothing scrolls."""
    found = []

    def number(nodes, disabled=False, unspoken=False):
        result = []
        for node in nodes:
            blocked = disabled or node.get("disabled", False)
            quiet = unspoken or node.get("unspoken", False)
            node = dict(node)
            if node.get("hidden") or node.get("redacted"):
                result.append(node)
                continue
            node["steps"] = [[*s[:2], number(s[2], blocked, quiet)] if s[0] in ("behind", "front") else s for s in node.get("steps", [])]
            if "children" in node:
                node["children"] = number(node["children"], blocked, quiet)
                if node.get("picker") == "wheel":
                    for child in node["children"]:
                        found[child["place"]]["kind"] = "text"
            if node["kind"] == "slider" and "parts" in node:
                node["parts"] = [number(part, blocked, quiet) for part in node["parts"]]
            if "background" in node.get("row", {}):
                node["row"] = {**node["row"], "background": number(node["row"]["background"], blocked, quiet)}
            if "children" not in node and ("title" in node or "label" in node):
                node["place"] = len(found)
                found.append({**{key: node[key] for key in ("kind", "title", "label", "value", "identifier", "isSymbol", "link", "fieldForm", "picker", "selected", "unlabeled") if key in node},
                              "disabled": blocked, **({"hasIcon": True} if "picker" in node and "parts" in node else {}),
                              **({"unspoken": True} if quiet else {}), **({"kind": "text"} if node.get("gesture") else {})})
            result.append(node)
        return result

    canvas = Canvas(True, typefaces=typefaces)
    scene(canvas, number(tree))
    return [{**found[place], "rect": [round(v, 2) for v in box]} for place, box in sorted(canvas.boxes.items())]


NAME = re.compile(r"[A-Za-z]{1,24}")
# A line of the app's own: its number, then widths and heights of views with its place in them.
ANSWERS = re.compile(r"(\|(-?[0-9.]+(e[-+]?[0-9]+)?( |(?=\||$))){3}){0,64}")
LINE = re.compile(r"@[0-9]{1,6}" + ANSWERS.pattern)
FLAGS = {"ordered", "list", "section", "toolbar", "navigationLink", "isSymbol", "hidden", "unspoken", "anchor", "dark", "lazy", "tabs", "docked", "free",
         "selected", "prominent", "pages", "taps", "gesture", "link", "submenu", "redacted", "unlabeled", "disclosure", "coversTitle", "hidesTitle", "holdsOthers", "isBare", "isApart", "isAway", "keyboard"}
BLENDS = {"multiply", "screen", "overlay", "darken", "lighten", "color-dodge", "color-burn", "soft-light", "hard-light", "difference",
          "exclusion", "hue", "saturation", "color", "luminosity", "plus-lighter"}
CHOICES = {
    "kind": {"text", "button", "field", "toggle", "row", "column", "layers", "scroll", "fill", "spacer", "divider", "progress", "skip", "dots",
             "slider", "presentation"},
    "presentation": {"sheet", "cover", "alert", "dialog", "menu", "popover"}, "scheme": {"light", "dark"}, "fieldForm": {"secure", "editor", "tall", "search"}, "slot": {"leading", "title", "subtitle", "trailing", "bottom", "keyboard", "search", "lowSearch", "scopes", "accessory"},
    "role": {"destructive", "cancel", "confirm", "close"},
    "font": set(PHONE_TYPE), "fontScale": {*PHONE_TYPE, "fixed"}, "typeSize": set(fonts.TYPE_SIZES), "fontDesign": set(FAMILIES), "style": {*CHROME, "plain", "borderless"},
    "picker": {"menu", "link", "segmented", "wheel", "row"}, "progressStyle": {"circular", "linear"}, "controlSize": {"mini", "small", "regular", "large", "extraLarge"},
    "buttonShape": {"capsule", "circle", "rounded"},
    "shape": paint.SHAPES, "navigationBar": {"inline", "large"}, "textFieldStyle": {"roundedBorder"},
    "symbolMode": SYMBOL_MODES, "symbolScale": {"small", "medium", "large"},
}


def real(value, low=0, high=100_000):
    return type(value) in (int, float) and low <= value <= high


def valid_touch(names):
    return isinstance(names, list) and all(name in ("tap", "taps", "press", "drag", "pinch", "rotate") for name in names)


def valid_symbol(box):
    if not isinstance(box, dict) or not (real(box.get("width")) and real(box.get("height"))):
        return False
    if box.get("mode") not in SYMBOL_MODES or type(box.get("leading")) is not bool:
        return False
    if "file" not in box:
        return not box.keys() & {"fit", "template"}
    return (
        isinstance(box["file"], str) and len(files := box["file"].split("|")) <= 2 and all(map(IMAGE_FILE.fullmatch, files))
        and box.get("fit", "fill") in ("fill", "stretch") and box.get("template", True) is True
    )


def valid_places(value):
    return isinstance(value, list) and len(value) == 2 and all(isinstance(v, str) and (NAME.fullmatch(v) or LINE.fullmatch(v)) for v in value)


def valid_color(value):
    return isinstance(value, str) and value in PHONE_COLORS


def valid_step(step):
    kind, *values = step
    if kind == "pointer":
        return (len(values) == 3 and all(type(v) is int and v > 0 for v in values[:2]) and isinstance(values[2], list)
                and all(type(ms) is int and 0 < ms <= 3_600_000 for ms in values[2]))
    if kind == "pinch":
        return len(values) == 1 and type(values[0]) is int and values[0] > 0
    if kind == "padding":
        return len(values) == 4 and all(real(v, -100_000) for v in values)
    if kind == "frame":
        return len(values) == 3 and all(v is None or real(v) for v in values[:2]) and valid_places(values[2])
    if kind == "limits":
        return len(values) == 7 and all(v in (None, "infinity") or real(v) for v in values[:6]) and valid_places(values[6])
    if kind == "fill":
        return len(values) == 3 and valid_color(values[0]) and real(values[1]) and real(values[2])
    if kind == "border":
        return len(values) == 2 and valid_color(values[0]) and real(values[1])
    if kind == "corners":
        return len(values) == 1 and real(values[0])
    if kind == "aspect":
        return len(values) == 2 and (values[0] is None or real(values[0], 1e-6)) and values[1] in ("fit", "fill")
    if kind == "fixed":
        return len(values) == 2 and all(type(v) is bool for v in values)
    if kind == "match":
        return len(values) == 6 and isinstance(values[0], str) and all(type(v) is bool for v in (*values[1:3], values[5])) and paint.reals(values[3:5], 2)
    if kind == "spot":
        return len(values) in (4, 6) and paint.reals(values, len(values))
    if kind == "own":
        return len(values) == 5 and all(type(v) is bool for v in values)
    if kind in ("clip", "container"):
        return len(values) == 1 and paint.valid_shape(values[0])
    if kind == "draw":
        return (len(values) == 5 and paint.reals(values[0], 6) and real(values[1], 0, 1) and isinstance(values[2], str)
                and (values[2] in BLENDS or values[2] == "normal") and all(isinstance(part, list) for part in values[3:])
                and all(isinstance(f, list) and f and f[0] in ("blur", "shadow") and valid_step(f) for f in values[3])
                and all(isinstance(c, list) and len(c) == 2 and paint.valid_shape(c[0]) and type(c[1]) is bool for c in values[4]))
    if kind == "blend":
        return len(values) == 1 and values[0] in BLENDS
    if kind in EFFECTS:
        count, low, high = EFFECTS[kind]
        colored = kind in ("shadow", "multiply")
        if colored and not valid_color(values[-1] if values else None):
            return False
        return paint.reals(values[:-1] if colored else values, count, low, high) and (kind != "shadow" or values[0] >= 0)
    if kind in ("behind", "front", "mask"):
        return len(values) == 2 and valid_places(values[0]) and isinstance(values[1], list)
    if kind == "scheme":
        return values in (["dark"], ["light"])
    if kind == "accent":
        return len(values) == 1 and valid_color(values[0])
    if kind == "back":
        return len(values) == 1 and paint.valid_paint(values[0], PHONE_COLORS)
    if kind == "guide":
        return (len(values) == 3 and valid_places([values[0], "top"]) and values[1] in (0, 1) and isinstance(values[2], str)
                and ANSWERS.fullmatch(values[2]) is not None)
    if kind == "priority":
        return len(values) == 1 and real(values[0], -100_000)
    return kind == "safeArea" and set(values) <= {"top", "bottom", "leading", "trailing", "kept"}


def valid_node(node):
    for key, value in node.items():
        if key in CHOICES:
            good = isinstance(value, str) and value in CHOICES[key]
        elif key in ("title", "value", "badge", "identifier", "label", "navigationTitle", "keyboardType", "autocapitalization", "fontName"):
            good = isinstance(value, str)
        elif key in FLAGS:
            good = value is True
        elif key == "touch":
            good = valid_touch(value)
        elif key in ("disabled", "bold", "italic", "indicator", "fades"):
            good = type(value) is bool
        elif key in ("foreground", "tint", "background", "accent"):
            good = valid_color(value) or key == "tint" and value == "automatic"
        elif key in ("gap", "radius", "line", "innerLine", "detent"):
            good = real(value, -100_000 if key == "gap" else 0)
        elif key == "barEdge":
            good = value in ("top", "leading", "bottom", "trailing") and len(node.get("children", [])) == 2
        elif key in cells.KEYS:
            good = cells.valid(key, value, node)
        elif key == "buttonRadius":
            good = real(value)
        elif key == "fontSize":
            good = real(value, 1, 1024)
        elif key == "fontWeight":
            good = type(value) is int and value in range(100, 901, 100)
        elif key in typeset.KEYS:
            good = typeset.valid(key, value, PHONE_COLORS)
        elif key == "parts":
            count = {"progress": 4 if "gauge" in node else 2, "slider": 2, "text": 1, "button": 1, "toggle": 1}.get(node["kind"])
            good = isinstance(value, list) and len(value) == count and all(isinstance(part, list) for part in value) and (
                count != 1 or all(isinstance(run, dict) and run.get("kind") == "text" and "title" in run for run in value[0]))
        elif key == "gauge":
            good = node["kind"] == "progress" and value in gauges.STYLES and "fraction" in node
        elif key == "gaugeTint":
            good = paint.valid_paint(value, PHONE_COLORS)
        elif key == "gaugeAlong":
            good = type(value) is bool and (not value or "stops" in node.get("gaugeTint", {}))
        elif key == "fraction":
            good = node["kind"] in ("progress", "slider") and real(value, 0, 1)
        elif key == "labelSteps":
            good = type(value) is int and 0 <= value <= len(node.get("steps", []))
        elif key == "alignment":
            good = valid_places(value)
        elif key == "stretch":
            good = isinstance(value, list) and len(value) == 2 and all(map(real, value))
        elif key == "gradient":
            good = valid_gradient(value)
        elif key == "paint":
            good = paint.valid_paint(value, PHONE_COLORS)
        elif key in paint.DETAILS - {"shape", "radius"}:
            good = node["kind"] == "fill" and paint.valid_detail(key, value)
        elif key == "symbol":
            good = valid_symbol(value)
        elif key == "symbolVariant":
            good = isinstance(value, str) and set(value.split(".")) <= SYMBOL_VARIANTS
        elif key == "axes":
            good = isinstance(value, list) and len(value) == 2 and all(type(v) is bool for v in value)
        elif key == "length":
            good = node["kind"] == "skip" and real(value, high=1e9)
        elif key == "pan":
            good = isinstance(value, list) and len(value) == 2 and type(value[0]) is int and value[0] > 0 and type(value[1]) is bool
        elif key == "offset":
            good = isinstance(value, list) and len(value) == 2 and all(real(v, -100_000 if "axes" in node else 0, 1e9) for v in value)
        elif key == "tracks":
            good = "lazy" in node and isinstance(value, list) and all(map(lists.valid_track, value))
        elif key == "listStyle":
            good = lists.valid_list(node)
        elif key in ("form", "bare", "rowSpacing", "sectionSpacing", "minRow", "minHeader"):
            good = "listStyle" in node
        elif key == "margins":
            good = ("listStyle" in node or "axes" in node) and isinstance(value, list) and len(value) == 4 and all(v is None or real(v, -100_000) for v in value)
        elif key == "row":
            good = lists.valid_row(value)
        elif key == "children":
            good = node["kind"] in ("row", "column", "layers", "scroll", "presentation") and isinstance(value, list)
        elif key == "content":
            good = node["kind"] in ("button", "toggle", "text") and isinstance(value, list)
        elif key == "backdrop":
            good = node["kind"] == "presentation" and isinstance(value, list)
        else:
            good = key == "steps" and isinstance(value, list) and all(isinstance(s, list) and s and valid_step(s) for s in value)
        if not good:
            return False
    if node["kind"] == "skip":
        return "length" in node
    if node["kind"] == "presentation":
        return node.keys() >= {"presentation", "backdrop", "children"}
    if node["kind"] == "scroll":
        return "axes" in node and "children" in node
    if node["kind"] in ("row", "column", "layers"):
        barred = node.keys() & {"navigationBar", "toolbar", "tabs", "docked"}
        return "children" in node and (not barred or bool(node["children"]))
    if node["kind"] == "progress":
        return "parts" in node
    if node["kind"] == "slider":
        return "fraction" in node and "title" in node
    if node.get("shape") == "path":
        return "path" in node
    if node["kind"] == "dots":
        return re.fullmatch(r"\d{1,6} of \d{1,6}", node.get("value", "")) is not None
    if node["kind"] == "toggle" and node.get("value") not in ("on", "off"):
        return False
    return node["kind"] in ("fill", "spacer", "divider") or "title" in node


def checked(tree):
    """Every node of a saved screen, after checking that it can be drawn safely."""
    for node in tree:
        if not isinstance(node, dict) or "kind" not in node or not valid_node(node):
            raise ValueError("Invalid node")
        for step in node.get("steps", ()):
            if step[0] in ("behind", "front", "mask"):
                yield from checked(step[2])
        for part in (node.get("backdrop", ()), node.get("row", {}).get("background", ()), node.get("children", ()), node.get("content", ()), *node.get("parts", ())):
            yield from checked(part)
        yield node


import gauges  # noqa: E402  (these build on the views above)
import cells  # noqa: E402  (these build on the views above)
import lists  # noqa: E402
