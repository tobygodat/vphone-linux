#!/usr/bin/env python3
"""A QMP and vphoned peer for test_vphone_drunner, with no guest image."""
import base64
import ctypes
import http.server
import json
import os
from pathlib import Path
import shlex
import socket
import subprocess
import sys
import threading
import time


if "RECORD_VM" in os.environ:
    Path(os.environ["RECORD_VM"]).write_text(json.dumps({"argv": sys.argv, "env": {
        "SMP": "2", "MEM": "128M", "GFX": "1", "WINDOW": "1", "VSOCK": "uds",
        "QEMU": "/old/host/qemu", "VK_DRIVER_FILES": "/old/host/nvidia.json",
        "LP_NUM_THREADS": "32"}}))
    sys.exit()

ctypes.CDLL(None).prctl(15, b"qemu-system-aar", 0, 0, 0)
vm = Path(sys.argv[sys.argv.index("-bios") + 1]).parent
cid = os.environ["CID"]
assert sys.argv[sys.argv.index("-incoming") + 1] == "defer"
assert os.environ["REIMS_VGPU_WINDOW"] == "0" and os.environ["LP_NUM_THREADS"] == "1"
assert "lvp_icd" in os.environ["VK_DRIVER_FILES"]
assert f"file={vm}/Disk.img,if=pflash,format=raw,readonly=on,file.locking=off" in sys.argv
assert f"file={vm}/Disk.qcow2,if=none,id=root-pci,format=qcow2" in sys.argv
assert not any(flag in sys.argv for flag in ("-netdev", "-gdb"))
disk = vm / "Disk.qcow2"
info = json.loads(subprocess.check_output(["qemu-img", "info", "--output=json", disk]))
assert Path(info["full-backing-filename"]).samefile(vm / "Disk.img")
subprocess.run(["qemu-io", "-f", "qcow2", "-c", "write -P 7 0 512", disk], check=True)
(vm / "nvram.bin").write_text("changed")
print(f"{vm} {cid} {os.getpid()}", flush=True)
installed = launched = False


class Guest(http.server.BaseHTTPRequestHandler):
    def handle(self):
        assert self.rfile.readline() == b"CONNECT 1339\n"
        self.wfile.write(b"OK 42\n")
        super().handle()

    def reply(self, obj):
        data = json.dumps(obj).encode()
        self.send_response(200)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        assert self.path == "/v1/health"
        self.reply({"status": "ok"})

    def do_PUT(self):
        global installed
        installed = self.rfile.read(int(self.headers["Content-Length"])).startswith(b"PK")
        self.reply({})

    def do_POST(self):
        global launched
        request = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        method, params = request["method"], request["params"]
        if method == "apps.install":
            assert installed and params["path"].endswith(".ipa")
            result = {}
        elif method == "apps.launch":
            assert installed and params["bundle_id"] == "org.example.App"
            launched = True
            result = {"pid": 41, "frontmost_verified": True}
        elif method == "processes.list":
            result = {"processes": [{"pid": 41}]}
        elif method == "logs.syslog":
            assert params["process"] == "App"
            time.sleep(0.1)
            result = {"entries": [{"message": "app log"}]}
        elif method == "logs.crashes":
            reports = ["old"]
            if launched and os.environ.get("APP_CRASH"):
                reports.append("new")
            result = {"crashes": [{"process": "App", "name": n + ".ips", "path": "/" + n + ".ips",
                                   "mtime": 1} for n in reports]}
        elif method == "files.read":
            assert params["path"] == "/new.ips"
            result = {"content": base64.b64encode(b"report").decode()}
        elif method == "screen.screenshot":
            result = {"data": base64.b64encode(b"shot-" + cid.encode()).decode()}
        elif method == "ui.wait":
            assert launched and params["text"] == "Welcome"
            result = {"ok": True}
        else:
            return self.reply({"error": {"message": f"Unknown method {method}"}})
        self.reply({"result": result})


def listen(path):
    sock = socket.socket(socket.AF_UNIX)
    sock.bind(str(path))
    sock.listen()
    return sock


qmp = listen(sys.argv[sys.argv.index("-qmp") + 1].split(",")[0].removeprefix("unix:"))
sock, _ = qmp.accept()
sock.sendall(b'{"QMP":{}}\n')
migrated = False
for line in sock.makefile("r"):
    req = json.loads(line)
    if req["execute"] == "migrate-incoming":
        cmd = shlex.split(req["arguments"]["uri"].removeprefix("exec:exec "))
        assert cmd[:3] == ["zstd", "-q", "-dc"] and len(cmd) == 4
        assert subprocess.check_output(cmd) == b"fake state"
        migrated = True
    if req["execute"] == "cont":
        assert migrated
    sock.sendall(b'{"return":{"status":"completed"}}\n')
    if req["execute"] == "cont":
        break
server = listen(Path(os.environ["VSOCK_DIR"]) / f"{cid}.sock")
while True:
    conn, _ = server.accept()
    threading.Thread(target=Guest, args=(conn, ("localhost", 1339), None), daemon=True).start()
