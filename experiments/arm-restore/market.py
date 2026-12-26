import json
import os
import shutil
import subprocess
import tempfile
from concurrent.futures import ThreadPoolExecutor
from contextlib import chdir
from pathlib import Path

import bench
import restore
import vm

HERE = Path(__file__).resolve().parent
APPS = Path("/apps")
START = [["expect", "$24"]]


def build():
    Path("proc").mkdir()
    Path("tmp").mkdir()
    shutil.copy(APPS / "aarch64", "market")
    subprocess.run(
        [
            "aarch64-linux-gnu-gcc",
            "-Wall",
            "-Wextra",
            "-Werror",
            "-O2",
            "-static",
            "-s",
            HERE / "market.c",
            "-o",
            "init",
        ],
        check=True,
    )
    with open("root.cpio", "wb") as archive:
        subprocess.run(
            ["cpio", "--quiet", "-o", "-H", "newc"],
            check=True,
            input=b"init\nproc\ntmp\nmarket\n",
            stdout=archive,
        )


def native(steps):
    with tempfile.TemporaryDirectory() as work:
        subprocess.run(
            [APPS / "x86_64"],
            cwd=work,
            check=True,
            timeout=30,
            input=json.dumps(steps).encode(),
        )
        return json.loads((Path(work) / "trace.json").read_bytes())


def replay(guest, sequence, steps, reference):
    request = json.dumps(steps)
    if len(request) > 4094:
        raise ValueError("scenario exceeds console buffer")
    guest.send(request)
    bench.expect(guest.receive("TRACE"), (sequence,))
    data = guest.console.readline(1 << 20)
    if not data.endswith(b"\n"):
        raise ValueError("missing or incomplete guest trace")
    trace = json.loads(data)
    if trace != reference:
        raise ValueError("Arm view trace differs from x86-64 Linux")
    if "failure" in trace:
        raise ValueError(
            f"both targets failed step {trace['completed'] + 1}: {trace['failure']}"
        )
    bench.expect(trace["completed"], len(steps))
    if not steps or not trace["frames"]:
        raise ValueError("empty Market scenario or trace")
    return trace


def snapshot():
    build()
    reference = native(START)
    with vm.machine(boot=True) as guest:
        bench.expect(guest.receive("READY"), ())
        replay(guest, 1, START, reference)
        guest.command("stop")
        guest.save("file:state")
    subprocess.run(["zstd", "-q", "-1", "-T0", "state", "-o", "state.zst"], check=True)
    return bench.digests(restore.prepare(["cow"]))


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


def worker(index):
    name = "Mara" if index == 1 else f"Guest {index}"
    recording = json.loads((HERE / "market.json").read_bytes())["Market.swift"]
    steps = [[s.replace("Mara", name) for s in step] for step in recording]
    reference = native(steps)
    with restore.worker("cow") as (guest, *_):
        trace = replay(guest, 2, steps, reference)
    check_receipt(trace, name)
    return dict(worker=index, steps=steps, native_match=True, **trace)


def run():
    count = int(os.environ.get("ARM_WORKERS", "1"))
    if count not in (1, 2, 4, 8):
        raise ValueError("ARM_WORKERS must be 1, 2, 4 or 8")
    before = snapshot()
    with ThreadPoolExecutor(max_workers=count) as pool:
        results = list(pool.map(worker, range(1, count + 1)))
    bench.expect(bench.digests(before), before)
    for result in results:
        bench.output(**result)


if __name__ == "__main__":
    try:
        with tempfile.TemporaryDirectory(dir="/dev/shm") as folder, chdir(folder):
            run()
    except ValueError as exc:
        raise SystemExit(str(exc))
