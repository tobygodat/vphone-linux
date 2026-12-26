"""Check a saved phone, or run a Linux program without a phone."""
import argparse
import base64
import json
import multiprocessing
from multiprocessing.connection import wait
import os
from pathlib import Path
import plistlib
import re
import shlex
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time

import vphone_dev as dev
import vphone_snapshot as snap
from vphone_debug import Monitor
from vphone_guest import Guest, GuestError


ROOT = Path(dev.ROOT)


def inventory(save):
    vm = save.parent.parent
    if save.parent.name != "saves" or not (save / "how.json").is_file():
        raise GuestError("--golden must point to VM/saves/NAME from vphone save")
    if (save / "Disk.qcow2").exists():
        raise GuestError("use a save from a raw Disk.img, not a chain of overlays")
    images = plistlib.loads((vm / "config.plist").read_bytes()).get("romImages") or {}
    roms = [images.get(key) or name for key, name in (
        ("avpBooter", "AVPBooter.vresearch1.bin"), ("avpSEPBooter", "AVPSEPBooter.vresearch1.bin"))]
    if any(not name or Path(name).name != name or "," in name for name in roms):
        raise GuestError("expected ROM filenames in config.plist")
    files = [vm / name for name in ["config.plist", "ecid", *roms]]
    files += [vm / name for name in ("serial", "gfx-res") if (vm / name).exists()]
    files += [save / name for name in ("how.json", snap.STATE, "Disk.img", "nvram.bin")]
    if (save / "SEPStorage").exists():
        files.append(save / "SEPStorage")
    for path in files:
        if not path.is_file():
            raise GuestError(f"missing golden file: {path}")
    return files


def machine(argv):
    """Compare the saved and running hardware, allowing relocated paths and the disposable root."""
    directory = str(Path(argv[argv.index("-bios") + 1]).parent) + "/"
    args = []
    for arg in snap.comparable(argv):
        arg = arg.replace(directory, "vm/")
        if arg == "file=vm/Disk.img,if=pflash,format=raw,file.locking=off":
            arg = "file=vm/Disk.img,if=pflash,format=raw,readonly=on,file.locking=off"
        if arg == "file=vm/Disk.img,if=none,id=root-pci,format=raw,file.locking=off":
            arg = "file=vm/Disk.qcow2,if=none,id=root-pci,format=qcow2"
        if re.fullmatch(r"virtio-vsock-uds-pci,guest-cid=\d+,uds-path=[^,]+", arg):
            arg = "virtio-vsock-uds-pci"
        if re.fullmatch(r"tcg,tb-size=\d+", arg):
            arg = "tcg"
        args.append(arg)
    return args


def memory_budget(root, membership):
    """Respect cgroup v2 limits on this process and its ancestors, including a container root."""
    available = snap.available_memory()
    path = next((line[3:] for line in membership.splitlines() if line.startswith("0::")), "/")
    group = root / os.path.normpath(path).lstrip("/")
    while group.is_relative_to(root):
        if (group / "memory.max").is_file():
            limit = (group / "memory.max").read_text().strip()
            if limit.isdecimal():
                current = int((group / "memory.current").read_text())
                stats = dict(line.split() for line in (group / "memory.stat").read_text().splitlines())
                available = min(available, int(limit) - current + int(stats.get("inactive_file", 0)))
        group = group.parent
    return available


def cache_mib(memory, available, parallel):
    per_phone = available // parallel
    spare = (per_phone - memory) >> 20
    if not memory or spare <= 0:
        raise GuestError("requested guest RAM alone exceeds available RAM; reduce --parallel or use a smaller save")
    override = os.getenv("TB_SIZE")
    if override:
        if not override.isdecimal() or not 0 < int(override) < spare:
            raise GuestError("TB_SIZE must be positive and fit alongside the guest RAM for every phone")
        return int(override)
    cache = 8192 if per_phone >= 60 << 30 else 4096 if per_phone >= 30 << 30 else 2048
    while 2 * cache > spare:
        cache //= 2
    if cache < 64:
        raise GuestError("insufficient room for TCG and graphics; reduce --parallel or use a smaller save")
    return cache


def prepare(args, how):
    argv = how["argv"]
    hardware = machine(argv)
    if "virtio-vsock-uds-pci" not in hardware or "tcg" not in hardware:
        raise GuestError("save a TCG phone with VSOCK=uds")
    if how["env"].get("GFX") != "1":
        raise GuestError("save a phone with GFX=1 (headless uses WINDOW=0)")
    qemu = os.environ.get("QEMU") or str(ROOT / "qemu/build/qemu-system-aarch64")
    for command in (qemu, "qemu-img", "zstd"):
        if not shutil.which(command):
            raise GuestError(f"missing executable: {command}")
    if not os.environ.get("VK_DRIVER_FILES"):
        icds = Path("/usr/share/vulkan/icd.d")
        icd = next((icds / name for name in ("lvp_icd.x86_64.json", "lvp_icd.json") if (icds / name).is_file()), None)
        if not icd:
            raise GuestError("install mesa-vulkan-drivers (lavapipe) or set VK_DRIVER_FILES")
        os.environ["VK_DRIVER_FILES"] = str(icd)
    available = memory_budget(Path("/sys/fs/cgroup"), Path("/proc/self/cgroup").read_text())
    args.cache = cache_mib(snap.memory_of(argv), available, args.parallel)


def overlay(save, files, vm):
    vm.mkdir()
    for path in files:
        if path.parent != save:
            (vm / path.name).symlink_to(path)
        elif path.name in ("nvram.bin", "SEPStorage"):
            shutil.copyfile(path, vm / path.name)
    subprocess.run(["qemu-img", "create", "-q", "-f", "qcow2", "-F", "raw",
                    "-b", save / "Disk.img", vm / "Disk.qcow2"], check=True)
    (vm / "Disk.img").symlink_to(save / "Disk.img")


def wait_socket(qemu, path):
    while not path.is_socket():
        if qemu.poll() is not None:
            raise GuestError(f"QEMU exited before opening {path.name}; see serial.log")
        time.sleep(.05)


def resume(qemu, save, argv, vm):
    wait_socket(qemu, vm / "monitor")
    monitor = Monitor(qemu.pid)
    try:
        running = snap.read_proc(qemu.pid, "cmdline")
        if machine(running[running.index("-M") - 1:]) != machine(argv):
            raise GuestError("machine differs from the saved phone; check the launcher and golden files")
        monitor.call("migrate-incoming", uri=f"exec:exec zstd -q -dc {shlex.quote(str(save / snap.STATE))}")
        snap.wait_state(monitor, 300)
        monitor.call("cont")
    finally:
        monitor.file.close()
        monitor.sock.close()


def collect_log(guest, process, out, done):
    with (out / "app.log").open("w") as log:
        while not done.is_set():
            try:
                events = guest.rpc("logs.syslog", 15, process=process, seconds=1, max_lines=5000)
                for event in events.get("entries") or []:
                    print(dev.log_line(event), file=log, flush=True)
            except GuestError as e:
                print(e, file=log)
                return


def crashes(guest, process):
    return {(c["path"], c["mtime"]) for c in guest.rpc("logs.crashes")["crashes"] if c["process"] == process}


def run_script(path, out, name, result):
    with (out / f"{name}.log").open("wb") as log:
        p = subprocess.run([path], cwd=out, stdout=log, stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL)
    result["exit_code"] = p.returncode
    if p.returncode:
        result["error"] = f"{name} exited {p.returncode}; see {result['index']}/{name}.log"
    return p.returncode == 0


def exercise(args, guest, out, result):
    bundle, process = args.bundle, args.process
    done = threading.Event()
    logger = threading.Thread(target=collect_log, args=(guest, process, out, done), daemon=True)
    before = pid = None
    try:
        dev.install(guest, args.app)
        before = crashes(guest, process)
        logger.start()
        launched = guest.rpc("apps.launch", 180, bundle_id=bundle)
        pid = launched.get("pid")
        if not pid or launched.get("frontmost_verified") is False:
            raise GuestError(f"could not verify launch of {bundle}")
        run_script(args.checks, out, "checks", result)
    finally:
        signal.alarm(20)
        done.set()
        try:
            data = base64.b64decode(guest.rpc("screen.screenshot", 8)["data"], validate=True)
            (out / "final.jpg").write_bytes(data)
        finally:
            if before is not None:
                if not pid or not any(p.get("pid") == pid for p in dev.processes(guest)):
                    time.sleep(2)
                    result.setdefault("error", "app exited")
                for path, _ in crashes(guest, process) - before:
                    result.setdefault("error", "app crashed")
                    folder = out / "crashes"
                    folder.mkdir(exist_ok=True)
                    (folder / Path(path).name).write_bytes(guest.download(path))
                logger.join(timeout=3)


class Deadline(Exception):
    pass


def deadline(signum, frame):
    raise Deadline("worker timed out")


def phone(args, how, files, vm, out, result, start):
    cid = os.getpid() + 3
    result["cid"] = cid
    result["tb_size_mib"] = args.cache
    overlay(args.golden, files, vm)
    argv = how["argv"]
    for key in ("LOG", "GDB", "TRACE", "DFLAGS"):
        os.environ.pop(key, None)
    for key in ("GFX_PPI", "GFX_RES", "GFX_MODES", "GFX_ISOLATION", "VPHONE_TARGET_PAGE_BITS"):
        os.environ.pop(key, None)
        if key in how["env"]:
            os.environ[key] = how["env"][key]
    os.environ.update(MEM=argv[argv.index("-m") + 1], SMP=argv[argv.index("-smp") + 1].split(",")[0],
                      ACCEL="tcg", TB_SIZE=str(args.cache), WINDOW="0", GFX="1",
                      VSOCK="uds", VSOCK_DIR=str(vm), CID=str(cid),
                      REIMS_VGPU_CENSUS_DIR=str(out / "census"), LP_NUM_THREADS=os.getenv("LP_NUM_THREADS", "1"),
                      VPHONE_VM=str(vm), VPHONE_CID=str(cid), PATH=str(ROOT) + os.pathsep + os.environ["PATH"])
    with (out / "serial.log").open("wb") as log:
        qemu = subprocess.Popen([snap.RUN, vm, "-incoming", "defer", "-qmp",
                                 f"unix:{vm}/monitor,server=on,wait=off"],
                                stdin=subprocess.DEVNULL, stdout=log, stderr=subprocess.STDOUT)
    try:
        resume(qemu, args.golden, argv, vm)
        wait_socket(qemu, vm / f"{cid}.sock")
        guest = Guest(cid)
        guest.wait_ready(60)
        result["ready_seconds"] = round(time.monotonic() - start, 3)
        exercise(args, guest, out, result)
        if qemu.poll() is not None:
            raise GuestError("QEMU exited during checks")
    finally:
        qemu.kill()
        qemu.wait()


def worker(args, how, files, vm, index):
    os.setsid()
    signal.signal(signal.SIGALRM, deadline)
    signal.alarm(args.timeout)
    start = time.monotonic()
    out = args.output / str(index)
    out.mkdir()
    os.environ.update(VPHONE_BACKEND=args.backend, VPHONE_ARTIFACTS=str(out),
                      VPHONE_INDEX=str(index), VPHONE_COUNT=str(args.parallel))
    result = {"index": index}
    try:
        if args.backend == "linux":
            if run_script(args.app, out, "app", result):
                run_script(args.checks, out, "checks", result)
        else:
            phone(args, how, files, vm, out, result, start)
    except KeyboardInterrupt:
        result.update(exit_code=130, error="cancelled")
    except Deadline as e:
        result.update(exit_code=124, error=str(e))
    except (GuestError, OSError, ValueError, KeyError, subprocess.CalledProcessError) as e:
        result["error"] = str(e)
    finally:
        signal.alarm(0)
    if "error" in result and not result.get("exit_code"):
        result["exit_code"] = 1
    result["seconds"] = round(time.monotonic() - start, 3)
    (out / "result.json").write_text(json.dumps(result, indent=2) + "\n")


def reap(p):
    try:
        os.killpg(p.pid, signal.SIGKILL)
    except ProcessLookupError:
        pass
    if p.is_alive():
        p.kill()
    p.join()


def run_phones(args, how, files):
    ctx = multiprocessing.get_context("fork")
    jobs = []
    active = {}
    with tempfile.TemporaryDirectory(prefix="vp-") as tmp:
        if args.backend == "phone" and ("," in tmp or len(os.fsencode(tmp)) > 70):
            raise GuestError("set TMPDIR to a short path without commas, such as /tmp")
        try:
            for i in range(1, args.parallel + 1):
                p = ctx.Process(target=worker, args=(args, how, files, Path(tmp) / str(i), i))
                p.start()
                jobs.append(p)
                active[p.sentinel] = p
            end = time.monotonic() + args.timeout + 25
            while active:
                ready = wait(active, timeout=max(0, end - time.monotonic()))
                if not ready:
                    break
                for fd in ready:
                    reap(active.pop(fd))
        finally:
            for p in active.values():
                if p.is_alive():
                    p.terminate()
            for p in active.values():
                p.join(1)
                reap(p)
    results = []
    for i, p in enumerate(jobs, 1):
        if p.exitcode:
            results.append({"index": i, "exit_code": 1, "error": f"worker exited {p.exitcode}"})
        else:
            results.append(json.loads((args.output / str(i) / "result.json").read_bytes()))
    return results


def build(project, output):
    with (output / "build.log").open("wb") as log:
        subprocess.run(["xtool", "dev", "build", "--ipa"], cwd=project, stdout=log,
                       stderr=subprocess.STDOUT, check=True)
    ipas = list((project / "xtool").glob("*.ipa"))
    if len(ipas) != 1:
        raise GuestError("expected one xtool/*.ipa after building; pass an explicit IPA instead")
    return ipas[0]


def main():
    parser = argparse.ArgumentParser(prog="vphone test", description=__doc__)
    parser.add_argument("app", nargs="?", type=Path, help=".ipa file, xtool project directory or Linux executable")
    parser.add_argument("checks", nargs="?", type=Path, help="executable host script, run once per worker")
    parser.add_argument("--backend", choices=["phone", "linux"], default="phone")
    parser.add_argument("--demo", action="store_true", help="exercise the synthetic Linux example, not iOS")
    parser.add_argument("--golden", type=Path, default=os.environ.get("VPHONE_GOLDEN"),
                        help="VM/saves/NAME directory (or set VPHONE_GOLDEN)")
    parser.add_argument("--manifest", action="store_true", help="list the required private files and sizes, then exit")
    parser.add_argument("--parallel", type=int, default=1, help="number of simultaneous workers")
    parser.add_argument("--timeout", type=int, default=600, help="seconds per worker, excluding final diagnostics")
    parser.add_argument("--output", type=Path, help="new results directory (default: runs/test-...)")
    args = parser.parse_args()
    if args.demo:
        if args.app or args.checks:
            parser.error("--demo supplies both APP and CHECKS")
        args.backend = "linux"
        args.app = ROOT / "examples/headless/split.py"
        args.checks = ROOT / "examples/headless/checks.py"
        dev.note("Synthetic Linux demo: no iOS or VM")
    how = files = None
    if args.backend == "phone":
        if not args.golden:
            parser.error("provide --golden VM/saves/NAME or VPHONE_GOLDEN")
        args.golden = args.golden.resolve()
        files = inventory(args.golden)
        how = json.loads((args.golden / "how.json").read_bytes())
    elif args.manifest:
        parser.error("--manifest requires the phone backend")
    if args.manifest:
        print(json.dumps({"files": [{"path": str(p.relative_to(args.golden.parent.parent)),
                                    "bytes": p.stat().st_size, "allocated": p.stat().st_blocks * 512}
                                   for p in files], "guest_bytes": snap.memory_of(how["argv"])}, indent=2))
        return 0
    if not args.app or not args.checks or args.parallel < 1 or args.timeout < 1:
        parser.error("pass APP CHECKS and positive --parallel and --timeout values")
    args.checks = args.checks.resolve()
    if not args.checks.is_file() or not os.access(args.checks, os.X_OK):
        parser.error(f"checks must be executable: {args.checks}")
    started = time.monotonic()
    args.app = args.app.resolve()
    if args.backend == "phone":
        prepare(args, how)
    elif not args.app.is_file() or not os.access(args.app, os.X_OK):
        parser.error(f"Linux app must be executable: {args.app}")
    args.output = (args.output or Path("runs") / f"test-{time.time_ns()}").resolve()
    args.output.mkdir(parents=True)
    dev.note(f"results: {args.output}")
    if args.backend == "phone":
        if args.app.is_dir():
            args.app = build(args.app, args.output)
        info = dev.ipa_info(args.app)
        args.bundle = info["CFBundleIdentifier"]
        args.process = info["CFBundleExecutable"]
    phones = run_phones(args, how, files)
    summary = {"backend": args.backend, "demo": args.demo, "phones": phones,
               "seconds": round(time.monotonic() - started, 3)}
    (args.output / "summary.json").write_text(json.dumps(summary, indent=2) + "\n")
    for result in phones:
        print(f"{args.backend} {result['index']}: {result.get('error', 'passed')}")
    return int(any(result["exit_code"] for result in phones))


if __name__ == "__main__":
    os.umask(0o077)
    try:
        with snap.stop_signals_raise():
            sys.exit(main())
    except KeyboardInterrupt:
        sys.exit(130)
    except (GuestError, OSError, ValueError, KeyError, subprocess.CalledProcessError) as error:
        sys.exit(f"vphone test: {error}")
