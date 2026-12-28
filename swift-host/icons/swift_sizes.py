"""Write the frames of symbols in icons.json to ../SymbolTable.swift, for apps that measure their rows while they run."""

import json
from pathlib import Path

HERE = Path(__file__).resolve().parent


def table():
    names = {}
    for name, (width, height) in json.loads((HERE / "icons.json").read_text())["sizes"].items():
        names.setdefault((width, height), []).append(name)
    lines = "\n".join(f"{width} {height} {' '.join(sorted(found))}" for (width, height), found in sorted(names.items()))
    return f'''// Written by icons/swift_sizes.py from icons.json. Only apps that link SymbolSizes.swift link this.

/// A width, a height and the names of the symbols with that frame at 17 points, in thirds of a point.
let symbolTable: StaticString = """
{lines}
"""
'''


if __name__ == "__main__":
    (HERE.parent / "SymbolTable.swift").write_text(table())
