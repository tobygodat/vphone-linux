import tempfile
import unittest
from contextlib import chdir
from pathlib import Path
from unittest.mock import patch

import bench
import restore
import swift_lab


class DensityTests(unittest.TestCase):
    def test_private_snapshot_seals_and_checks_both_banks(self):
        with tempfile.TemporaryDirectory() as tmp, chdir(tmp):
            names = {"base", "window", "devices"}
            for name in names:
                Path(name).write_bytes(name.encode() + bytes(8192))
            before = bench.digests(restore.seal(private_window=True))
            self.assertEqual(set(before), names)
            for name in names:
                self.assertEqual(Path(name).stat().st_mode & 0o777, 0o400)
            Path("window").chmod(0o600)
            Path("window").write_bytes(b"changed")
            self.assertNotEqual(bench.digests(before), before)

    def test_private_window_cannot_be_exported_as_a_shared_bank(self):
        with (
            patch("restore.machine") as machine,
            restore.worker("cow", private_window=True) as (guest, _, window, *_),
        ):
            self.assertIsNone(window)
            guest.bank.assert_not_called()
            self.assertEqual(
                machine.call_args.kwargs["window"],
                "memory-backend-file,mem-path=window,share=off,readonly=on,rom=off",
            )

    def test_catalog_still_exports_a_shared_window(self):
        with patch("restore.machine") as machine, restore.worker("cow") as (guest, _, window, *_):
            guest.bank.assert_called_once_with(restore.WINDOW_MB)
            self.assertIs(window, guest.bank.return_value)
            self.assertNotIn("window", machine.call_args.kwargs)

    def test_parallel_bounds(self):
        for count in (1, 16, 17, 20):
            swift_lab.check_parallel(count)
        for count in (0, 21):
            with self.assertRaises(ValueError):
                swift_lab.check_parallel(count)
