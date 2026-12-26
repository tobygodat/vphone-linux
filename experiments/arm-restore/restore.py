from contextlib import contextmanager
import time

from vm import RAM_MB, WINDOW_MB, machine

METHODS = ("raw-anon", "anon", "raw", "zstd")
ZSTD = "exec:exec zstd -q -dc state.zst"


def prepare(methods):
    return []


@contextmanager
def worker(method):
    started = time.monotonic()
    anonymous = method in ("anon", "raw-anon")
    options = {"ram": "memory-backend-ram"} if anonymous else {}
    with machine(**options) as vm:
        launched = time.monotonic()
        vm.incoming("file:state" if method.startswith("raw") else ZSTD)
        restored = time.monotonic()
        vm.command("cont")
        main = None if anonymous else vm.bank(RAM_MB)
        yield vm, main, vm.bank(WINDOW_MB), anonymous, (launched - started, restored - launched)
