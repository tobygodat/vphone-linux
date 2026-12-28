"""Show many live Swift apps in one local page, and drive each of them there."""

import argparse
import hashlib
import json
import marshal
import os
import re
import runpy
import select
import signal
import subprocess
import sys
import threading
import time
from collections import OrderedDict
from concurrent.futures import ThreadPoolExecutor
from contextlib import ExitStack, suppress
from http.server import ThreadingHTTPServer
from pathlib import Path

from live_pool import compact_pool
from render import app_fonts, render

HERE = Path(__file__).resolve().parent
RUN = runpy.run_path(str(HERE / "run"))
PREVIEW = runpy.run_path(str(HERE / "preview"))
MAX_SESSIONS = 256
BAD_REPLY = (OSError, ValueError, KeyError, TypeError, IndexError, RecursionError, EOFError)
SCREENS = re.compile(r"/screens/(\d{1,3}(?:,\d{1,3})*)")
ASSETS = {
    "/": ("recorder/grid.html", "text/html"),
    "/grid.css": ("recorder/grid.css", "text/css"),
    "/grid.js": ("recorder/grid.js", "text/javascript"),
    "/screen.js": ("recorder/screen.js", "text/javascript"),
    "/Inter.woff2": ("font/Inter.woff2", "font/woff2"),
}


class Drawings:
    """Draw a screen when a page asks for it, and only once for all the sessions that show it."""

    limit = 8 * 1024 * 1024

    def __init__(self):
        self.lock = threading.Lock()
        self.saved = OrderedDict()
        self.size = 0

    def draw(self, app, tree):
        key = hashlib.sha256(b"%d " % app.number + tree).hexdigest()[:24]
        with self.lock:
            if key in self.saved:
                self.saved.move_to_end(key)
                return key, self.saved[key]
            nodes = marshal.loads(tree)
            drawing = {"items": RUN["screen"](nodes), "svg": render(nodes, phone=True, typefaces=app.typefaces)}
            data = json.dumps(drawing, separators=(",", ":")).encode()
            self.saved[key] = data
            self.size += len(data)
            while self.size > self.limit and len(self.saved) > 1:
                self.size -= len(self.saved.popitem(last=False)[1])
            return key, data


class App:
    def __init__(self, number, name):
        self.number = number
        self.name = name
        self.path = self.error = self.launch = None
        self.lock = threading.Lock()

    def start(self, stack, timeout, count):
        self.assets = self.path.resolve().parent / "vphone-assets"
        self.typefaces = app_fonts(self.assets)
        self.launch = stack.enter_context(compact_pool(self.path, timeout, count, log=True))


class Session:
    """One tile: a live app, or what is left of it."""

    def __init__(self, grid, number, app):
        self.grid = grid
        self.number = number
        self.app = app
        self.state = "failed" if app.error else "starting"
        self.error = app.error
        self.revision = 0
        self.change = 0
        self.count = 0
        self.tree = None
        self.process = None
        self.stopping = False
        self.lock = threading.RLock()
        self.resources = ExitStack()

    def start(self):
        with self.lock:
            if self.stopping or self.app.error:
                return
            try:
                with self.app.lock:
                    self.process, self.send, self.receive = self.resources.enter_context(self.app.launch(self.number))
                if self.stopping:
                    raise EOFError
                os.set_blocking(self.send.fileno(), False)
                self.exchange(b"")
            except BAD_REPLY as error:
                self.fail(error)

    def exchange(self, pending):
        """Send one step and wait for its screen. The caller holds the lock."""
        limit = time.monotonic() + self.grid.timeout
        line = bytearray()
        while not line.endswith(b"\n"):
            remaining = limit - time.monotonic()
            if remaining <= 0:
                raise ValueError(f"Timed out after {self.grid.timeout}s")
            poll = select.poll()
            poll.register(self.receive, select.POLLIN)
            if pending:
                poll.register(self.send, select.POLLOUT)
            events = dict(poll.poll(remaining * 1000))
            if self.receive.fileno() in events:
                chunk = os.read(self.receive.fileno(), 65536)
                if not chunk:
                    raise EOFError
                line += chunk
            elif events:
                pending = pending[os.write(self.send.fileno(), pending):]
        trace = json.loads(line)
        reply, trees = RUN["describe"](trace, self.count, [])
        if b'"file":"' in line:
            PREVIEW["collect_images"](Path(self.process.folder))
        self.tree = marshal.dumps(trees[-1], 2)
        self.revision += 1
        if reply["ok"]:
            self.update("running")
        else:
            self.fail(f"Step {self.count}: {reply['error']}")

    def step(self, revision, step):
        """Run one step on the screen that the page showed. Return why it did not run, if so."""
        with self.lock:
            if self.state != "running":
                return "This session is not running."
            if revision != self.revision:
                return "The screen changed. Check it and try again."
            self.count += 1
            try:
                self.exchange(json.dumps(step, ensure_ascii=False).encode() + b"\n")
            except BAD_REPLY as error:
                self.fail(error)

    def fail(self, error):
        """End the session and keep its last screen. An app that ended by itself says why."""
        code, log = self.end()
        if self.stopping:
            return self.update("stopped")
        if isinstance(error, (EOFError, BrokenPipeError)):
            error = "The app ended." if code is None else f"The app exited with status {code}."
            if code and code < 0:
                error = f"The app crashed ({signal.Signals(-code).name})."
            error = "\n".join(filter(None, (error, log)))
        self.update("failed", str(error)[:4096])

    def end(self):
        """Stop the app if it still runs. Return its status and what it last wrote to stderr."""
        process, self.process = self.process, None
        code, log = None, ""
        if not process:
            return code, log
        with self.app.lock:
            with suppress(OSError, ValueError):
                code = process.wait()
            with suppress(OSError), open(f"{process.folder}/app.log", "rb") as file:
                file.seek(max(0, os.fstat(file.fileno()).st_size - 2048))
                log = file.read().decode(errors="replace").strip()
            with suppress(OSError, ValueError):
                self.resources.close()
        return code, log

    def stop(self):
        """Works during a step too: the app dies, and the thread that waits for its reply ends the session."""
        self.stopping = True
        if process := self.process:
            with suppress(ProcessLookupError):
                os.kill(process.pid, signal.SIGKILL)
        with self.lock:
            self.end()
            if self.state in ("starting", "running"):
                self.update("stopped")

    def update(self, state, error=None):
        self.state, self.error = state, error
        with self.grid.changed:
            self.grid.change += 1
            self.change = self.grid.change
            self.grid.changed.notify_all()

    def summary(self):
        return {"session": self.number, "change": self.change, "revision": self.revision, "state": self.state, "error": self.error}

    def memory(self):
        """Measured KiB of this app, counting its share of the pages that it has in common with others."""
        process = self.process
        if not process or self.state != "running":
            return None
        size = pss(process.pid)
        if size is None and self.lock.acquire(blocking=False):
            try:
                if self.process is process:
                    self.fail(EOFError())
            finally:
                self.lock.release()
        return size


def pss(pid):
    with suppress(OSError), open(f"/proc/{pid}/smaps_rollup") as file:
        for line in file:
            if line.startswith("Pss:"):
                return int(line.split()[1])


class Grid:
    def __init__(self, apps, count, timeout):
        self.timeout = timeout
        self.apps = apps
        self.drawings = Drawings()
        self.changed = threading.Condition()
        self.change = 0
        self.closing = False
        share, extra = divmod(count, len(apps))
        owners = [app for i, app in enumerate(apps) for _ in range(share + (i < extra))]
        self.sessions = {number: Session(self, number, app) for number, app in enumerate(owners, 1)}

    def memory(self):
        sizes = {number: session.memory() for number, session in self.sessions.items()}
        launchers = sum(pss(app.launch.pid) or 0 for app in self.apps if app.launch)
        return {"sessions": sizes, "launchers": launchers, "server": pss(os.getpid())}

    def screens(self, numbers):
        """The state of these sessions, and each different drawing once, as JSON."""
        states, drawings = [], {}
        for number in numbers:
            session = self.sessions[number]
            # The revision is read before the tree, so a step in between only makes the page ask once more.
            state, tree = session.summary(), session.tree
            if tree:
                state["drawing"], data = self.drawings.draw(session.app, tree)
                drawings[state["drawing"]] = data
            states.append(state)
        body = b",".join(b'"%s":%s' % (key.encode(), data) for key, data in drawings.items())
        return b'{"sessions":%s,"drawings":{%s}}' % (json.dumps(states).encode(), body)

    def close(self):
        self.closing = True
        for session in self.sessions.values():
            session.stop()


class Page(PREVIEW["Preview"]):
    def refuse(self, status, error):
        self.reply(status, {"error": error})

    def send_json(self, body):
        self.headers_for(200, "application/json", len(body))
        self.wfile.write(body)

    def do_GET(self):
        grid = self.server.grid
        if not self.local():
            return self.refuse(403, "Use the printed loopback URL.")
        if self.path in self.server.assets:
            return self.reply(200, *self.server.assets[self.path])
        if not self.same_origin():
            return self.refuse(403, "Only same-origin requests are allowed.")
        if self.path == "/sessions":
            return self.reply(200, [dict(s.summary(), app=s.app.name) for s in grid.sessions.values()])
        if self.path == "/memory":
            return self.reply(200, grid.memory())
        if self.path == "/events":
            return self.events(grid)
        if match := SCREENS.fullmatch(self.path):
            numbers = {int(number) for number in match[1].split(",")}
            if numbers <= grid.sessions.keys():
                return self.send_json(grid.screens(numbers))
        if image := PREVIEW["IMAGE_PATH"].fullmatch(self.path):
            files = (app.assets / image[1] for app in grid.apps if app.path)
            data = next((file.read_bytes() for file in files if file.is_file()), PREVIEW["MADE"].get(image[1]))
            if data:
                return self.reply(200, data, PREVIEW["IMAGE_TYPES"][image[2]])
        self.refuse(404, "Not found.")

    def events(self, grid):
        self.headers_for(200, "text/event-stream")
        seen = -1
        while not grid.closing:
            with grid.changed:
                grid.changed.wait_for(lambda: grid.change > seen or grid.closing, 1)
                now = grid.change
            if now > seen:
                rows = [s.summary() for s in grid.sessions.values() if s.change > seen]
                self.wfile.write(f"data: {json.dumps(rows, separators=(',', ':'))}\n\n".encode())
                seen = now
            if select.select([self.connection], [], [], 0)[0]:
                return

    def do_POST(self):
        body = self.posted(("/step", "/stop"))
        if body is None:
            return
        grid = self.server.grid
        number = body.get("session") if isinstance(body, dict) else None
        if type(number) is not int or number not in grid.sessions:
            return self.refuse(400, "Expected an existing session number.")
        session = grid.sessions[number]
        if self.path == "/stop":
            session.stop()
        else:
            try:
                PREVIEW["validate"]([body.get("step")])
            except (ValueError, RecursionError) as error:
                return self.refuse(400, str(error))
            if problem := session.step(body.get("revision"), body["step"]):
                return self.refuse(409, problem)
        self.send_json(grid.screens([number]))


def swift_files(path):
    """One app: a Swift file, a folder of them, or an Xcode project."""
    if not path.is_dir() or path.suffix == ".xcodeproj":
        return [path]
    files = sorted(path.rglob("*.swift"))
    if not files:
        raise ValueError(f"No Swift files in {path}")
    return files


def build_apps(args):
    from vphone_swift import build, resolve_sources

    apps = []
    for path in args.sources:
        app = App(len(apps) + 1, args.view or path.resolve().stem)
        apps.append(app)
        options = argparse.Namespace(**vars(args))
        print(f"Building {app.name}…", file=sys.stderr)
        try:
            options.sources = swift_files(path)
            resolve_sources(options)
            app.path = build(options, RUN, portable=True)
        except (OSError, ValueError, RuntimeError, subprocess.SubprocessError) as error:
            print(f"{path}: {error}", file=sys.stderr)
            app.error = PREVIEW["diagnostic"](error)
    if not any(app.path for app in apps):
        raise ValueError("No app compiled. Each source is one app, so pass a folder for an app with several files.")
    return apps


def options(arguments):
    from vphone_swift import HOST, dark_option, source_options

    parser = argparse.ArgumentParser(
        prog="vphone swift grid", description=__doc__, allow_abbrev=False,
        epilog="Each source is one app: a Swift file, a folder of Swift files or an .xcodeproj. "
               "The other options apply to every app. Use only trusted apps.",
    )
    source_options(parser)
    parser.add_argument("--demo", action="store_true", help="show the Market app")
    parser.add_argument("--sessions", type=int, metavar="N",
                        help=f"live sessions in total, up to {MAX_SESSIONS} (default 8, or one per app if that is more)")
    parser.add_argument("--port", type=int, default=0, help="loopback port (default: choose a free port)")
    parser.add_argument("--timeout", type=int, default=10, help="seconds per step, and for the start (default 10)")
    dark_option(parser)
    args = parser.parse_args(arguments)
    if args.demo:
        if args.sources or args.view:
            parser.error("--demo supplies the app")
        args.sources = [HOST / "examples/Market.swift"]
    if not args.sources:
        parser.error("pass one source per app, or --demo")
    if args.sessions is None:
        args.sessions = max(8, len(args.sources))
    if not len(args.sources) <= args.sessions <= MAX_SESSIONS:
        parser.error(f"use --sessions from {len(args.sources)} (one per app) to {MAX_SESSIONS}")
    if not 0 <= args.port <= 65535 or not 1 <= args.timeout <= 86400:
        parser.error("use a port from 0 to 65535 and a timeout of 1 to 86400 seconds")
    return args


def serve(args):
    apps = build_apps(args)
    with (
        ExitStack() as stack,
        ThreadingHTTPServer(("127.0.0.1", args.port), Page) as server,
        ThreadPoolExecutor(min(8, args.sessions)) as pool,
    ):
        server.daemon_threads = True
        server.host = f"127.0.0.1:{server.server_port}"
        server.assets = {url: ((HERE / file).read_bytes(), mime) for url, (file, mime) in ASSETS.items()}
        for app in apps:
            if app.path:
                app.start(stack, args.timeout, args.sessions)
        grid = server.grid = Grid(apps, args.sessions, args.timeout)
        try:
            for session in grid.sessions.values():
                pool.submit(session.start)
            print(f"http://{server.host}/", flush=True)
            print(f"{args.sessions} live sessions. Press Ctrl+C to stop.", file=sys.stderr)
            server.serve_forever()
        finally:
            grid.close()


def main(arguments):
    from vphone_swift import choose_scheme

    def stop(signum, frame):
        raise SystemExit(128 + signum)

    args = options(arguments)
    choose_scheme(args)
    for sig in (signal.SIGTERM, signal.SIGHUP):
        signal.signal(sig, stop)
    try:
        serve(args)
    except KeyboardInterrupt:
        return 0
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        print(f"vphone swift grid: {error}", file=sys.stderr)
        return 2
