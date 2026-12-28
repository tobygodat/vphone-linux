"""Lists and forms for `layout.py`: where rows, headers and footers go, by the frames that Apple's recordings show."""

import math
from collections import namedtuple
from itertools import islice

import paint
import text as fonts
from layout import MAX_HEIGHT, PLACES, Rect, View, default_gap, real, valid_color, valid_places
from render import leaves

# Space beside the cards, beside the content of a row, above a section without a header, and between sections.
# A header or footer takes the place of half of the space between sections. Cards have a color of their own.
# In a style without `notes`, a footer looks like a row.
Style = namedtuple("Style", "margin inset top gap cards notes", defaults=(True,))
STYLES = {
    "plain": Style(0, 16, 0, 0, False, False), "inset": Style(0, 16, 0, 0, False), "grouped": Style(0, 16, 35, 35, True),
    "insetGrouped": Style(16, 20, 35, 35, True), "sidebar": Style(16, 20, 35, 35, True),
}
ROW, ABOVE, END, NEAR = 52, 15, 20, 8
# How much further in the views of a disclosure group start than its button.
INDENT = 20
FLAGS = {"prominent", "moves", "top", "bottom", "picked", "handle", "sectionTop", "sectionBottom"}
# The room for the round sign before a row in edit mode, an estimate: the recordings have only the frames of the rows.
MARK, ROUND = 38, 22

Row = namedtuple("Row", "view insets traits single", defaults=(False,))
Section = namedtuple("Section", "header rows footer traits env")
Spot = namedtuple("Spot", "row y height place")


class Rows(View):
    def __init__(self, node, builder, env):
        super().__init__()
        self.node, self.style = node, STYLES[node["listStyle"]]
        self.builder, self.env = builder, {**env, "row": True}
        self.sections = self.read(node["children"])
        # The larger sizes for accessibility need more than the least height anyway.
        size = env.get("typeSize", "large")
        self.least = ROW if size.startswith("accessibility") else ROW + fonts.scaled("body", size)[1] - fonts.PITCH["body"]
        self.top = self.style.top
        above, before, below, after = node.get("margins", (None,) * 4)
        self.above, self.below = above, below
        self.given, self.sides = (before, after), None
        self.beside([self.style.margin] * 2)
        self.least, self.title_least = node.get("minRow", self.least), node.get("minHeader")
        self.offset, self.skips = node.get("offset", (0, 0))[1], skips([node])

    def beside(self, margins):
        """Takes the space beside the cards, where the app gave none itself."""
        if margins != self.sides:
            self.sides, self.spots = margins, {}
            self.before, self.after = (own if given is None else given for given, own in zip(self.given, margins))

    def sit(self, x, width, draw):
        """The cards stay 16 points off the edges of the screen, and 8 off those of the list."""
        if draw.phone and self.style.margin:
            left = x - draw.shift[0]
            self.beside([max(NEAR, self.style.margin - max(0, room)) for room in (left, draw.width - left - width)])

    def row(self, node, env, depth):
        traits = node.get("row", {})
        if node["kind"] == "skip":
            return Row(Skip(1, node["length"]), (0, 0, 0, 0), None)
        insets = self.inset(node, (ABOVE, self.style.inset) * 2)
        insets[1] += MARK * ("mark" in traits) + INDENT * depth
        if "opened" in traits:
            leads = traits["opened"] == "leading"
            *actions, content = node["children"] if leads else node["children"][1:] + node["children"][:1]
            colors = [n.get("tint", n.get("foreground", "gray")) for n in actions]
            actions = [{**{k: v for k, v in n.items() if k != "paint"}, "foreground": "white"} for n in actions]
            views = self.builder.views(actions, env)
            return Row(Opened(self.builder.view(content, env, 0), list(zip(views, colors)), leads), insets, traits)
        return Row(self.builder.view(node, env), insets, traits, self.names(node["children"][:1] if traits.get("handle") else [node]) == 1)

    def inset(self, node, usual):
        """The space around a row, header or footer: what it asks for, or else the usual."""
        return [own if given is None else given for given, own in zip(node.get("row", {}).get("insets", (None,) * 4), usual)]

    def read(self, nodes):
        sections, loose = [], []
        for node, depth in [*self.flat(nodes), (None, 0)]:
            if node and not node.get("section"):
                loose.append((node, depth))
                continue
            if loose:
                sections.append(Section([], self.edged(loose), [], {}, self.env))
                loose = []
            if node:
                parts = {"header": [], None: [], "footer": []}
                for child, depth in self.flat(node["children"]):
                    part = child.get("row", {}).get("part")
                    parts[part].append(child if part else (child, depth))
                sections.append(Section(parts["header"], self.edged(parts[None]), parts["footer"], node.get("row", {}), self.builder.surroundings(node, self.env)))
        return sections

    def edged(self, rows):
        """Give the first and last row the lines that any row asked for around its section. Cards have none."""
        for edge, index in (("top", 0), ("bottom", -1)):
            given = [row["row"]["section" + edge.title()] for row, _ in rows if "section" + edge.title() in row.get("row", {})]
            if given and not self.style.cards:
                rows = [*rows]
                row, depth = rows[index]
                rows[index] = {**row, "row": {edge: given[0], **row.get("row", {})}}, depth
        return rows

    def flat(self, nodes, depth=0):
        """The button and the views of a disclosure group are rows of their own, with the number of groups each is inside.
        The button, or what stands for it out of view, comes first."""
        for node in nodes:
            if node.get("disclosure") and "children" in node:
                yield from self.flat(node["children"][:1], depth)
                yield from self.flat(node["children"][1:], depth + 1)
            else:
                yield node, depth

    def names(self, nodes):
        """How many elements a screen reader finds. A single one stands for its whole row."""
        return sum(self.names(node["children"]) if "children" in node and "label" not in node else "title" in node or "label" in node
                   for node in nodes if not node.get("hidden")) + sum(
                       self.names(step[2]) for node in nodes for step in node.get("steps", ()) if step[0] in ("front", "behind"))

    def title(self, node, env, header=True):
        env = {"foreground": "secondary", **{k: v for k, v in env.items() if k != "row"}}
        if node["kind"] == "skip":
            return Row(Skip(1, node["length"]), (0, 0, 0, 0), None)
        raised = node.get("row", {}).get("prominent")
        beside = self.style.inset
        if header:
            env.update({"font": "title3", "fontWeight": 600, "foreground": "primary"} if raised else {"font": "headline"})
            insets = 10, beside, 10, beside
        elif self.style.notes:
            env["font"] = "caption"
            insets = 7, beside, 8 + 1 / 3, beside
        else:
            insets = ABOVE, beside, ABOVE, beside
        return Row(self.builder.view(node, env), self.inset(node, insets), {}, self.names([node]) == 1)

    def layout(self, width):
        """Every view with its place in the content, and the height of it all. A picture never needs more than `MAX_HEIGHT`."""
        if width not in self.spots:
            self.spots[width] = list(self.spread(width))
        return self.spots[width]

    def spread(self, width):
        style = self.style
        inner = max(0, width - self.before - self.after)
        y = 0 if style.cards else self.above or 0

        def tall(row, least=0):
            top, leading, bottom, trailing = row.insets
            return row.view.length if row.traits is None else max(least, row.view.size(max(0, inner - leading - trailing), None)[1] + top + bottom)

        gap, footed = 0, False
        for number, section in enumerate(self.sections):
            own = section.traits.get("spacing", self.node.get("sectionSpacing", style.gap))
            if not style.cards:
                y += gap + 22 * bool(section.header)
            elif number == 0:
                y += self.above if self.above is not None else 0 if section.header else self.top
            else:
                # Each section brings half of its own spacing, and a header or footer takes the place of that half.
                y += (0 if footed else gap / 2) + (0 if section.header else own / 2)
            for row in [self.title(node, section.env) for node in section.header]:
                high = tall(row, self.title_least or 0)
                yield Spot(row, y, high, None)
                y += high
            for index, row in enumerate(self.row(node, section.env, depth) for node, depth in section.rows):
                if y - self.offset > MAX_HEIGHT:
                    break
                high = tall(row, self.least)
                yield Spot(row, y, high, (index == 0, index == len(section.rows) - 1))
                # A footer that looks like a row keeps its distance like one.
                y += high + self.node.get("rowSpacing", 0) * (index < len(section.rows) - 1 or bool(section.footer) and not style.notes)
            for row in [self.title(node, section.env, False) for node in section.footer]:
                high = tall(row, self.title_least if self.title_least is not None else 0 if style.notes else self.least)
                yield Spot(row, y, high, None)
                y += high
            footed = bool(section.footer)
            gap = own
        end = END if self.sections and style.cards else 0
        yield Spot(None, y + (end if self.below is None else self.below), 0, None)

    def content(self, width):
        return self.layout(width)[-1].y - self.offset

    def measure(self, width, height):
        width = 320 if width is None else width
        return width, self.layout(width)[-1].y if height is None else height

    def place(self, x, y, width, height, draw):
        self.shown = box = Rect(x, y, *self.size(width, height))
        draw.lists.append(self)
        self.sit(x, box.w, draw)
        if "pan" in self.node:
            draw.scroller(self.node, box, (box.w, self.layout(box.w)[-1].y))
        if not self.node.get("bare"):
            color = draw.shade("#f2f2f7" if self.style.cards else "#ffffff")
            draw.rect(box, color)
            draw.spill(box, color)
        seen = draw.bleed(box, ("bottom",))
        with draw.clip(seen, 0):
            start = len(draw.lines)
            for row, top, tall, place in self.layout(box.w)[:-1]:
                if y + top - self.offset >= seen.y + seen.h:
                    break
                if row.traits is None:
                    continue
                card = Rect(x + self.before, y + top - self.offset, max(0, box.w - self.before - self.after), tall)
                before, leading, after, trailing = row.insets
                room = max(0, card.w - leading - trailing)
                if place:
                    self.back(row, card, place, draw)
                    if "mark" in row.traits:
                        draw.rounded(row.traits["mark"], card.x + leading - MARK + ROUND / 2, card.y + tall / 2, ROUND)
                draw.cell = card if row.single else None
                draw.texts = []
                high = row.view.size(room, None)[1]
                at = card.y + before + (tall - before - after - high) / 2
                row.view.place(card.x + leading, at, room, None, draw)
                draw.cell = None
                if place:
                    ends = [row.view.guide(name, 0, room, None) if row.view.guided else None for name in ("listRowSeparatorLeading", "listRowSeparatorTrailing")]
                    left, right = [None if at is None else card.x + leading + at for at in ends]
                    self.line(row, card, place, (draw.texts[:1] or [card.x + leading])[0] if left is None else left, right, draw)
            drawn = sum(line.count("<text ") - line.count("<text data-aside") for line in draw.lines[start:])
            for _ in islice(leaves(self.node["children"]), drawn, None):
                draw.lines.append(f'<g data-hit="{seen.x:g} {seen.y + seen.h:g} 0 0"><text/></g>')

    def back(self, row, card, place, draw):
        first, last = place
        if row.traits.get("picked"):
            radius = 26 if self.style.margin else 0
            corners = [radius * first, radius * first, radius * last, radius * last]
            draw.lines.append(f'<path d="{paint.path({"shape": "uneven", "corners": corners}, card)}" fill="{draw.shade("#d1d1d6")}"/>')
        elif "background" in row.traits:
            with draw.aside():
                for view in self.builder.views(row.traits["background"], {}):
                    view.place(*card, draw)
        elif self.style.cards:
            radius = 26 if self.style.margin else 0
            corners = [radius * first, radius * first, radius * last, radius * last]
            draw.painted(card, draw.shade("#fff"))
            draw.lines.append(f'<path d="{paint.path({"shape": "uneven", "corners": corners}, card)}" fill="{draw.shade("#fff")}"/>')

    def line(self, row, card, place, start, end, draw):
        """Separators run from the row's first text to the edge of the row, or between the app's own guides."""
        first, last = place
        end = card.x + card.w - (20 if self.style.margin else 0) if end is None else end
        for edge, y, shown in (("top", card.y, first and not self.style.cards), ("bottom", card.y + card.h, not last or not self.style.cards)):
            if row.traits.get(edge, shown):
                draw.rect(Rect(start, y - 1 / 3, max(0, end - start), 1 / 3), draw.color(row.traits.get(edge + "Tint", draw.shade("#c6c6c8"))))


def skips(nodes):
    """Whether rows out of view are left out of these nodes, or something is scrolled."""
    return any(node["kind"] == "skip" or "offset" in node or skips(node.get("children", ())) for node in nodes)


class Skip(View):
    """Room for rows out of view. In a lazy stack it includes the space around them."""

    def __init__(self, axis, length):
        super().__init__()
        self.axis, self.length = axis, length

    def measure(self, width, height):
        return (self.length, 0) if self.axis == 0 else (0, self.length)


Line = namedtuple("Line", "views start length wide")


class Lazy(View):
    """A lazy stack or grid. Its lines run across it: one view each in a stack, and one for each track in a grid."""

    def __init__(self, node, builder, env):
        super().__init__()
        self.axis = 0 if node["kind"] == "row" else 1
        self.tracks, self.gap = node.get("tracks"), node.get("gap")
        self.aside = PLACES.get(node["alignment"][1 - self.axis], 0.5)
        self.items = []
        self.read(node["children"], builder, env)
        self.lines = {}

    def read(self, nodes, builder, env, section=False):
        for node in nodes:
            if node.get("section"):
                self.read(node["children"], builder, builder.surroundings(node, env), True)
            else:
                wide = node["kind"] == "skip" or section and "part" in node.get("row", {})
                self.items.append((builder.view(node, env, self.axis), wide))

    def split(self, size):
        return size if self.axis == 0 else size[::-1]

    def ask(self, view, across):
        return self.split(view.size(*self.split((None, across))))

    def spacing(self, before, view):
        if isinstance(before, Skip) or isinstance(view, Skip):
            return 0
        if self.tracks is not None or self.gap is not None:
            return 8 if self.gap is None else self.gap
        return 8 if self.axis == 0 else default_gap(before, view)

    def solve(self, room):
        """The start and width of each track with its alignment across and along the lines, and the width of them all."""
        tracks, at = [], 0
        left = room - sum(track[3] for track in self.tracks[:-1]) - sum(track[1] for track in self.tracks if track[0] == "fixed")
        waiting = sum(track[0] != "fixed" for track in self.tracks)
        for kind, least, most, gap, places in self.tracks:
            width, count = least, 1
            if kind != "fixed":
                share = max(0, left / waiting)
                if kind == "adaptive":
                    count = 1 if share == math.inf else max(1, int((share + gap) / (least + gap)))
                width = max(least, min(math.inf if most == "infinity" else most, (share - (count - 1) * gap) / count))
                left -= width * count + (count - 1) * gap
                waiting -= 1
            for _ in range(count):
                tracks.append((at, width, *((PLACES.get(places[1 - self.axis], 0.5), PLACES.get(places[self.axis], 0.5)) if places else (self.aside, 0.5))))
                at += width + gap
        return tracks, max(0, at - self.tracks[-1][3]) if self.tracks else 0

    def layout(self, room):
        if room in self.lines:
            return self.lines[room]
        tracks, width = self.solve(10 if room is None else room) if self.tracks is not None else ([], None)
        lines, at, index = [], 0, 0
        while index < len(self.items):
            view, wide = self.items[index]
            count = 1
            views = [(view, 0, room, 0.5 if tracks else self.aside, 0)]
            if tracks and not wide:
                while count < len(tracks) and index + count < len(self.items) and not self.items[index + count][1]:
                    count += 1
                views = [(item[0], *track) for item, track in zip(self.items[index : index + count], tracks)]
            at += self.spacing(self.items[index - 1][0], view) if index else 0
            length = max(self.ask(view, across)[0] for view, _, across, *_ in views)
            lines.append(Line(views, at, length, wide or not tracks))
            at += length
            index += count
        if width is None:
            width = max((self.ask(view, across)[1] for line in lines for view, _, across, *_ in line.views), default=0)
        self.lines[room] = lines, at, width
        return self.lines[room]

    def measure(self, width, height):
        room = self.split((width, height))[1]
        _, length, wide = self.layout(room)
        return self.split((length, wide if room is None else room))

    def place(self, x, y, width, height, draw):
        room = self.split((width, height))[1]
        own = self.split(self.size(width, height))[1]
        lines, _, wide = self.layout(room)
        along, start = self.split((x, y))
        for line in lines:
            for view, track, across, part, down in line.views:
                size = self.ask(view, across)
                place = start + (own - size[1]) * part if line.wide else (
                    start + (own - wide) * self.aside + track + ((size[1] if across is None else across) - size[1]) * part)
                view.place(*self.split((along + line.start + (line.length - size[0]) * down, place)), *self.split((None, across)), draw)


def valid_track(track):
    return isinstance(track, list) and len(track) == 5 and track[0] in ("fixed", "flexible", "adaptive") and real(track[1]) \
        and (track[2] == "infinity" or real(track[2])) and real(track[3]) and (track[4] is None or valid_places(track[4]))


class Opened(View):
    """A row with its swipe actions beside it. The row's own content makes room for them."""

    WIDE = 74

    def __init__(self, content, actions, leads):
        """The actions are views and their colors, the outermost first."""
        super().__init__()
        self.content, self.actions, self.leads = content, actions, leads

    def measure(self, width, height):
        return self.content.size(width, height)

    def place(self, x, y, width, height, draw):
        w, h = self.size(width, height)
        room = self.WIDE * len(self.actions)
        if not self.leads:
            self.content.place(x - room, y, width, height, draw)
        for index, (view, color) in enumerate(self.actions):
            at = x + index * self.WIDE if self.leads else x + (width or w) - (index + 1) * self.WIDE
            draw.rect(Rect(at + 2, y + (h - 40) / 2, self.WIDE - 4, 40), draw.color(color), 20)
            vw, vh = view.size(self.WIDE - 4, None)
            view.place(at + (self.WIDE - vw) / 2, y + (h - vh) / 2, self.WIDE - 4, None, draw)
        if self.leads:
            self.content.place(x + room, y, width, height, draw)


def valid_list(node):
    return node.get("listStyle") in STYLES and node.get("form", True) is True and node.get("bare", True) is True \
        and all(real(node.get(key, 0)) for key in ("rowSpacing", "sectionSpacing", "minRow", "minHeader"))


def valid_row(row):
    good = {
        "part": lambda v: v in ("header", "footer"), "opened": lambda v: v in ("leading", "trailing"), "spacing": real,
        "mark": lambda v: v in ("remove", "picked", "open"), "insets": lambda v: isinstance(v, list) and len(v) == 4 and all(i is None or real(i, -100_000) for i in v),
        "topTint": valid_color, "bottomTint": valid_color, "background": lambda v: isinstance(v, list),
    }
    return isinstance(row, dict) and all(type(v) is bool if k in FLAGS else k in good and good[k](v) for k, v in row.items())
