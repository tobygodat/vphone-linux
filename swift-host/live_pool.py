"""Multiplex independent Swift live sessions over one pair of local streams."""

import json
import math
import os
import select
import signal
import time
from contextlib import ExitStack, contextmanager

MAX_REPLY = 1024 * 1024


@contextmanager
def compact_pool(app, timeout, count, *, log=False, **settings):
    """Yield a launcher of sessions. With log, what an app writes to stderr goes to app.log in its folder.
    OneLauncher.c is a launcher without an app of its own, so each of its sessions names one. The settings are
    variables of the app's environment."""
    import resource
    import socket
    import struct
    import subprocess
    import tempfile

    if any(os.environ.get(k) for k in ("LD_PRELOAD", "LD_AUDIT", "LD_LIBRARY_PATH")):
        raise ValueError("--compact requires the system libraries without loader overrides")
    limit, _ = resource.getrlimit(resource.RLIMIT_NOFILE)
    if limit != resource.RLIM_INFINITY and limit < 3 * count + 12:
        raise ValueError("Not enough open file descriptors for --compact. Reduce --sessions")

    def call(index, fds=()):
        try:
            socket.send_fds(control, [struct.pack("i", index)], fds)
            data = control.recv(4)
            if len(data) != 4:
                raise ValueError("Compact launcher exited")
            return struct.unpack("i", data)[0]
        except BaseException:
            control.close()
            raise

    class Child:
        returncode = None

        def __init__(self, index, folder, fds):
            self.index = index
            self.folder = folder
            self.pid = call(-index, fds)

        def wait(self):
            if self.returncode is None:
                self.returncode = os.waitstatus_to_exitcode(call(self.index))
            return self.returncode

    @contextmanager
    def launch(index, app=None):
        with ExitStack() as stack:
            def pipe():
                read, write = os.pipe()
                return stack.enter_context(os.fdopen(read, "rb")), stack.enter_context(os.fdopen(write, "wb"))

            folder = stack.enter_context(tempfile.TemporaryDirectory(prefix="swift-explore-"))
            if app:
                os.symlink(app, f"{folder}/app")
            requests, send = pipe()
            receive, replies = pipe()
            directory = os.open(folder, os.O_DIRECTORY)
            try:
                child = Child(index, folder, [requests.fileno(), replies.fileno(), directory])
            finally:
                os.close(directory)
            requests.close()
            replies.close()
            try:
                yield child, send, receive
            finally:
                if control.fileno() >= 0:
                    child.wait()

    control, peer = socket.socketpair(type=socket.SOCK_SEQPACKET)
    with control, peer, subprocess.Popen(
        [app, "--swift-host-fork", f"{peer.fileno():010}", "0000000000", f"{os.getpid():010}"],
        env=dict(os.environ, HOME="", TMPDIR="", XDG_CACHE_HOME="", **({"VPHONE_LOG": "1"} if log else {}), **settings),
        pass_fds=(peer.fileno(),), start_new_session=True, stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
    ) as launcher:
        peer.close()
        control.settimeout(timeout)
        try:
            launch.pid = launcher.pid
            launch.alive = lambda: launcher.poll() is None and control.fileno() >= 0
            yield launch
            control.close()
            if launcher.wait(timeout=timeout):
                raise ValueError("Compact launcher failed")
        finally:
            launcher.kill()


class Session:
    def __init__(self, stack, launch, history, timeout):
        self.resources = stack.enter_context(ExitStack())
        self.process, self.send, self.receive = self.resources.enter_context(launch)
        self.pidfd = os.pidfd_open(self.process.pid)
        self.resources.callback(os.close, self.pidfd)
        for pipe in (self.send, self.receive):
            os.set_blocking(pipe.fileno(), False)
        self.history = history
        self.deadline = time.monotonic() + timeout
        self.pending = b""
        self.buffer = bytearray()
        self.exiting = False

    def watch(self, poll):
        if self.exiting:
            poll.register(self.pidfd, select.POLLIN)
            return self.pidfd
        if self.pending:
            poll.register(self.send, select.POLLOUT)
            return self.send.fileno()
        poll.register(self.receive, select.POLLIN)
        return self.receive.fileno()

    def advance(self, describe):
        if self.pending:
            written = os.write(self.send.fileno(), self.pending)
            self.pending = self.pending[written:]
            return
        chunk = os.read(self.receive.fileno(), 65536)
        if not chunk:
            raise ValueError("App exited without a complete Swift reply")
        self.buffer.extend(chunk)
        if len(self.buffer) > MAX_REPLY:
            raise ValueError("Swift reply exceeds 1 MiB")
        if not self.buffer.endswith(b"\n"):
            return
        if self.send.closed:
            if self.buffer != b"done\n":
                raise ValueError("App exited without finishing the live session")
            self.exiting = True
            return
        if not self.deadline:
            raise ValueError("Unexpected Swift reply")
        reply, _ = describe(json.loads(self.buffer), len(self.history), [])
        self.buffer.clear()
        self.deadline = None
        return reply


def multiplex(app, timeout, runner, histories, append, check_revision, max_bytes, compact=False):
    if not hasattr(os, "pidfd_open"):
        raise ValueError("--sessions requires Linux pidfd support")

    def cancel(signum, frame):
        raise SystemExit(128 + signum)

    active = {}
    status = 0
    incoming = bytearray()
    outgoing = bytearray()
    eof = False
    output_deadline = None

    def finish(i):
        active.pop(i).resources.close()

    def reply(i, message, failure=1):
        nonlocal status, output_deadline
        if not message["ok"]:
            status = max(status, failure)
            if i is not None:
                finish(i)
        if not outgoing:
            output_deadline = time.monotonic() + timeout
        outgoing.extend(json.dumps(dict(message, session=i), separators=(",", ":")).encode() + b"\n")

    def request(line):
        command = json.loads(line.decode("utf-8"))
        if not isinstance(command, list) or len(command) != 3:
            raise ValueError("Send [session, next_step, [operation, ...]]")
        i, number, step = command
        if type(i) is not int or i not in active:
            raise ValueError("Expected an active session number")
        session = active[i]
        if session.deadline:
            raise ValueError(f"Session {i}: wait for the previous reply")
        expected = len(session.history) + 1
        if type(number) is not int or number != expected:
            raise ValueError(f"Session {i}: expected step {expected}")
        append(session.history, step)
        session.pending = json.dumps(step, ensure_ascii=False).encode() + b"\n"
        session.deadline = time.monotonic() + timeout

    def read_commands():
        nonlocal eof
        data = os.read(0, max_bytes)
        if not data:
            if incoming:
                raise ValueError("Incomplete input: end every command with a newline")
            eof = True
        incoming.extend(data)
        while b"\n" in incoming:
            end = incoming.index(b"\n") + 1
            if end > max_bytes:
                raise ValueError("Use up to 32 KiB per line")
            request(incoming[:end])
            del incoming[:end]
        if len(incoming) >= max_bytes:
            raise ValueError("Use up to 32 KiB per line")

    def advance(i, ready, now):
        session = active[i]
        try:
            if session.deadline and now >= session.deadline:
                raise ValueError(f"Timed out after {timeout}s")
            if not ready:
                return
            if session.exiting:
                if session.process.wait():
                    raise ValueError(f"App exited {session.process.returncode}")
                finish(i)
                return
            message = session.advance(runner["describe"])
        except (ValueError, OSError) as error:
            reply(i, {"ok": False, "step": len(session.history), "error": str(error)}, 2)
            return
        if message:
            check_revision()
            reply(i, message)

    with ExitStack() as stack:
        for sig in (signal.SIGHUP, signal.SIGINT, signal.SIGTERM):
            stack.callback(signal.signal, sig, signal.signal(sig, cancel))
        launch = stack.enter_context(compact_pool(app, timeout, len(histories))) if compact else None
        for i, history in histories.items():
            active[i] = Session(stack, launch(i) if launch else runner["live_app"](app), history, timeout)

        while active or outgoing:
            poll = select.poll()
            poll.register(1, select.POLLOUT if outgoing else 0)
            if not eof and active and len(outgoing) < MAX_REPLY:
                poll.register(0, select.POLLIN)
            watching = {}
            deadlines = [output_deadline] if outgoing else []
            for i, session in active.items():
                if eof and not session.deadline:
                    session.send.close()
                    session.deadline = time.monotonic() + timeout
                watching[session.watch(poll)] = i
                if session.deadline:
                    deadlines.append(session.deadline)
            wait = max(0, math.ceil((min(deadlines) - time.monotonic()) * 1000)) if deadlines else None
            events = dict(poll.poll(wait))
            now = time.monotonic()
            if events.get(1, 0) & (select.POLLHUP | select.POLLERR | select.POLLNVAL):
                raise SystemExit(2)
            if outgoing and now >= output_deadline:
                raise SystemExit(2)
            if 1 in events:
                try:
                    written = os.write(1, outgoing[:select.PIPE_BUF])
                except BrokenPipeError:
                    raise SystemExit(2) from None
                del outgoing[:written]
                output_deadline = now + timeout
            try:
                for fd, i in watching.items():
                    advance(i, fd in events, now)
                if 0 in events:
                    read_commands()
            except (ValueError, OSError, RecursionError) as error:
                for i in list(active):
                    finish(i)
                reply(None, {"ok": False, "error": str(error)}, 2)
    return status
