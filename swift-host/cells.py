"""`Grid` and layouts of the app's own for `layout.py`. The grid's rules come from the recording GridCells. Grid.swift has them too, for apps that need places while they run."""

import math

from layout import BOX, PLACES, View, default_gap, real, together

KEYS = {"grid", "gridRow", "cellSpan", "cellAnchor", "cellColumn", "cellUnsized", "arranged"}


def valid(key, value, node):
    if key == "gridRow":
        return value is True and node["kind"] == "row"
    if key == "grid":
        return (node["kind"] == "column" and isinstance(value, list) and len(value) == 4 and all(isinstance(name, str) for name in value[:2])
                and all(gap is None or real(gap, -100_000) for gap in value[2:]))
    if key == "arranged":
        return (node["kind"] == "layers" and isinstance(value, list) and len(value) == 2 and all(isinstance(rows, list) for rows in value)
                and all(isinstance(row, list) and len(row) == 4 and all(map(offer, row)) and None not in row[2:] for row in value[0])
                and all(isinstance(row, list) and len(row) == 6 and all(map(real, row[:4])) and all(map(offer, row[4:])) for row in value[1])
                and len(value[1]) in (0, len(node["children"])))
    if key == "cellSpan":
        return type(value) is int and 1 <= value <= 1000
    if key == "cellColumn":
        return real(value)
    good = (lambda part: type(part) is bool) if key == "cellUnsized" else real
    return isinstance(value, list) and len(value) == 2 and all(map(good, value))


def offer(value):
    return value is None or value == "infinity" or real(value)


def share(room, count, ask):
    """Shares room between parts like a stack does: the least flexible choose first, and each may take an equal share of what is left."""
    if room is None or room == math.inf:
        return [ask(index, room) for index in range(count)]
    least = [ask(index, 0) for index in range(count)]
    spread = [ask(index, math.inf) - least[index] for index in range(count)]
    for done, index in enumerate(sorted(range(count), key=spread.__getitem__)):
        least[index] = ask(index, max(0, room / (count - done)))
        room -= least[index]
    return least


class Cell:
    def __init__(self, view, node, at, span):
        self.view, self.at, self.span = view, at, span
        self.anchor, self.column = node.get("cellAnchor"), node.get("cellColumn")
        self.across, self.down = node.get("cellUnsized", (False, False))


class Grid(View):
    """Rows whose cells line up in columns. A view outside of a row takes all columns."""

    def __init__(self, node, env, build):
        super().__init__()
        self.place_x, self.name, across, down = node["grid"]
        self.gap = 8 if across is None else across
        rows = node["children"]
        self.count = max([1, *(sum(cell.get("cellSpan", 1) for cell in row["children"]) for row in rows if "gridRow" in row)])
        self.rows, self.columns, self.plans = [], [PLACES.get(self.place_x, 0.5)] * self.count, {}
        for row in rows:
            if "gridRow" not in row:
                self.rows.append(([Cell(build.view(row, env, 1), row, 0, self.count)], self.name, True))
                continue
            inner, cells, at = build.surroundings(row, env), [], 0
            for cell in row["children"]:
                cells.append(Cell(build.view(cell, inner, 0), cell, at, cell.get("cellSpan", 1)))
                if "cellColumn" in cell:
                    self.columns[at] = cell["cellColumn"]
                at += cells[-1].span
            self.rows.append((cells, row["alignment"][1] if "alignment" in row else self.name, False))
        self.around = [Side(together([cell.view for cell in cells])) for cells, _, _ in self.rows]
        self.gaps = [default_gap(a, b) if down is None else down for a, b in zip(self.around, self.around[1:])]
        if self.rows:
            self.ends = self.around[0].ends[0], self.around[-1].ends[1]

    def widths(self, width):
        room = None if width is None else max(0, width - (self.count - 1) * self.gap)
        cells = [cell for cells, _, _ in self.rows for cell in cells if not cell.across]
        single = [[cell.view for cell in cells if cell.at == column and cell.span == 1] for column in range(self.count)]
        widths = share(room, self.count, lambda column, width: max((view.size(width, None)[0] for view in single[column]), default=0))
        for cell in (cell for cell in cells if cell.span > 1):
            have = self.wide(cell, widths)
            more = cell.view.size(None if room is None else room - sum(widths) + have, None)[0] - have
            if more > 0:
                for column in range(cell.at, cell.at + cell.span):
                    widths[column] += more / cell.span
        return widths

    def wide(self, cell, widths):
        return sum(widths[cell.at:cell.at + cell.span]) + (cell.span - 1) * self.gap

    @staticmethod
    def base(cell, wide, height, last):
        base = cell.view.baseline(wide, height, last)
        return cell.view.size(wide, height)[1] if base is None else base

    def lifts(self, row, widths, height):
        """How far each cell starts below the top of its row, if the row aligns baselines. A cell that asks for no height has no say."""
        cells, name, _ = row
        if name not in ("firstTextBaseline", "lastTextBaseline"):
            return None
        bases = [self.base(cell, self.wide(cell, widths), height, name == "lastTextBaseline") for cell in cells if not cell.down]
        most, bases = max(bases, default=0), iter(bases)
        return [None if cell.down else most - next(bases) for cell in cells]

    def tall(self, row, widths, height):
        lifts = self.lifts(row, widths, height) or [0] * len(row[0])
        return max((lift + cell.view.size(self.wide(cell, widths), height)[1] for cell, lift in zip(row[0], lifts) if not cell.down), default=0)

    def plan(self, width, height):
        key = width, height
        if key not in self.plans:
            widths = self.widths(width)
            room = None if height is None else max(0, height - sum(self.gaps))
            self.plans[key] = widths, share(room, len(self.rows), lambda index, height: self.tall(self.rows[index], widths, height))
        return self.plans[key]

    def measure(self, width, height):
        widths, heights = self.plan(width, height)
        return sum(widths) + (self.count - 1) * self.gap, sum(heights) + sum(self.gaps)

    def baseline(self, width, height, last):
        return None

    def place(self, x, y, width, height, draw):
        widths, heights = self.plan(width, height)
        for row, high, gap in zip(self.rows, heights, [*self.gaps, 0]):
            cells, name, whole = row
            lifts = self.lifts(row, widths, high) or [None] * len(cells)
            for cell, lift in zip(cells, lifts):
                wide = self.wide(cell, widths)
                w, h = cell.view.size(wide, high)
                usual = PLACES.get(self.place_x, 0.5) if whole else self.columns[cell.at]
                across, down = cell.anchor or (usual if cell.column is None else cell.column, PLACES.get(name, 0.5))
                lift = (high - h) * down if lift is None or cell.anchor else lift
                cell.view.place(x + sum(widths[:cell.at]) + cell.at * self.gap + (wide - w) * across, y + lift, wide, high, draw)
            y += high + gap


class Side:
    """What a row shows to the rows above and below."""

    def __init__(self, ends):
        self.ends = ends


class Arranged(View):
    """A layout of the app's own. The app ran it, so this only repeats its answers."""

    def __init__(self, node, children):
        super().__init__()
        exact = lambda value: math.inf if value == "infinity" else value  # noqa: E731
        sizes, spots = node["arranged"]
        self.answers = [(*map(exact, row[:2]), [exact(side) for side in row[2:]]) for row in sizes]
        self.spots = [(*spot[:4], exact(spot[4]), exact(spot[5])) for spot in spots]
        self.children = children
        self.ends = together(children) if children else (BOX, BOX)

    def measure(self, width, height):
        def far(asked, told):
            if asked == told:
                return 0
            return 1e9 if None in (asked, told) or math.inf in (asked, told) else abs(asked - told)

        if not self.answers:
            return 0, 0
        w, h, size = min(self.answers, key=lambda answer: far(width, answer[0]) + far(height, answer[1]))
        # The widths of texts differ a little between the app and here. A side that took all it was offered still does.
        return tuple(asked if own == told and None not in (asked, told) and asked != math.inf else own
                     for asked, told, own in ((width, w, size[0]), (height, h, size[1])))

    def place(self, x, y, width, height, draw):
        for child, (left, top, across, down, wide, high) in zip(self.children, self.spots):
            w, h = child.size(wide, high)
            child.place(x + left - w * across, y + top - h * down, wide, high, draw)
