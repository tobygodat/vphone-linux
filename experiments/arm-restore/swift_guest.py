import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor
from contextlib import chdir
from pathlib import Path

import bench
import restore
import vm

HERE = Path(__file__).resolve().parent
MAX_REQUEST = 32 * 1024
MAX_APP_MIB = 64


class ReplayError(ValueError):
    def __init__(self, message, *, status=0, trace=None):
        super().__init__(message)
        self.status = status
        self.trace = trace


def build(reuse_guests):
    app = HERE / "aarch64"
    size = app.stat().st_size
    if size > MAX_APP_MIB << 20:
        raise ValueError(
            f"Arm executable is {size} bytes, over the {MAX_APP_MIB} MiB guest limit. "
            "The boot archive and unpacked app must fit in guest RAM together."
        )
    Path("dev").mkdir()
    Path("proc").mkdir()
    Path("tmp").mkdir()
    shutil.copy(app, "app")
    subprocess.run(
        [
            "aarch64-linux-gnu-gcc",
            "-Wall",
            "-Wextra",
            "-Werror",
            "-O2",
            f"-DREUSE_GUESTS={int(reuse_guests)}",
            "-static",
            "-s",
            HERE / "swift.c",
            "-o",
            "init",
        ],
        check=True,
    )
    with open("root.cpio", "wb") as archive:
        subprocess.run(
            ["cpio", "--quiet", "-o", "-H", "newc"],
            check=True,
            input=b"init\ndev\nproc\ntmp\napp\n",
            stdout=archive,
        )


def native(steps):
    with tempfile.TemporaryDirectory() as work:
        process = subprocess.run(
            [HERE / "x86_64"],
            cwd=work,
            check=False,
            env=dict(os.environ, HOME=work, TMPDIR=work, XDG_CACHE_HOME=work),
            timeout=30,
            input=json.dumps(steps).encode(),
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        path = Path(work) / "trace.json"
        return process.returncode, json.loads(path.read_bytes()) if path.is_file() else None


def replay(guest, sequence, steps, reference):
    request = json.dumps(steps)
    if len(request) > MAX_REQUEST:
        raise ValueError("scenario exceeds 32 KiB console buffer")
    guest.send(request)
    header = guest.receive("TRACE")
    if len(header) == 2 and header[0] == sequence:
        status = header[1]
        error = f"Arm app exited {status}" if status else "No Arm trace. Check @main or use --view"
        raise ReplayError(error, status=status)
    bench.expect(header, (sequence,))
    data = guest.console.readline(1 << 20)
    if not data.endswith(b"\n"):
        raise ValueError("Missing or incomplete Arm trace (1 MiB limit)")
    trace = json.loads(data)
    if trace != reference:
        raise ReplayError("Arm view trace differs from x86-64 Linux", trace=trace)
    if "failure" in trace:
        raise ReplayError(
            f"both targets failed step {trace['completed'] + 1}: {trace['failure']}", trace=trace
        )
    actions = [i for i, s in enumerate(steps, 1) if s[0] in ("tap", "submit", "enter", "enterEnabled")]
    if (
        not steps
        or trace["completed"] != len(steps)
        or [f["step"] for f in trace["frames"]] != [0, *actions]
        or any(not isinstance(f.get("tree"), list) for f in trace["frames"])
    ):
        raise ReplayError("Incomplete Swift trace", trace=trace)
    return trace


def snapshot(start, reuse_guests):
    build(reuse_guests)
    with vm.machine(
        boot=True,
        ram=f"{restore.BASE},share=on",
        window=f"{restore.WINDOW},share=on",
        virtio_serial=True,
    ) as guest:
        bench.expect(guest.receive("READY"), ())
        if start:
            status, reference = native(start)
            bench.expect(status, 0)
            replay(guest, 1, start, reference)
        guest.command("stop")
        restore.save_devices(guest)
    for file in ("root.cpio", "init", "app"):
        Path(file).unlink()
    return bench.digests(restore.seal(private_window=True))


def compare(guest, case, sequence, status, reference):
    result = dict(case, ok=False, native_match=False, native_exit=status, sequence=sequence)
    result["qemu_pid"] = guest.proc.pid
    try:
        trace = replay(guest, sequence, case["steps"], reference)
        result.update(ok=True, arm_exit=0)
    except ReplayError as exc:
        trace = exc.trace
        result.update(error=str(exc), arm_exit=exc.status)
    if trace is not None:
        result["trace"] = trace
        result["native_match"] = status == 0 and trace == reference
        if "failure" in trace:
            result["failed_step"] = trace["completed"] + 1
    if not result["native_match"]:
        result["native_trace"] = reference
    if status:
        result.update(ok=False, error=f"Native app exited {status}; Arm exit {result['arm_exit']}")
    return result


def worker(case, sequence):
    status, reference = native(case["steps"])
    with restore.worker("cow", virtio_serial=True, private_window=True) as (guest, *_):
        return compare(guest, case, sequence, status, reference)


def batch(cases):
    results = []
    with restore.worker("cow", virtio_serial=True, private_window=True) as (guest, *_):
        for sequence, case in enumerate(cases, 1):
            result = compare(guest, case, sequence, *native(case["steps"]))
            completed, pid = guest.receive("DONE")
            bench.expect(completed, sequence)
            result["arm_pid"] = pid
            results.append(result)
    return results


def run(cases, parallel, start, reuse_guests=False):
    if reuse_guests and start:
        raise ValueError("Cannot reuse guests after a warm-up check")
    began = time.monotonic()
    before = snapshot(start, reuse_guests)
    setup_ms = bench.ms(began)
    began = time.monotonic()
    with ThreadPoolExecutor(max_workers=parallel) as pool:
        if reuse_guests:
            groups = [cases[i::parallel] for i in range(min(parallel, len(cases)))]
            results = [None] * len(cases)
            for i, group in enumerate(pool.map(batch, groups)):
                results[i::parallel] = group
        else:
            results = list(pool.map(lambda case: worker(case, 2 if start else 1), cases))
    replay_ms = bench.ms(began)
    bench.expect(bench.digests(before), before)
    bench.output(
        setup_ms=setup_ms,
        replay_ms=replay_ms,
        results=results,
        cpus=sorted(os.sched_getaffinity(0)),
        memory_limit=bench.cgroup("memory.max"),
        memory_peak=bench.cgroup("memory.peak"),
        memory_events=bench.cgroup("memory.events"),
        cpu_stat=bench.cgroup("cpu.stat"),
    )


if __name__ == "__main__":
    try:
        with tempfile.TemporaryDirectory(dir="/dev/shm") as folder, chdir(folder):
            run(**json.load(sys.stdin))
    except (ValueError, OSError, RuntimeError, subprocess.SubprocessError) as exc:
        events = dict(line.split() for line in (bench.cgroup("memory.events") or "").splitlines())
        if int(events.get("oom_kill", 0)):
            raise SystemExit("Out of memory. Reduce --parallel or --jobs, or raise ARM_MEMORY.") from exc
        raise SystemExit(str(exc))
