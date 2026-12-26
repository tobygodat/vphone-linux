#!/usr/bin/env python3
"""Realize a paused vresearch101 machine with disposable zero-filled inputs."""

import json
from pathlib import Path
import subprocess
import sys
import tempfile


def smoke(qemu):
    machines = subprocess.check_output([qemu, "-M", "help"], text=True, timeout=15)
    if not any(line.startswith("vresearch101 ") for line in machines.splitlines()):
        raise SystemExit("missing vresearch101 machine")
    devices = subprocess.check_output([qemu, "-device", "help"], text=True, timeout=15)
    for name in ("virtio-vsock-uds-pci", "virtio-net-pci", "usb-touchscreen"):
        if f'"{name}"' not in devices:
            raise SystemExit(f"missing {name}")
    subprocess.run([qemu, "-device", "apple-gfx-mmio,help"], check=True,
                   stdout=subprocess.DEVNULL, timeout=15)
    commands = ["qmp_capabilities", "query-status", "quit"]
    with tempfile.TemporaryDirectory() as folder:
        for name in ("blank", "aux", "root"):
            with open(Path(folder) / name, "wb") as f:
                f.truncate(1 << 20)
        result = subprocess.run(
            [qemu, "-M", "vresearch101", "-accel", "tcg", "-m", "512M", "-smp", "1",
             "-nodefaults", "-display", "none", "-S", "-bios", "blank",
             "-drive", "if=pflash,format=raw,file=aux",
             "-drive", "if=pflash,format=raw,file=root",
             "-qmp", "stdio"],
            cwd=folder, check=True, text=True, stdout=subprocess.PIPE, timeout=30,
            input="".join(json.dumps({"execute": cmd, "id": cmd}) + "\n" for cmd in commands),
        )
    replies = [json.loads(line) for line in result.stdout.splitlines()]
    answers = {r["id"]: r["return"] for r in replies if "return" in r}
    if list(answers) != commands or answers["query-status"]["status"] != "prelaunch":
        raise SystemExit(f"unexpected QMP replies: {replies}")
    print("vresearch101: prelaunch, QMP quit OK")


if __name__ == "__main__":
    smoke(Path(sys.argv[1] if len(sys.argv) > 1 else "qemu/build/qemu-system-aarch64").resolve())
