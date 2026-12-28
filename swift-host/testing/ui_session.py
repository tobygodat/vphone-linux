"""The app under UI test in a live session, and its screens as XCUITest tells them. The tests ask over two pipes.

XCUIAutomation sends the requests. Fingers.swift touches the leaf that is named here.
"""

import json
import os
import re
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "maestro"))

import icons  # noqa: E402
import layout  # noqa: E402
import lists  # noqa: E402
from flow import Fatal, Session  # noqa: E402
from render import app_fonts, render  # noqa: E402

TYPES = {name: number for number, name in enumerate(
    "any other application group window sheet drawer alert dialog button radioButton radioGroup checkBox disclosureTriangle popUpButton comboBox "
    "menuButton toolbarButton popover keyboard key navigationBar tabBar tabGroup toolbar statusBar table tableRow tableColumn outline outlineRow "
    "browser collectionView slider pageIndicator progressIndicator activityIndicator segmentedControl picker pickerWheel switch toggle link image "
    "icon searchField scrollView scrollBar staticText textField secureTextField datePicker textView menu menuItem menuBar menuBarItem map webView "
    "incrementArrow decrementArrow timeline ratingIndicator valueIndicator splitGroup splitter relevanceIndicator colorWell helpTag matte dockItem "
    "ruler rulerMarker grid levelIndicator cell layoutArea layoutItem handle stepper tab touchBar statusItem".split())}
WIDTH, HEIGHT = 402, 874
FIELDS = {"secure": "secureTextField", "editor": "textView", "search": "searchField"}
SCROLLER = re.compile(r'<rect data-scroll="(\d+)" data-room="([^"]*)" x="([^"]*)" y="([^"]*)" width="([^"]*)" height="([^"]*)"')
# What iOS 27.2 calls each symbol that has no label. It gives the others their own name.
SYMBOLS = json.loads(Path(__file__).with_name("symbols.json").read_text())
# How far a swipe scrolls at each speed in points a second, as a share of the scroll view. Recorded for a swipe up over a whole screen.
SWIPES = (500, 0.72), (1000, 0.92), (2000, 1.11)
# How far from the top or bottom of its scroll view iOS puts an element that it scrolls into view.
MARGINS = 40, 120


class Element:
    def __init__(self, type, node=None, children=(), leaf=None, **values):
        self.type, self.node, self.children, self.leaf = type, node or {}, list(children), leaf
        self.values = {key: value for key, value in values.items() if value not in (None, "")}
        self.box = self.scroller = self.row = self.clip = None
        self.enabled, self.covered = True, False

    def walk(self):
        yield self
        for child in self.children:
            yield from child.walk()

    def same(self, other):
        return self.type == other.type and all(self.values.get(key) == other.values.get(key) for key in ("identifier", "label"))


def inside(node):
    """The lists of nodes in a node, in the order in which Swift's leaves() reads them, or in no list of leaves at all."""
    steps = node.get("steps", ())
    yield from (step[2] for step in reversed(steps) if step[0] == "behind")
    yield node.get("children", ())
    yield from (step[2] for step in steps if step[0] == "front")


def leaves(nodes):
    for node in nodes:
        if node.get("hidden") or node.get("redacted"):
            continue
        behind, children, front = [], node.get("children"), []
        for step in reversed(node.get("steps", ())):
            if step[0] == "behind":
                behind += leaves(step[2])
        for step in node.get("steps", ()):
            if step[0] == "front":
                front += leaves(step[2])
        yield from behind
        if children is None:
            yield node
        else:
            yield from leaves(children)
        yield from front


def everything(nodes):
    for node in nodes:
        yield node
        row = node.get("row", {}).get("background", ())
        for part in (*inside(node), *node.get("parts", ()), node.get("content", ()), row, node.get("backdrop", ())):
            yield from everything(part)


def seen(canvas, box):
    return tuple(canvas.shrunk(canvas.seen(box)) if canvas.shrink else canvas.seen(box))


class Canvas(layout.Canvas):
    """Also tells where a field is inside its row, and where the switch of a toggle is."""

    def __init__(self, typefaces):
        self.insides, self.switches = {}, {}
        self.lists, self.drawn = [], []
        super().__init__(True, typefaces=typefaces)

    def open(self):
        self.drawn += self.lists
        super().open()

    def mark(self, node, box):
        if "place" in node:
            self.insides.setdefault(node["place"], seen(self, box))
        super().mark(node, box)

    def control(self, node, env, box, chrome):
        if "place" in node:
            self.insides.setdefault(node["place"], seen(self, box))
        return super().control(node, env, box, chrome)

    def switch(self, node, env, box, share=None):
        if "place" in node:
            self.switches[node["place"]] = seen(self, box)
        super().switch(node, env, box, share)


class Screen:
    """One screen of the app as a tree of elements."""

    def __init__(self, number, tree, focused, typefaces, name, stacks):
        self.number, self.tree, self.stacks, self.tab = number, tree, stacks, None
        for place, node in enumerate(everything(tree)):
            node["place"] = place
        canvas = Canvas(typefaces)
        layout.scene(canvas, tree)
        self.boxes, self.insides, self.switches = canvas.boxes, canvas.insides, canvas.switches
        self.lists = {rows.node["place"]: rows for rows in canvas.drawn + canvas.lists if isinstance(rows, lists.Rows)}
        self.scrollers = {}
        for line in canvas.lines:
            for match in SCROLLER.finditer(line):
                self.scrollers[int(match[1])] = [float(value) for value in match.groups()[2:]], [float(value) for value in match[2].split()]
        self.wide = lambda text: layout.Label({"kind": "text", "title": text}, {}, canvas).size(None, None)[0]
        self.leaves = [leaf for leaf in leaves(tree)]
        self.named = {}
        seen = {}
        for leaf in self.leaves:
            key = tuple(leaf.get(part) for part in ("kind", "title", "label", "identifier"))
            self.named[leaf["place"]] = {**{part: leaf[part] for part in ("kind", "title", "label", "identifier") if part in leaf}, "place": seen.get(key, 0)}
            seen[key] = seen.get(key, 0) + 1
        fields = [leaf for leaf in self.leaves if leaf["kind"] == "field" and ("title" in leaf or "label" in leaf)]
        self.focused = fields[focused]["place"] if focused is not None and focused < len(fields) else None
        found = self.shown(tree)
        if self.focused is not None:
            found.append(self.keyboard())
        window = Element("window", children=[Element("other", children=found)])
        self.root = Element("application", label=name, children=[window])
        self.place(self.root, None, None)
        self.root.box = window.box = window.children[0].box = 0, 0, WIDTH, HEIGHT
        presented = self.presented
        while self.presented in ("alert", "sheet", "cover", "menu", "dialog"):
            # iOS 27.2 still finds what these cover, after the screen in front.
            tree = tree[0]["backdrop"]
            covered = Element("other", children=self.shown(tree))
            self.place(covered, None, (0, 0, WIDTH, HEIGHT))
            covered.box = 0, 0, WIDTH, HEIGHT
            for one in covered.walk():
                one.leaf, one.covered = None, True
            window.children.append(covered)
        self.presented = presented
        self.all = list(self.root.walk())

    # Elements

    def shown(self, nodes):
        top = nodes[0] if nodes and nodes[0]["kind"] == "presentation" else None
        self.presented = top and top["presentation"]
        return self.presentation(top) if top else self.views(nodes, None)

    def presentation(self, node):
        style, children = node["presentation"], node["children"]
        if style in ("alert", "dialog"):
            found = self.views(children, None)
            title = next((one.values.get("label") for one in found if one.type == "staticText"), None)
            return [Element("alert" if style == "alert" else "sheet", label=title, children=found)]
        if style == "menu":
            return [Element("collectionView", children=[Element("cell", children=[one]) for one in self.views(children, None)])]
        return self.views(children, None)

    def keyboard(self):
        """Its keys have no places. Only what a test can tap by name is there."""
        one = Element("button", identifier="Return", label="return")
        one.key = "\n"
        return Element("keyboard", children=[one])

    def views(self, nodes, group):
        return [one for node in nodes for one in self.view(node, group)]

    def view(self, node, group):
        if node.get("hidden") or node.get("redacted"):
            return []
        group = node.get("identifier") or group if "children" in node else group
        steps = node.get("steps", ())
        behind = [one for step in reversed(steps) if step[0] == "behind" for one in self.views(step[2], group)]
        front = [one for step in steps if step[0] == "front" for one in self.views(step[2], group)]
        return [*behind, *(self.container(node, group) if "children" in node else self.one(node, group)), *front]

    def joined(self, node):
        """Views that the app reads out as one element. It holds theirs, which keep their own names."""
        children = self.views(node["children"], None)
        label, type = node.get("label"), "other"
        if node["element"] == "combine":
            named = [one for one in children if one.type != "image"]
            label = label or ", ".join(one.values["label"] for one in named if "label" in one.values)
            type = "button" if any(one.type == "button" for one in named) else "staticText"
        if node.get("trait"):
            type = node["trait"]
        return [Element(type, node, children, identifier=node.get("identifier"), label=label, value=node.get("value"))]

    def container(self, node, group):
        children = node["children"]
        if "element" in node:
            return self.joined(node)
        if node.get("tabs"):
            *shown, bar = children
            self.tab = next((tab.get("title") for tab in bar["children"] if tab.get("selected")), None)
            made = Element("tabBar", label="Tab Bar", children=[self.tab_button(tab) for tab in bar["children"] if tab["kind"] == "button"])
            made.box = 0, 791, WIDTH, 83
            return [*self.views(shown, group), made]
        if node.get("docked"):
            *shown, bar = children
            return [*self.views(shown, group), Element("toolbar", identifier="Toolbar", children=self.views([bar], None))]
        if "navigationBar" in node:
            return self.navigation(node, group)
        if node.get("list"):
            return [Element("collectionView", node, self.rows(node), identifier=node.get("identifier"))]
        if node.get("picker") == "segmented":
            return [Element("segmentedControl", identifier=group, children=self.views(children, None))]
        if node.get("picker") == "wheel":
            shown = next((child for child in children if child.get("selected")), {})
            return [Element("picker", identifier=group, children=[Element("pickerWheel", value=shown.get("title"))])]
        if "axes" in node:
            return [Element("scrollView", node, self.views(children, None), identifier=node.get("identifier"))]
        if self.has_dates(node):
            return [Element("datePicker", identifier=group, children=self.views(children, None))]
        if any(self.has_dates(child) for child in children):
            return [one for child in children for one in self.view(child, group if self.has_dates(child) else None)]
        found = self.stepper(node, group) or self.views(children, group)
        if "label" in node:
            for one in found:
                one.values["label"] = node["label"]
        return found

    @staticmethod
    def has_dates(node):
        return any(child["kind"] == "button" and child.get("label") in ("Date Picker", "Time Picker") for child in node.get("children", ()))

    def tab_button(self, node):
        made = self.one(node, None)[0]
        if symbol := node.get("value"):
            made.values.setdefault("identifier", symbol)
            drawn = symbol + ".fill" if symbol + ".fill" in icons.data()["sizes"] else symbol
            shown = Element("image", identifier=drawn, label=SYMBOLS.get(drawn, drawn), leaf=made.leaf)
            if box := self.boxes.get(node["place"]):
                shown.box = box[0] + box[2] / 2 - 14, box[1] + 7, 28, 26
            made.children = [shown]
        return made

    def stepper(self, node, group):
        buttons = [leaf for leaf in leaves(node["children"]) if re.search(r", (?:In|De)crement$", leaf.get("label", ""))]
        if len(buttons) != 2 or len(node["children"]) > 2:
            return None
        title = buttons[0]["label"].rpartition(", ")[0]
        made = [self.leaf("button", leaf, None, identifier=leaf["label"].rpartition(", ")[2], value=leaf.get("value")) for leaf in buttons]
        shown = [one for one in self.views(node["children"], group) if one.type == "staticText"]
        return [*shown, Element("stepper", identifier=group, label=title, value=buttons[0].get("value"), children=made)]

    def navigation(self, node, group):
        bar, *rest = node["children"]
        parts = {}
        for child in bar.get("children", ()):
            parts.setdefault(child.get("slot"), []).append(child)
        first = [child for child in parts.get(None, ()) if child["kind"] == "button"]
        titles = [child for child in parts.get(None, ()) if child["kind"] != "button"]
        shown = self.views([*first, *parts.get("leading", ()), *parts.get("trailing", ()), *titles, *parts.get("title", ())], None)
        name = next((child.get("title") for child in titles if child["kind"] == "text"), None) or next((one["navigationTitle"] for one in rest if "navigationTitle" in one), None)
        others = [child for slot, held in parts.items() if slot not in (None, "leading", "title", "trailing") for child in held]
        made = Element("navigationBar", identifier=name, children=[*shown, *self.views(others, None)])
        made.box = 0, 78 if self.presented == "sheet" else 62, WIDTH, 106 if node["navigationBar"] == "large" else 54
        self.name_back(made, name)
        content = self.views(rest, group)
        if len(content) != 1 or not content[0].children:
            content = [Element("other", children=content)]
        tools = Element("toolbar", identifier="Toolbar", label="Toolbar")
        tools.box = 0, 0, WIDTH, HEIGHT
        return [made, *content, tools]

    def name_back(self, bar, name):
        """The Back button is named after the screen before, which the tests came through."""
        stack = self.stacks.setdefault((self.tab, self.presented), [])
        back = next((one for one in bar.children if one.values.get("identifier") == "BackButton"), None)
        if back is None:
            stack[:] = [name]
        elif name in stack:
            del stack[stack.index(name) + 1:]
        else:
            stack.append(name)
        if back is not None and len(stack) > 1 and stack[-2]:
            back.values["label"] = stack[-2]

    def rows(self, node):
        """Rows, headers and footers are all cells, in the place where the list draws them."""
        drawn = self.lists.get(node["place"])
        if drawn is None:
            return [Element("cell", children=[one]) for one in self.views(node["children"], None)]
        box, found = drawn.shown, []
        nodes = [row for section in drawn.sections for row in (*section.header, *(row for row, _ in section.rows), *section.footer)]
        for row, spot in zip(nodes, drawn.layout(box.w)):
            if row["kind"] == "skip" or row.get("hidden"):
                continue
            shown = self.view(row, None)
            card = box.x + drawn.before, box.y + spot.y - drawn.offset, max(0, box.w - drawn.before - drawn.after), spot.height
            for one in shown:
                if one.type == "button" and row.get("navigationLink"):
                    chevron = Element("image", identifier="chevron.forward", leaf=one.leaf)
                    chevron.box, chevron.enabled = (card[0] + card[2] - 29.33, card[1] + card[3] / 2 - 6, 7, 12), one.enabled
                    one.children.append(chevron)
                if row.get("picker") == "menu" and one.type == "button":
                    value, title = (Element("staticText", label=text, leaf=one.leaf) for text in (row.get("value"), row.get("title")))
                    one.children = [value]
                    value.box = title.box = self.insides.get(row["place"])
                    shown = [one, title]
            if len(shown) > 1 and "opened" not in row.get("row", {}):
                shown = [Element("other", children=shown)]
                shown[0].box = card
            cell = Element("cell", children=shown)
            cell.box, cell.row = card, next((leaf for leaf in leaves([row]) if leaf.get("title")), None)
            found.append(cell)
        return found

    def leaf(self, type, node, group, children=(), **values):
        made = Element(type, node, children, node["place"], **{"identifier": node.get("identifier") or group, "label": node.get("label") or node.get("title"), **values})
        made.enabled = not node.get("disabled")
        for child in made.walk():
            if child.leaf is None or child.leaf not in self.named:
                child.leaf = node["place"]
        return made

    def one(self, node, group):
        kind, title, value = node["kind"], node.get("title", ""), node.get("value")
        if kind == "text":
            if node.get("isSymbol"):
                return [self.leaf("image", node, group or title, label=node.get("label") or SYMBOLS.get(title, title))]
            return [self.leaf(node.get("trait", "staticText"), node, group)]
        if kind == "button":
            if node.get("gesture"):
                return [self.leaf(node.get("trait", "staticText"), node, group)]
            content = self.views(node.get("content", ()), None)
            for child in (deep for one in content for deep in one.walk()):
                child.enabled = child.enabled and not node.get("disabled")
            more = {}
            if node.get("menu") and title and not content and not node.get("isSymbol"):
                content = [Element("staticText", node, label=title)]
            if node.get("label") in ("Date Picker", "Time Picker"):
                more["value"] = title
            if node.get("picker") in ("menu", "link", "row") and value:
                more["label"] = f"{node.get('label') or title}, {value}"
            if node.get("isSymbol"):
                more["identifier"] = node.get("identifier") or group or title
                more["label"] = node.get("label") or SYMBOLS.get(title, title)
            if node.get("identifier") == "vphone.back":
                more["identifier"] = "BackButton"
            made = self.leaf("link" if node.get("link") else "button", node, group, content, **more)
            made.values["selected"] = bool(node.get("selected"))
            return [made]
        if kind == "field":
            shown = value or title
            if node.get("fieldForm") == "secure" and value:
                shown = "•" * len(value)
            return [self.leaf(FIELDS.get(node.get("fieldForm"), "textField"), node, group, label=node.get("label"), value=shown, placeholder=title)]
        if kind == "toggle":
            state = "1" if value == "on" else "0"
            box, inner = self.insides.get(node["place"]), Element("switch", value=state)
            inner.box = self.switches.get(node["place"])
            label = [] if node.get("unlabeled") else self.views(node.get("content", ()), None) or [Element("staticText", label=title)]
            for one in label:
                if box and one.box is None and not one.node:
                    one.box = box[0], box[1], max(0, box[2] - 70), box[3]
            return [self.leaf("switch", node, group, [*label, inner], value=state)]
        if kind == "slider":
            return [self.leaf("slider", node, group, value=value)]
        if kind == "progress":
            type = "progressIndicator" if "fraction" in node else "activityIndicator"
            # XCUITest lists each of these twice, one in the other.
            values = {"identifier": node.get("identifier") or group, "label": node.get("label") or title, "value": value}
            return [Element(type, node, [Element(type, node, value=value)], **values)]
        if kind == "dots":
            return [Element("pageIndicator", node, value=f"page {value}")]
        if "identifier" in node or "label" in node:
            return [self.leaf("other", node, None, label=node.get("label"))]
        return []

    # Places

    def place(self, element, scroller, clip):
        """Gives an element its box and leaves out rows that a list has out of view, which XCUITest doesn't know either."""
        node = element.node
        if "pan" in node and node["pan"][0] in self.scrollers:
            box, _ = self.scrollers[node["pan"][0]]
            element.box, scroller, clip = tuple(box), node["pan"][0], tuple(box)
        element.scroller, element.clip = scroller, clip
        for child in element.children:
            self.place(child, scroller, clip)
        if element.type == "collectionView" and clip:
            element.children = [child for child in element.children if child.box is None or meets(child.box, clip)]
        if element.box is None and node.get("place") in self.boxes:
            element.box = tuple((self.insides if node["kind"] in ("field", "slider") else self.boxes)[node["place"]])
        if element.box is None:
            element.box = around([child.box for child in element.children if child.box])
        if element.type in ("navigationBar", "button", "other", "scrollView"):
            # XCUITest lists what SwiftUI shows from top to bottom. The bars around it keep their places.
            held = [child for child in element.children if child.box and child.type not in ("navigationBar", "tabBar", "toolbar", "keyboard")]
            if len(held) == len(element.children):
                element.children.sort(key=lambda child: (child.values.get("identifier") == "chevron.forward", round(child.box[1]), child.box[0]))

    def hittable(self, element):
        if element.covered:
            return False
        if element.type in ("application", "window", "keyboard") or hasattr(element, "key"):
            return True
        if not element.box or element.box[2] <= 0 or element.box[3] <= 0:
            return False
        x, y = middle(element.box)
        return holds((0, 0, WIDTH, HEIGHT), x, y) and (element.clip is None or holds(element.clip, x, y))

    def told(self, element):
        x, y, w, h = element.box or (0, 0, 0, 0)
        told = {"type": TYPES[element.type], "enabled": element.enabled, "hittable": self.hittable(element), "frame": [round(v, 2) for v in (x, y, w, h)],
                "focus": self.focused is not None and element.leaf == self.focused, **element.values, **({"covered": True} if element.covered else {})}
        if element.children:
            told["children"] = [self.told(child) for child in element.children]
        return told

    def word(self, element, x):
        """What a double tap selects in a field: the word under the finger, or everything if the text ends before that."""
        text, start = element.node.get("value") or "", (element.box or (0,))[0]
        if element.type in ("textField", "searchField") and x <= start + self.wide(text):
            for word in re.finditer(r"\S+", text):
                if x <= start + self.wide(text[:word.end()]):
                    return [word.start(), word.end()]
        return [0, len(text)]

    def under(self, x, y):
        """The leaf at a point, the smallest first, or None."""
        found = [one for one in self.all if one.leaf is not None and one.box and holds(one.box, x, y) and (one.clip is None or holds(one.clip, x, y))]
        return min(found, key=lambda one: one.box[2] * one.box[3], default=None)


def holds(box, x, y):
    return box[0] <= x <= box[0] + box[2] and box[1] <= y <= box[1] + box[3]


def middle(box):
    return box[0] + box[2] / 2, box[1] + box[3] / 2


def meets(a, b):
    return a[0] < b[0] + b[2] and b[0] < a[0] + a[2] and a[1] < b[1] + b[3] and b[1] < a[1] + a[3]


def around(boxes):
    if not boxes:
        return None
    x, y = min(box[0] for box in boxes), min(box[1] for box in boxes)
    return x, y, max(box[0] + box[2] for box in boxes) - x, max(box[1] + box[3] for box in boxes) - y


def share(speed):
    """The share for a speed. 0 is the usual one, which scrolls as far as 1000."""
    speed = min(max(speed or 1000, SWIPES[0][0]), SWIPES[-1][0])
    for (low, near), (high, far) in zip(SWIPES, SWIPES[1:]):
        if speed <= high:
            return near + (far - near) * (speed - low) / (high - low)


class Failed(Exception):
    pass


class Phone:
    """Holds the app between the tests, and answers what they ask."""

    def __init__(self, app, output, timeout):
        directory = output / "ui"
        directory.mkdir()
        self.app, self.typefaces = app, app_fonts(app.parent / "vphone-assets")
        self.name = json.loads((app.parent / "tests.json").read_text()).get("name") or app.stem
        self.session = Session(app, directory, timeout)
        self.requests = self.replies = None
        self.pending, self.number = b"", 0
        self.screen = self.shown = self.ended = None
        self.stacks = {}

    def connect(self):
        """New pipes for a new process with tests. Returns the ends that it gets."""
        self.close()
        self.requests, send = os.pipe()
        receive, self.replies = os.pipe()
        self.pending = b""
        return [send, receive]

    def close(self):
        for pipe in (self.requests, self.replies):
            if pipe is not None:
                os.close(pipe)
        self.requests = self.replies = None

    def stop(self):
        self.session.stop()
        self.close()

    def serve(self):
        data = os.read(self.requests, 1 << 16)
        if not data:
            return False
        *lines, self.pending = (self.pending + data).split(b"\n")
        for line in lines:
            try:
                reply = self.answer(json.loads(line))
            except Fatal as error:
                self.ended = f"The app is gone: {error}"
                reply = {"error": self.ended}
            except Failed as error:
                reply = {"error": str(error)}
            rest = json.dumps(reply).encode() + b"\n"
            while rest:
                rest = rest[os.write(self.replies, rest):]
        return True

    def answer(self, request):
        op = request.pop("op")
        if op == "launch":
            return self.launch(request["arguments"], request["environment"])
        if op == "terminate":
            self.session.stop()
            self.ended = None
            return {}
        if op == "state":
            return {"running": self.session.process is not None, **({"ended": self.ended} if self.ended else {})}
        if not self.session.process:
            if op in ("look", "change"):
                return {}
            raise Failed(self.ended or "The app is not running. Call launch() first")
        if op == "look":
            self.ask(op="idle")
            return self.tell()
        if op == "change":
            if request["screen"] == self.number:
                self.ask(wait=request["timeout"], op="change", timeout=request["timeout"])
            return self.tell()
        if op == "screenshot":
            return {"svg": render(self.tree(), phone=True, typefaces=self.typefaces)}
        return self.act(op, request)

    def launch(self, arguments, environment):
        self.session.stop()
        self.ended, self.stacks = None, {}
        start = time.monotonic()
        # A page's number for each scroll view tells which of them a finger moves.
        self.take(self.session.start(arguments, **{**environment, "VPHONE_PAGE": "1"}))
        return {"seconds": time.monotonic() - start}

    def ask(self, wait=0, **request):
        reply = self.session.ask(wait=wait, **request)
        self.take(reply)
        return reply

    def take(self, reply):
        if reply["completed"] < 0:
            self.session.stop()
            raise Fatal(reply["failure"])
        shown = json.dumps(reply["frames"][-1]["tree"]), reply.get("focused")
        if shown != self.shown:
            self.shown, self.screen = shown, None
            self.number += 1

    def tree(self):
        return json.loads(self.shown[0])

    def look(self):
        if self.screen is None:
            self.screen = Screen(self.number, self.tree(), self.shown[1], self.typefaces, self.name, self.stacks)
        return self.screen

    def tell(self):
        screen = self.look()
        return {"screen": screen.number, "tree": screen.told(screen.root)}

    # Acting

    def act(self, op, request):
        before = self.look()
        if request["screen"] != before.number:
            raise Failed("The screen changed. Look again")
        element = before.all[request["element"]]

        def again():
            place = sum(one.same(element) for one in before.all[:request["element"]])
            found = [one for one in self.look().all if one.same(element)]
            if place >= len(found):
                raise Failed("It went away before it could be used")
            return found[place]

        while element.covered and "part" not in request and self.look().presented == "alert":
            self.close_alert()
            element = again()
        if op in ("tap", "doubleTap", "press") and "part" not in request and self.reveal(element):
            element = again()
        for _ in range(3):
            reply = self.touch(op, request, element)
            if reply is None or reply["completed"] or reply.get("failure") != "the screen changed":
                break
            element = again()
        if reply is not None and not reply["completed"]:
            raise Failed(reply["failure"])
        return {}

    def close_alert(self):
        """XCTest closes an alert that covers what it is about to touch: with its only button, or with Cancel."""
        screen = self.look()
        buttons = [one for one in screen.all if one.type == "button" and not one.covered]
        chosen = buttons if len(buttons) == 1 else [one for one in buttons if one.node.get("role") == "cancel"]
        if not chosen:
            raise Failed(f"An alert without a Cancel button covers it: {[one.values.get('label') for one in buttons]}. Tap one of them first")
        self.ask(op="touch", leaf=self.leaf(chosen[0]))
        if self.look() is screen:
            raise Failed("An alert covers it and stays open")

    def reveal(self, element):
        """iOS scrolls an element into view before it touches it. Returns whether the screen changed."""
        screen = self.look()
        if element.box is None or element.clip is None or element.scroller not in screen.scrollers or holds(element.clip, *middle(element.box)):
            return False
        place, ways = screen.scrollers[element.scroller][0], []
        for axis in (0, 1):
            start, room, at, size = place[axis], place[axis + 2], element.box[axis], element.box[axis + 2]
            within = start <= at + size / 2 <= start + room
            ways.append(0 if within else at - start - MARGINS[0] if at < start else at + size - start - room + MARGINS[1])
        self.ask(op="pan", place=element.scroller, way=f"{ways[0]:g} {ways[1]:g}")
        return self.look() is not screen

    def touch(self, op, request, element):
        screen = self.look()
        x, y, w, h = element.box or (0, 0, 0, 0)
        if op == "type":
            if element.type != "application" and not any(one.leaf == screen.focused for one in element.walk() if one.leaf is not None):
                raise Failed("Neither element nor any descendant has keyboard focus")
            if screen.focused is None:
                raise Failed("Nothing has the keyboard focus")
            return self.ask(op="write", text=request["text"])
        if hasattr(element, "key"):
            return self.ask(op="write", text=element.key)
        if op == "swipe":
            return self.swipe(request["way"], request["velocity"], element, screen)
        if op in ("slide", "wheel"):
            return self.ask(op="slide" if op == "slide" else "pick", leaf=self.leaf(element), text=str(request.get("position", request.get("text"))))
        point = middle((x, y, w, h))
        if "part" in request:
            (across, down), (right, below) = request["part"], request["points"]
            point = x + w * across + right, y + h * down + below
        hit = element if "part" not in request and element.leaf is not None else screen.under(*point) if element.box else None
        if hit is None:
            if screen.presented in ("dialog", "menu", "popover"):
                return self.ask(op="dismiss")
            return None
        if hit.leaf in screen.switches and not holds(screen.switches[hit.leaf], *point):
            # As on iOS, where the row around a switch doesn't take a tap.
            return None
        if op == "press":
            return self.ask(wait=request["seconds"] * 1000, op="press", leaf=self.leaf(hit), seconds=request["seconds"])
        if op == "doubleTap":
            chosen = {"characters": screen.word(hit, point[0])} if hit.node.get("kind") == "field" else {}
            return self.ask(op="twice", leaf=self.leaf(hit), **chosen)
        return self.ask(op="touch", leaf=self.leaf(hit))

    def leaf(self, element):
        return self.look().named[element.leaf]

    def swipe(self, way, speed, element, screen):
        """A finger drags what is under it: a gesture of the app, a row with actions, a scroll view or a page."""
        box = element.box or (0, 0, WIDTH, HEIGHT)
        if not meets(box, (0, 0, WIDTH, HEIGHT)) or element.clip and not meets(box, element.clip):
            raise Failed("visible frame is empty, which may happen if the element is offscreen")
        x, y = middle(box)
        hit = element if element.leaf is not None else screen.under(x, y)
        far = {"up": (0, -box[3] / 2), "down": (0, box[3] / 2), "left": (-box[2] / 2, 0), "right": (box[2] / 2, 0)}[way]
        if hit is not None and "drag" in hit.node.get("touch", ()):
            return self.ask(op="drag", leaf=self.leaf(hit), way=f"{far[0]:g} {far[1]:g}")
        if way in ("left", "right"):
            row = next((one for one in screen.all if one.row is not None and one.box and (one is element or any(inner is (hit or element) for inner in one.walk()))), None)
            if row is not None and self.ask(op="row", leaf=screen.named[row.row["place"]], way=way).get("failure") is None:
                return None
        number = element.scroller or next((one.scroller for one in screen.all if one.scroller and one.clip and holds(one.clip, x, y)), None)
        if number is None and screen.presented is None:
            number = next((number for number, (place, _) in screen.scrollers.items() if holds(place, x, y)), None)
        at_top = number is None or not screen.scrollers[number][1][1]
        if way == "down" and screen.presented == "sheet" and at_top:
            return self.ask(op="dismiss")
        if number is not None:
            place = screen.scrollers[number][0]
            high, wide = min(box[3], place[3]) * share(speed), min(box[2], place[2]) * share(speed)
            return self.ask(op="pan", place=number, way={"up": f"0 {high:g}", "down": f"0 {-high:g}", "left": f"{wide:g} 0", "right": f"{-wide:g} 0"}[way])
        if hit is not None and way in ("left", "right"):
            return self.ask(op="page", leaf=self.leaf(hit), way=way)
        return None
