import argparse
from concurrent.futures import ThreadPoolExecutor
from contextlib import ExitStack, chdir
import hashlib
import json
import mmap
import os
from pathlib import Path
import random
import resource
import subprocess
import tempfile
import time

import restore
from vm import BASE, RAM_MB, WINDOW_MB, build, machine

MIB = 1 << 20
INITIAL = 143


def expect(actual, expected):
    if actual != expected:
        raise ValueError(f"expected {expected}, got {actual}")


def total(op, seed):
    if op == "s":
        return sum(stock * (128 * (100 + seed % 32 + 128 * (stock - 1)) + 8128)
                   for stock in range(1, seed % 2048))
    amount = 0
    for _ in range(8192):
        seed = (seed * 1664525 + 1013904223) % (1 << 32)
        key = (seed * 2654435761 + 321) % (1 << 23)
        qty = 1 + seed // (1 << 29)
        if qty <= 1 + key // 4096:
            amount += qty * (100 + key // 32 + key % 32)
    return amount


def output(**data):
    print(json.dumps(data), flush=True)


def ms(start):
    return round((time.monotonic() - start) * 1000, 3)


def digests(files):
    result = {}
    for path in files:
        with open(path, "rb") as f:
            result[str(path)] = hashlib.file_digest(f, "sha256").hexdigest()
    return result


def snapshot(methods):
    start = time.monotonic()
    build()
    build_ms = ms(start)
    start = time.monotonic()
    with machine(boot=True) as guest:
        local, shared = guest.receive("READY")
        offsets = local - BASE, shared - BASE - RAM_MB * MIB
        for offset, size in zip(offsets, (RAM_MB, WINDOW_MB)):
            if offset < 0 or offset >= size * MIB or offset % 4096:
                raise RuntimeError(f"mailbox outside expected bank: {offsets}")
        guest.send(f"c {INITIAL}")
        expect(guest.receive("TOTAL"), (1, INITIAL, 0, 0, total("c", INITIAL)))
        guest.command("stop")
        boot_ms = ms(start)
        start = time.monotonic()
        sent = guest.save("file:state")
    save_ms = ms(start)
    start = time.monotonic()
    subprocess.run(["zstd", "-q", "-1", "-T0", "state", "-o", "state.zst"], check=True)
    compress_ms = ms(start)
    start = time.monotonic()
    bases = restore.prepare(methods)
    prepare_ms = ms(start)
    files = [Path("state"), Path("state.zst"), *bases]
    start = time.monotonic()
    before = digests(files)
    output(build_ms=build_ms, boot_ms=boot_ms, save_ms=save_ms, compress_ms=compress_ms,
           prepare_ms=prepare_ms, hash_ms=ms(start), sent=sent, offsets=offsets,
           sizes={str(f): [f.stat().st_size, f.stat().st_blocks * 512] for f in files})
    return offsets, before


def exchange(path, offset, private, seed):
    access = mmap.ACCESS_COPY if private else mmap.ACCESS_WRITE
    with open(path, "rb" if private else "r+b") as f:
        with mmap.mmap(f.fileno(), 4096, offset=offset, access=access) as page:
            expect(int.from_bytes(page[:4], "little"), INITIAL if private else seed)
            page[:4] = (seed ^ 0xffffffff).to_bytes(4, "little")


def memory(pid):
    rows = Path(f"/proc/{pid}/smaps_rollup").read_text().splitlines()[1:]
    kb = {key.rstrip(":"): int(value) for key, value, *_ in map(str.split, rows)}
    return dict(pss_kb=kb["Pss"], private_kb=kb["Private_Clean"] + kb["Private_Dirty"],
                dirty_kb=kb["Private_Dirty"], rss_kb=kb["Rss"],
                shared_kb=kb["Shared_Clean"] + kb["Shared_Dirty"])


def ticks(pid, children=False):
    stat = Path(f"/proc/{pid}/stat").read_text().rsplit(")", 1)[1].split()
    return sum(map(int, stat[11:15 if children else 13]))


def cgroup(file):
    path = Path("/sys/fs/cgroup") / file
    return path.read_text().strip() if path.is_file() else None


def cpu():
    usage = resource.getrusage(resource.RUSAGE_CHILDREN)
    return usage.ru_utime + usage.ru_stime


def trial(method, op, seeds, offsets):
    start = time.monotonic()
    child = cpu()
    host = time.process_time()
    with ExitStack() as stack:
        per_worker = [stack.enter_context(ExitStack()) for _ in seeds]

        def launch(resources, seed):
            worker = resources.enter_context(restore.worker(method))
            worker[0].send(f"{op} {seed}")
            return worker

        with ThreadPoolExecutor(max_workers=len(seeds)) as pool:
            workers = list(pool.map(launch, per_worker, seeds))
        guests = [worker[0] for worker in workers]
        results = []
        for guest, seed in zip(guests, seeds):
            if op == "d":
                expect(guest.receive("TOUCHED"), (16384,))
            answer = guest.receive("TOTAL")
            expect(answer, (2, seed, INITIAL, INITIAL, total(op, seed)))
            results.append(answer[-1])
        verified_ms = ms(start)
        host_ms = round((time.process_time() - host) * 1000, 3)
        hot_ticks = sum(ticks(g.proc.pid, children=True) for g in guests)
        for (_, main, box, private, _), seed in zip(workers, seeds):
            if main is not None:
                exchange(main, offsets[0], private, seed)
            exchange(box, offsets[1], False, seed)
        for guest, seed in zip(guests, seeds):
            guest.send(f"b {seed}")
        for guest in guests:
            expect(guest.receive("BUSY"), ())
        before = [ticks(g.proc.pid) for g in guests]
        time.sleep(0.05)
        samples = [memory(g.proc.pid) for g in guests]
        current = cgroup("memory.current")
        time.sleep(0.05)
        for guest, sample, first in zip(guests, samples, before):
            sample["active_ticks"] = ticks(guest.proc.pid) - first
            if not sample["active_ticks"]:
                raise RuntimeError("idle worker during sample")
        for guest in guests:
            guest.send("end")
        counts = []
        for (guest, _, _, private, _), seed in zip(workers, seeds):
            count, amount, local, shared = guest.receive("DONE")
            if count < 3:
                raise ValueError(f"worker did not progress during measurement: {count}")
            expected = ((count + 1) // 2 * total("c", seed) + count // 2 * total("c", seed + 1))
            reply = seed ^ 0xffffffff
            expect((amount, local, shared), (expected, seed if private else reply, reply))
            counts.append(count)
    output(method=method, op=op, n=len(seeds), ms=verified_ms, host_ms=host_ms,
           group_current=current, hot_ticks=hot_ticks,
           through_exit_ms=ms(start), child_ms=round((cpu() - child) * 1000, 3),
           seeds=seeds, results=results, counts=counts, workers=samples,
           launch_restore_ms=[[round(s * 1000, 3) for s in w[-1]] for w in workers],
           **{k: sum(row[k] for row in samples) for k in samples[0]})


def run(args):
    offsets, bases = snapshot(args.methods)
    jobs = 0
    for op in args.workloads:
        for n in args.workers:
            for i in range(args.trials):
                seeds = random.SystemRandom().sample(range(4096, 1 << 31), n)
                for method in (args.methods if i % 2 == 0 else args.methods[::-1]):
                    trial(method, op, seeds, offsets)
                    jobs += n
    expect(digests(bases), bases)
    output(completed=jobs, errors=0, unchanged=True, hz=os.sysconf("SC_CLK_TCK"),
           group_limit=cgroup("memory.max"), peak=cgroup("memory.peak"),
           events=cgroup("memory.events"), cpus=sorted(os.sched_getaffinity(0)))


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--methods", choices=restore.METHODS, nargs="+", default=["zstd", "cow"])
    parser.add_argument("--workers", type=int, nargs="+", choices=(1, 2, 4, 8), default=[1, 2, 4])
    parser.add_argument("--workloads", choices=("c", "s", "d", "f"), nargs="+", default=["c", "s"])
    parser.add_argument("--trials", type=int, default=5)
    args = parser.parse_args()
    if args.trials < 1:
        parser.error("--trials must be positive")
    if 8 in args.workers and args.methods != ["cow"]:
        parser.error("eight workers require --methods cow to stay within the default RAM budget")
    try:
        with tempfile.TemporaryDirectory(dir="/dev/shm") as directory, chdir(directory):
            run(args)
    except Exception as exc:
        output(errors=1, error=str(exc))
        raise
