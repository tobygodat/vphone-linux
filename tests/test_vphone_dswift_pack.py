"""Build a real private recording, relocate it and compare with the source runner."""

import base64
import hashlib
import http.client
import json
import os
import platform
import select
import shutil
import subprocess
import tempfile
import unittest
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
EXAMPLES = ROOT / "swift-host/examples"
DOCKER = ["--docker"] if os.getenv("VPHONE_TEST_SWIFT_DOCKER") == "1" else []
HAS_TOOLCHAIN = platform.machine() in ("x86_64", "aarch64") and (DOCKER or shutil.which("swiftc"))


class SwiftBundle(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.work = Path(tmp.name) / "private, local"
        self.work.mkdir()
        self.builder = [ROOT / "vphone", "swift", *DOCKER]
        self.env = dict(os.environ, XDG_CACHE_HOME=str(self.work / "cache"))

    def invoke(self, *args, status=0, env=None):
        result = subprocess.run([*args, "--json"], cwd=self.work, env=env or self.env,
                                capture_output=True, text=True, timeout=120, check=False)
        self.assertEqual(result.returncode, status, result.stdout + result.stderr)
        return json.loads(result.stdout)

    def test_no_clobber(self):
        target = self.work / "existing.tar.xz"
        target.write_bytes(b"untouched")
        self.invoke(*self.builder, "--demo", "--pack", target, status=2)
        self.assertEqual(target.read_bytes(), b"untouched")
        self.invoke(*self.builder, "--demo", "--pack", "bad.zip", status=2)
        self.assertFalse((self.work / "bad.zip").exists())

    def unpack(self, summary):
        archive = self.work / summary["archive"]
        self.assertEqual(archive.stat().st_mode & 0o777, 0o600)
        self.assertEqual(archive.stat().st_size, summary["bytes"])
        self.assertEqual(hashlib.sha256(archive.read_bytes()).hexdigest(), summary["sha256"])
        subprocess.run(["tar", "xf", archive], cwd=self.work, check=True)
        bundle = self.work / f"relocated {archive.stem}"
        (self.work / "vphone-check").rename(bundle)
        manifest = json.loads((bundle / "manifest.json").read_bytes())
        paths = {"app", "run", "README.txt", "LICENSE", "checks.json", "vphone_swift.py", "swift-host/run",
                 "swift-host/render.py", "swift-host/layout.py", "swift-host/motion.py", "swift-host/lists.py", "swift-host/cells.py", "swift-host/gauges.py", "swift-host/mesh.py", "swift-host/paint.py", "swift-host/live_pool.py", "notices/Swift.txt", "notices/Foundation.txt",
                 "notices/ICU.txt", "notices/Inter.txt", "notices/SourceSerif.txt", "swift-host/text.py", "swift-host/shades.py", "swift-host/typeset.py", "swift-host/icons.py",
                 "swift-host/font/metrics.json", "swift-host/font/serif.json",
                 "swift-host/font/fitted.json", "swift-host/font/Inter.woff2", "swift-host/font/SourceSerif.woff2",
                 "preview", "replay", "swift-host/preview", "swift-host/replay", "swift-host/replay.html",
                 "swift-host/recorder/index.html", "swift-host/recorder/preview.css",
                 "swift-host/recorder/film.js", "swift-host/recorder/preview.js",
                 "swift-host/recorder/screen.js"}
        self.assertEqual(set(manifest["files_sha256"]), paths)
        files = {str(p.relative_to(bundle)) for p in bundle.rglob("*") if p.is_file()}
        self.assertEqual(files, paths | {"manifest.json"})
        for name, expected in manifest["files_sha256"].items():
            data = (bundle / name).read_bytes()
            self.assertEqual(hashlib.sha256(data).hexdigest(), expected)
            self.assertNotIn(os.fsencode(self.work), data)
        self.assertIn("GLIBC", manifest["minimum_versions"])
        plugin = ROOT / "swift-host/preview_macro.py"
        self.assertEqual(manifest["inputs_sha256"]["host"][plugin.name], hashlib.sha256(plugin.read_bytes()).hexdigest())
        return bundle

    @unittest.skipUnless(HAS_TOOLCHAIN, "needs Linux x86-64 or Arm64 Swift or VPHONE_TEST_SWIFT_DOCKER=1")
    def test_private_viewers(self):
        archive = self.work / "runner.tar.gz"
        subprocess.run([ROOT / "tools/package-runner.sh", "--linux-only", archive], check=True)
        subprocess.run(["tar", "xf", archive], cwd=self.work, check=True)
        builder = [self.work / "vphone", "swift", *DOCKER]
        bundle = self.unpack(self.invoke(*builder, "--demo", "--pack", "live.tar.xz"))
        (self.work / "python3").symlink_to(shutil.which("python3"))
        env = {"PATH": str(self.work)}
        preview = bundle / "preview"
        for flags in (["--watch"], ["Other.swift"], ["--checks", "checks.json"], ["--binary", "app"],
                      ["--timeout", "86401"]):
            result = subprocess.run([preview, *flags], env=env, capture_output=True, timeout=5)
            self.assertEqual(result.returncode, 2, result.stderr)

        server = subprocess.Popen([preview], env=env, stdout=subprocess.PIPE, text=True)
        self.addCleanup(server.stdout.close)
        self.addCleanup(server.wait, 10)
        self.addCleanup(server.terminate)
        self.assertTrue(select.select([server.stdout], [], [], 10)[0], "no preview URL")
        url = server.stdout.readline().strip()
        self.assertRegex(url, r"^http://127\.0\.0\.1:\d+/$")
        origin = url.rstrip("/")

        def request(path, status, steps=None, site=origin):
            conn = http.client.HTTPConnection(origin.removeprefix("http://"), timeout=10)
            self.addCleanup(conn.close)
            headers = {"Origin": site, "Content-Type": "application/json"}
            conn.request("GET" if steps is None else "POST", path,
                         None if steps is None else json.dumps(steps), headers)
            response = conn.getresponse()
            self.assertEqual(response.status, status)
            return response.read()

        for path in ("/", "/preview.js", "/preview.css"):
            self.assertTrue(request(path, 200))
        for path in ("/changes", "/app", "/checks.json", "/../manifest.json"):
            request(path, 404)
        request("/initial", 403, site="null")
        request("/frame", 403, [], site="null")
        request("/frame", 400, {"sources": ["Other.swift"]})
        request("/frame", 413, [["enter", "First name", "x" * 32768]])
        self.assertIn(b"$24", request("/initial", 200))
        steps = [["tap", "more"], ["enter", "First name", "Lee"], ["tap", "Place order"],
                 ["expect", "For Lee"]]
        self.assertIn(b"For Lee", request("/frame", 200, steps))
        steps[-1] = ["expect", "For Mara"]
        failure = json.loads(request("/frame", 422, steps))
        self.assertEqual(failure["failed"], 4)
        server.terminate()
        server.wait(10)

        checks = self.work / "other.json"
        checks.write_text(json.dumps({"receipt": steps}))
        result = self.invoke(bundle / "run", "--checks", checks, env=env, status=1)
        host = Path(result["output"])
        frame = host / "0001" / result["first_failure"]["frames"][-1]
        self.assertEqual(frame.read_text(), failure["svg"])
        (bundle / "app").unlink()
        result = subprocess.run([preview], env=env, capture_output=True, timeout=5)
        self.assertEqual(result.returncode, 2)
        self.assertIn(b"bundled app", result.stderr)
        subprocess.run([bundle / "replay", host.parent], env=env, check=True)
        page = host.parent / "replay.html"
        self.assertEqual(page.stat().st_mode & 0o777, 0o600)
        self.assertIn("For Mara", page.read_text())
        payload = json.loads(page.read_text().split('type="application/json">')[1].split("</script>")[0])
        phone = json.loads(zlib.decompress(base64.b64decode(payload["phone"])))
        last = phone["frames"]["0"][-1]
        self.assertEqual(base64.b64decode(phone["images"][last]).decode(), failure["phone"])
        selected = host.parent / "failure.html"
        subprocess.run([bundle / "replay", host.parent, "--run", "first-failure", "--output", selected],
                       env=env, check=True)
        single = json.loads(selected.read_text().split('type="application/json">')[1].split("</script>")[0])
        self.assertEqual(single.pop("selection"), {"index": 1, "total": 1})
        self.assertEqual(single, payload)

    def compare(self, source, replay):
        dirs = [Path(s["output"]) for s in (source, replay)]
        results = []
        for path, summary in zip(dirs, (source, replay)):
            self.assertEqual(summary, json.loads((path.parent / "summary.json").read_bytes()))
            cases = json.loads((path / "report.json").read_bytes())["results"]
            self.assertEqual(len({case.pop("pid") for case in cases}), summary["scenarios"])
            results.append(cases)
        self.assertEqual(*results)
        for case in results[0]:
            for name in ["trace.json", "app.log", *case["frames"]]:
                self.assertEqual(*[(p / case["directory"] / name).read_bytes() for p in dirs])

    @unittest.skipUnless(HAS_TOOLCHAIN, "needs Linux x86-64 or Arm64 Swift or VPHONE_TEST_SWIFT_DOCKER=1")
    def test_relocate_and_rebuild(self):
        src = self.work / "Shop copy.swift"
        src.write_text((EXAMPLES / "Market.swift").read_text() + "\n#Preview { Market() }\n")
        suite = self.work / "checkout.json"
        args = [*self.builder, src, "--checks", suite]
        suite.write_text('{"invalid":[["tap","more"]]}')
        self.invoke(*args, "--pack", "invalid.tar.xz", status=2)
        self.assertFalse((self.work / "invalid.tar.xz").exists())
        suite.write_bytes((EXAMPLES / "market.json").read_bytes())
        (self.work / ".env").write_text("must stay here")
        for status in (0, 1):
            if status:
                stamp = src.stat().st_mtime_ns
                src.write_text(src.read_text().replace("delivery ? 6", "delivery ? 9"))
                os.utime(src, ns=(stamp, stamp))
            bundle = self.unpack(self.invoke(*args, "--pack", f"shop-{status}.tar.xz"))
            repeats = ["--repeat", "3", "--parallel", "2"]
            source = self.invoke(*args, *repeats, status=status)
            worker = bundle / "run"
            offline = {"PATH": "/usr/bin:/bin"}
            replay = self.invoke(worker, *repeats, status=status, env=offline)
            self.compare(source, replay)
            self.assertEqual(replay["failed"], 3 * status)
            if status:
                self.assertEqual(replay["first_failure"]["failed_step"], 6)
                self.assertIn("$57", replay["first_failure"]["error"])
        src.unlink()
        suite.write_text('{"other":[["tap","more"],["eventually","$48","500"]]}')
        replay = self.invoke(worker, "--checks", suite, env=offline)
        self.assertEqual(replay["scenarios"], 1)
        for flags in (["--repeat", "5001"], ["--jobs", "65"], ["--timeout", "0"]):
            self.assertFalse(self.invoke(worker, *flags, env=offline, status=2)["ok"])
