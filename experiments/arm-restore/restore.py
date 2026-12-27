import subprocess
import time
from contextlib import contextmanager
from pathlib import Path

from vm import RAM_MB, WINDOW_MB, machine

METHODS = ("raw-anon", "anon", "raw", "zstd", "cow")
ZSTD = "exec:exec zstd -q -dc state.zst"
BASE = "memory-backend-file,mem-path=base"
WINDOW = "memory-backend-file,mem-path=window"
PRIVATE = "share=off,readonly=on,rom=off"


def prepare(methods):
    if "cow" not in methods:
        return []
    with machine(ram=f"{BASE},share=on") as vm:
        vm.incoming(ZSTD)
        save_devices(vm)
    return seal()


def save_devices(vm):
    vm.ignore_ram()
    vm.save("file:devices")


def seal(*, private_window=False):
    files = [Path("base")]
    if private_window:
        files.append(Path("window"))
    for path in files:
        subprocess.run(["fallocate", "--dig-holes", path], check=True)
    files.append(Path("devices"))
    for path in files:
        path.chmod(0o400)
    return files


@contextmanager
def worker(method, *, virtio_serial=False, private_window=False):
    started = time.monotonic()
    anonymous = method in ("anon", "raw-anon")
    options = {"ram": "memory-backend-ram"} if anonymous else {}
    if method == "cow":
        options["ram"] = f"{BASE},{PRIVATE}"
        if private_window:
            options["window"] = f"{WINDOW},{PRIVATE}"
    elif private_window:
        raise ValueError("A private window requires a cow snapshot")
    with machine(virtio_serial=virtio_serial, **options) as vm:
        launched = time.monotonic()
        if method == "cow":
            vm.ignore_ram()
            vm.incoming("file:devices")
            main = Path("base")
        else:
            vm.incoming("file:state" if method.startswith("raw") else ZSTD)
            main = None if anonymous else vm.bank(RAM_MB)
        restored = time.monotonic()
        vm.command("cont")
        private = anonymous or method == "cow"
        window = None if private_window else vm.bank(WINDOW_MB)
        yield vm, main, window, private, (launched - started, restored - launched)
