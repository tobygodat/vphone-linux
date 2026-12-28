import contextlib
import json
import os
import signal
import socket
import subprocess
import sys
import tempfile
import time
from pathlib import Path

RAM_MB = 256
WINDOW_MB = 16
BASE = 0x40000000
MEMFD = "memory-backend-memfd,share=on,seal=on"


def build():
    Path("proc").mkdir()
    subprocess.run(["aarch64-linux-gnu-gcc", "-Wall", "-Wextra", "-Werror", "-O2",
                    "-static", "-s", Path(__file__).with_name("catalog.c").resolve(),
                    "-o", "init"], check=True)
    with open("root.cpio", "wb") as archive:
        subprocess.run(["cpio", "--quiet", "-o", "-H", "newc"], check=True,
                       input=b"init\nproc\n", stdout=archive)


class Guest:
    def __init__(self, proc, monitor, console):
        self.proc = proc
        self.monitor = monitor
        self.console = console

    def command(self, name, **arguments):
        self.monitor.write(json.dumps({"execute": name, "arguments": arguments}).encode() + b"\n")
        self.monitor.flush()
        while True:
            response = json.loads(self.monitor.readline())
            if "error" in response:
                raise RuntimeError(f"{name}: {response['error']}")
            if "return" in response:
                return response["return"]

    def ignore_ram(self):
        self.command("migrate-set-capabilities", capabilities=[
            {"capability": "x-ignore-shared", "state": True}])

    def save(self, uri):
        self.command("migrate-set-parameters", **{"max-bandwidth": 1 << 40})
        self.command("migrate", uri=uri)
        deadline = time.monotonic() + 30
        while True:
            info = self.command("query-migrate")
            if info["status"] == "completed":
                return info["ram"]["transferred"]
            if info["status"] in ("failed", "cancelled") or time.monotonic() > deadline:
                raise RuntimeError(info)
            time.sleep(0.002)

    def incoming(self, uri):
        self.command("migrate-incoming", uri=uri)
        deadline = time.monotonic() + 30
        while True:
            state = self.command("query-status")["status"]
            if state == "paused":
                return
            if state != "inmigrate" or time.monotonic() > deadline:
                raise RuntimeError((state, self.command("query-migrate")))
            time.sleep(0.001)

    def send(self, request):
        self.console.write((request + "\n").encode())
        self.console.flush()

    def bank(self, size):
        for fd in Path(f"/proc/{self.proc.pid}/fd").iterdir():
            try:
                if (str(fd.readlink()).startswith("/memfd:memory-backend-memfd")
                        and fd.stat().st_size == size << 20):
                    return fd
            except FileNotFoundError:
                continue
        raise RuntimeError(f"missing {size} MiB worker memfd")

    def receive(self, tag):
        data = self.console.readline(1024)
        if not data.startswith((tag + " ").encode()) and data != (tag + "\n").encode():
            raise RuntimeError(f"expected {tag}, got {data!r}")
        return tuple(map(int, data.split()[1:]))


@contextlib.contextmanager
def guest_console():
    with tempfile.NamedTemporaryFile(dir=".") as log:
        try:
            yield log.name
        except (OSError, RuntimeError, ValueError):
            size = log.seek(0, os.SEEK_END)
            if size:
                log.seek(max(0, size - 6000))
                print("Arm guest console:", log.read().decode(errors="replace"), sep="\n", file=sys.stderr)
            raise


@contextlib.contextmanager
def machine(*, boot=False, ram=MEMFD, window=MEMFD, virtio_serial=False):
    with contextlib.ExitStack() as stack:
        monitor, child = map(stack.enter_context, socket.socketpair())
        serial, channel = map(stack.enter_context, socket.socketpair())
        args = [
            "qemu-system-aarch64", "-machine", "virt", "-cpu", "cortex-a72",
            "-accel", "tcg,tb-size=32", "-smp", "1", "-m", str(RAM_MB + WINDOW_MB),
            "-object", f"{ram},id=main,size={RAM_MB}M",
            "-object", f"{window},id=box,size={WINDOW_MB}M",
            "-numa", "node,nodeid=0,cpus=0,memdev=main", "-numa", "node,nodeid=1,memdev=box",
            "-nodefaults", "-no-reboot", "-display", "none", "-nic", "none",
            "-chardev", f"socket,id=qmp,fd={child.fileno()}", "-mon", "chardev=qmp,mode=control",
            "-chardev", f"socket,id=channel,fd={channel.fileno()}",
        ]
        if virtio_serial:
            log = stack.enter_context(guest_console())
            args.extend(["-serial", f"file:{log}"])
            args.extend(["-device", "virtio-serial-pci,max_ports=2",
                         "-device", "virtserialport,nr=1,chardev=channel"])
        else:
            args.extend(["-serial", "chardev:channel"])
        if boot:
            messages = "rootfstype=ramfs loglevel=7" if virtio_serial else "quiet loglevel=0"
            args.extend(["-kernel", "/Image", "-initrd", "root.cpio", "-append",
                         f"console=ttyAMA0 {messages} panic=1"])
        else:
            args.extend(["-S", "-incoming", "defer"])
        proc = subprocess.Popen(args, pass_fds=(child.fileno(), channel.fileno()),
                                stdin=subprocess.DEVNULL, start_new_session=True)
        child.close()
        channel.close()
        monitor.settimeout(30)
        serial.settimeout(30)
        try:
            control = stack.enter_context(monitor.makefile("rwb"))
            console = stack.enter_context(serial.makefile("rwb"))
            guest = Guest(proc, control, console)
            if "QMP" not in json.loads(control.readline()):
                raise RuntimeError("QMP greeting missing")
            guest.command("qmp_capabilities")
            yield guest
            guest.command("quit")
            if proc.wait(timeout=5):
                raise RuntimeError(f"QEMU exited {proc.returncode}")
        finally:
            if proc.poll() is None:
                os.killpg(proc.pid, signal.SIGKILL)
                proc.wait()
