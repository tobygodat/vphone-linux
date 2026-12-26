#!/usr/bin/env python3
"""Run the prepared app on a private 320x480 software display."""

import os
import secrets
import shutil
import signal
import socket
import struct
import subprocess
import tempfile
import time
from contextlib import closing, contextmanager
from pathlib import Path

from PIL import Image
from Xlib import X, display, protocol
from Xlib.ext import xtest

BUILD = Path(__file__).resolve().parent / ".build"
HLE = BUILD / "touchHLE"
OUT = Path(os.environ["VPHONE_ARTIFACTS"])


@contextmanager
def child(*argv, **kwargs):
    with subprocess.Popen(argv, **kwargs) as p:
        try:
            yield p
        finally:
            if p.poll() is None:
                p.terminate()
                try:
                    p.wait(2)
                except subprocess.TimeoutExpired:
                    p.kill()


def authorize(path, number, cookie):
    fields = socket.gethostname().encode(), number, b"MIT-MAGIC-COOKIE-1", cookie
    path.write_bytes(struct.pack(">H", 256) + b"".join(struct.pack(">H", len(f)) + f for f in fields))


@contextmanager
def screen(work):
    auth = work / "authority"
    cookie = secrets.token_bytes(16)
    authorize(auth, b"0", cookie)
    args = ["Xvfb", "-displayfd", "1", "-screen", "0", "320x480x24", "-nolisten", "tcp", "-auth", auth]
    with (OUT / "display.log").open("wb") as log, child(*args, stdout=subprocess.PIPE, stderr=log) as server:
        number = server.stdout.readline().strip()
        if not number.isdigit():
            raise RuntimeError("Xvfb did not allocate a display; see display.log")
        authorize(auth, number, cookie)
        os.environ.update(DISPLAY=f":{number.decode()}", XAUTHORITY=str(auth))
        with closing(display.Display()) as d:
            yield d


def tap(d, x, y):
    xtest.fake_input(d, X.MotionNotify, x=x, y=y)
    xtest.fake_input(d, X.ButtonPress, 1)
    d.sync()
    time.sleep(0.03)
    xtest.fake_input(d, X.ButtonRelease, 1)
    d.sync()


def capture(app, root, log, step, previous):
    while app.poll() is None:
        if log.exists() and log.read_bytes().count(b"Drip[0] Drip:") > step:
            raw = root.get_image(0, 0, 320, 480, X.ZPixmap, 0xFFFFFFFF)
            image = Image.frombytes("RGB", (320, 480), raw.data, "raw", "BGRX")
            if image.getpixel((24, 205)) == (255, 150, 98) and image != previous:
                return image
        time.sleep(0.005)
    raise RuntimeError(f"touchHLE exited early ({app.returncode}) at step {step}")


def run(work):
    for resource in ("touchHLE_fonts", "touchHLE_default_options.txt", "touchHLE_options.txt"):
        (work / resource).symlink_to(HLE / resource)
    os.environ.update(
        SDL_VIDEODRIVER="x11",
        SDL_MOUSE_FOCUS_CLICKTHROUGH="1",
        LIBGL_ALWAYS_SOFTWARE="1",
        ALSOFT_DRIVERS="null",
    )
    started = time.monotonic()
    log = work / "touchHLE_log.txt"
    with (
        screen(work) as d,
        child(HLE / "target/release/touchHLE", BUILD / "Drip.app", "--gles1=gles1_on_gl2", cwd=work) as app,
    ):
        root = d.screen().root
        before = capture(app, root, log, 0, None)
        print(f"First frame: {time.monotonic() - started:.4f} s on {os.environ['DISPLAY']}", flush=True)
        before.save(OUT / "before.png")
        increase = int(os.environ["VPHONE_INDEX"]) % 2
        minus, plus = (49, 312), (271, 312)
        reset = (267, 34)
        taps = [minus, reset, plus, (254, 424)] if increase else [plus, reset, minus, (66, 424)]
        frame = before
        for step, (x, y) in enumerate(taps, 1):
            tap(d, x, y)
            frame = capture(app, root, log, step, frame)
        frame.save(OUT / "after.png")
        window = next(w for w in root.query_tree().children if "Drip" in (w.get_wm_name() or ""))
        window.send_event(
            protocol.event.ClientMessage(
                window=window,
                client_type=d.intern_atom("WM_PROTOCOLS"),
                data=(32, [d.intern_atom("WM_DELETE_WINDOW"), 0, 0, 0, 0]),
            )
        )
        d.sync()
        if app.wait(5) != 0:
            raise RuntimeError(f"touchHLE failed ({app.returncode})")
    shutil.copyfile(log, OUT / "touchHLE.log")
    prefs = work / "touchHLE_sandbox/org.example.drip/Library/Preferences/org.example.drip.plist"
    shutil.copyfile(prefs, OUT / "preferences.plist")


def timeout(*_):
    raise TimeoutError("no completed Drip interaction within 30 s")


if __name__ == "__main__":
    if not (BUILD / "Drip.app/Drip").is_file():
        raise SystemExit("Run examples/Drip/demo --prepare before starting workers")
    signal.signal(signal.SIGALRM, timeout)
    signal.alarm(30)
    with tempfile.TemporaryDirectory() as tmp:
        run(Path(tmp))
