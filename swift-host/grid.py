"""Show many live Swift apps in one local page, and drive each of them there."""

import argparse
import fcntl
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
from difflib import SequenceMatcher
from http.server import ThreadingHTTPServer
from pathlib import Path

from live_pool import compact_pool
from one_library import Unlinked
from render import app_fonts, render
from support import Support

HERE = Path(__file__).resolve().parent
RUN = runpy.run_path(str(HERE / "run"))
PREVIEW = runpy.run_path(str(HERE / "preview"))
MAX_SESSIONS = 256
BAD_REPLY = (OSError, ValueError, KeyError, TypeError, IndexError, RecursionError, EOFError)
SCREENS = re.compile(r"/screens/(\d{1,3}(?:,\d{1,3})*)")
STEPS = re.compile(r"/steps/(\d{1,3})")
FILM = re.compile(r"/film/(\d{1,3})/(\d{1,9})")
ASSETS = {
    "/": ("recorder/grid.html", "text/html"),
    "/grid.css": ("recorder/grid.css", "text/css"),
    "/grid.js": ("recorder/grid.js", "text/javascript"),
    "/screen.js": ("recorder/screen.js", "text/javascript"),
    "/film.js": ("recorder/film.js", "text/javascript"),
    "/Inter.woff2": ("font/Inter.woff2", "font/woff2"),
    "/SourceSerif.woff2": ("font/SourceSerif.woff2", "font/woff2"),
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


class Launcher:
    """Forks the sessions of one app, or of all apps that share a library. If it dies, the next session gets a new one."""

    def __init__(self, program, timeout, count):
        self.program, self.timeout, self.count = program, timeout, count
        self.lock = threading.Lock()
        self.resources = ExitStack()
        self.pool = None
        # Linux stops the launcher when the thread that started it ends, and a request's thread soon does.
        self.thread = ThreadPoolExecutor(1)

    def start(self):
        self.thread.submit(self.replace).result()

    def replace(self):
        if self.pool and self.pool.alive():
            return
        self.close()
        self.pool = self.resources.enter_context(compact_pool(
            self.program, self.timeout, self.count, log=True, VPHONE_PAGE="1", VPHONE_FILM="ask", LD_BIND_NOW=""))

    def launch(self, number, app=None):
        """The caller holds the lock."""
        self.start()
        return self.pool(number, app)

    def memory(self):
        pool = self.pool
        return pool and pss(pool.pid) or 0

    def close(self):
        self.pool = None
        with suppress(OSError, ValueError, subprocess.SubprocessError):
            self.resources.close()


class App:
    def __init__(self, number, name):
        self.number = number
        self.name = name
        self.path = self.error = self.launcher = None
        self.pooled = False

    def start(self, launcher, timeout, count):
        self.assets = self.path.resolve().parent / "vphone-assets"
        self.typefaces = app_fonts(self.assets)
        self.launcher = launcher if self.pooled else Launcher(self.path, timeout, count)
        self.launcher.start()

    def launch(self, number):
        return self.launcher.launch(number, self.path.resolve() if self.pooled else None)


class Session:
    """One tile: a live app, or what is left of it."""

    def __init__(self, grid, number, app):
        self.grid = grid
        self.number = number
        self.app = app
        self.state = "failed" if app.error else "starting" if app.path else "building"
        self.error = app.error
        self.revision = 0
        self.change = 0
        self.steps = []
        self.joined = 0
        self.tree = None
        self.film = None
        self.process = None
        self.stopping = False
        self.lock = threading.RLock()
        self.resources = ExitStack()

    def start(self):
        with self.lock:
            if self.stopping or self.grid.closing:
                return
            if self.app.error:
                return self.update("failed", self.app.error)
            self.steps, self.joined = [], 0
            self.update("starting")
            try:
                with self.app.launcher.lock:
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
        PREVIEW["renumber"](trace, self.joined)
        reply, trees = RUN["describe"](trace, len(self.steps), [])
        if b'"file":"' in line:
            PREVIEW["collect_images"](Path(self.process.folder), self.app.path)
        self.tree = marshal.dumps(trees[-1], 2)
        self.revision += 1
        # Drawing a movement takes much longer than a screen, so the page gets the screen first and then asks for this.
        self.film = trace["frames"][-1].get("film")
        if reply["ok"]:
            self.update("running")
        else:
            self.fail(f"Step {len(self.steps)}: {reply['error']}")

    def step(self, revision, step, film):
        """Run one step on the screen that the page showed. Return why it did not run, if so."""
        if self.grid.comparing:
            return "All apps are running the same steps. Wait for the result or stop the run."
        with self.lock:
            if self.state != "running":
                return "This session is not running."
            if revision != self.revision:
                return "The screen changed. Check it and try again."
            self.advance(step, film)

    def advance(self, step, film=False):
        with self.lock:
            if self.state != "running":
                return
            if whole := self.steps and RUN["joined"](self.steps[-1], step):
                self.steps[-1] = whole
                self.joined += 1
            else:
                self.steps.append(step)
            try:
                self.exchange(json.dumps(["film", *step] if film else step, ensure_ascii=False).encode() + b"\n")
            except BAD_REPLY as error:
                self.fail(error)

    def movement(self, revision):
        """The movement to this screen, once, for the page that made the step."""
        with self.lock:
            film = self.film if revision == self.revision else None
            if film:
                self.film = None
        if film:
            import motion

            return motion.film(film, phone=True, typefaces=self.app.typefaces)

    def open(self, steps=()):
        """Replace the app with a fresh one, and bring that to the screen after these steps."""
        self.stop()
        with self.lock:
            self.stopping = False
            self.start()
            for step in steps:
                self.advance(step)

    def fail(self, error):
        """End the session and keep its last screen. An app that ended by itself says why."""
        code, log = self.end()
        if self.stopping:
            return self.update("stopped")
        if isinstance(error, (EOFError, BrokenPipeError)):
            error = f"The app exited with status {code}."
            if code is None:
                error = "The program that starts the apps stopped, and this app with it. Restart the app to go on."
            elif code < 0:
                error = f"The app crashed ({signal.Signals(-code).name})."
            error = "\n".join(filter(None, (error, log)))
        self.update("failed", str(error)[:4096])

    def end(self):
        """Stop the app if it still runs. Return its status and what it last wrote to stderr."""
        process, self.process = self.process, None
        code, log = None, ""
        if not process:
            return code, log
        with self.app.launcher.lock:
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
        if self.state == "building":
            return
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
        return {"session": self.number, "change": self.change, "revision": self.revision, "state": self.state,
                "error": self.error, "step": len(self.steps)}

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


def differences(usual, other):
    """What one screen says instead of another, as a short text."""
    def lines(drawing):
        shown = (" = ".join(filter(None, (item["title"], item.get("value")))) for item in drawing["items"])
        return [line for line in shown if line]

    before, after = lines(usual), lines(other)
    for kind, a, b, c, d in SequenceMatcher(None, before, after, autojunk=False).get_opcodes():
        if kind != "equal":
            shown, expected = (", ".join(f"“{line}”" for line in part[:3]) or "nothing" for part in (after[c:d], before[a:b]))
            return f"Shows {shown} instead of {expected}."[:512]
    return "Shows the same text and controls, but draws them differently."


class Comparison:
    """Run the same steps in every session, from a fresh start, until their screens differ."""

    def __init__(self, grid, steps):
        self.grid = grid
        self.steps = steps
        self.cancelled = False
        self.result = {"state": "running", "step": 0, "steps": len(steps), "different": {}}

    def run(self):
        sessions = [session for session in self.grid.sessions.values() if not session.app.error]
        result, number = {"state": "same"}, 0
        try:
            with ThreadPoolExecutor(min(8, len(sessions))) as pool:
                list(pool.map(Session.open, sessions))
                for number in range(len(self.steps) + 1):
                    if number:
                        list(pool.map(lambda session: session.advance(self.steps[number - 1]), sessions))
                    if found := self.judge(sessions):
                        result = found
                        break
                    self.show(step=number)
        except Exception as error:
            result = {"state": "failed", "error": str(error)}
            raise
        finally:
            self.grid.comparing = False
            self.show(step=number, **result)

    def judge(self, sessions):
        """Why the run ends at this step, or None."""
        if self.cancelled or any(session.state == "stopped" for session in sessions):
            return {"state": "cancelled"}
        if different := self.compare(sessions):
            return {"state": "different", "different": different}
        if sessions[0].state == "failed":
            return {"state": "failed", "error": sessions[0].error}

    def compare(self, sessions):
        """The sessions that differ from what most show, or from the first of them if there is no most."""
        groups = OrderedDict()
        for session in sessions:
            drawing = self.grid.drawings.draw(session.app, session.tree)[1] if session.tree else b"{}"
            groups.setdefault((session.state, drawing), []).append(session)
        if len(groups) == 1:
            return None
        usual = max(groups, key=lambda key: len(groups[key]))
        found = {}
        for (state, drawing), members in groups.items():
            if (state, drawing) == usual:
                continue
            reason = members[0].error if state != usual[0] and state == "failed" else None
            if not reason:
                reason = differences(json.loads(usual[1]), json.loads(drawing)) if drawing != usual[1] else "Goes on where most fail."
            found.update((session.number, reason) for session in members)
        return found

    def show(self, **changes):
        self.result = dict(self.result, **changes)
        with self.grid.changed:
            self.grid.change += 1
            self.grid.compared = self.grid.change
            self.grid.changed.notify_all()


class Grid:
    def __init__(self, apps, count, timeout, recordings):
        self.timeout = timeout
        self.recordings = recordings
        self.comparison = None
        self.comparing = False
        self.comparison_lock = threading.Lock()
        self.compared = 0
        self.apps = apps
        self.drawings = Drawings()
        self.changed = threading.Condition()
        self.change = 0
        self.closing = False
        share, extra = divmod(count, len(apps))
        owners = [app for i, app in enumerate(apps) for _ in range(share + (i < extra))]
        self.sessions = {number: Session(self, number, app) for number, app in enumerate(owners, 1)}

    @property
    def launchers(self):
        return {app.launcher for app in self.apps if app.launcher}

    @property
    def building(self):
        return any(session.state == "building" for session in self.sessions.values())

    def memory(self):
        sizes = {number: session.memory() for number, session in self.sessions.items()}
        launchers = sum(launcher.memory() for launcher in self.launchers)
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

    def compare(self, steps):
        """Start a run in the background. Return why it did not start, if so."""
        with self.comparison_lock:
            if self.comparing:
                return "Another run is going on."
            if self.building:
                return "Some apps are still being built."
            self.comparing = True
            self.comparison = Comparison(self, steps)
        self.comparison.show()
        threading.Thread(target=self.comparison.run, daemon=True).start()

    def close(self):
        self.closing = True
        if self.comparison:
            self.comparison.cancelled = True
        for session in self.sessions.values():
            session.stop()
        for launcher in self.launchers:
            launcher.close()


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
        if self.path == "/recordings":
            return self.reply(200, grid.recordings)
        if match := STEPS.fullmatch(self.path):
            if session := grid.sessions.get(int(match[1])):
                return self.reply(200, session.steps)
        if match := FILM.fullmatch(self.path):
            session = grid.sessions.get(int(match[1]))
            if film := session and session.movement(int(match[2])):
                return self.reply(200, film)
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
                message = {"sessions": rows}
                if grid.comparison and grid.compared > seen:
                    message["comparison"] = grid.comparison.result
                self.wfile.write(f"data: {json.dumps(message, separators=(',', ':'))}\n\n".encode())
                seen = now
            if select.select([self.connection], [], [], 0)[0]:
                return

    def do_POST(self):
        body = self.posted(("/step", "/stop", "/open", "/compare", "/cancel"))
        if body is None:
            return
        grid = self.server.grid
        if not isinstance(body, dict):
            return self.refuse(400, "Expected a JSON object.")
        if self.path in ("/open", "/compare"):
            try:
                PREVIEW["validate"](body.get("steps"))
            except (ValueError, RecursionError) as error:
                return self.refuse(400, str(error))
        if self.path == "/cancel":
            if grid.comparison:
                grid.comparison.cancelled = True
            return self.reply(200, {})
        if self.path == "/compare":
            if problem := grid.compare(body["steps"]):
                return self.refuse(409, problem)
            return self.reply(200, {})
        number = body.get("session")
        if type(number) is not int or number not in grid.sessions:
            return self.refuse(400, "Expected an existing session number.")
        session = grid.sessions[number]
        if self.path == "/stop":
            session.stop()
        elif self.path == "/open":
            if grid.comparing:
                return self.refuse(409, "All apps are running the same steps.")
            if session.state == "building":
                return self.refuse(409, "This app is still being built.")
            session.open(body["steps"])
        else:
            try:
                PREVIEW["validate"]([body.get("step")])
            except (ValueError, RecursionError) as error:
                return self.refuse(400, str(error))
            if problem := session.step(body.get("revision"), body["step"], body.get("film") is True):
                return self.refuse(409, problem)
            if session.film:
                return self.send_json(grid.screens([number])[:-1] + b',"film":true}')
        self.send_json(grid.screens([number]))


def swift_files(path):
    """One app: a Swift file, a folder of them, or an Xcode project."""
    if not path.is_dir() or path.suffix == ".xcodeproj":
        return [path]
    files = sorted(path.rglob("*.swift"))
    if not files:
        raise ValueError(f"No Swift files in {path}")
    return files


def shared_launcher(args):
    """The launcher of the library that all apps share, or None if this machine can't build or load it."""
    print("Preparing the library that the apps share…", file=sys.stderr)
    options = argparse.Namespace(sources=[], view=None, swift_version="6", default_isolation="nonisolated")
    try:
        library = RUN["build"](options, eventual=True, pooled=True, host_only="locate")
        if not library.exists() and not os.getenv("VPHONE_HOST_STORE"):
            with (library.parent / "lock").open("a") as lock:
                fcntl.flock(lock, fcntl.LOCK_EX)
                if not library.exists():
                    runpy.run_path(str(HERE / "cache"))["prebuilt"](library, grid=True)
        program = RUN["build"](options, eventual=True, pooled=True, host_only="prepare") / "launcher"
        subprocess.run([program], check=True, capture_output=True, text=True, timeout=60)
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        reason = (getattr(error, "stderr", None) or str(error)).strip().split("\n")[-1]
        print(f"The apps can't share a library here, so each gets its own copy of Swift: {reason}", file=sys.stderr)
        return None
    return Launcher(program, args.timeout, args.sessions)


def side_by_side():
    """How many apps to compile at once. A compiler uses about 350 MB."""
    free = os.sysconf("SC_AVPHYS_PAGES") * os.sysconf("SC_PAGE_SIZE")
    with suppress(OSError, ValueError):
        free = int(re.search(r"MemAvailable:\s+(\d+)", Path("/proc/meminfo").read_text())[1]) * 1024
        free = min(free, int(Path("/sys/fs/cgroup/memory.max").read_text()))
    return 2 if len(os.sched_getaffinity(0)) > 1 and free > 1536 * 1024 * 1024 else 1


def work(sources):
    """How much there is to compile for an app, with the modules that it needs."""
    with suppress(OSError):
        return sum(file.stat().st_size for file in [*sources, *Support(sources).inputs()])
    return 0


def build_apps(args, pooled, apps=None, ready=lambda app: None):
    """Build the apps, the smallest first, and say when each is ready or has failed."""
    from vphone_swift import build, resolve_sources

    apps = apps or [App(number, args.view or path.resolve().stem) for number, path in enumerate(args.sources, 1)]
    prepared = []

    def failed(app, path, error):
        print(f"{path}: {error}", file=sys.stderr)
        app.error = PREVIEW["diagnostic"](error)
        ready(app)

    def make(app, path, options):
        print(f"Building {app.name}…", file=sys.stderr)
        try:
            app.pooled = pooled
            try:
                program = build(options, RUN, portable=not pooled, pooled=pooled)
            except Unlinked:
                print(f"{app.name} can't use the shared library, so it gets its own copy of Swift.", file=sys.stderr)
                app.pooled = False
                program = build(options, RUN, portable=True)
        except (OSError, ValueError, RuntimeError, subprocess.SubprocessError) as error:
            return failed(app, path, error)
        app.path = program
        ready(app)

    for app, path in zip(apps, args.sources, strict=True):
        options = argparse.Namespace(**vars(args))
        try:
            options.sources = swift_files(path)
            resolve_sources(options)
            prepared.append((work(options.sources), app.number, app, path, options))
        except (OSError, ValueError, RuntimeError, subprocess.SubprocessError) as error:
            failed(app, path, error)
    with ThreadPoolExecutor(side_by_side() if pooled else 1) as pool:
        try:
            for done in [pool.submit(make, *job) for *_, app, path, options in sorted(prepared) for job in [(app, path, options)]]:
                done.result()
        finally:
            pool.shutdown(cancel_futures=True)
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
    parser.add_argument("--checks", type=Path, metavar="JSON", help="recorded steps to offer for a run in all sessions")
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
    recordings = {}
    if args.checks:
        recordings = RUN["scenarios"](RUN["scenario_pairs"](args.checks.read_text()))
        for steps in recordings.values():
            PREVIEW["validate"](steps)
    # Many sessions of a single app need less memory with a launcher that contains it.
    launcher = shared_launcher(args) if len(args.sources) > 1 else None
    apps = [App(number, args.view or path.resolve().stem) for number, path in enumerate(args.sources, 1)]
    grid = Grid(apps, args.sessions, args.timeout, recordings)
    first = threading.Event()

    def ready(app):
        if grid.closing:
            raise RuntimeError("The grid was closed")
        if app.path:
            try:
                app.start(launcher, args.timeout, args.sessions)
            except (OSError, ValueError, subprocess.SubprocessError) as error:
                app.error = str(error)
            first.set()
        for session in grid.sessions.values():
            if session.app is app:
                starters.submit(session.start)

    with (
        ThreadingHTTPServer(("127.0.0.1", args.port), Page) as server,
        ThreadPoolExecutor(min(8, args.sessions)) as starters,
        ThreadPoolExecutor(1) as builder,
    ):
        server.daemon_threads = True
        server.host = f"127.0.0.1:{server.server_port}"
        server.assets = {url: ((HERE / file).read_bytes(), mime) for url, (file, mime) in ASSETS.items()}
        server.grid = grid
        try:
            builds = builder.submit(build_apps, args, launcher is not None, apps, ready)
            builds.add_done_callback(lambda _: first.set())
            first.wait()
            if not any(app.path for app in apps):
                builds.result()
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
