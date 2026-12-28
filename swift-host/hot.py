"""Patch edited function bodies into a running live app. Anything else rebuilds it, with the reason."""

import argparse
import hashlib
import itertools
import json
import os
import shutil
import signal
import subprocess
import sys
import tempfile
import time
from contextlib import ExitStack, suppress
from pathlib import Path

from one_library import Unavailable, Unlinked
from support import needed

HERE = Path(__file__).resolve().parent / "hot"
DYNAMIC = [flag for name in ("-enable-implicit-dynamic", "-enable-private-imports",
                             "-enable-dynamic-replacement-chaining") for flag in ("-Xfrontend", name)]
HANDLE = 'extern void *__dso_handle __attribute__((visibility("hidden")));\nvoid *__dso_handle = &__dso_handle;\n'
# Fewer, larger memory requests make this short compiler run about a fifth faster.
MALLOC = {"GLIBC_TUNABLES": "glibc.malloc.hugetlb=1", "MALLOC_TOP_PAD_": str(64 << 20)}


class Rebuild(Exception):
    """Why an edit cannot be patched."""


def cache_folder():
    return Path(os.getenv("XDG_CACHE_HOME") or Path.home() / ".cache").resolve()


class Hot:
    """Builds one app so that it can be patched, and turns later saves into patches for it."""

    def __init__(self, runner, build):
        self.runner, self.build = runner, build
        self.stack = ExitStack()
        self.compiler = self.settings = self.running = self.app = None
        self.problem = ""
        self.shared = True
        self.patchable = False
        self.patched = False
        self.generation = 0

    def __enter__(self):
        run = self.runner["compile_source"]
        swiftc, clang = shutil.which("swiftc"), shutil.which("clang")
        self.linker = shutil.which("ld") or shutil.which("ld.lld")
        if not swiftc or not clang or not self.linker:
            raise ValueError("--hot needs swiftc, clang and ld on PATH")
        info = json.loads(subprocess.check_output([swiftc, "-print-target-info"]))
        self.triple = info["target"]["triple"]
        runtime = Path(info["paths"]["runtimeResourcePath"])
        self.frontend = Path(swiftc).resolve().with_name("swift-frontend")
        self.start_object = runtime / "linux" / self.triple.split("-")[0] / "swiftrt.o"
        library = runtime / "host"
        if not (library / "SwiftParser.swiftmodule").exists():
            raise ValueError("--hot needs the SwiftParser library of a Swift 6.2 or newer toolchain")
        cache = cache_folder() / "vphone-swift-hot"
        cache.mkdir(mode=0o700, parents=True, exist_ok=True)
        sources = [HERE / "Plan.swift", HERE / "Reload.c"]
        identity = [self.runner["toolchain"](swiftc, clang), HANDLE, *(p.read_text() for p in sources)]
        tools = cache / hashlib.sha256(json.dumps(identity).encode()).hexdigest()
        if not tools.exists():
            with tempfile.TemporaryDirectory(dir=cache) as temp:
                work = Path(temp) / "tools"
                work.mkdir()
                (work / "handle.c").write_text(HANDLE)
                run([clang, "-O2", "-fPIC", "-c", work / "handle.c", "-o", work / "handle.o"])
                run([clang, "-O2", "-c", sources[1], "-o", work / "Reload.o"])
                run([swiftc, "-swift-version", "5", "-parse-as-library", "-I", library, "-L", library, "-lSwiftParser",
                     "-lSwiftSyntax", "-Xlinker", "-rpath", "-Xlinker", library, sources[0], "-o", work / "plan"])
                try:
                    work.rename(tools)
                except OSError:
                    if not tools.exists():
                        raise
        self.tools = tools
        # Unoptimized code builds twice as fast here, and every build of a patchable app compiles all its files.
        self.app_flags = [*DYNAMIC, "-Onone"]
        self.flags = [*self.app_flags, "-Xlinker", "--export-dynamic", "-Xlinker", "--wrap=getline", str(tools / "Reload.o")]
        with self.stack:
            self.work = Path(self.stack.enter_context(tempfile.TemporaryDirectory(prefix="swift-hot-")))
            for slot in itertools.count():
                self.copies = cache / "sources" / str(slot)
                try:
                    self.copies.mkdir(mode=0o700, parents=True)
                    break
                except FileExistsError:
                    continue
            self.stack.callback(shutil.rmtree, self.copies, ignore_errors=True)
            self.planner = self.spawn([tools / "plan"], subprocess.PIPE)
            self.stack.callback(self.stop, self.planner)
            self.stack = self.stack.pop_all()
        return self

    def __exit__(self, *error):
        if self.compiler:
            self.stop(self.compiler)
        return self.stack.__exit__(*error)

    @staticmethod
    def spawn(command, stdout=subprocess.DEVNULL):
        return subprocess.Popen(command, stdin=subprocess.PIPE, stdout=stdout, stderr=subprocess.DEVNULL,
                                env=dict(os.environ, **MALLOC), start_new_session=True)

    @staticmethod
    def stop(process):
        process.kill()
        with suppress(BrokenPipeError):
            process.stdin.close()
        if process.stdout:
            process.stdout.close()
        process.wait()

    def ask(self, **request):
        try:
            self.planner.stdin.write(json.dumps(request).encode() + b"\n")
            self.planner.stdin.flush()
            return json.loads(self.planner.stdout.readline())
        except (OSError, ValueError):
            raise ValueError("The --hot planner stopped. Restart the session.") from None

    def describe(self, folder, includes, modules):
        """Called by the build: keep what a patch needs to import this app. Returns more compiler arguments."""
        imports = [name for name in modules if name and name != "VPhoneResponses"]
        (folder / "hot.json").write_text(json.dumps({"include": list(map(str, includes)), "imports": imports}))
        return ["-emit-module", "-emit-module-path", folder / "app.swiftmodule"]

    def read(self, args):
        """The saved sources, and everything else that a patch cannot change."""
        paths = [path.resolve(strict=True) for path in args.sources]
        files = args.selection.files() if args.selection else []
        settings = [[str(path) for path in paths], args.view, args.swift_version, args.default_isolation,
                    [(str(p), s.st_ino, s.st_size, s.st_mtime_ns) for p in files for s in [p.stat()]]]
        try:
            return {str(path): path.read_bytes().decode() for path in paths}, settings
        except UnicodeDecodeError as error:
            raise ValueError(f"A source is not UTF-8: {error}") from None

    def changed(self, args):
        return (self.running, self.settings) != self.read(args)

    def make(self, options, **changes):
        """Build with Swift and the host in a library that later builds need not link again."""
        args = argparse.Namespace(**dict(options, **changes))
        if self.shared:
            try:
                return self.build(args, self.runner, pooled=True)
            except (Unavailable, Unlinked) as error:
                self.shared = False
                reason = str(error).strip().split("\n")[-1]
                print(f"This app can't use the shared library, so each rebuild links Swift again: {reason}", file=sys.stderr)
        return self.build(args, self.runner)

    def rebuild(self, args):
        """Build the saved sources as a new app. The old app stays usable if this fails."""
        files, settings = self.read(args)
        marked = self.ask(op="start", files=files)["sources"]
        copies = []
        for path in files:
            copy = self.copies / Path(path).name
            copy.write_text(marked[path])
            os.utime(copy, (1, 1))
            copies.append(copy)
        options = dict(vars(args), sources=copies, hot_build=self, hot_host=self.tools / "Reload.o")
        try:
            app = self.make(options)
            patchable = True
        except (ValueError, subprocess.SubprocessError) as error:
            self.problem = next((line.split(": error: ")[1] for line in str(error).splitlines() if ": error: " in line), "")
            # Report errors in the user's own files. An app that only fails with --hot still runs, unpatched.
            app = self.make(options, sources=args.sources, hot_build=None)
            patchable = False
        if (files, settings) != self.read(args):
            raise ValueError("Source changed during compilation; rerun")
        self.ask(op="accept")
        self.app, self.patchable, self.patched = app, patchable, False
        self.running, self.settings = files, settings
        if self.compiler:
            self.stop(self.compiler)
            self.compiler = None
        if patchable:
            module = Path(app).parent
            needs = json.loads((module / "hot.json").read_bytes())
            self.command = [
                self.frontend, "-frontend", "-c", "-target", self.triple, "-disable-objc-interop", "-parse-as-library",
                "-swift-version", args.swift_version, "-Onone", "-enable-dynamic-replacement-chaining",
                *(["-default-isolation", args.default_isolation] if args.default_isolation != "nonisolated" else []),
                *(flag for path in [str(module), *needs["include"]] for flag in ("-I", path)),
                *(flag for name in needs["imports"] for flag in ("-import-module", name)),
            ]
            self.prepare()
        return app

    def compile(self, name):
        return self.spawn([*self.command, "-module-name", name, "-", "-o", self.work / f"{name}.o"])

    def prepare(self):
        """Start the next compiler now. It loads while the user edits, then waits for its source."""
        self.generation += 1
        self.compiler = self.compile(f"Hot{self.generation}")

    def patch(self, args):
        """Compile the saved edit as a library for the running app, or raise Rebuild."""
        files, settings = self.read(args)
        if not self.patchable:
            raise Rebuild(f"This app does not compile with --hot. {self.problem}".strip())
        if settings[0] != self.settings[0]:
            raise Rebuild("The app's files changed.")
        if settings != self.settings:
            raise Rebuild("The app's settings or resources changed.")
        if self.compiler is None:
            self.prepare()  # The last edit used it but did not compile.
        if set(needed("\n".join(files.values()))) - set(needed("\n".join(self.running.values()))):
            raise Rebuild("The edit needs a part of the host that this app was built without.")
        edits = {path: text for path, text in files.items() if text != self.running[path]}
        plan = self.ask(op="plan", files=edits, generation=self.generation)
        if reason := plan.get("rebuild"):
            raise Rebuild(reason)
        library = None
        if sources := list(plan["sources"].values()):
            name = f"Hot{self.generation}"
            jobs = [(name, self.compiler)]
            jobs += [(f"{name}_{i}", self.compile(f"{name}_{i}")) for i in range(1, len(sources))]
            self.compiler = None
            try:
                for (_, job), source in zip(jobs, sources, strict=True):
                    job.stdin.write(source.encode())
                    job.stdin.close()
                failed = any([job.wait() for _, job in jobs])
            except BrokenPipeError:
                failed = True
            finally:
                for _, job in jobs:
                    self.stop(job)
            library = self.work / f"{name}.so"
            objects = [self.work / f"{name}.o" for name, _ in jobs]
            link = [self.linker, "-shared", "-o", library, *objects, self.start_object, self.tools / "handle.o"]
            if failed or subprocess.run(link, stdin=subprocess.DEVNULL, capture_output=True).returncode:
                raise Rebuild("Swift cannot compile this edit on its own.")
            for path in objects:
                path.unlink()
        self.saved = files
        return library

    def loaded(self, library):
        """The app runs the patch from now on."""
        self.ask(op="accept")
        self.running = self.saved
        if library:
            self.patched = True
            library.unlink()
            self.prepare()


class Counter:
    """Patches redraw through an extra step inside the app. Leave them out of the step numbers."""

    def __init__(self):
        self.extra = 0

    def request(self, library):
        self.extra += 1
        return json.dumps(["reload", str(library)], separators=(",", ":")).encode() + b"\n"

    def trace(self, line):
        trace = json.loads(line)
        trace["completed"] -= self.extra
        for frame in trace["frames"]:
            frame["step"] -= self.extra
        return trace


def explore(args, runner, build, refresh, emit, append, max_bytes):
    """Read steps and ["reload"] for one live app at a time. Returns the exit status and the steps it saw."""
    steps = []
    with Hot(runner, build) as hot, runner["cancellation"](args.timeout), ExitStack() as session:
        send = receive = process = counter = None

        def ask(data=None):
            signal.alarm(args.timeout)
            try:
                if data:
                    send.write(data)
                    send.flush()
                line = receive.readline()
                if not line.endswith(b"\n"):
                    raise ValueError(f"App exited {process.wait()} without a complete Swift screen")
                return runner["describe"](counter.trace(line), len(steps), [])[0]
            finally:
                signal.alarm(0)

        def launch():
            nonlocal process, send, receive, counter
            session.close()
            steps.clear()
            counter = Counter()
            process, send, receive = session.enter_context(runner["live_app"](hot.app))
            return ask()

        def reload():
            start = time.monotonic()
            refresh()
            try:
                library = hot.patch(args)
                if library:
                    try:
                        reply = ask(counter.request(library))
                    except (OSError, ValueError):
                        raise Rebuild("The running app could not load this edit.") from None
                    if not reply["ok"]:
                        raise Rebuild(f"The app failed to draw this edit. {reply['error']}")
                else:
                    reply = {"ok": True, "step": len(steps)}
                hot.loaded(library)
                result = {"reload": "patched" if library else "unchanged"}
            except Rebuild as reason:
                hot.rebuild(args)
                reply = launch()
                result = {"reload": "restarted", "reason": str(reason)}
            return dict(reply, **result, ms=round((time.monotonic() - start) * 1000))

        hot.rebuild(args)
        reply = launch()
        while True:
            emit(reply)
            if not reply["ok"] and "reload" not in reply:
                return 1, steps
            line = sys.stdin.buffer.readline(max_bytes + 1)
            if not line:
                break
            if len(line) > max_bytes:
                raise ValueError("Record up to 128 steps and 32 KiB per line")
            step = json.loads(line.decode())
            if step == ["reload"]:
                try:
                    reply = reload()
                except (OSError, ValueError, subprocess.SubprocessError) as error:
                    reply = {"ok": False, "reload": "failed", "step": len(steps), "error": str(error)}
                continue
            if hot.changed(args):
                reply = {"ok": False, "reload": "needed", "step": len(steps),
                         "error": 'Files changed. Send ["reload"] before the next step.'}
                continue
            append(steps, step)
            reply = ask(json.dumps(step).encode() + b"\n")
        if hot.changed(args):
            raise ValueError("Stale input: files changed after the last reload. Restart exploration.")
        return 0, steps
