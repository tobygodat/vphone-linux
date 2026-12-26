import argparse
import os
import tempfile
from pathlib import Path

import bench
import swift_lab
from swift_guest import replay

__all__ = ["check_receipt", "replay", "run"]


def titles(nodes):
    for node in nodes:
        if "title" in node:
            yield node["title"]
        yield from titles(node.get("children", []))


def check_receipt(trace, name):
    frames = trace["frames"]
    bench.expect([frame["step"] for frame in frames], [0, 1, 2, 3, 6])
    receipt = list(titles(frames[-1]["tree"]))
    for title in (
        "ORDER CONFIRMED",
        f"For {name}",
        "2 garden boxes",
        "Delivery · 2–5 pm",
        "$54",
    ):
        if receipt.count(title) != 1:
            raise ValueError(f"expected {title!r} on receipt, got {receipt}")


def run():
    parser = argparse.ArgumentParser()
    parser.add_argument("--regression", action="store_true")
    args = parser.parse_args()
    count = int(os.environ.get("ARM_WORKERS", "1"))
    if count not in (1, 2, 4, 8):
        raise ValueError("ARM_WORKERS must be 1, 2, 4 or 8")
    recording = swift_lab.recording((swift_lab.HERE / "market.json").read_text())["Market.swift"]
    cases = []
    for index in range(1, count + 1):
        name = "Mara" if index == 1 else f"Guest {index}"
        steps = [[s.replace("Mara", name) for s in step] for step in recording]
        cases.append({"worker": index, "name": name, "steps": steps})
    with tempfile.TemporaryDirectory() as tmp:
        app = swift_lab.HOST / "examples/Market.swift"
        if args.regression:
            original = app.read_text()
            bench.expect(original.count("delivery ? 6 : 0"), 1)
            app = Path(tmp) / "Market.swift"
            app.write_text(original.replace("delivery ? 6 : 0", "delivery ? 9 : 0"))
        report = swift_lab.launch([app], cases, count, start=[["expect", "$24"]])
    for result in report["results"]:
        if not result["ok"]:
            raise ValueError(result["error"])
        check_receipt(result["trace"], result["name"])
    for result in report["results"]:
        bench.output(worker=result["worker"], steps=result["steps"], native_match=True, **result["trace"])


if __name__ == "__main__":
    try:
        run()
    except (ValueError, OSError) as exc:
        raise SystemExit(str(exc))
