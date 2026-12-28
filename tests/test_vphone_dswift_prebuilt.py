"""Check that native code can only enter the cache from a matching, verified release."""

import hashlib
import io
import json
import os
import runpy
import sys
import tempfile
import unittest
import zipfile
from contextlib import redirect_stderr
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch

HOST = Path(__file__).resolve().parents[1] / "swift-host"

with patch.object(sys, "path", [str(HOST), *sys.path]):
    cache = runpy.run_path(str(HOST / "cache"))


class PrebuiltHost(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.manifest = dict(format=1, target="aarch64-unknown-linux-gnu", compiler="Swift 6.4.4",
                             parallel=True, tools=["swiftc", "frontend", "clang"], inputs={"Host.swift": "original"})
        self.folders = {v: self.root / v for v in ("plain", "waits")}
        self.archive = self.root / "release.zip"
        self.products = {f"{v}/{p}": b"module" for v in self.folders for p in cache["products"](self.manifest)}
        self.write_archive()
        self.pin = dict(revision="3" * 40, identity=cache["fingerprint"](self.manifest), sha256=cache["digest"](self.archive))
        self.pin_file = self.root / "prebuilt.json"
        self.pins()
        scope = patch.dict(cache["prebuilt"].__globals__, HERE=self.root, identity=lambda: self.manifest,
                           libraries=lambda mode: self.folders)
        scope.start()
        self.addCleanup(scope.stop)
        env = patch.dict(os.environ, VPHONE_HOST_DOWNLOAD="1")
        env.start()
        self.addCleanup(env.stop)

    def write_archive(self, corrupt=False):
        hashes = {name: hashlib.sha256(data).hexdigest() for name, data in self.products.items()}
        with zipfile.ZipFile(self.archive, "w") as archive:
            archive.writestr("manifest.json", json.dumps(dict(self.manifest, files=hashes)))
            for name in cache["NOTICES"]:
                archive.writestr(name, "notice")
            for name, data in self.products.items():
                archive.writestr(name, b"broken" if corrupt and name == "waits/Batch.o" else data)

    def pins(self):
        self.pin_file.write_text(json.dumps({self.manifest["target"]: self.pin}))

    def attempt(self, expected, *, folder="plain", error=None):
        messages = io.StringIO()
        with patch("urllib.request.urlopen", side_effect=error, return_value=io.BytesIO(self.archive.read_bytes())) as get:
            with redirect_stderr(messages):
                cache["prebuilt"](self.root / folder)
        if expected:
            self.assertEqual(len(messages.getvalue().splitlines()), 1)
            self.assertIn(expected, messages.getvalue())
            self.assertIn("compiling locally", messages.getvalue())
            self.assertFalse(any(folder.exists() for folder in self.folders.values()))
        return get

    def test_install_both_hosts_under_the_existing_build_lock(self):
        get = self.attempt(None, folder="waits")
        get.assert_called_once()
        self.assertEqual(get.call_args.args[0], "https://github.com/tobygodat/vphone-linux/releases/download/"
                         + "swift-host-" + "3" * 40 + "/aarch64-unknown-linux-gnu.zip")
        for path, data in self.products.items():
            self.assertEqual((self.root / path).read_bytes(), data)

    def test_build_links_both_variants_and_only_fetches_once(self):
        source = self.root / "Probe.swift"
        source.write_text("import SwiftUI\n")
        args = SimpleNamespace(sources=[source], view=None, swift_version="6", default_isolation="nonisolated")

        def compile_app(command, **kwargs):
            self.assertNotIn("-module-name", command)
            self.assertIn("--wrap=main", command)
            self.assertIn(Path(command[command.index("-I") + 1]).parent, self.folders.values())
            Path(command[-1]).write_bytes(b"app")

        with (patch.dict(os.environ, XDG_CACHE_HOME=str(self.root), VPHONE_HOST_STORE=""),
              patch.object(sys, "path", [str(HOST), *sys.path]),
              patch("os.sched_getaffinity", return_value={0, 1}, create=True),
              patch("shutil.which", return_value="/usr/bin/true"),
              patch("runpy.run_path", return_value=cache),
              patch.dict(cache["prebuilt"].__globals__, libraries=cache["libraries"]),
              patch.dict(cache["BUILD"].__globals__, compile_source=compile_app),
              patch("urllib.request.urlopen", return_value=io.BytesIO(self.archive.read_bytes())) as get):
            self.folders.update(cache["libraries"]("locate"))
            for waits in (False, True):
                for expected in ("built", "hit"):
                    app, result = cache["BUILD"](args, eventual=waits)
                    self.assertEqual(result, expected)
                    self.assertEqual(app.read_bytes(), b"app")
            get.assert_called_once()

    def test_wrong_pin_never_opens_the_archive(self):
        self.pin["sha256"] = "0" * 64
        self.pins()
        with patch("zipfile.ZipFile", side_effect=AssertionError("opened unverified bytes")):
            self.attempt("SHA-256").assert_called_once()

    def test_unsupported_builds_do_not_contact_github(self):
        self.attempt("no match", folder="hot").assert_not_called()
        for field in ("compiler", "parallel", "tools", "target", "inputs"):
            with self.subTest(field=field), patch.dict(self.manifest, {field: "other"}):
                self.attempt("no match").assert_not_called()
        with patch.dict(os.environ, VPHONE_HOST_DOWNLOAD="0"):
            self.attempt("disabled").assert_not_called()

    def test_download_and_import_failures_leave_no_partial_host(self):
        self.attempt("download failed", error=TimeoutError()).assert_called_once()
        self.write_archive(corrupt=True)
        self.pin["sha256"] = cache["digest"](self.archive)
        self.pins()
        self.attempt("import failed").assert_called_once()

    def test_bad_metadata_is_not_an_alternate_download_endpoint(self):
        self.pin["revision"] = "../elsewhere"
        self.pins()
        self.attempt("no match").assert_not_called()
        self.pin_file.write_bytes(b"{")
        self.attempt("no match").assert_not_called()


if __name__ == "__main__":
    unittest.main()
