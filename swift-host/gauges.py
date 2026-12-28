"""Gauges for `layout.py`. Sizes come from the recording GaugeForms. Which part of them is bar, gap or text is an estimate, and so
are the thickness of the bars and the text sizes in a ring."""

import math

import paint
from layout import Limits, Rect, Stack, View, Wrapper

STYLES = {"linearCapacity", "accessoryLinear", "accessoryLinearCapacity", "accessoryCircular", "accessoryCircularCapacity", "own"}
# An open ring starts and ends below, 45 degrees from the bottom.
START, SWEEP, STEPS = 135, 270, 45


class Element(Wrapper):
    """A gauge as checks see it. Some styles take less room in the layout than their element covers, above and below."""

    def __init__(self, child, node, high=None, above=0, tall=None):
        super().__init__(child)
        self.node, self.high, self.lift, self.tall = node, high, above, tall

    def measure(self, width, height):
        w, h = self.child.size(width, None if self.high else height)
        return w, self.high or h

    def place(self, x, y, width, height, draw):
        w, h = self.size(width, height)
        inner = self.child.size(w, None if self.high else height)[1]
        draw.mark(self.node, Rect(x, y - self.lift, w, self.tall or h))
        with draw.single("title" in self.node):
            self.child.place(x, y + (h - inner) / 2 if self.high else y, w, None if self.high else height, draw)


class Track(View):
    """The bar of a gauge: filled up to the value, or whole with a mark at the value."""

    def __init__(self, node, env, high, marked):
        super().__init__()
        self.node, self.env, self.high, self.marked = node, env, high, marked

    def measure(self, width, height):
        return 100 if width is None else width, self.high

    def place(self, x, y, width, height, draw):
        w, h = self.size(width, height)
        box, share = Rect(x, y, w, h), self.node["fraction"]
        if not self.marked:
            draw.rect(box, draw.shade("#78788033"), h / 2)
            if share:
                draw.rect(box._replace(w=max(h, w * share)), tint(self.env, box, draw), h / 2)
            return
        draw.rect(box, tint(self.env, box, draw), h / 2)
        at = x + h / 2 + max(0, w - h) * share
        draw.rect(Rect(at - h, y - h / 2, 2 * h, 2 * h), draw.shade("#ffffff"), h)
        draw.rect(Rect(at - h / 2, y, h, h), draw.shade("#000000"), h / 2)


class Ring(View):
    """A ring with the value in it. An open one has a mark at the value and other labels in the gap below."""

    def __init__(self, node, env, middle, low, high, is_open):
        super().__init__()
        self.node, self.env, self.middle, self.low, self.high, self.is_open = node, env, middle, low, high, is_open

    def measure(self, width, height):
        return 58, 58

    def place(self, x, y, width, height, draw):
        share, radius, line = self.node["fraction"], 26, 6
        cx, cy, box = x + 29, y + 29, Rect(x, y, 58, 58)
        color = tint(self.env, box, draw)

        def spot(angle):
            return cx + radius * math.cos(math.radians(angle)), cy + radius * math.sin(math.radians(angle))

        def arc(start, sweep, color, cap="round"):
            # SVG can't draw a whole turn as one arc.
            (ax, ay), (bx, by), (dx, dy) = [spot(start + sweep * part) for part in (0, 0.5, 0.9999)]
            draw.arc(f'<path d="M{ax:g} {ay:g}A{radius} {radius} 0 0 1 {bx:g} {by:g}A{radius} {radius} 0 0 1 {dx:g} {dy:g}" fill="none" '
                     f'stroke="{color}" stroke-width="{line}" stroke-linecap="{cap}"/>')

        if self.is_open:
            stops = self.env.get("gaugeTint", {}).get("stops")
            if stops and "from" not in self.env["gaugeTint"]:
                # A gradient without a direction follows the ring.
                shades = [[at, draw.color(name)] for at, name in stops]
                for step in range(STEPS):
                    cap = "round" if step in (0, STEPS - 1) else "butt"
                    arc(START + SWEEP * step / STEPS, SWEEP / STEPS + (0.5 if step < STEPS - 1 else 0), paint.color_at(shades, step / (STEPS - 1)), cap)
            else:
                arc(START, SWEEP, color)
            mx, my = spot(START + SWEEP * share)
            draw.rect(Rect(mx - line, my - line, 2 * line, 2 * line), draw.shade("#ffffff"), line)
            draw.rect(Rect(mx - line / 2, my - line / 2, line, line), draw.shade("#000000"), line / 2)
        else:
            arc(0, 360, draw.shade("#78788033"), "butt")
            if share:
                arc(-90, 360 * share, color)
        for view, top, tall, room in ((self.middle, cy - 14, 28, 40), (self.low, y + self.high - 14, 14, 34)):
            if view:
                w, h = view.size(room, None)
                view.place(cx - w / 2, top + (tall - h) / 2, room, None, draw)


def tint(env, box, draw):
    if "gaugeTint" not in env:
        return draw.color(env.get("tint", "accentColor"))
    style = env["gaugeTint"]
    return draw.ink({"paint": {**style, **({"from": [0, 0.5], "to": [1, 0.5]} if "stops" in style and "from" not in style and style["kind"] == "linear" else {})}}, box)


def gauge(node, env, build):
    """The views of a gauge. `build` is the layout's builder."""
    name, current, least, most = node["parts"]
    style = node["gauge"]
    if style == "own":
        views = build.views(name, env, 1)
        return Element(views[0] if len(views) == 1 else Stack(1, views, None, 0.5), node)

    def plain(size, weight=400):
        """The app's own font for a label wins over this one, which only the labels inside inherit."""
        return {key: value for key, value in env.items() if not key.startswith("font")} | {"fontSize": size, "fontWeight": weight, "minimumScale": 0.3, "lines": [None, 1]}

    def group(nodes, own, axis=1):
        views = build.views(nodes, own, axis)
        return views[0] if len(views) == 1 else Stack(axis, views, 2, 0.5) if views else None

    if style.startswith("accessoryCircular"):
        is_open = style == "accessoryCircular"
        middle = group(current or name if not is_open else current, plain(20, 500))
        ends = [view for view in (group(least, plain(9)), group(most, plain(9))) if view]
        low = (Stack(0, ends, 8, 0.5) if ends else group(name, plain(9))) if is_open else None
        ring = Ring(node, env, middle, low, 57, is_open)
        return Element(ring, node, above=2.4, tall=59.37) if is_open and ends else Element(ring, node, tall=56.97 if is_open else 58)
    if style == "accessoryLinearCapacity":
        small = {key: value for key, value in env.items() if not key.startswith("font")} | {"font": "caption"}
        inner = Stack(1, [*build.views(name, env, 1), Track(node, env, 4, False), *build.views(current, small, 1)], 4, 0)
        return Element(Stack(0, [*build.views(least, env, 0), inner, *build.views(most, env, 0)], 8, 0.5), node)
    if style == "accessoryLinear":
        ends = build.views(least or current, env, 0), build.views(most, env, 0)
        high = 61 / 3 if any(ends) else 16
        return Element(Stack(0, [*ends[0], Track(node, env, 8, True), *ends[1]], 8, 0.5), node, high=8, above=(high - 8) / 2, tall=high)
    row = Stack(0, [*build.views(least, env, 0), Track(node, env, 6, False), *build.views(most, env, 0)], 8, 0.5)
    bar = Limits(row, [None, None, None, 16, None, None], ("center", "center"))
    names, values = build.views(name, env, 1), build.views(current, env, 1)
    top = Stack(1, [*names, bar], 10.57, 0.5) if names else bar
    return Element(Stack(1, [top, *values], 6.51, 0.5) if values else top, node)
