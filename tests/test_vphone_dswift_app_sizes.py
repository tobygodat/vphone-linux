"""Keep apps from growing unnoticed. An app should only carry the parts of the host that it uses.

Over a limit on purpose? Run `python3 tests/test_vphone_dswift_app_sizes.py record`, commit app-sizes.json, and say why in
the pull request."""

import json
import os
import platform
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from collections import Counter
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
RECORD = Path(__file__).with_name("app-sizes.json")
SPARE = 10_000
PLAIN = 'import SwiftUI\nstruct Root: View { var body: some View { Text("Hello") } }\n'
APPS = ("Market", "Plain text")
# Asks the linker for a map of the app. The host's own modules are not linked, so they build as always.
COMPILER = """#!/bin/bash
for word; do case $word in app|*/app) set -- "$@" -Xlinker -Map=%s;; esac; done
exec %s "$@"
"""


def swift_version():
    return re.search(r"Swift version (\S+)", subprocess.run(["swiftc", "--version"], capture_output=True, text=True).stdout)[1]


def build(name, folder, *, mapped=False):
    """Return the size of the stripped app, and what the linker's map says if asked for."""
    folder.mkdir()
    env = dict(os.environ, XDG_CACHE_HOME=str(folder / "cache"))
    if mapped:
        wrapper = folder / "bin/swiftc"
        wrapper.parent.mkdir()
        wrapper.write_text(COMPILER % (folder / "map", shutil.which("swiftc")))
        wrapper.chmod(0o755)
        env["PATH"] = f"{wrapper.parent}:{env['PATH']}"
    if name == "Market":
        source, checks = ROOT / "swift-host/examples/Market.swift", ROOT / "swift-host/examples/market.json"
        view = []
    else:
        source, checks, view = folder / "Root.swift", folder / "checks.json", ["--view", "Root"]
        source.write_text(PLAIN)
        checks.write_text('{"check": [["expect", "Hello"]]}')
    result = subprocess.run([ROOT / "vphone", "swift", source, *view, "--checks", checks, "--output", folder / "out"],
                            cwd=folder, env=env, capture_output=True, text=True, timeout=300)
    if result.returncode:
        raise AssertionError(result.stdout + result.stderr)
    app, = (folder / "cache/vphone-swift-host").glob("*/app")
    subprocess.run(["strip", "-o", folder / "app", app], check=True)
    return (folder / "app").stat().st_size, read_map((folder / "map").read_text()) if mapped else None


def read_map(text):
    """How many bytes each object file adds, and, on GNU ld, which file and name brought it in."""
    def short(path):
        return re.sub(r".*[/(]([^/()]+)\)?$", r"\1", path)

    header, _, memory = text.partition("Memory map")
    if memory:
        brought = {short(file): (short(by), name) for file, by, name in
                   re.findall(r"^(\S+\))\s+(\S+) \((.*)\)$", header.partition("Discarded input sections")[0], re.MULTILINE)}
        sections = re.findall(r"^ \S+\s+0x([0-9a-f]+)\s+0x([0-9a-f]+) (\S+\.o\)?)$",
                              memory.partition("Cross Reference")[0], re.MULTILINE)
    else:
        brought = {}
        sections = re.findall(r"^ *([0-9a-f]+) +[0-9a-f]+ +([0-9a-f]+) +\d+ +(\S.*?\.o\)?):\(", text, re.MULTILINE)
    sizes = Counter()
    for address, size, file in sections:
        # Sections without an address are not loaded, and strip removes them.
        if int(address, 16) and int(size, 16):
            sizes[re.sub(r"^app-\d+\.o$", "the app itself", short(file))] += int(size, 16)
    if not sizes:
        raise ValueError("linker map contains no object files with loaded sections")
    return sizes, brought


def growth(before, sizes, brought):
    lines = []
    for file in sorted(sizes, key=lambda file: before.get(file, 0) - sizes[file]):
        more = sizes[file] - before.get(file, 0)
        if more <= 0:
            break
        line = f"  {file}: +{more:,} bytes"
        if file not in before:
            line += ", new" + (", because {} uses {}".format(*brought[file]) if file in brought else "")
        lines.append(line)
    return "\n".join(lines)


def record():
    apps = {}
    with tempfile.TemporaryDirectory() as temp:
        for name in APPS:
            size, (files, _) = build(name, Path(temp).resolve() / name.replace(" ", "-"), mapped=True)
            apps[name] = {"limit": -(-(size + SPARE) // 1000) * 1000, "size": size, "files": dict(sorted(files.items()))}
    RECORD.write_text(json.dumps({"swift": swift_version(), "apps": apps}, indent=1) + "\n")


class AppSizes(unittest.TestCase):
    def test_the_limits_are_for_the_pinned_swift(self):
        """Without this, a new toolchain would skip the limits and nobody would see it."""
        pinned = re.search(r'IMAGE = "swift:([\d.]+)', (ROOT / "tools/vphone_swift.py").read_text())[1]
        self.assertEqual(json.loads(RECORD.read_text())["swift"], pinned, "record the sizes again with the new Swift")

    def test_the_message_names_the_files_that_grew(self):
        sizes, brought = read_map("""Archive member included because of file (symbol)

/cache/SwiftUI.a(Navigation.o)
                              /cache/SwiftUI.a(ViewTree.o) (NavigationScreen)

Discarded input sections

 .text          0x0000000000000000       0x99 /cache/SwiftUI.a(Views.o)

Memory map

 .text          0x0000000000001000      0x100 /cache/SwiftUI.a(ViewTree.o)
 .text.long_name
                0x0000000000002000      0x400 /cache/SwiftUI.a(Navigation.o)
 .rodata        0x0000000000003000       0x10 /tmp/work/app-1.o
 .symtab        0x0000000000000000      0x500 /cache/SwiftUI.a(ViewTree.o)
""")
        self.assertEqual(growth({"ViewTree.o": 200, "the app itself": 16, "Gone.o": 5}, sizes, brought),
                         "  Navigation.o: +1,024 bytes, new, because ViewTree.o uses NavigationScreen\n  ViewTree.o: +56 bytes")

    def test_lld_reports_growth_by_object_not_by_symbol(self):
        sizes, brought = read_map("""             VMA              LMA     Size Align Out     In      Symbol
           16e60            16e60       24     4 .text
           16e60            16e60       1a     4         /cache/SwiftUI.a(ViewTree.o):(.text)
           16e60            16e60       1a     1                 draw
           16e7a            16e7a        6     2         /cache/SwiftUI.a(ViewTree.o):(swift5_types)
           16e80            16e80        4     4         /tmp/app-1.o:(.rodata)
           16e84            16e84       18     8         <internal>:(.dynamic)
           16e84            16e84        0     8         /lib/crtendS.o:(.tm_clone_table)
               0                0       80     1         /tmp/app-1.o:(.debug_info)
""")
        self.assertEqual(sizes, {"ViewTree.o": 32, "the app itself": 4})
        self.assertEqual(growth({"ViewTree.o": 12}, sizes, brought), "  ViewTree.o: +20 bytes\n  the app itself: +4 bytes, new")

    def test_empty_or_unrecognized_maps_cannot_record_an_empty_baseline(self):
        for text in ("", "unknown format", "VMA LMA Size Align Out In Symbol\n  ab ab 1c 1 <internal>:(.interp)\n"):
            with self.subTest(text=text), self.assertRaisesRegex(ValueError, "no object files"):
                read_map(text)

    @unittest.skipUnless(shutil.which("swiftc") and shutil.which("objcopy"), "needs Swift and objcopy on PATH")
    def test_a_crash_report_names_functions_without_unwind_tables(self):
        with tempfile.TemporaryDirectory() as temp:
            work = Path(temp)
            (work / "Root.swift").write_text("""import SwiftUI
struct Broken: View {
    let place: Int
    var body: some View { Text(["one"][place]) }
}
struct Root: View {
    @State var place = 0
    var body: some View { VStack { Button("Next") { place = 5 }; Broken(place: place) } }
}
""")
            (work / "checks.json").write_text('{"check": [["tap", "Next"], ["expect", "never"]]}')
            result = subprocess.run([ROOT / "vphone", "swift", work / "Root.swift", "--view", "Root", "--checks", work / "checks.json",
                                     "--output", work / "out"], env=dict(os.environ, SWIFT_BACKTRACE="enable=yes,color=no"),
                                    capture_output=True, text=True, timeout=300)
            self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
            log, = (work / "out").rglob("app.log")
            self.assertIn("Index out of range", log.read_text(errors="replace"))
            self.assertIn("Broken.body.getter", log.read_text(errors="replace"))

    @unittest.skipUnless(shutil.which("swiftc") and shutil.which("strip"), "needs Swift and strip on PATH")
    def test_apps_stay_within_their_limits(self):
        recorded = json.loads(RECORD.read_text())
        if platform.machine() != "x86_64" or len(os.sched_getaffinity(0)) < 2 or swift_version() != recorded["swift"]:
            self.skipTest(f"the limits are for x86-64, two or more CPUs and Swift {recorded['swift']}")
        with tempfile.TemporaryDirectory() as temp:
            for name in APPS:
                with self.subTest(app=name):
                    folder, app = Path(temp).resolve() / name.replace(" ", "-"), recorded["apps"][name]
                    size, _ = build(name, folder)
                    if size > app["limit"]:
                        _, files = build(name, folder.with_name(folder.name + "-map"), mapped=True)
                        self.fail(f"{name} is {size:,} bytes stripped. Its limit is {app['limit']:,}, and it was {app['size']:,} when "
                                  f"that was set. Object files that grew since:\n{growth(app['files'], *files)}\n{__doc__.partition(chr(10) * 2)[2]}")


if __name__ == "__main__":
    if sys.argv[1:] == ["record"]:
        record()
    else:
        unittest.main()
