"""Edit one file of a multi-file Swift app and check what the next build reuses."""

import http.client
import json
import os
import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
OLD = (1_200_000_000, 1_200_000_000)
DRIVER = """#!/usr/bin/env python3
import subprocess, sys
extra = ["-driver-show-incremental"] if "-incremental" in sys.argv else []
result = subprocess.run(["{swiftc}", *sys.argv[1:], *extra], stdout=-1, stderr=-2, text=True)
lines = result.stdout.splitlines(True)
with open("{log}", "a") as log:
    log.writelines(line for line in lines if "remark: Incremental" in line)
if "--wrap=main" in sys.argv:
    with open("{log}.links", "a") as log:
        print("--gc-sections" in sys.argv, "-use-ld=lld" in sys.argv, file=log)
    with open("{log}.optimization", "a") as log:
        print(next(flag for flag in sys.argv if flag.startswith("-O")), file=log)
sys.stdout.writelines(line for line in lines if "remark: Incremental" not in line)
sys.exit(result.returncode)
"""
FILES = {
    "App.swift": """import SwiftUI
@main struct Shop: App { var body: some Scene { WindowGroup { Receipt() } } }
#Preview { Receipt() }
""",
    "Receipt.swift": """import SwiftUI
struct Receipt: View {
    var body: some View {
        Text(show(Order().total))
        Footer()
    }
}
""",
    "Format.swift": """func show(_ total: Int) -> String { "whole \\(total)" }
func show(_ total: Double) -> String { "exact \\(total)" }
""",
    "Order.swift": "struct Order { var total = 24 }\n",
    "Footer.swift": """import SwiftUI
struct Footer: View { var body: some View { Text("Thanks 1") } }
""",
}


@unittest.skipUnless(shutil.which("swiftc"), "needs Swift")
class SwiftEdits(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.base = Path(temp.name)
        self.source = self.base / "Shop"
        self.source.mkdir()
        self.runs = 0
        self.log = self.base / "driver.log"
        compiler = self.base / "bin/swiftc"
        compiler.parent.mkdir()
        compiler.write_text(DRIVER.format(swiftc=shutil.which("swiftc"), log=self.log))
        compiler.chmod(0o755)
        self.env = dict(os.environ, XDG_CACHE_HOME=str(self.base / "cache"),
                        PATH=f"{compiler.parent}:{os.environ['PATH']}")
        for name, text in FILES.items():
            self.save(name, text)

    def save(self, name, text):
        path = self.source / name
        path.write_text(text)
        os.utime(path, OLD)

    def compiled(self):
        """Drain the driver's log. Object timestamps hide compilations with unchanged output."""
        lines = self.log.read_text().splitlines() if self.log.exists() else []
        self.log.unlink(missing_ok=True)
        return {name for line in lines if "Queuing" in line for name in re.findall(r"<= (\w+\.swift)", line)}

    def build(self, expected, *, status=0, view=()):
        """Return the summary, the compiler output and the names of the compiled files."""
        self.runs += 1
        checks = self.base / "checks.json"
        checks.write_text(json.dumps({"receipt": [["expect", expected]]}))
        output = self.base / str(self.runs)
        result = subprocess.run(
            [ROOT / "vphone", "swift", *sorted(self.source.glob("*.swift")), *view,
             "--checks", checks, "--output", output, "--json"],
            env=self.env, capture_output=True, text=True, check=False,
        )
        self.assertEqual(result.returncode, status, result.stdout + result.stderr)
        if status == 0:
            self.assertIn(expected, (output / "swift-host/0001/000.svg").read_text())
        return json.loads(result.stdout), result.stderr, self.compiled()

    @unittest.skipUnless(hasattr(os, "sched_getaffinity") and len(os.sched_getaffinity(0)) > 1, "needs parallel host")
    def test_edits_keep_section_collection_and_use_lld_when_available(self):
        self.build("whole 24")
        self.save("Footer.swift", FILES["Footer.swift"].replace("Thanks 1", "Thanks 2"))
        self.assertEqual(self.build("Thanks 2")[2], {"Footer.swift"})
        self.assertEqual(self.build("Thanks 2")[0]["build"], "hit")
        self.source = self.base / "Single"
        self.source.mkdir()
        for value, state in [("One", "built"), ("One", "hit"), ("Two", "built"), ("Two", "hit"), ("One", "hit")]:
            self.save("App.swift", FILES["App.swift"].split("#Preview")[0].replace("Receipt()", f'Text("{value}")'))
            self.assertEqual(self.build(value)[0]["build"], state)
        links = (self.base / "driver.log.links").read_text().splitlines()
        self.assertEqual(links, [f"True {bool(shutil.which('ld.lld'))}"] * 4)

    def test_fast_edits_keep_release_assertions_and_reuse_objects(self):
        footer = """import SwiftUI
struct Footer: View {
    var body: some View {
        var message = "First"
        assert({ message = "Debug"; return true }())
        return Text(message)
    }
}
"""
        self.save("Footer.swift", footer)
        self.build("First")
        self.save("Footer.swift", footer.replace("First", "Edited"))
        self.assertEqual(self.build("Edited")[2], {"Footer.swift"})
        self.assertEqual(self.build("Edited")[0]["build"], "hit")
        result = subprocess.run(
            [ROOT / "swift-host/run", *sorted(self.source.glob("*.swift")), "--checks", self.base / "checks.json",
             "--prepare", self.base / "prepared"],
            env=self.env, capture_output=True, text=True,
        )
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        modes = (self.base / "driver.log.optimization").read_text().splitlines()
        self.assertEqual(modes, ["-Onone", "-Onone", "-O"])

    def test_same_size_backdated_edits_reach_dependents(self):
        self.build("whole 24")
        self.save("Footer.swift", FILES["Footer.swift"].replace("Thanks 1", "Thanks 2"))
        summary, _, compiled = self.build("Thanks 2")
        self.assertEqual((summary["build"], compiled), ("built", {"Footer.swift"}))
        self.save("Order.swift", "struct Order { var total = 24. }\n".replace("24.", "2.5"))
        _, _, compiled = self.build("exact 2.5")
        self.assertLessEqual({"Order.swift", "Receipt.swift"}, compiled)
        self.assertNotIn("Footer.swift", compiled)
        summary, _, _ = self.build("exact 9.9", status=1)
        self.assertIn("exact 2.5", summary["first_failure"]["error"])

    def test_rewritten_sources_keep_incremental_builds(self):
        order = "import Foundation\n@objc class Order: NSObject { var total = 24 }\n"
        self.save("Order.swift", order)
        self.build("whole 24")
        self.save("Footer.swift", FILES["Footer.swift"].replace("Thanks 1", "Thanks 2"))
        self.assertEqual(self.build("Thanks 2")[2], {"Footer.swift"})
        self.save("Order.swift", order.replace("24", "2.5"))
        self.assertLessEqual({"Order.swift", "Receipt.swift"}, self.build("exact 2.5")[2])

    def test_error_and_repair_in_an_unchanged_file(self):
        self.build("whole 24")
        self.save("Order.swift", "struct Order { var price = 24 }\n")
        for _ in range(2):
            summary, _, _ = self.build("", status=2)
            self.assertIn("Receipt.swift:4:", summary["error"])
            self.assertIn("has no member 'total'", summary["error"])
        self.save("Order.swift", "struct Order { var total = 25 }\n")
        self.build("whole 25")

    def test_added_and_removed_files(self):
        self.build("whole 24")
        self.save("Extra.swift", "extension Order { var tax: Int { 3 } }\n")
        self.save("Receipt.swift", FILES["Receipt.swift"].replace("Order().total", "Order().tax"))
        self.build("whole 3")
        (self.source / "Extra.swift").unlink()
        summary, _, _ = self.build("", status=2)
        self.assertIn("has no member 'tax'", summary["error"])

    def test_warnings_repeat_until_fixed(self):
        warned = "func show(_ total: Int) -> String { let unused = 1; return \"whole \\(total)\" }\n"
        self.save("Format.swift", warned)
        self.assertIn("'unused'", self.build("whole 24")[1])
        self.save("Footer.swift", FILES["Footer.swift"].replace("Thanks 1", "Thanks 2"))
        self.assertIn("'unused'", self.build("Thanks 2")[1])
        self.save("Format.swift", FILES["Format.swift"])
        self.assertNotIn("warning", self.build("whole 24")[1])

    def test_link_failure_and_damaged_objects(self):
        self.save("App.swift", "import SwiftUI\n")
        summary, _, _ = self.build("", status=2)
        self.assertNotIn(".swift:", summary["error"].splitlines()[0])
        view = ("--view", "Receipt")
        self.build("whole 24", view=view)
        for path in self.base.glob("cache/vphone-swift-host/objects-*/*.o"):
            path.write_bytes(b"")
        self.save("Footer.swift", FILES["Footer.swift"].replace("Thanks 1", "Thanks 2"))
        self.build("Thanks 2", view=view)
        self.save("Footer.swift", FILES["Footer.swift"].replace("Thanks 1", "Thanks 3"))
        self.assertEqual(self.build("Thanks 3", view=view)[2], {"Footer.swift"})

    def test_language_settings_keep_separate_objects(self):
        self.save("Order.swift", "var price = 24\nstruct Order { var total: Int { price } }\n")
        checks = self.base / "language.json"
        checks.write_text('{"receipt": [["expect", "whole 24"]]}')

        def run(status, *language):
            self.runs += 1
            result = subprocess.run(
                [ROOT / "swift-host/run", *sorted(self.source.glob("*.swift")), *language,
                 "--checks", checks, "--output", self.base / str(self.runs)],
                env=self.env, capture_output=True, text=True, check=False,
            )
            self.assertEqual(result.returncode, status, result.stdout + result.stderr)
            return result.stdout + result.stderr, self.compiled()

        isolated = ("--default-isolation", "MainActor")
        run(0, *isolated)
        self.assertIn("concurrency-safe", run(2)[0])
        run(0, "--swift-version", "5")
        self.save("Footer.swift", FILES["Footer.swift"].replace("Thanks 1", "Thanks 2"))
        self.assertEqual(run(0, *isolated)[1], {"Footer.swift"})
        self.assertIn("concurrency-safe", run(2)[0])

    def test_watch_reuses_unchanged_files(self):
        server = subprocess.Popen(
            [ROOT / "swift-host/preview", *sorted(self.source.glob("*.swift")), "--watch"],
            env=self.env, text=True, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
        )
        self.addCleanup(server.stdout.close)
        self.addCleanup(server.wait, 10)
        self.addCleanup(server.terminate)
        origin = server.stdout.readline().strip().rstrip("/")
        self.assertTrue(self.log.exists(), "The first page would wait for the first build.")

        def request(method, path, status, **options):
            connection = http.client.HTTPConnection(origin.removeprefix("http://"), timeout=120)
            self.addCleanup(connection.close)
            connection.request(method, path, **options)
            response = connection.getresponse()
            self.assertEqual(response.status, status)
            return json.loads(response.read())

        def save(name, text):
            draft = self.source / "draft"
            draft.write_text(text)
            os.utime(draft, OLD)
            draft.replace(self.source / name)

        def replay(status):
            headers = {"Origin": origin, "Content-Type": "application/json",
                       "X-Revision": request("GET", "/initial", 200)["revision"]}
            frame = request("POST", "/frame", status, body="[]", headers=headers)
            return frame, self.compiled()

        self.assertIn("whole 24", replay(200)[0]["svg"])
        footer = FILES["Footer.swift"]
        save("Footer.swift", footer.replace("Thanks 1", "Thanks 2"))
        frame, compiled = replay(200)
        self.assertIn("Thanks 2", frame["svg"])
        self.assertEqual(compiled, {"Footer.swift"})
        save("Footer.swift", footer.replace("Thanks 1", "\\(oops)00"))
        self.assertIn("oops", replay(422)[0]["buildError"])
        save("Footer.swift", footer.replace("Thanks 1", "Thanks 3"))
        frame, compiled = replay(200)
        self.assertIn("Thanks 3", frame["svg"])
        self.assertEqual(compiled, {"Footer.swift"})
        self.assertEqual((self.source / "Footer.swift").stat().st_mtime, OLD[1])


if __name__ == "__main__":
    unittest.main()
