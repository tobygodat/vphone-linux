"""Prepare icons.py's drawings with the pinned engine's SVG reader, inside the offline build."""

import re
import runpy

import icons


def placed(part, commands, mark=None):
    """The path of a part, in the postfix notation that WebGraphics.Path reads."""
    def point(x, y):
        if mark and mark.startswith("r"):
            x, y = icons.turn(x, y, int(mark[1:]))
        if mark in ("x", "xy"):
            x = icons.SIDE - x
        if mark in ("y", "xy"):
            y = icons.SIDE - y
        return f"{round(x * part.scale + part.x, 1):g} {round(y * part.scale + part.y, 1):g}"

    values = []
    for op, *numbers in commands:
        values.extend(point(x, y) for x, y in zip(numbers[::2], numbers[1::2], strict=True))
        values.append({"M": "m", "L": "l", "C": "c", "Z": "h"}[op])
    return " ".join(values)


def drawing(name, parse):
    """box|colors|parts, with each part's layer, fading, cutout and paths."""
    parts = icons.build(name)
    if not parts or icons.lacking(name):
        return ""
    colors = icons.COLORS.get(name.removesuffix(".fill"), [])
    pieces = []
    for part in parts:
        paths = [f"{how} {placed(part, parse(d), *mark)}" for how, d, *mark in part.shapes]
        pieces.append(";".join([f"{part.layer} {int(part.faint)} {part.erase or '-'}", *paths]))
    return "|".join([" ".join(f"{side:g}" for side in icons.box_of(parts)), " ".join(color or "-" for color in colors), "/".join(pieces)])


def names(engine):
    """The default host's known names minus the engine's own glyphs."""
    own = set(re.findall(r"^([\w.]+)\|[\w-]+\|\d$", engine, re.M))
    data = icons.data()
    return sorted((data["sizes"].keys() | data["names"].keys()) - own)


def table(engine, parse):
    def numbers(values):
        return f"[{', '.join(f'{weight}: {value}' for weight, value in values.items())}]"

    rows = []
    for name in names(engine):
        width, height = icons.data()["sizes"].get(name, icons.USUAL)
        rows.append(f"{name}|{width} {height}|{drawing(name, parse)}")
    return (f"\nextension OpenSymbol {{\n    static let lines: [Int: Double] = {numbers(icons.LINE)}, growth: [Int: Double] = {numbers(icons.GROWTH)}\n"
            f"    static let room = {icons.ROOM}, drop = {icons.DROP}, gap = {float(icons.GAP)}, fades = {list(icons.FADE)}\n"
            f"    static let usual = CGSize(width: {icons.USUAL[0]}, height: {icons.USUAL[1]})\n"
            f"    public static let scales = (small: {icons.SCALES['small']}, large: {icons.SCALES['large']})\n"
            '    static let blob = """\n' + "\n".join(rows) + '\n"""\n}\n')


def install(source):
    text = source / "Packages/WebGraphics/Sources/WebGraphics/Text"
    parse = runpy.run_path(str(source / "scripts/symbol-glyphs.py"))["parse_path"]
    contents = table((text / "SystemSymbolGlyphs.swift").read_text(), parse)
    (text / "VphoneSymbolTable.swift").write_text(contents)
