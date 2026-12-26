import subprocess
import time
from contextlib import contextmanager
from pathlib import Path

from vm import RAM_MB, WINDOW_MB, machine

METHODS = ("raw-anon", "anon", "raw", "zstd", "cow")
ZSTD = "exec:exec zstd -q -dc state.zst"
BASE = "memory-backend-file,mem-path=base"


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


def seal():
    subprocess.run(["fallocate", "--dig-holes", "base"], check=True)
    files = [Path("base"), Path("devices")]
    for path in files:
        path.chmod(0o400)
    return files


@contextmanager
def worker(method, *, virtio_serial=False):
    started = time.monotonic()
    anonymous = method in ("anon", "raw-anon")
    options = {"ram": "memory-backend-ram"} if anonymous else {}
    if method == "cow":
        options["ram"] = f"{BASE},share=off,readonly=on,rom=off"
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
        yield vm, main, vm.bank(WINDOW_MB), private, (launched - started, restored - launched)
