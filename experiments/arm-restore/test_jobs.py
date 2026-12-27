import json
import subprocess
import unittest
from contextlib import nullcontext
from types import SimpleNamespace
from unittest.mock import patch

import swift_guest
import swift_lab
from test_market import reply


class JobTests(unittest.TestCase):
    def test_jobs_do_not_change_copies(self):
        for jobs in (1, swift_lab.MAX_PARALLEL):
            swift_lab.check_workers(1, jobs, True)
            swift_lab.check_workers(1, jobs, False)
        for jobs in (None, 0, -1, swift_lab.MAX_PARALLEL + 1):
            with self.subTest(jobs=jobs), self.assertRaises(ValueError):
                swift_lab.check_workers(1, jobs, True)
        result = subprocess.run(
            [
                swift_lab.HERE / "run-swift",
                "App.swift",
                "--checks",
                "checks.json",
                "--parallel",
                "1",
                "--jobs",
                "2",
            ],
            capture_output=True,
            check=False,
        )
        self.assertEqual(result.returncode, 2)
        self.assertIn(b"not allowed", result.stderr)

    def test_one_result_per_scenario_in_input_order(self):
        for count, jobs in ((5, 2), (2, 4)):
            cases = [{"name": str(i)} for i in range(count)]
            with (
                self.subTest(count=count, jobs=jobs),
                patch("swift_guest.snapshot", return_value={}),
                patch("swift_guest.batch", side_effect=list) as batch,
                patch("bench.output") as output,
            ):
                swift_guest.run(cases, jobs, None, reuse_guests=True)
                self.assertCountEqual(
                    [call.args[0] for call in batch.call_args_list],
                    [cases[i::jobs] for i in range(min(count, jobs))],
                )
                self.assertEqual(output.call_args.kwargs["results"], cases)

    def test_errors_do_not_skip_the_next_launch(self):
        failed = {"completed": 0, "failure": "wrong total", "frames": [{"step": 0, "tree": []}]}
        passed = {"completed": 1, "frames": [{"step": 0, "tree": []}]}
        guest = reply(
            f"TRACE 1\n{json.dumps(failed)}\nDONE 1 27\n"
            f"TRACE 2 -15\nDONE 2 28\n"
            f"TRACE 3\n{json.dumps(passed)}\nDONE 3 29\n".encode()
        )
        guest.proc = SimpleNamespace(pid=42)
        cases = [{"name": name, "steps": [["expect", name]]} for name in ("old", "signal", "new")]
        with (
            patch("swift_guest.native", side_effect=[(0, failed), (0, passed), (0, passed)]) as native,
            patch("restore.worker", return_value=nullcontext((guest,))) as restore,
        ):
            results = swift_guest.batch(cases)
        restore.assert_called_once()
        self.assertEqual(native.call_count, 3)
        self.assertEqual(guest.send.call_count, 3)
        self.assertEqual([r["arm_pid"] for r in results], [27, 28, 29])
        self.assertEqual([r["ok"] for r in results], [False, False, True])
        self.assertEqual(results[0]["failed_step"], 1)
        self.assertEqual(results[0]["trace"], failed)
        self.assertEqual(results[1]["native_trace"], passed)
        self.assertEqual(swift_lab.exit_code({"results": results, "ok": False}), 143)

    def test_stale_or_missing_completion_cannot_pass(self):
        trace = {"completed": 1, "frames": [{"step": 0, "tree": []}]}
        for tail in ("", "DONE 2 37\n", "TRACE 2\n", "DONE 1\n"):
            guest = reply(f"TRACE 1\n{json.dumps(trace)}\n{tail}".encode())
            guest.proc = SimpleNamespace(pid=42)
            with (
                self.subTest(tail=tail),
                patch("swift_guest.native", return_value=(0, trace)),
                patch("restore.worker", return_value=nullcontext((guest,))),
                self.assertRaises((ValueError, RuntimeError)),
            ):
                swift_guest.batch([{"steps": [["expect", "ready"]]}])
