import argparse
import json
import os
import platform
import select
import statistics
import subprocess
import time
from collections import defaultdict
from pathlib import Path

from verify import CHECKOUT, COMPUTE, START

FANOUT = 8


def memory(pids):
    totals = {"Rss": 0, "Pss": 0}
    for pid in pids:
        values = {}
        for line in Path(f"/proc/{pid}/smaps_rollup").read_text().splitlines():
            name, _, value = line.partition(":")
            if name in totals:
                values[name] = int(value.split()[0])
        for name in totals:
            totals[name] += values[name]
    return {k + "_KiB": v for k, v in totals.items()}


def measure(kind, name, count):
    fork = kind == "fork"
    hold = name.endswith("hold")
    expected = CHECKOUT if name.startswith("checkout") else COMPUTE if name == "compute" else START
    args = {
        "macho": ["build/runner", f"build/{name}"],
        "fork": ["build/runner", "--fork", str(count), f"build/{name}"],
        "elf": ["qemu-aarch64", f"build/{name}.elf"],
        "native": ["build/native-hold" if hold else "build/native"],
    }[kind]
    jobs = []
    copies = count if fork else 1
    start = time.perf_counter_ns()
    try:
        for _ in range(count // copies):
            jobs.append(subprocess.Popen(args, stdin=subprocess.PIPE if hold else subprocess.DEVNULL,
                                         stdout=subprocess.PIPE, stderr=subprocess.PIPE, bufsize=0))
        if hold:
            for p in jobs:
                for _ in range(copies):
                    if not select.select([p.stdout], [], [], 5)[0] or p.stdout.readline() != expected:
                        raise RuntimeError(f"{args} not ready")
            pids = [p.pid for p in jobs]
            if fork:
                pid = jobs[0].pid
                children = Path(f"/proc/{pid}/task/{pid}/children").read_text().split()
                if len(children) != count:
                    raise RuntimeError(f"expected {count} children, saw {children}")
                pids.extend(children)
            result = memory(pids)
        for p in jobs:
            out, err = p.communicate(b"x" * copies if hold else None, timeout=20)
            if p.returncode or err or out != (b"" if hold else expected * copies):
                raise RuntimeError(f"{args} exited {p.returncode}: {out!r} {err!r}")
        if not hold:
            result = {"ms": (time.perf_counter_ns() - start) / 1e6}
        return result
    finally:
        for p in jobs:
            if p.poll() is None:
                p.kill()
                p.wait()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--runs", type=int, default=15)
    parser.add_argument("--swift", action="store_true", help="include prebuilt checkout tests")
    options = parser.parse_args()
    if options.runs < 5:
        parser.error("use at least five runs")
    if options.swift:
        targets = ["runner", "checkout", "checkout-hold", "native", "native-hold"]
        hashes = [f"build/{target}.sha256" for target in targets]
        if subprocess.run(["sha256sum", "--status", "-c", *hashes]).returncode:
            parser.error("missing or changed fixtures: rebuild with make bench-swift")
    print(json.dumps({"host": platform.platform(), "cpus": len(os.sched_getaffinity(0)),
                      "load": os.getloadavg(), "runs": options.runs}))
    cases = [("start", 1), ("compute", 1), ("hold", 1), ("hold", FANOUT)]
    if options.swift:
        cases.extend([("checkout", 1), ("checkout", FANOUT),
                      ("checkout-hold", 1), ("checkout-hold", FANOUT)])
    for name, count in cases:
        kinds = ["macho", "native" if name.startswith("checkout") else "elf"]
        if count > 1:
            kinds.append("fork")
        samples = defaultdict(list)
        for i in range(-1, options.runs):
            first = i % len(kinds)
            for kind in kinds[first:] + kinds[:first]:
                for unit, value in measure(kind, name, count).items():
                    if i >= 0:
                        samples[kind, unit].append(value)
        for (kind, unit), values in samples.items():
            print(json.dumps({"case": name, "workers": count, "kind": kind, "unit": unit,
                              "median": statistics.median(values), "min": min(values),
                              "max": max(values), "values": values}))


if __name__ == "__main__":
    main()
