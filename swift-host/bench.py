"""Measure an application source edit, not a no-change binary cache hit."""

import json
import secrets
import subprocess
import tempfile
import time
import xml.etree.ElementTree as ET
from pathlib import Path

HERE = Path(__file__).resolve().parent
EXAMPLES = HERE / "examples"


def verify(output, suite, label):
    report = json.loads((output / "report.json").read_text())
    results = report["results"]
    if not report["ok"] or report["build"] != "built" or len(results) != 2:
        raise ValueError("Expected two successful scenarios and a fresh app build")
    for (name, steps), result in zip(suite.items(), results, strict=True):
        if not result["ok"] or result["name"] != name or result["completed"] != len(steps):
            raise ValueError(f"Incomplete scenario: {name}")
        frames = ["000.svg"] + [
            f"{i:03}.svg" for i, step in enumerate(steps, 1) if step[0] in ("enter", "tap")
        ]
        if frames != result["frames"]:
            raise ValueError(f"Wrong capture list for {name}")
        for frame in frames:
            svg = ET.parse(output / result["directory"] / frame)
            text = list(svg.getroot().itertext())
            if label not in text:
                raise ValueError(f"Stale frame: {frame}")
        total = "$54" if name == "delivery" else "$24"
        if total not in text:
            raise ValueError(f"Wrong final total for {name}")


def main():
    template = (EXAMPLES / "Market.swift").read_text()
    with tempfile.TemporaryDirectory() as directory:
        root = Path(directory)
        source, checks = root / "Market.swift", root / "suite.json"
        for phase in ("prime", "edit"):
            label = "LOT " + secrets.token_hex(4)
            source.write_text(template.replace("FIELDWORK", label))
            suite = json.loads((EXAMPLES / "market.json").read_text())
            for steps in suite.values():
                steps.append(["expect", label])
            checks.write_text(json.dumps(suite))
            output = root / phase
            start = time.perf_counter()
            subprocess.run(
                [HERE / "run", source, "--checks", checks, "--jobs", "2", "--output", output],
                check=True,
            )
            elapsed = time.perf_counter() - start
            verify(output, suite, label)
        print("completed 2/2")
        print(f"edit_ms={elapsed * 1000:.2f}")


if __name__ == "__main__":
    main()
