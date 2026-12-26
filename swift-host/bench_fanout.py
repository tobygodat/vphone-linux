"""Time a warm 128-scenario run; compare every trace and SVG to a serial run."""

import argparse
import json
import secrets
import subprocess
import tempfile
import time
import xml.etree.ElementTree as ET
from pathlib import Path

HERE = Path(__file__).resolve().parent
MARKET = HERE / "examples/Market.swift"
CHECKS = HERE / "examples/market.json"


def verify(output, suite, repeats, build):
    report = json.loads((output / "report.json").read_bytes())
    expected = list(suite.items()) * repeats
    if not report["ok"] or report["failed"] or report["scenarios"] != len(expected) or report["build"] != build:
        raise ValueError("Unexpected run summary")
    snapshots = {}
    pids = set()
    for index, ((name, steps), result) in enumerate(zip(expected, report["results"], strict=True), 1):
        path = output / f"{index:04d}"
        if (not result["ok"] or result["name"] != name or result["directory"] != path.name
                or result["steps"] != steps or result["completed"] != len(steps)
                or result["pid"] in pids or not (path / "app.log").is_file()):
            raise ValueError(f"Bad scenario {index}")
        pids.add(result["pid"])
        frames = [0] + [i for i, step in enumerate(steps, 1) if step[0] in ("tap", "enter")]
        trace = json.loads((path / "trace.json").read_bytes())
        if ("failure" in trace or trace["completed"] != len(steps)
                or [f["step"] for f in trace["frames"]] != frames
                or result["frames"] != [f"{i:03d}.svg" for i in frames]):
            raise ValueError(f"Bad trace {index}")
        svgs = [(path / frame).read_bytes() for frame in result["frames"]]
        if name not in snapshots:
            text = [list(ET.fromstring(svg).itertext()) for svg in svgs]
            customer = next(step[2] for step in steps if step[0] == "enter")
            if ("$24" not in text[0] or not any(f"For {customer}" in t for t in text)
                    or ("$54" if name == "delivery" else "$24") not in text[-1]):
                raise ValueError(f"Wrong customer or total for {name}")
            snapshots[name] = trace, svgs
        elif snapshots[name] != (trace, svgs):
            raise ValueError(f"Inconsistent capture {index}")
    return snapshots


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--reference", type=Path, default=HERE / "run", help="Original swift-host/run")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        checks = root / "checks.json"
        checks.write_text(CHECKS.read_text().replace("Mara", secrets.token_hex(2)).replace("Lee", secrets.token_hex(2)))
        suite = json.loads(checks.read_text())
        if len(suite) != 2 or sum(len(s) for s in suite.values()) != 22:
            raise ValueError("Expected both Market scenarios")

        def run(host, stage, jobs=1, repeats=1):
            output = root / stage
            start = time.perf_counter()
            proc = subprocess.run(
                [host, MARKET, "--checks", checks, "--repeat", str(repeats), "--jobs", str(jobs), "--output", output],
                stdout=subprocess.PIPE, check=True,
            )
            elapsed = (time.perf_counter() - start) * 1000
            summary = json.loads(proc.stdout)
            snapshots = verify(output, suite, repeats, "hit" if stage == "timed" else summary["build"])
            return elapsed, snapshots

        _, reference = run(args.reference, "reference")
        if args.reference.resolve() != HERE / "run" and run(HERE / "run", "prime")[1] != reference:
            raise ValueError("Serial snapshots differ from reference")
        elapsed, actual = run(HERE / "run", "timed", 2, 64)
        if actual != reference or sum(len(svgs) for _, svgs in actual.values()) != 9:
            raise ValueError("Batch snapshots differ from reference")
        print("completed 128/128, 576 SVGs")
        print(f"{elapsed:.3f}")


if __name__ == "__main__":
    main()
