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


class PrebuiltLibrary(unittest.TestCase):
    """The grid's library is a second archive, with a pin and limits of its own."""

    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.manifest = dict(format="grid 1", target="x86_64-unknown-linux-gnu", inputs={"Host.swift": "original"}, static=["libswiftCore.a"])
        self.files = cache["grid_products"]()
        self.folders = {name: self.root / f"cache-{name}" for name in self.files}
        self.products = {f"{folder}/{name}": b"module" for folder, names in self.files.items() for name in names}
        self.products["library/launcher"] = b"#!/bin/sh\nexit 0\n"
        self.archive = self.root / "grid.zip"
        scope = patch.dict(cache["prebuilt"].__globals__, HERE=self.root, grid_identity=lambda: self.manifest,
                           grid_folders=lambda mode: self.folders)
        scope.start()
        self.addCleanup(scope.stop)
        env = patch.dict(os.environ, VPHONE_HOST_DOWNLOAD="1")
        env.start()
        self.addCleanup(env.stop)
        self.release()

    def release(self, extra=(), damaged=None, key="x86_64-unknown-linux-gnu grid"):
        hashes = {name: hashlib.sha256(data).hexdigest() for name, data in self.products.items()}
        with zipfile.ZipFile(self.archive, "w", zipfile.ZIP_LZMA) as archive:
            archive.writestr("manifest.json", json.dumps(dict(self.manifest, files=hashes)))
            for name in (*cache["NOTICES"], *extra):
                archive.writestr(name, "notice")
            for name, data in self.products.items():
                archive.writestr(name, b"broken" if name == damaged else data)
        pin = dict(revision="3" * 40, identity=cache["fingerprint"](self.manifest), sha256=cache["digest"](self.archive))
        (self.root / "prebuilt.json").write_text(json.dumps({key: pin}))

    def attempt(self, expected=None, *, grid=True, folder=None):
        messages = io.StringIO()
        with (patch("urllib.request.urlopen", side_effect=lambda *_, **__: io.BytesIO(self.archive.read_bytes())) as get,
              redirect_stderr(messages)):
            cache["prebuilt"](folder or self.folders["library"], grid=grid)
        if expected:
            self.assertEqual(messages.getvalue(), f"Shared library: {expected}; compiling locally\n")
            self.assertFalse(any(folder.exists() for folder in self.folders.values()))
        else:
            self.assertEqual(messages.getvalue(), "")
        return get

    def test_install_the_library_and_its_modules_together(self):
        get = self.attempt()
        self.assertEqual(get.call_args.args[0], "https://github.com/tobygodat/vphone-linux/releases/download/"
                         + "swift-host-" + "3" * 40 + "/x86_64-unknown-linux-gnu-grid.zip")
        for folder, names in self.files.items():
            for name in names:
                self.assertEqual((self.folders[folder] / name).read_bytes(), self.products[f"{folder}/{name}"])
        self.assertTrue(os.access(self.folders["library"] / "launcher", os.X_OK))

    def test_a_single_check_never_downloads_the_library(self):
        hosts = {"plain": self.root / "plain", "waits": self.root / "waits"}
        plain = dict(self.manifest, format=1, parallel=True)
        messages = io.StringIO()
        with (patch.dict(cache["prebuilt"].__globals__, identity=lambda: plain, libraries=lambda mode: hosts),
              patch("urllib.request.urlopen") as get, redirect_stderr(messages)):
            cache["prebuilt"](hosts["plain"])
        get.assert_not_called()
        self.assertEqual(messages.getvalue(), "Swift host: no match; compiling locally\n")

    def test_the_grid_never_takes_the_archive_of_single_checks(self):
        self.release(key="x86_64-unknown-linux-gnu")
        self.attempt("no match").assert_not_called()

    def test_other_swift_libraries_or_sources_do_not_match(self):
        for field in ("static", "inputs", "target", "format"):
            with self.subTest(field=field), patch.dict(self.manifest, {field: "other"}):
                self.attempt("no match").assert_not_called()

    def test_damaged_missing_and_extra_files_install_nothing(self):
        for damaged in ("library/libvphone.so", "UIKit/UIKit.a"):
            self.release(damaged=damaged)
            self.attempt("import failed")
        self.release(extra=["library/more.so"])
        self.attempt("import failed")
        del self.products["library/include/SwiftUI.swiftmodule"]
        self.release()
        self.attempt("import failed")

    def test_a_library_that_does_not_load_installs_nothing(self):
        self.products["library/launcher"] = b"#!/bin/sh\nexit 127\n"
        self.release()
        self.attempt("import failed")

    def test_limits(self):
        size = self.archive.stat().st_size
        for limits, reason in (((size - 1, 1 << 20, 30), "download failed"), ((size, 100, 30), "import failed")):
            with self.subTest(reason=reason), patch.dict(cache["LIMITS"], {True: limits}):
                self.attempt(reason)


if __name__ == "__main__":
    unittest.main()
