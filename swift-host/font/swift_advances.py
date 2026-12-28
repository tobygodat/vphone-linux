#!/usr/bin/env python3
"""Write ../Advances.swift, the widths of ASCII characters for Measure.swift. Needs numpy.

    python3 swift_advances.py swiftui-reference

An app measures its own text to find the list rows in view. It has Inter's advances but not its kerning, so this fits the
correction of fit.py again without kerning, to the same recordings.
"""

import json
import sys
import textwrap
from pathlib import Path

import numpy as np

from fit import HERE, samples, text


def main(reference):
    data = json.loads((HERE / "metrics.json").read_text())
    ascii = [data["chars"].index(chr(code)) for code in range(32, 127)]
    tables = {int(weight): [advances[index] for index in ascii] for weight, advances in data["advances"].items()}
    points = sorted(tables)
    known = [(style, string, (wide - text.PIXEL / 2) / style.size) for style, string, wide, _ in samples(reference, "TextStyles")
             + samples(reference, "TextSizes") if string.isascii()]
    chosen = [item for item in known if item[0].design == "default" and not item[0].italic]
    weights, sizes = (sorted({style[index] for style, *_ in chosen}) for index in (1, 0))
    rows = []
    for style, string, _ in chosen:
        shares = [text.between([(point, float(point == other)) for point in points], style.weight) for other in points]
        ems = sum(share * tables[point][ord(char) - 32] for char in string for point, share in zip(points, shares)) / data["em"]
        rows.append([ems * (style.weight == weight) for weight in weights] + [len(string) * (style.size == size) for size in sizes]
                    + [sum(map(str.isdigit, string))])
    found = [round(float(value), 4) for value in np.linalg.lstsq(np.array(rows), np.array([wide for *_, wide in chosen]), rcond=None)[0]]
    fixed = [(string, wide) for style, string, wide in known if style.design == "monospaced"]

    def pairs(names, values):
        return "[" + ", ".join(f"({name:g}, {value})" for name, value in zip(names, values)) + "]"

    tables = "\n".join("    [\n" + textwrap.fill(", ".join(map(str, tables[point])) + ",", 120, initial_indent=" " * 8,
                                                 subsequent_indent=" " * 8) + "\n    ]," for point in points)
    (HERE.parent / "Advances.swift").write_text(f"""\
// Written by font/swift_advances.py. See font/README.md.

/// The widths of the printable ASCII characters, from the space on, in units of the font at each weight of `advanceWeights`.
let advanceEm = {data["em"]:.1f}
let advanceWeights = {[float(point) for point in points]}
let advances: [[UInt16]] = [
{tables}
]
/// The correction toward iOS: a scale for each weight, a spacing in ems for each size and more for a digit.
let advanceScale: [(Double, Double)] = {pairs(weights, found)}
let advanceSpacing: [(Double, Double)] = {pairs(sizes, found[len(weights):])}
let advanceDigit = {found[-1]}
let advanceMonospaced = {round(sum(wide for _, wide in fixed) / sum(len(string) for string, _ in fixed), 4)}
""")


if __name__ == "__main__":
    main(Path(sys.argv[1]))
