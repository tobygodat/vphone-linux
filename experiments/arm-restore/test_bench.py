from io import BytesIO
from pathlib import Path
import tempfile
import unittest

import bench
from vm import Guest


class BenchTests(unittest.TestCase):
    def test_early_exit_or_stale_reply(self):
        for data in (b"", b"BUSY\n", b"TOTAL 2 1\n", b"TOTAL 2 1 0 0 0\n"):
            with self.subTest(data=data), self.assertRaises((RuntimeError, ValueError)):
                guest = Guest(None, None, BytesIO(data))
                bench.expect(guest.receive("TOTAL"), (2, 1, bench.INITIAL, bench.INITIAL,
                                                       bench.total("c", 1)))

    def test_ignored_page_does_not_change(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "base"
            path.write_bytes(bench.INITIAL.to_bytes(4, "little") + bytes(4092))
            before = bench.digests([path])
            bench.exchange(path, 0, True, 13)
            self.assertEqual(bench.digests([path]), before)
            with self.assertRaises(ValueError):
                bench.exchange(path, 0, False, 13)
            bench.exchange(path, 0, False, bench.INITIAL)
            self.assertNotEqual(bench.digests([path]), before)

    def test_inventory_reference(self):
        self.assertEqual(bench.total("s", 1), 0)
        self.assertEqual(bench.total("s", 2), sum(range(102, 230)))
        self.assertEqual(bench.total("s", 3), sum(range(103, 231)) + 2 * sum(range(231, 359)))


if __name__ == "__main__":
    unittest.main()
