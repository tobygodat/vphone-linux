"""Run trusted Swift views and JSON checks on Linux, not iOS or an IPA."""

import argparse
import json
import os
import shutil
import subprocess
import sys
import time
from contextlib import ExitStack, contextmanager, nullcontext, suppress
from pathlib import Path

HOST = Path(__file__).resolve().parents[1] / "swift-host"
IMAGE = "swift:6.4.4-jammy@sha256:4249be9d1cdb1bd41d99d0c47c3df8f8bbeb5e89d844ccbe5875c23eb38b43f7"


def run_options(parser):
    parser.add_argument("--parallel", "--jobs", type=int, help="simultaneous scenarios (default 2)")
    parser.add_argument("--repeat", type=int, help="run the whole suite N times (default 1)")
    order = parser.add_mutually_exclusive_group()
    order.add_argument("--orders", type=int, metavar="N", help="run the suite in N orders of the --responses answers that "
                       "are due at the same time, to find bugs that depend on the order")
    order.add_argument("--order", type=int, metavar="K", help="run only order K of those, for example to repeat a failure")
    parser.add_argument("--timeout", type=int, help="seconds per scenario (default 10)")
    parser.add_argument("--output", type=Path, help="new results directory (default runs/swift-<timestamp>)")
    parser.add_argument("--json", action="store_true", help="print the JSON summary instead of readable results")
    dark_option(parser)


def dark_option(parser):
    parser.add_argument("--dark", action="store_true", help="start in dark mode")


def choose_scheme(args):
    """Every app process gets this with the rest of the environment."""
    if args.dark:
        os.environ["VPHONE_DARK"] = "1"


def source_options(parser):
    parser.add_argument("sources", nargs="*", type=Path, metavar="SOURCE",
                        help="Swift files or one local .xcodeproj (app sources only, not an Xcode build)")
    parser.add_argument("--view", help="root View type for sources without an @main App")
    parser.add_argument("--target", metavar="NAME", help="the app target of an .xcodeproj with several "
                        "(default: the only iPhone app; with --engine web, the iOS app with the most Swift files)")
    parser.add_argument("--update-packages", action="store_true", help="choose again among the Swift package versions "
                        "that the project allows, where it records none")
    parser.add_argument("--resources", dest="resource_paths", action="append", type=Path, default=[], metavar="PATH",
                        help="asset catalog, strings, data file or folder for plain Swift files (repeatable)")
    parser.add_argument("--responses", type=Path, metavar="FILE.json",
                        help="answer the app's URLSession requests from this file. No network is used")
    parser.add_argument("--language", metavar="CODE", help="language for strings (default: the project's, or en)")


def resolve_sources(args):
    args.selection = None
    if args.resource_paths or args.responses or any(path.suffix == ".xcodeproj" for path in args.sources):
        from app_resources import Selection

        args.selection = Selection(args)
    bundle = select_sources(args)
    if args.selection:
        args.selection.finish(args.sources)
    return bundle


def compiled(args):
    """Yield the app's compiled resources, or None, and what they hold."""
    return args.selection.compiled(args.sources) if args.selection else nullcontext((None, None))


def is_flow(path):
    return path.suffix.lower() in (".yaml", ".yml") or path.is_dir()


@contextmanager
def flow_file(args):
    """Yield the checks for ./run. A Maestro flow is read and checked here, before the app is built."""
    if not args.checks or not is_flow(args.checks):
        yield args.checks
        return
    import tempfile

    if args.pack or args.engine == "web":
        raise ValueError("Maestro flows need the default engine and can't be packed yet. Use JSON checks instead")
    sys.path.insert(0, str(HOST / "maestro"))
    from flow import load

    suite = load(args.checks, args.env)
    with tempfile.TemporaryDirectory(prefix="swift-flow-") as temp:
        path = Path(temp) / "flow.json"
        path.write_text(json.dumps(suite))
        yield path


def variable(text):
    name, separator, value = text.partition("=")
    if not name or not separator:
        raise argparse.ArgumentTypeError("use NAME=VALUE")
    return name, value


def select_sources(args):
    args.swift_version, args.default_isolation = "6", "nonisolated"
    if not args.sources:
        raise ValueError("Pass Swift files, one .xcodeproj or --demo")
    target = getattr(args, "target", None)
    if all(path.suffix == ".swift" for path in args.sources):
        if target:
            raise ValueError("--target names an app target of an .xcodeproj, not of Swift files")
        return None
    if len(args.sources) != 1 or args.sources[0].suffix != ".xcodeproj" or args.view is not None:
        raise ValueError("pass only Swift files or one .xcodeproj without --view")
    if args.resource_paths:
        raise ValueError("--resources is for plain Swift files. An .xcodeproj lists its own")
    bundle = args.sources[0]
    if getattr(args, "engine", "host") == "web":
        sys.path.insert(0, str(HOST / "web"))
        import project

        args.reader, info, args.project = project.read(bundle, target)
        args.sources = [args.reader.root / name for name in args.reader.sources]
        args.selection.adopt(args.reader, info)
    else:
        from xcode_sources import resolve

        args.sources, args.project = resolve(bundle, target=target, visit=args.selection.visit)
    args.swift_version = args.project["swift_version"]
    args.default_isolation = args.project["default_isolation"]
    return bundle


def options(worker):
    if worker:
        parser = argparse.ArgumentParser(description="Replay a trusted Linux bundle, not an iOS app or sandbox.",
                                         epilog="Inspect screens and record checks: ./run explore --help",
                                         allow_abbrev=False)
        parser.set_defaults(pack=None)
        parser.add_argument("--checks", type=Path, default=worker / "checks.json", help="replace the bundled suite")
        run_options(parser)
        return parser.parse_args()
    parser = argparse.ArgumentParser(
        prog="vphone swift",
        description=__doc__,
        allow_abbrev=False,
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog="""Examples:
  ./vphone swift --demo --docker
  ./vphone swift explore App.swift --record checks.json  # JSON lines, local Swift
  ./vphone swift explore App.swift --live --record new.json --verify results
  ./vphone swift grid App.swift --sessions 16  # many live apps in one local page
  ./vphone swift --demo --docker --pack runs/market.tar.xz
  ./vphone swift Store.xcodeproj --checks checkout.json
  ./vphone swift App.swift Cart.swift --checks checkout.json --repeat 8
  ./vphone swift Notes.swift --view Notes --checks notes.json --output runs/notes
  ./vphone swift Notes.swift --view Notes --checks login.yaml -e USER=ana  # Maestro flow

Use swiftc on PATH and a verified host if available. Set VPHONE_HOST_DOWNLOAD=0
to build it locally without downloading. Each scenario runs in
a fresh process. See swift-host/README.md for the synchronous SwiftUI subset
and check format. Exit 0: pass, 1: failed scenario, 2: input, build or host error.""",
    )
    source_options(parser)
    parser.add_argument("--checks", type=Path, metavar="FILE",
                        help="JSON scenarios exported for swift-host, a Maestro flow (.yaml) or a folder of flows")
    parser.add_argument("-e", "--env", action="append", type=variable, default=[], metavar="NAME=VALUE",
                        help="set a variable for Maestro flows (repeatable)")
    parser.add_argument("--demo", action="store_true", help="use the Market app and its two scenarios")
    parser.add_argument("--docker", action="store_true", help="use pinned Swift 6.4.4 (pulls 1.35 GB if missing)")
    parser.add_argument("--engine", choices=("host", "web"), default="host",
                        help="web: draw with pinned swiftui-web in Docker, for apps the default host can't compile")
    parser.add_argument("--pack", type=Path, metavar="FILE.tar.xz",
                        help="build a private Linux worker for this machine's processor instead of running the suite")
    run_options(parser)
    args = parser.parse_args()
    ordered = args.orders is not None or args.order is not None
    if args.pack and (ordered or any(x is not None for x in (args.output, args.parallel, args.repeat, args.timeout))):
        parser.error("pass --output, --jobs, --repeat, --orders, --order and --timeout to the extracted worker, not --pack")
    if args.pack and args.dark:
        parser.error("pass --dark to the extracted worker, not --pack")
    if args.engine == "web" and (args.pack or args.docker):
        parser.error("--engine web always uses its own Docker image and can't be combined with --pack or --docker")
    if args.demo:
        if args.sources or args.checks or args.view:
            parser.error("--demo supplies the sources, app entry point and checks")
        args.sources = [HOST / "examples/Market.swift"]
        args.checks = HOST / "examples/market.json"
    elif not args.sources or not args.checks:
        parser.error("pass Swift files or an .xcodeproj with --checks FILE, or --demo")
    if ordered and (not args.responses or args.engine == "web" or is_flow(args.checks)):
        parser.error("--orders and --order need --responses and JSON checks, and the default host")
    args.env = dict(args.env)
    if args.env and not is_flow(args.checks):
        parser.error("-e sets variables for Maestro flows. JSON checks have none")
    return args


def explore_options(worker):
    parser = argparse.ArgumentParser(
        prog="./run explore" if worker else "vphone swift explore",
        description="Read the initial screen, then send one JSON check step per line. "
                    "By default each step replays all previous steps. Use trusted, deterministic apps only: "
                    "external effects can repeat.",
        epilog='Example input: ["tap","Add"] then ["expect","Added"] on the next line. '
               'With --sessions, wait for step 0 from the chosen session, then send [1,1,["tap","Add"]]. '
               'Read the reply before the next step in that session. Close stdin to finish. '
               'The first failure prevents recording.',
        allow_abbrev=False,
    )
    if not worker:
        source_options(parser)
        parser.add_argument("--demo", action="store_true", help="explore Market from its initial screen")
        parser.add_argument("--hot", action="store_true", help="with --live, edit the sources and send [\"reload\"]: "
                            "edited function bodies go into the running app, which keeps its state. Other edits restart it")
    else:
        parser.add_argument("--compact", action="store_true", help="with --live --sessions, fork before Swift "
                            "initialization to share loaded pages (1–256 sessions)")
    parser.add_argument("--live", action="store_true", help="run each action once in one app until EOF; "
                        "use --verify or replay recorded checks to verify them")
    parser.add_argument("--sessions", type=int, metavar="N", help="with --live, start 1–64 independent apps; "
                        "after each screen send [session, next_step, [operation, ...]] (both numbers start at 1)")
    parser.add_argument("--timeout", type=int, default=10,
                        help="seconds per replay or live response, including startup and exit (default 10)")
    parser.add_argument("--record", type=Path, metavar="JSON", help="save a new checks file on clean EOF; "
                        "requires an expect, value or eventually assertion")
    parser.add_argument("--verify", type=Path, metavar="DIR", help="with --live --record, then check the saved "
                        "steps once in a fresh app process and write results to a new directory")
    dark_option(parser)
    return parser.parse_args(sys.argv[2:])


def load_runner(host):
    sys.path.insert(0, str(host))
    path = host / "run"
    names = {"__name__": "<run_path>", "__file__": str(path)}
    exec(compiled_once(path), names)
    return names


def compiled_once(path):
    """The bytecode of a script without a .py name, which Python itself never saves. It counts only for the same bytes."""
    import marshal
    from importlib.util import MAGIC_NUMBER, cache_from_source, source_hash

    source = path.read_bytes()
    cached = Path(cache_from_source(path))
    # The header of a .pyc file that is checked by its source's hash.
    header = MAGIC_NUMBER + (3).to_bytes(4, "little") + source_hash(source)
    with suppress(OSError, ValueError, EOFError, TypeError):
        saved = cached.read_bytes()
        if saved.startswith(header):
            return marshal.loads(saved[len(header):])
    code = compile(source, path, "exec", dont_inherit=True)
    if not sys.dont_write_bytecode:
        part = cached.with_name(f"{cached.name}.{os.getpid()}")
        with suppress(OSError):
            cached.parent.mkdir(parents=True, exist_ok=True)
            part.write_bytes(header + marshal.dumps(code))
            part.replace(cached)
    return code


def explore(worker):
    import tempfile

    args = explore_options(worker)
    choose_scheme(args)
    host = worker / "swift-host" if worker else HOST
    runner = load_runner(host)
    max_bytes = 32 * 1024

    def revision():
        paths = inputs
        if worker:
            paths = [*inputs, *(worker / "App.app").rglob("*")]
        elif args.selection:
            paths = [*inputs, *args.selection.files()]
        if bundle:
            from xcode_sources import resolve

            if resolve(bundle, target=getattr(args, "target", None))[0] != inputs:
                raise ValueError("Stale input: app sources changed. Restart exploration.")
            paths = [*paths, bundle / "project.pbxproj"]
        return [(s.st_dev, s.st_ino, s.st_ctime_ns) for s in map(Path.stat, paths)]

    def check_revision():
        if initial is not None and initial != revision():
            raise ValueError("Stale input: files changed. Restart exploration.")

    def emit(message):
        try:
            print(json.dumps(message, separators=(",", ":")), flush=True)
        except BrokenPipeError:
            with open(os.devnull, "wb") as sink:
                os.dup2(sink.fileno(), sys.stdout.fileno())
            raise SystemExit(2) from None

    def append(history, step):
        number = len(history) + 1
        if number > 128:
            raise ValueError("Record up to 128 steps and 32 KiB per line")
        step, = runner["plain"]([step])
        runner["validate_step"]("Recording", number, step)
        if len(json.dumps([*history, step], separators=(",", ":"), ensure_ascii=False).encode()) > max_bytes:
            raise ValueError("Recording exceeds 32 KiB")
        history.append(step)
        check_revision()

    def verify():
        start = time.monotonic()
        check_revision()
        saved = runner["scenarios"](runner["scenario_pairs"](args.record.read_text()), compact=True)
        args.verify.mkdir(parents=True, mode=0o700)
        with runner["cancellation"](args.timeout):
            summary = runner["check"](app, args.verify.resolve() / "swift-host", list(saved.items()),
                                      {"build": "prepared", "build_ms": 0}, start, timeout=args.timeout)
        if bundle:
            summary["project"] = args.project
        text = json.dumps(summary, indent=2, default=runner["Script"].decode)
        (args.verify / "summary.json").write_text(text + "\n")
        reply = {"ok": summary["ok"], "verification": str(args.verify), "step": len(steps)}
        if failure := summary.get("first_failure"):
            reply.update(step=failure.get("failed_step"), error=failure["error"],
                         evidence=str(evidence(args.verify / "swift-host", failure)))
        emit(dict(reply, elapsed_ms=summary["elapsed_ms"]))
        return int(not summary["ok"])

    def single():
        nonlocal index
        with runner["exploration"](app, args.timeout, args.live) as inspect:
            while True:
                reply = inspect(steps)
                check_revision()
                emit(reply)
                if not reply["ok"]:
                    return 1
                line = sys.stdin.buffer.readline(max_bytes + 1)
                if not line:
                    return 0
                index += 1
                if index > 128 or len(line) > max_bytes:
                    raise ValueError("Record up to 128 steps and 32 KiB per line")
                append(steps, json.loads(line.decode("utf-8")))

    steps = []
    index = 0
    initial = None  # --hot compares files itself while it runs
    verifying = False
    try:
        if not 1 <= args.timeout <= 86400:
            raise ValueError("Use a --timeout from 1 to 86400 seconds")
        compact = bool(worker and args.compact)
        if compact and not args.sessions:
            raise ValueError("Use --compact with --live --sessions")
        limit = 256 if compact else 64
        if not worker and args.hot and (not args.live or args.sessions is not None):
            raise ValueError("Use --hot with --live, without --sessions")
        if args.sessions is not None and (not args.live or not 1 <= args.sessions <= limit):
            raise ValueError(f"Use --sessions with --live and 1 to {limit} sessions")
        if args.verify and (not args.live or not args.record or args.sessions is not None):
            raise ValueError("Use --verify with --live and --record, without --sessions")
        for path in filter(None, (args.record, args.verify)):
            if path.exists() or path.is_symlink():
                raise ValueError(f"Already exists: {path}")
        if args.verify:
            record, results = args.record.resolve(), args.verify.resolve()
            if record == results or record in results.parents or results in record.parents:
                raise ValueError("Keep --record and --verify paths separate")
        bundle = None
        if not worker:
            if args.demo:
                if args.sources or args.view:
                    raise ValueError("--demo supplies the sources and app entry point")
                args.sources = [HOST / "examples/Market.swift"]
            opened = args.sources
            bundle = resolve_sources(args)
        if not worker and args.hot:
            from hot import explore as explore_hot

            def refresh():
                args.sources = opened
                resolve_sources(args)

            status, steps = explore_hot(args, runner, build, refresh, emit, append, max_bytes)
            if status or not args.record:
                return status
        inputs = [worker / "app"] if worker else args.sources

        initial = revision()
        app = inputs[0] if worker else build(args, runner)
        check_revision()
        if not worker and args.hot:
            # The recording ran on patched code. Its checks are saved, and verified, against a fresh build.
            cases = [("Recording", steps)]
            counts = {"step": len(steps)}
        elif args.sessions is None:
            status = single()
            cases = [("Recording", steps)]
            counts = {"step": len(steps)}
        else:
            from live_pool import multiplex

            histories = {i: [] for i in range(1, args.sessions + 1)}
            status = multiplex(app, args.timeout, runner, histories, append, check_revision, max_bytes, compact)
            cases = [(f"Session {i}", history) for i, history in histories.items()]
            counts = {"sessions": args.sessions}
        if status:
            return status
        if args.record:
            suite = runner["scenarios"](cases)
            check_revision()
            args.record.parent.mkdir(parents=True, exist_ok=True)
            with tempfile.TemporaryDirectory(dir=args.record.parent) as temp:
                checks = Path(temp) / "checks.json"
                checks.write_text(json.dumps(suite, indent=2) + "\n")
                os.link(checks, args.record)
            emit({"ok": True, "recorded": str(args.record), **counts})
        if args.verify:
            verifying = True
            return verify()
        return 0
    except (OSError, ValueError, RecursionError, subprocess.SubprocessError) as error:
        location = {"step": index} if args.sessions is None else {"session": None}
        if verifying:
            location = {"verification": str(args.verify), "step": None}
        emit({"ok": False, **location, "error": str(error)})
        return 2


def mount(path, *, target=None, readonly=False):
    import csv
    import io

    spec = io.StringIO()
    fields = ["type=bind", f"src={path}", f"dst={target or path}"]
    if readonly:
        fields.append("readonly")
    csv.writer(spec, lineterminator="").writerow(fields)
    return ["--mount", spec.getvalue()]


def docker(inputs, output):
    if not shutil.which("docker"):
        raise ValueError("--docker needs a local Docker engine, or omit it to use swiftc on PATH")
    cache = Path(os.getenv("XDG_CACHE_HOME") or Path.home() / ".cache") / "vphone-swift-docker"
    cache.mkdir(mode=0o700, parents=True, exist_ok=True)
    command = [
        "docker", "run", "--rm", "--init", "--network=none", "--cap-drop=ALL",
        "--security-opt=no-new-privileges", "--user", f"{os.getuid()}:{os.getgid()}",
        "-e", "VPHONE_HOST_DOWNLOAD=0",
        "-e", "HOME=/cache", "-e", "XDG_CACHE_HOME=/cache", *(("-e", "VPHONE_DARK=1") if "VPHONE_DARK" in os.environ else ()),
    ]
    command.extend(mount(HOST, readonly=True))
    for path in dict.fromkeys(inputs):
        if not path.is_relative_to(HOST):
            command.extend(mount(path, readonly=True))
    return [*command, *mount(cache.resolve(), target="/cache"), *mount(output), IMAGE]


def package_plan(args):
    """The packages the app imports, or None, after noting what the user should know about them."""
    path = args.selection.packages if getattr(args, "selection", None) else None
    if not path:
        return None, []
    data = json.loads(path.read_text())
    args.package_notes, args.package_remarks = data["notes"], data.get("remarks", [])
    args.package_language = getattr(args, "language", None) or args.selection.source
    args.problems = [*getattr(args, "problems", ()), *(f"package {name}: {why}" for name, why in data["problems"].items())]
    return (path if data["modules"] else None), [path, *(Path(folder) for folder, _ in data["packages"].values())]


def host_command(args, output, resources, project=None):
    sources = [p.resolve(strict=True) for p in args.sources]
    flow = args.flow_file != args.checks
    checks = args.flow_file.resolve(strict=True)
    for path in [*sources, checks]:
        if not path.is_file():
            raise ValueError(f"expected a file: {path}")
    command = []
    engine = []
    plan, folders = (None, []) if args.engine == "web" else package_plan(args)
    if plan and args.pack:
        raise ValueError("apps that use Swift packages can't be packed yet")
    if args.engine == "web":
        sys.path.insert(0, str(HOST / "web"))
        import engine as web

        if any(step[:1] == ["did"] for steps in json.loads(checks.read_text()).values() for step in steps):
            raise ValueError("--engine web has no \"did\" step yet")
        for name in ("appearance", "slide", "adjust", "pick", "taps", "press", "drag", "pinch", "rotate", "pointer", "spread", "pan"):
            if any(step[:1] == [name] for steps in json.loads(checks.read_text()).values() for step in steps):
                raise ValueError(f"--engine web has no \"{name}\" step yet")
        image, root = web.prepare()
        apps = root.with_name(root.name + "-apps")
        apps.mkdir(mode=0o700, exist_ok=True)
        command = [*web.container((root, "/engine")), *mount(apps, target="/cache"), *mount(HOST, readonly=True)]
        inputs = [*sources, checks, *([resources] if resources else [])]
        if args.project:
            file, folders, problems = project.enter_context(web.project(args.reader, image, update=args.update_packages))
            args.problems += [f"package {name}: {why}" for name, why in problems.items()]
            inputs += folders
            engine = ["--web-project", file]
        for path in dict.fromkeys(inputs):
            if not path.is_relative_to(HOST):
                command.extend(mount(path, readonly=True))
        command.extend([*mount(output), image])
        engine += ["--web", web.NAME]
    elif args.docker:
        extra = [HOST.parent / "LICENSE", Path(__file__).resolve()] if args.pack else []
        command = docker([*sources, checks, *extra, *folders, *([resources] if resources else [])], output)
    elif not shutil.which("swiftc"):
        raise ValueError("swiftc not found on PATH. Install Swift for Linux or rerun with --docker.")
    command.extend([HOST / "run", *sources, *engine, "--checks", checks,
                    "--swift-version", args.swift_version, "--default-isolation", args.default_isolation])
    if flow:
        command.append("--flow")
    if args.project and args.engine != "web":
        command.extend(["--module", args.project["target"]])
    if args.view is not None:
        command.extend(["--view", args.view])
    if resources:
        command.extend(["--resources", resources])
    if plan:
        command.extend(["--packages", plan, "--package-language", args.package_language])
    return command


def invoke(command, project, resources=None):
    if command[0] == HOST / "run" and "--portable" not in command:
        try:
            status, result = load_runner(HOST)["result"]([str(arg) for arg in command[1:]])
        except SystemExit as error:
            status, result = error.code, None
    else:
        if IMAGE in command:
            print("Docker: pinned Swift 6.4.4 (1.35 GB download if missing)", file=sys.stderr)
        process = subprocess.run(command, stdout=subprocess.PIPE, check=False)
        status, result = process.returncode, process.stdout
    if not result or status not in (0, 1, 2):
        raise ValueError(f"{command[0]} exited {status} without a Swift host result")
    summary = json.loads(result)
    if project:
        summary["project"] = project
    if resources:
        summary["resources"] = resources
    return status, summary


def pack(args):
    import tempfile

    if not args.pack.name.endswith(".tar.xz"):
        raise ValueError("--pack needs a new .tar.xz file")
    if args.pack.exists() or args.pack.is_symlink():
        raise FileExistsError(f"Already exists: {args.pack}")
    args.pack.parent.mkdir(parents=True, exist_ok=True)
    with (
        tempfile.TemporaryDirectory(dir=args.pack.parent.resolve()) as tmp,
        compiled(args) as (resources, report),
    ):
        archive = Path(tmp) / "bundle.tar.xz"
        command = host_command(args, Path(tmp), resources)
        status, summary = invoke([*command, "--portable", "--prepare", archive], args.project, report)
        if not status:
            archive.chmod(0o600)
            os.link(archive, args.pack)
            summary["archive"] = str(args.pack)
        return status, summary


def run(args, worker):
    if worker:
        return execute(args, worker)
    with compiled(args) as (resources, report):
        return execute(args, worker, resources, report)


def execute(args, worker, resources=None, report=None):
    output = args.output or Path("runs") / f"swift-{time.time_ns()}"
    with ExitStack() as project:
        args.problems = []
        if worker:
            command = [sys.executable, "-B", worker / "swift-host/run", "--portable", "--binary", worker / "app",
                       "--checks", args.checks.resolve(strict=True)]
        else:
            command = host_command(args, output.resolve(), resources, project)
        output.mkdir(parents=True, mode=0o700)
        status, summary = invoke([
            *command, "--output", output.resolve() / "swift-host",
            "--jobs", str(2 if args.parallel is None else args.parallel),
            "--repeat", str(1 if args.repeat is None else args.repeat),
            "--timeout", str(10 if args.timeout is None else args.timeout),
            *(("--orders", str(args.orders)) if args.orders is not None else ()),
            *(("--order", str(args.order)) if args.order is not None else ()),
        ], args.project, report)
    if args.problems:
        summary["left_out"] = args.problems
    if notes := getattr(args, "package_notes", None):
        summary["replaced_packages"] = notes
    if remarks := getattr(args, "package_remarks", None):
        summary["package_remarks"] = remarks
    (output / "summary.json").write_text(json.dumps(summary, indent=2) + "\n")
    return status, summary


def build(args, runner, **options):
    with compiled(args) as (args.resources, report):
        args.packages, _ = package_plan(args)
        for note in getattr(args, "package_notes", ()):
            print("Package:", note, file=sys.stderr)
        for remark in getattr(args, "package_remarks", ()):
            print(remark, file=sys.stderr)
        for problem in getattr(args, "problems", ()):
            print("Not used:", problem, file=sys.stderr)
        for problem in report["skipped"] if report else ():
            print("Not loaded:", problem, file=sys.stderr)
        return runner["build"](args, eventual=True, **options)[0]


def evidence(results, failure):
    return results / failure["directory"] / (failure.get("frames") or ["app.log"])[-1]


def show(summary):
    if project := summary.get("project"):
        print(f"Target {project['target']!r}: {len(project['sources'])} Swift files only (not an Xcode build)")
        for item in project.get("left_out", ()):
            print("Left out:", item)
    if resources := summary.get("resources"):
        from app_resources import summary as describe

        print("Resources:", describe(resources))
        for problem in resources["skipped"]:
            print("Not loaded:", problem)
    for problem in summary.get("left_out", ()):
        print("Not used:", problem)
    for note in summary.get("replaced_packages", ()):
        print("Package:", note)
    for remark in summary.get("package_remarks", ()):
        print(remark)
    if modules := summary.get("stand_ins"):
        print("Compiled, but nothing real behind them:", ", ".join(modules))
    if "error" in summary:
        print(f"vphone swift: {summary['error']}", file=sys.stderr)
        return
    if "archive" in summary:
        print(f"Private bundle: {summary['archive']} ({summary['bytes']} bytes, Linux {summary['machine']})")
        print("SHA-256:", summary["sha256"])
        print("Checks not run. Extract in an empty directory, then run ./vphone-check/run")
        return
    for request in summary.get("unanswered", ()):
        print("Not in the responses file:", request)
    for call in summary.get("ignored", ()):
        print("Ignored:", call)
    for call in summary.get("reached", ()):
        print("Not real:", call)
    for warning in summary.get("warnings", ()):
        print("Warning:", warning)
    path = Path(summary["output"])
    passed = summary["scenarios"] - summary["failed"]
    build = "cached" if summary["build"] == "hit" else summary["build"]
    print(f"{passed}/{summary['scenarios']} passed · {summary['jobs']} jobs · "
          f"{build} · {summary['elapsed_ms']} ms in {summary.get('engine', 'Swift host')}")
    if lenient := summary.get("lenient_steps"):
        print(f"{lenient} steps passed only by lenient matching; see 'lenient' in the report")
    if notes := summary.get("notes"):
        print(f"Notes: {notes}, such as where this host differs from Maestro. See 'notes' in the report")
    if "orders" in summary and not summary["order_draws"] and summary["orders"][1] > 1:
        print('No two answers were due together, so every order was the same. Give such answers the same "wait"')
    if failure := summary.get("first_failure"):
        if "order" in failure:
            print(f"Order {failure['order']} failed. Repeat it with --order {failure['order']}")
        step = f" step {failure['failed_step']}" if "failed_step" in failure else ""
        print(f"FAIL {failure['name']}{step}: {failure['error']}")
        print("Evidence:", evidence(path, failure))
    else:
        print("Screens:", path / "0001")
    print("Report:", path / "report.json")


def main(worker=None):
    if sys.argv[1:2] == ["explore"]:
        return explore(worker)
    if sys.argv[1:2] == ["grid"] and not worker:
        sys.path.insert(0, str(HOST))
        from grid import main as grid

        return grid(sys.argv[2:])
    if sys.argv[1:2] == ["test"] and not worker:
        from swift_tests import main as test

        return test(sys.argv[2:])
    args = options(worker)
    choose_scheme(args)
    args.project = None
    try:
        if worker:
            if is_flow(args.checks):
                raise ValueError("A packed worker runs JSON checks only. Run Maestro flows from a checkout")
            status, summary = run(args, worker)
        else:
            with flow_file(args) as args.flow_file:
                resolve_sources(args)
                status, summary = pack(args) if args.pack else run(args, worker)
    except (OSError, ValueError) as error:
        status, summary = 2, {"ok": False, "error": str(error)}
    if args.json:
        print(json.dumps(summary))
    else:
        show(summary)
    return status


if __name__ == "__main__":
    os.umask(0o077)
    sys.exit(main())
