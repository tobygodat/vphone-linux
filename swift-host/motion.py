"""Draw a moment between two screens, for the `pump` step.

The host sends the screen that it is moving to and, for each change that is still moving, the screens before and after it and
how far each of its animations is. Both are laid out here. A second change starts from where the first one is now and goes to the
new place, as recorded on iOS 27.2. Nothing here runs for other screens.
"""

import math
from contextlib import contextmanager
from functools import lru_cache
from typing import NamedTuple

import layout
import lists
import paint
from layout import Builder, Canvas, Effect, Paint, Rect, Wrapper

NUMBERS = {"opacity", "shadow", "blur", "solidBlur", "scale", "rotate"}


class Step(list):
    """A modifier with its place on the screen and the number of the animation that it moves with."""


class Nodes(list):
    """The views in one container, with those that are on their way out."""

    ghosts = ()


def containers(node):
    """The lists of views in a view, each with its name. The `parts` of a text or button are no views of their own."""
    for key in ("children", "content", "backdrop"):
        if key in node:
            yield key, node[key]
    if node["kind"] in ("progress", "slider"):
        yield from ((("parts", index), part) for index, part in enumerate(node.get("parts", ())))


def put(node, inside):
    """Replaces the lists that `containers` found."""
    parts = [views for key, views in inside.items() if key[0] == "parts"]
    node.update({key: views for key, views in inside.items() if key[0] != "parts"}, **({"parts": parts} if parts else {}))


def annotate(nodes, place, animation, build, members):
    """Copies of the nodes that know their place, and the animation of the change `build` that applies to each."""
    result, plain = Nodes(), 0
    result.place = place
    here = members.setdefault(place, {})
    for node in nodes:
        if "id" in node:
            name = tuple(node["id"])
        elif node["kind"] == "skip":
            name = "skip"  # Rows out of view come and go without giving the views after them another number.
        else:
            name, plain = plain, plain + 1
        own = (*place, (name, node["kind"], bool(node.get("isSymbol"))))
        scopes = {}
        for step, when, which in node.get("scopes", ()):
            if when is None or when == build:
                scopes.setdefault(step, which)
        steps, now = [], animation
        given = node.get("steps", [])
        for index in range(len(given), -1, -1):
            now = scopes.get(index, now)
            if index == 0:
                break
            step = Step(given[index - 1])
            step.place, step.animation = (*own, index), now
            if step[0] in ("behind", "front", "mask"):
                step[2] = annotate(step[2], step.place, now, build, members)
            steps.append(step)
        node = {**node, "steps": steps[::-1], "at": own, "animation": now}
        put(node, {key: annotate(inside, (*own, key), now, build, members) for key, inside in containers(node)})
        here[own] = animation, node.get("transit")
        result.append(node)
    return result


class Moving(Builder):
    """Builds views that ask the canvas where they are at this moment."""

    def __init__(self, draw, watched=()):
        super().__init__(draw)
        self.watched = watched

    def view(self, node, env, axis=None):
        view = super().view(node, env, axis)
        return Passing(view, node["at"]) if node.get("at") in self.watched else view

    def plain(self, node, env, axis):
        view = MovingRows(node, self, env) if node.get("list") else super().plain(node, env, axis)
        if node["kind"] == "progress" and "at" in node:
            view = MovingMark(view.child, node)
        return self.haunted(view, node.get("children"))

    @staticmethod
    def haunted(view, nodes):
        return Haunted(view, nodes.ghosts) if getattr(nodes, "ghosts", None) else view

    def steps(self, view, steps, env):
        for step in steps:
            view = super().steps(view, [step], env)
            if step[0] == "match":
                view = MovingMatch(view, step)
            if step[0] in ("behind", "front", "mask"):
                view.back = self.haunted(view.back, step[2])
            elif type(view) is Effect:
                view = MovingEffect(view, step)
            elif type(view) is Paint:
                view = MovingPaint(view, step)
        return view


class MovingRows(lists.Rows):
    """A list whose cards grow and shrink with their rows."""

    def row(self, node, env, depth):
        row = super().row(node, env, depth)
        row.view.node_place = node["at"]
        return row

    def place(self, x, y, width, height, draw):
        w, _ = self.size(width, height)
        self.sit(x, w, draw)
        self.cards, self.whole, found = {}, set(), {}
        for row, top, tall, place in self.layout(w)[:-1]:
            if not place:
                continue
            at = row.view.node_place
            if place[0]:
                number = found[at[:-1]] = found.get(at[:-1], -1) + 1
                first, start, own = None, top, False
            if row.traits is not None:  # Rows out of view have a place in the card, but none of them draws it.
                first, own = first or at, own or "background" in row.traits
            if place[1] and self.style.cards and first and not own:
                box = Rect(x + self.before, y + start - self.offset, w - self.before - self.after, top + tall - start)
                self.whole.add(at[:-1])
                self.cards[first] = draw.moved((*at[:-1], number, "card"), None, box)
        super().place(x, y, width, height, draw)

    def back(self, row, card, place, draw):
        at = draw.row = row.view.node_place
        card = draw.moved((*at, "row"), None, card)
        if at in self.cards:
            box = self.cards[at]
            draw.rect(box, draw.shade("#fff"), min(26 if self.style.margin else 0, box.h / 2))
        elif at[:-1] not in self.whole:
            super().back(row, card, place, draw)

    def line(self, row, card, place, start, end, draw):
        super().line(row, draw.moved((*draw.row, "row"), None, card), place, start, end, draw)
        draw.row = None


class MovingMark(layout.Mark):
    """A progress view, which is one element with its labels."""

    def place(self, x, y, width, height, draw):
        draw.mark(self.node, draw.moved((*self.node["at"], "element"), None, Rect(x, y, *self.size(width, height))))
        with draw.single("title" in self.node):
            self.child.place(x, y, width, height, draw)


class MovingMatch(layout.Match):
    """A view that takes the place of another one with the same name starts there."""

    def __init__(self, view, step):
        super().__init__(view.child, *step[1:])
        self.origin = step

    def place(self, x, y, width, height, draw):
        if self.is_source:
            box = draw.hero(self.name, self.origin.place, Rect(x, y, *self.size(width, height)))
            if box:
                draw.shared.setdefault(self.name, (box, self.anchor))
                self.child.place(*box, draw)
                return
        super().place(x, y, width, height, draw)


class MovingEffect(Effect):
    def __init__(self, view, step):
        super().__init__(view.child, view.kind, *view.values)
        self.origin = step

    def place(self, x, y, width, height, draw):
        if self.kind == "offset":
            dx, dy = draw.values(self.origin)[1:]
            with draw.shifted(dx, dy):
                self.child.place(x + dx, y + dy, width, height, draw)
            return
        box = draw.moved(self.origin.place, self.origin.animation, Rect(x, y, *self.size(width, height)))
        kind, *values = draw.values(self.origin)
        with draw.effect(kind, values, box):
            self.child.place(x, y, width, height, draw)


class MovingPaint(Paint):
    def __init__(self, view, step):
        super().__init__(view.child, view.step)
        self.origin = step

    def place(self, x, y, width, height, draw):
        box = draw.moved(self.origin.place, self.origin.animation, Rect(x, y, *self.size(width, height)))
        kind, *values = draw.values(self.origin)
        if kind == "corners":
            with draw.clip(box, values[0]):
                self.child.place(x, y, width, height, draw)
            return
        if kind == "fill":
            color, radius, shadow = values
            draw.rect(box, draw.color(color), radius, shadow)
            if not (radius or shadow):
                draw.spill(box, draw.color(color))
        self.child.place(x, y, width, height, draw)
        if kind == "border":
            draw.outline(box, draw.color(values[0]), values[1])


class Passing(Wrapper):
    """A view that comes or goes."""

    def __init__(self, child, place):
        super().__init__(child)
        self.where = place

    def place(self, x, y, width, height, draw):
        box = Rect(x, y, *self.size(width, height))
        draw.stood(self, box, width, height)
        self.passing(self.child, x, y, width, height, draw, box, draw.looks(self.where))

    def passing(self, child, x, y, width, height, draw, box, looks):
        if not looks:
            child.place(x, y, width, height, draw)
            return
        (kind, *values), *rest = looks
        if kind == "offset":
            with draw.shifted(*values):
                self.passing(child, x + values[0], y + values[1], width, height, draw, box, rest)
            return
        with draw.effect(kind, values, Rect(x, y, box.w, box.h)):
            self.passing(child, x, y, width, height, draw, box, rest)


class Haunted(Wrapper):
    """A container with views that are on their way out of it. They stay where they were, over the others."""

    def __init__(self, child, ghosts):
        super().__init__(child)
        self.ghosts = ghosts

    def place(self, x, y, width, height, draw):
        super().place(x, y, width, height, draw)
        dx, dy = draw.shift
        draw.is_leaving = bool(self.ghosts)
        for view, box, proposal in self.ghosts:
            start = len(draw.lines)
            view.place(box.x + dx, box.y + dy, *proposal, draw)
            draw.lines[start:] = [ghostly(line) for line in draw.lines[start:]]
        draw.is_leaving = False


def ghostly(line):
    """A view that leaves can be seen, but is no element of the screen any more."""
    return layout.unnamed(layout.re.sub(r' data-hit="[^"]*"', "", line))


class Still(Canvas):
    """Notes where everything stands in one of the screens, without drawing it."""

    def __init__(self, phone, dark, typefaces=None, accent="accentColor"):
        super().__init__(phone, dark, typefaces, accent)
        self.shift, self.row, self.is_leaving = (0, 0), None, False

    def start(self):
        super().start()
        self.spots, self.seen_values, self.stands, self.heroes = {}, {}, {}, {}

    @contextmanager
    def shifted(self, dx, dy):
        before = self.shift
        self.shift = before[0] + dx, before[1] + dy
        yield
        self.shift = before

    def unshifted(self, box):
        return box._replace(x=box.x - self.shift[0], y=box.y - self.shift[1])

    def moved(self, place, animation, box):
        self.spots.setdefault(place, self.unshifted(box))
        return box

    def hero(self, name, place, box):
        if ("hero", name) not in self.spots:
            self.spots["hero", name], self.heroes[name] = self.unshifted(box), place

    def values(self, step):
        self.seen_values[step.place] = list(step)
        return list(step)

    def look(self, node, env, box):
        """The parts of a shape or text that can move, with its style as a list of colors."""
        style = env.get("paint") or {"kind": "color", "color": env.get("foreground", "primary")}
        self.seen_values[node["at"]] = numbers(node, style, self, env)

    def looks(self, place):
        return ()

    def stood(self, view, box, width, height):
        self.stands[view.where] = view, self.unshifted(box), (width, height)

    def fill(self, node, env, box):
        self.moved(node["at"], None, box)
        self.look(node, env, box)

    def label(self, view, placed, box):
        if "at" in view.node:
            self.moved(view.node["at"], None, box)
            self.look(view.node, view.env, box)
            self.seen_values[(*view.node["at"], "text")] = view, placed

    def symbol(self, node, env, box):
        if "at" in node:
            self.moved(node["at"], None, box)
            self.look(node, env, box)

    def gauge(self, node, box):
        """Where a bar, slider or spinner is, and the node with the share that it shows."""
        if "at" not in node:
            return node, box
        self.seen_values[node["at"]] = {"fraction": node["fraction"]} if "fraction" in node else {}
        return node, self.moved(node["at"], None, box)

    def bar(self, node, env, box):
        node, box = self.gauge(node, box)
        super().bar(node, env, box)

    def slide(self, node, env, box):
        node, box = self.gauge(node, box)
        super().slide(node, env, box)

    def spinner(self, node, env, box):
        _, box = self.gauge(node, box)
        super().spinner(node, env, box)

    def switch(self, node, env, box, share=None):
        if "at" in node:
            place = (*node["at"], "switch")
            self.moved(place, None, box)
            self.seen_values[place] = 1 if node["value"] == "on" else 0

    def mark(self, node, box):
        self.move_cell()
        super().mark(node, box)

    def move_cell(self):
        if self.cell and self.row:
            self.cell = self.moved((*self.row, "row"), None, self.cell)

    @contextmanager
    def control(self, node, env, box, chrome):
        if "at" in node:
            self.moved((*node["at"], "control"), None, box)
        yield


def color(canvas, style, env):
    """The color of a plain style in numbers that move, or None for a gradient."""
    if "stops" in style or style["kind"] == "soft":
        return None
    return mixable(canvas.solid(style, env))


def numbers(node, style, canvas, env):
    result = {key: node[key] for key in ("radius", "line", "innerLine", "inset") if key in node}
    for key in ("trim", "corners", "cornerSize"):
        if key in node:
            result[key] = list(node[key])
    if node["kind"] == "text" and not node.get("isSymbol"):
        result["size"] = canvas.typeface(env)[0]
    if "gradient" in node:
        result["gradient"] = [mixable(canvas.color(name)) for name in node["gradient"]["colors"]]
    solid = color(canvas, style, env)
    if solid:
        result["color"] = solid
    elif "stops" in style:
        result["stops"] = [[at, *mixable(canvas.color(name))] for at, name in style["stops"]]
    return result


def mixable(color):
    """A color as SwiftUI mixes it: in OKLab, where the share of each color is its opacity."""
    *_, opacity = paint.channels(color)
    return [*(part * opacity / 255 for part in paint.lab(color)), opacity / 255]


def spell(color):
    *lab, opacity = color
    opacity = min(1, max(0, opacity))
    parts = paint.unlab(*(part / opacity for part in lab)) if opacity else (0, 0, 0)
    return "#" + "".join(f"{part:02x}" for part in (*parts, round(255 * opacity)))


@lru_cache(4096)
def left_through(springs):
    """How much of a way is left that a spring began and others took over. Each has its pull, its drag and the seconds since it
    started. The steps are those of Curves.swift."""
    place, speed = 1.0, 0.0
    for (pull, drag, time), end in zip(springs, [*(spring[2] for spring in springs[1:]), 0]):
        for _ in range(min(200_000, max(1, math.ceil((time - end) * 300 - 1e-6)))):
            speed -= (pull * place + drag * speed) / 300
            place += speed / 300
    return place


class Move(NamedTuple):
    """How much of its own way an animation has left, and its spring with the time since it started. `stops` has what was left
    when a later change started, by the build of that change."""
    left: float
    spring: tuple | None = None
    build: int = 0
    stops: dict = {}


def shares(moves):
    """How much of the way of each change is still to come. A spring takes over the place and speed of a spring before it. Any
    other animation stops where it is when a spring starts, and goes on when another one does."""
    result, scale, stop, late = [0] * len(moves), 1, None, 0
    end = len(moves)
    while end:
        start = end - 1
        left = moves[start].stops.get(stop, moves[start].left)
        if not moves[start].spring:
            result[start] = scale = scale * left
            end = start
            continue
        while start and moves[start - 1].spring:
            start -= 1
        for index in range(start, end):
            if left and index < end - 1:
                chain = tuple((*move.spring[:2], move.spring[2] - late) for move in moves[index:end])
                result[index] = scale * left_through(chain)
            else:
                result[index] = scale * left
        scale, stop, late, end = result[start], moves[start].build, moves[start].spring[2], start
    return result


def way(now, changes):
    """`now`, plus what is left of the ways from the first to the second value of each change. Lists move number by number."""
    if isinstance(now, (list, tuple)):
        changes = [change for change in changes if all(isinstance(end, (list, tuple)) and len(end) == len(now) for end in change[:2])]
        return [way(part, [(a[i], b[i], share) for a, b, share in changes]) for i, part in enumerate(now)]
    if type(now) not in (int, float):
        return now
    return now + sum((before - after) * share for before, after, share in changes if type(before) in (int, float) and type(after) in (int, float))


@lru_cache(4096)
def recoil(time, response, damping):
    """How much of its way a spring has left. A damping below 1 swings past the end."""
    pull = 2 * math.pi / response
    if damping >= 1:
        return math.exp(-pull * time) * (1 + pull * time)
    turn = pull * math.sqrt(1 - damping * damping)
    return math.exp(-damping * pull * time) * (math.cos(turn * time) + damping * pull / turn * math.sin(turn * time))


def pairs(old, new):
    """The new text in pieces, each with the characters that it takes the place of. Digits keep their place from the end, so a
    longer number gets its first ones new. Characters that stay are one piece with None."""
    old = " " * (len(new) - len(old)) + old
    lost, old = old[:len(old) - len(new)], old[len(old) - len(new):]
    pieces = [(0, "", lost)] if lost else []
    for index, (before, after) in enumerate(zip(old, new)):
        if before != after:
            pieces.append((index, after, before))
        elif pieces and pieces[-1][2] is None:
            pieces[-1] = pieces[-1][0], pieces[-1][1] + after, None
        else:
            pieces.append((index, after, None))
    return pieces


class Between(Still):
    """Draws the views of the last screen where they are at this moment."""

    def __init__(self, phone, updates, dark, typefaces=None, accent="accentColor"):
        super().__init__(phone, dark, typefaces, accent)
        self.updates = updates
        self.known, self.roots = {}, {}
        for index, update in enumerate(updates):
            update.stops = {later.build: later.earlier[update.build] for later in updates[index + 1:] if update.build in later.earlier}

    def changes(self, place, name):
        """What each change did to a value, and how much of that is still to come."""
        known = self.known.get((place, name))
        if known is None:
            known = self.known[place, name] = []
            for update in self.updates:
                before, after = getattr(update.before, name).get(place), getattr(update.after, name).get(place)
                if before is None or after is None or before == after:
                    continue
                animation = update.animation(place)
                if animation is not None:  # Without one, the ones that run go on around the new place.
                    known.append((before, after, update, animation))
        if not known:
            return []
        return [(before, after, share) for (before, after, *_), share in zip(known, shares([update.rest(animation) for *_, update, animation in known]))]

    def root(self, builder, nodes):
        """The views of a tree stay the same while the changes around it move on."""
        if id(nodes) not in self.roots:
            self.roots[id(nodes)] = super().root(builder, nodes)
        return self.roots[id(nodes)]

    def moved(self, place, animation, box):
        box = Rect(*way(tuple(box), list(self.changes(place, "spots"))))
        return box._replace(w=max(0, box.w), h=max(0, box.h))

    def hero(self, name, place, box):
        """The way from the view that had this name before, for both of them. Later changes go on from there."""
        if not any(name in update.before.heroes and name in update.after.heroes and update.before.heroes[name] != update.after.heroes[name]
                   for update in self.updates):
            return None
        spots = [update.after.spots["hero", name] for update in self.updates if name in update.after.heroes]
        box = Rect(*way(tuple(spots[-1]), list(self.changes(("hero", name), "spots"))))
        return Rect(box.x + self.shift[0], box.y + self.shift[1], max(0, box.w), max(0, box.h))

    def values(self, step):
        kind, *now = step
        if kind == "blend":
            return step
        changes = [change for change in self.changes(step.place, "seen_values") if change[0][0] == kind == change[1][0]]
        for index, value in enumerate(now if changes else ()):
            ends = [(a[index + 1], b[index + 1], *more) for a, b, *more in changes if index + 1 < min(len(a), len(b))]
            if isinstance(value, str):
                mixes = [(mixable(self.color(a)), mixable(self.color(b)), *more) for a, b, *more in ends if isinstance(a, str) and isinstance(b, str)]
                if any(a != b for a, b, *_ in mixes):
                    now[index] = spell(way(mixable(self.color(value)), mixes))
            elif isinstance(value, dict):
                same = [end for end in ends if all(isinstance(side, dict) and side.get("shape") == value.get("shape") for side in end[:2])]
                now[index] = {key: way(part, [(a.get(key), b.get(key), *more) for a, b, *more in same]) for key, part in value.items()}
            else:
                now[index] = way(value, ends)
        if kind == "opacity":
            now[0] = min(1, max(0, now[0]))
        elif kind in ("blur", "solidBlur", "shadow", "corners"):
            now[0] = max(0, now[0])
        return [kind, *now]

    def changed(self, node, env):
        """The node and its surroundings with the numbers and colors that it has now."""
        style = env.get("paint") or {"kind": "color", "color": env.get("foreground", "primary")}
        own = numbers(node, style, self, env)
        start = dict(own)
        changes = list(self.changes(node["at"], "seen_values"))
        for key in {key for before, after, *_ in changes for key in before.keys() | after.keys()}:
            # A line or trim that was not there is its usual value.
            usual = {"radius": 0, "inset": 0, "trim": [0, 1]}.get(key)
            if own.get(key, usual) is not None:
                own[key] = way(own.get(key, usual), [(a.get(key, usual), b.get(key, usual), *more) for a, b, *more in changes])
        if own == start:
            return node, env, None
        node = {**node, **{key: value for key, value in own.items() if key in ("line", "innerLine", "inset", "trim", "corners", "cornerSize", "radius")}}
        if "trim" in node:
            node["trim"] = [min(1, max(0, value)) for value in node["trim"]]
        for key in ("radius", "line", "innerLine"):
            if key in node:
                node[key] = max(0, node[key])
        if "gradient" in own:
            node["gradient"] = {**node["gradient"], "colors": [spell(color) for color in own["gradient"]]}
        if "color" in own and own["color"] != start.get("color"):
            env = {**env, "paint": None, "foreground": spell(own["color"])}
        if "stops" in own:
            env = {**env, "paint": {**env["paint"], "stops": [[at, spell(color)] for at, *color in own["stops"]]}}
        return node, env, own.get("size")

    def fill(self, node, env, box):
        box = self.moved(node["at"], None, box)
        node, env, _ = self.changed(node, env)
        if "made" in node:
            # An app's own shape has the path for its size at the end.
            wide, high = (now / made if made else 1 for now, made in zip((box.w, box.h), node["made"]))
            node = {**node, "path": [[mark, *(value * (high if index % 2 else wide) for index, value in enumerate(points))]
                                     for mark, *points in node["path"]]}
        Canvas.fill(self, node, env, box)

    def gauge(self, node, box):
        if "at" not in node:
            return node, box
        box = self.moved(node["at"], None, box)
        if "fraction" in node:
            ends = [(a["fraction"], b["fraction"], *more) for a, b, *more in self.changes(node["at"], "seen_values") if "fraction" in a and "fraction" in b]
            node = {**node, "fraction": min(1, max(0, way(node["fraction"], ends)))}
        return node, box

    def switch(self, node, env, box, share=None):
        if "at" in node:
            place = (*node["at"], "switch")
            share = min(1, max(0, way(1 if node["value"] == "on" else 0, self.changes(place, "seen_values"))))
            box = self.moved(place, None, box)
        Canvas.switch(self, node, env, box, share)

    def symbol(self, node, env, box):
        if "at" in node:
            box = self.moved(node["at"], None, box)
            node, env, _ = self.changed(node, env)
        Canvas.symbol(self, node, env, box)

    def label(self, view, placed, box):
        if "at" not in view.node:
            Canvas.label(self, view, placed, box)
            return
        place = view.node["at"]
        spot = self.moved(place, None, box)
        node, env, size = self.changed(view.node, view.env)
        own = view.font
        old = next(((before[0], before[1], share) for before, after, share in self.changes((*place, "text"), "seen_values")
                    if before[0].title != after[0].title), None)
        if env is not view.env:
            view = type(view)(node, env, self, color=view.color, lines=view.limit)
            placed = view.setting.set(box.w, None)
        box = box._replace(x=spot.x, y=spot.y)
        roll = self.rolling(place, node)
        if roll:
            self.roll(view, placed, box, *roll)
            return
        # Digits that have rolled are in place, even if the animation of the change goes on.
        fade = min(1, max(0, old[2])) if old and roll is None else 0
        if fade:
            before, lines, _ = old
            start = len(self.lines)
            was_leaving, self.is_leaving = self.is_leaving, True
            with self.effect("opacity", [fade], box):
                Canvas.label(self, before, lines, box._replace(w=before.size(None, None)[0]))
            self.is_leaving = was_leaving
            self.lines[start:] = [ghostly(line) for line in self.lines[start:]]
        with self.effect("opacity", [1 - fade], box) if fade else layout.nullcontext():
            scale = size / own if size and size != own else 1
            with self.turned(box, scale, 0, 0, scale, (0, 0)) if scale != 1 else layout.nullcontext():
                Canvas.label(self, view, placed, box)

    def rolling(self, place, node):
        """The text that this one takes the place of, the seconds since then and which way it goes. None if its digits don't
        roll, and nothing if they are done."""
        if (place, "rolling") not in self.known:
            ends = ((update, *(screen.seen_values.get((*place, "text")) for screen in (update.before, update.after))) for update in reversed(self.updates))
            self.known[place, "rolling"] = next(((update, before[0], after[0]) for update, before, after in ends
                                                 if before and after and before[0].title != after[0].title), None)
        if self.known[place, "rolling"] is None:
            return None
        update, before, after = self.known[place, "rolling"]
        start, end = before.node.get("roll"), after.node.get("roll")
        if end is None or "parts" in node or update.left(place) is None:
            return None
        if update.time >= 0.9:
            return ()
        both = type(start) in (int, float) and type(end) in (int, float)
        return before, update.time, -1 if end == "down" or both and end < start else 1

    def roll(self, view, placed, box, before, time, way):
        """Digits as filmed on iOS 27.2 with one digit of 60 points. The old one leaves while the new one comes from the other side,
        small and blurred, and swings past its place. The animation of the change makes no difference. How other characters and
        numbers of another length take part is a guess."""
        self.mark(view.node, box)
        swing, rest, size = recoil(time, 0.42, 0.57), recoil(time, 0.38, 1), view.font
        text, lines = placed
        whole = len(lines) == 1 and len(before.setting.set(None, None)[1]) == 1
        side = layout.typeset.SIDES[view.setting.side or "leading"]
        left = box.x + max(0, box.w - text.width([(0, view.title)])) * side if whole else box.x
        was_leaving, self.is_leaving = self.is_leaving, True
        start = len(self.lines)

        def piece(like, title, x, share, shift):
            label = type(view)({**like.node, "title": title}, like.env, self, color=like.color)
            width = label.size(None, None)[0]
            spot = Rect(x - width / 2, box.y, width, box.h)
            scale = 1 - 0.55 * (1 - share)
            effects = [("opacity", [share]), ("offset", [shift * size]), ("blur", [0.125 * size * (1 - share)]), ("scale", [scale, scale, 0.5, 0.33])]
            self.styled(effects if share < 1 else [], spot, lambda at: Canvas.label(self, label, label.setting.set(None, None), at))

        if whole:
            for index, new, old in pairs(before.title, view.title):
                x = left + text.width([(0, view.title[:index])])
                if old is None:
                    label = type(view)({**view.node, "title": new}, view.env, self, color=view.color)
                    Canvas.label(self, label, label.setting.set(None, None), Rect(x, box.y, label.size(None, None)[0], box.h))
                    continue
                middle = x + text.width([(0, new)]) / 2 if new else x - text.width([(0, old)]) / 2
                if old.strip():
                    piece(before, old, middle, rest, -0.35 * way * (1 - swing))
                if new.strip():
                    piece(view, new, middle, 1 - rest, 0.43 * way * swing)
        else:
            piece(before, before.title, box.x + box.w / 2, rest, -0.35 * way * (1 - swing))
            piece(view, view.title, box.x + box.w / 2, 1 - rest, 0.43 * way * swing)
        self.is_leaving = was_leaving
        self.lines[start:] = [ghostly(line) for line in self.lines[start:]]

    def styled(self, effects, box, draw):
        """Draws in a box with effects around it, the first one outermost."""
        if not effects:
            draw(box)
            return
        (kind, values), *more = effects
        if kind == "offset":
            self.styled(more, box._replace(y=box.y + values[0]), draw)
            return
        with self.effect(kind, values, box):
            self.styled(more, box, draw)

    @contextmanager
    def control(self, node, env, box, chrome):
        if "at" in node:
            box = self.moved((*node["at"], "control"), None, box)
        with Canvas.control(self, node, env, box, chrome):
            yield

    def looks(self, place):
        """The steps that show how far a view is from being away. Coming and going both move one number between 0 and 1."""
        transit, here, ends, moves = None, False, [], []
        for update in self.updates:
            old, new = (place in screen.members.get(place[:-1], {}) for screen in (update.before, update.after))
            here = new
            if old != new:
                ends.append(old - new)
                moves.append(update.passing(place, new) or Move(0))
                transit = (update.after if new else update.before).members[place[:-1]][place][1] or transit
        rest = sum(end * share for end, share in zip(ends, shares(moves)))
        away = -rest if here else 1 - rest
        if abs(away) < 1e-9:
            return []
        looks = [["opacity", 0]] if transit is None else transit[0 if here else 1]
        view, box, _ = self.passing_box(place)
        return [step for look in reversed(looks) for step in part_of(look, away, box)]

    def passing_box(self, place):
        for update in reversed(self.updates):
            for screen in (update.after, update.before):
                if place in screen.stands:
                    return screen.stands[place]
        return None, Rect(0, 0, 0, 0), None

    def stood(self, view, box, width, height):
        pass


def part_of(look, away, box):
    """One look of a transition for a view that is `away` of the way out."""
    kind, *values = look
    if kind == "opacity":
        return [["opacity", min(1, max(0, 1 - away * (1 - values[0])))]]
    if kind == "move":
        across, down = {"leading": (-1, 0), "trailing": (1, 0), "top": (0, -1), "bottom": (0, 1)}[values[0]]
        return [["offset", across * box.w * away, down * box.h * away]]
    if kind == "offset":
        return [["offset", *(value * away for value in values)]]
    if kind == "scale":
        return [["scale", *(1 + (value - 1) * away for value in values[:2]), *values[2:]]]
    if kind == "blur":
        return [["blur", max(0, values[0] * away)]]
    active, identity = values
    return [[a[0], *(way(b, [(a, b, away)]) for a, b in zip(a[1:], b[1:]))] for a, b in zip(reversed(active), reversed(identity))
            if a[0] == b[0] and a[0] in NUMBERS | {"offset"}]


class Screen(Still):
    """One screen of a change, laid out."""

    def __init__(self, tree, phone, outside, build, typefaces):
        super().__init__(phone, *layout.look(tree, typefaces))
        self.members = {}
        self.tree = annotate(tree, (), outside, build, self.members)

    def lay(self, watched):
        show(self, self.tree, watched)


class Update:
    """One change that is still moving."""

    def __init__(self, change, phone, parts, typefaces):
        self.parts, self.springs, self.time = parts, change["springs"], change.get("time", 0)
        self.outside, self.build = change["outside"], change["build"]
        self.earlier, self.stops = dict(change.get("earlier", ())), {}
        self.moves = {}
        self.before = Screen(change["before"], phone, self.outside, change["build"], typefaces)
        self.after = Screen(change["after"], phone, self.outside, change["build"], typefaces)
        self.animations = {}
        gather(self.after.tree, self.animations)

    def rest(self, animation):
        """The move of an animation of this change. None if nothing moves."""
        if animation is None:
            return None
        if animation not in self.moves:
            spring = self.springs[animation]
            stops = {build: 1 - parts[animation] for build, parts in self.stops.items()}
            self.moves[animation] = Move(1 - self.parts[animation], spring and (*spring, self.time), self.build, stops)
        return self.moves[animation]

    def go(self, parts, time):
        """Moves on to another moment of the same change."""
        self.parts, self.time, self.moves = parts, time, {}

    def animation(self, place):
        while place and place not in self.animations:
            place = place[:-1]
        return self.animations.get(place, self.outside)

    def left(self, place):
        return self.rest(self.animation(place))

    def passing(self, place, arrives):
        """The same for a view that comes or goes. Its transition may bring an animation."""
        screen = self.after if arrives else self.before
        inside, transit = screen.members[place[:-1]][place]
        own = transit and transit[2 if arrives else 3]
        if own is not None:
            return self.rest(own)
        return self.rest(inside) if arrives else self.left(place[:-1])

    def passed(self):
        for container in self.before.members.keys() & self.after.members.keys():
            old, new = self.before.members[container].keys(), self.after.members[container].keys()
            yield from old ^ new


def gather(nodes, animations):
    for node in nodes:
        animations[node["at"]] = node["animation"]
        for step in node["steps"]:
            animations[step.place] = step.animation
            if step[0] in ("behind", "front", "mask"):
                gather(step[2], animations)
        for _, inside in containers(node):
            gather(inside, animations)


def show(canvas, tree, watched):
    """Draws a screen as layout.py does, with views that know their place."""
    canvas.builder = lambda: Moving(canvas, watched)
    canvas.start()
    return layout.scene(canvas, tree)


def haunt(nodes, ghosts):
    """Puts the views that are on their way out in the containers that they left."""
    nodes.ghosts = ghosts.get(nodes.place, ())
    for node in nodes:
        for step in node["steps"]:
            if step[0] in ("behind", "front", "mask"):
                haunt(step[2], ghosts)
        for _, inside in containers(node):
            haunt(inside, ghosts)


def canvas(motion, phone, kind=Between, typefaces=None):
    """The canvas of a moment, drawn."""
    updates = [Update(change, phone, change["parts"], typefaces) for change in motion["updates"]]
    members = {}
    tree = annotate(motion["now"], (), None, None, members)
    return moment(tree, members, updates, prepare(updates), phone, kind, typefaces)


def prepare(updates):
    """Lays out both screens of every change. Returns the views that come or go."""
    watched = {place for update in updates for place in update.passed()}
    for update in updates:
        update.before.lay(watched)
        update.after.lay(watched)
    return watched


def moment(tree, members, updates, watched, phone, kind=Between, typefaces=None):
    ghosts, gone = {}, set()
    for update in reversed(updates):
        for place in update.passed():
            if place in gone or place in members.get(place[:-1], {}) or place not in update.before.stands:
                continue
            gone.add(place)
            ghosts.setdefault(place[:-1], []).append(update.before.stands[place])
    haunt(tree, ghosts)
    drawn = kind(phone, updates, *layout.look(tree, typefaces))
    for _ in range(3):
        extra = show(drawn, tree, watched)
        if extra < 1 or drawn.height + extra > layout.MAX_HEIGHT:
            break
        drawn.height += math.ceil(extra)
    return drawn


def film(data, *, phone=False, typefaces=None):
    """A movement for the live preview: the lines of its first picture, and for each later one the lines that differ."""
    changes = [Update(change, phone, (), typefaces) for change in data["changes"]]
    watched = prepare(changes)
    shots, lines, tree, members, moves, drawn = [], None, None, {}, True, None
    for shot in data["shots"]:
        if shot["now"] is None and not shot["updates"] and not moves:
            shots.append({})
            continue
        moves = bool(shot["updates"])
        if shot["now"] is not None:
            members = {}
            tree = annotate(shot["now"], (), None, None, members)
        updates = []
        for index, parts, time in shot["updates"]:
            changes[index].go(parts, time)
            updates.append(changes[index])
        if drawn and shot["now"] is None and updates == drawn.updates:
            faces = drawn.faces
            show(drawn, tree, watched)
            drawn.faces |= faces
        else:
            drawn = moment(tree, members, updates, watched, phone, typefaces=typefaces)
        new = drawn.svg().split("\n")
        if lines is None or len(lines) != len(new):
            shots.append(new)
        else:
            shots.append({index: line for index, (line, old) in enumerate(zip(new, lines)) if line != old})
        lines = new
    return {"shots": shots, "loop": data["loop"]}


def draw(motion, *, phone=False, typefaces=None):
    return canvas(motion, phone, typefaces=typefaces).svg()


def positions(motion):
    """The named elements of the moment in an iPhone 17 Pro's window. A view on its way out is none, as on Apple."""
    found = {}

    class Named(Between):
        def start(self):
            super().start()
            found.clear()

        def mark(self, node, box):
            self.move_cell()
            box, self.cell = self.cell or box, None
            name = node.get("label", node.get("title"))
            if name is not None and "at" in node and not self.is_leaving:
                found.setdefault((node["at"], name), (name, [round(value, 2) for value in self.seen(box)]))

    canvas(motion, True, Named)
    return list(found.values())


LOOKS = {"opacity": (1, 0, 0), "offset": (2, -1e6, 1e6), "blur": (1, 0, 1e6), "scale": (4, -1e6, 1e6)}


def whole(value, high=1_000_000):
    return type(value) is int and 0 <= value <= high


def valid_look(look):
    kind, *values = look
    if kind == "move":
        return values in (["leading"], ["trailing"], ["top"], ["bottom"])
    if kind == "modifier":
        return len(values) == 2 and all(isinstance(steps, list) and all(map(layout.valid_step, steps)) for steps in values)
    return kind in LOOKS and paint.reals(values, *LOOKS[kind])


def stripped(nodes, count):
    """The nodes without what only this file reads, after checking that."""
    result = []
    for node in nodes:
        node = dict(node)
        name, scopes, transit = node.pop("id", [0, 0]), node.pop("scopes", []), node.pop("transit", [[], [], None, None])
        good = len(name) == 2 and all(map(whole, name)) and len(transit) == 4
        good = good and all(whole(step) and (build is None or whole(build)) and (which is None or whole(which, count - 1)) for step, build, which in scopes)
        roll = node.pop("roll", "up")
        if roll not in ("up", "down") and not paint.reals([roll], 1, -1.8e308, 1.8e308):
            raise ValueError("Invalid animation")
        if not good or not all(valid_look(look) for looks in transit[:2] for look in looks):
            raise ValueError("Invalid animation")
        if not all(which is None or whole(which, count - 1) for which in transit[2:]):
            raise ValueError("Invalid animation")
        put(node, {key: stripped(inside, count) for key, inside in containers(node)})
        node["steps"] = [[*step[:2], stripped(step[2], count)] if step[0] in ("behind", "front", "mask") else step for step in node.get("steps", [])]
        result.append(node)
    return result


def checked(motion):
    """Every node of a saved moment, after checking that it can be drawn safely."""
    if not 0 < len(motion["updates"]) <= 64:
        raise ValueError("Invalid animation")
    found = list(layout.checked(stripped(motion["now"], 1_000_000)))
    counts = {update["build"]: len(update["parts"]) for update in motion["updates"]}
    for update in motion["updates"]:
        if not all(whole(build) and paint.reals(parts, counts.get(build, len(parts)), -1e6, 1e6) for build, parts in update.get("earlier", ())):
            raise ValueError("Invalid animation")
        parts, outside = update["parts"], update["outside"]
        if len(update["springs"]) != len(parts) or not all(spring is None or paint.reals(spring, 2, 0, 1e9) for spring in update["springs"]) or not paint.reals([update["time"]], 1, 0, 1e6) or not whole(update["build"]) or not paint.reals(parts, len(parts), -1e6, 1e6) or not (outside is None or whole(outside, len(parts) - 1)):
            raise ValueError("Invalid animation")
        for name in ("before", "after"):
            found += layout.checked(stripped(update[name], len(parts)))
    return found
