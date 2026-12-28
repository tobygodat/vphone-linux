"""Run an app once and print the user instructions and the peak memory it took.

usage: measure.py APP < STEPS

Instructions hardly depend on what else the machine does. This is a program of its own because the kernel counts the memory
of the process that starts the app as the app's, so that process has to be small."""

import ctypes
import json
import os
import platform
import struct
import subprocess
import sys


def counters():
    """One counter for each kind of core. They start when a child starts a program, and add up its threads and children."""
    call = {"x86_64": 298, "aarch64": 241}[platform.machine()]
    libc = ctypes.CDLL(None, use_errno=True)
    kinds = []
    for name in ("cpu_core", "cpu_atom"):
        try:
            with open(f"/sys/bus/event_source/devices/{name}/type") as file:
                kinds.append(int(file.read()) << 32)
        except OSError:
            pass
    found = []
    for kind in kinds or [0]:
        event = bytearray(128)
        struct.pack_into("IIQ", event, 0, 0, len(event), kind | 1)  # PERF_COUNT_HW_INSTRUCTIONS
        struct.pack_into("Q", event, 40, 1 | 1 << 1 | 1 << 5 | 1 << 6 | 1 << 12)  # disabled, inherit, no kernel, no hypervisor, on exec
        file = libc.syscall(call, (ctypes.c_char * len(event)).from_buffer(event), 0, -1, -1, 8)
        if file < 0:
            sys.exit(f"cannot count instructions: {os.strerror(ctypes.get_errno())}")
        found.append(file)
    return found


if __name__ == "__main__":
    files = counters()
    app = subprocess.Popen(sys.argv[1:], stdout=subprocess.DEVNULL)
    _, status, usage = os.wait4(app.pid, 0)
    app.returncode = os.waitstatus_to_exitcode(status)
    count = sum(struct.unpack("Q", os.read(file, 8))[0] for file in files)
    print(json.dumps({"status": app.returncode, "instructions": count, "memory": usage.ru_maxrss * 1024}))
