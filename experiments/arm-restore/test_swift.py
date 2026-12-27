import json
import tempfile
import unittest
from contextlib import nullcontext
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch

import swift_guest
import swift_lab
from test_market import reply


class RecordingTests(unittest.TestCase):
    def test_same_validator_as_native(self):
        self.assertEqual(
            swift_lab.recording('{"a":[["enterEnabled","x","y"],["value","x","y"]]}'),
            {"a": [["enterEnabled", "x", "y"], ["value", "x", "y"]]},
        )
        for raw, error in (
            ("{}", "nonempty"),
            ('{"a":[["expect","1"]],"a":[["expect","1"]]}', "duplicate"),
            ('{"a":[["tap","Button"]]}', "assertion"),
            ('{"a":[["foo","x"]]}', "invalid"),
            ('{"a":[["eventually","OK","450"]]}', "eventually"),
            (json.dumps({"a": [["expect", "x" * 32768]]}), "32 KiB"),
        ):
            with self.subTest(raw=raw[:50]), self.assertRaisesRegex(ValueError, error):
                swift_lab.recording(raw)

    def test_only_selected_files_go_to_builder(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            source = root / "A view.swift"
            source.write_text("original")
            (root / ".env").write_text("unrelated")
            (root / "Other.swift").write_text("unrelated")
            ctx = root / "build"
            ctx.mkdir()
            swift_lab.stage(ctx, [source], "Screen")
            files = {p.name: p for p in ctx.rglob("*") if p.is_file()}
            self.assertEqual(
                set(files),
                {
                    *(path.name for path in swift_lab.HOST.glob("*.swift")),
                    "preview_macro.py",
                    "compile",
                    "no_responses.c",
                    "Core.swift",
                    "A view.swift",
                    "HostEntry.swift",
                },
            )
            self.assertEqual(files[source.name].read_bytes(), source.read_bytes())
            self.assertIn("Screen()", files["HostEntry.swift"].read_text())


class ReplayTests(unittest.TestCase):
    def setUp(self):
        self.steps = [["tap", "Go"], ["expect", "Ready"]]
        self.trace = {"completed": 2, "frames": [{"step": 0, "tree": []}, {"step": 1, "tree": []}]}

    def test_exit_and_skipped_main_cannot_pass(self):
        for code in (0, 37, -6):
            with self.subTest(code=code), self.assertRaises(swift_guest.ReplayError) as cm:
                swift_guest.replay(reply(f"TRACE 1 {code}\n".encode()), 1, self.steps, self.trace)
            self.assertEqual(cm.exception.status, code)

    def test_missing_action_and_wrong_result(self):
        for bad in (
            dict(self.trace, frames=self.trace["frames"][:1]),
            dict(self.trace, frames=[{"step": 0}, {"step": 1}]),
            dict(self.trace, completed=1),
            dict(self.trace, failure="wrong"),
        ):
            with self.subTest(trace=bad), self.assertRaises(ValueError):
                wire = b"TRACE 1\n" + json.dumps(bad).encode() + b"\n"
                swift_guest.replay(reply(wire), 1, self.steps, bad)

    def test_both_targets_run_even_if_native_exits(self):
        case = {"worker": 1, "name": "try", "steps": self.steps}
        for native, arm, code in ((12, 0, 12), (0, -6, 134), (1, 37, 37)):
            wire = (
                f"TRACE 1 {arm}\n".encode() if arm else b"TRACE 1\n" + json.dumps(self.trace).encode() + b"\n"
            )
            guest = reply(wire)
            guest.proc = SimpleNamespace(pid=42)
            with (
                self.subTest(native=native, arm=arm),
                patch("swift_guest.native", return_value=(native, self.trace)),
                patch("swift_guest.restore.worker", return_value=nullcontext((guest,))),
            ):
                result = swift_guest.worker(case, 1)
                guest.send.assert_called_once()
                self.assertFalse(result["ok"])
                self.assertEqual(result["arm_exit"], arm)
                self.assertEqual(result["native_exit"], native)
                self.assertEqual(swift_lab.exit_code({"ok": False, "results": [result]}), code)
