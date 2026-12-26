import json
import unittest
from io import BytesIO
from unittest.mock import Mock

import market
from vm import Guest


def reply(data):
    guest = Guest(None, None, BytesIO(data))
    guest.send = Mock()
    return guest


class MarketTests(unittest.TestCase):
    def test_restored_trace(self):
        steps = [["expect", "$24"]]
        trace = {"completed": 1, "frames": [{"step": 0, "tree": [{"title": "$24"}]}]}
        data = json.dumps(trace).encode() + b"\n"
        guest = reply(b"TRACE 2\n" + data)
        self.assertEqual(market.replay(guest, 2, steps, trace), trace)
        guest.send.assert_called_once_with(json.dumps(steps))
        for wire in (
            b"",
            b"TRACE 1\n" + data,
            b"TRACE 2\n" + data[:-1],
            b"TRACE 2\n" + data.replace(b"$24", b"$27"),
        ):
            with self.subTest(wire=wire), self.assertRaises((ValueError, RuntimeError)):
                market.replay(reply(wire), 2, steps, trace)

    def test_matching_failures_are_not_passes(self):
        steps = [["expect", "$54"]]
        for trace in (
            {"completed": 0, "failure": 'expect "$54"; visible: ["$57"]'},
            {"completed": 1, "frames": []},
            {"completed": 0, "frames": [{}]},
        ):
            guest = reply(b"TRACE 2\n" + json.dumps(trace).encode() + b"\n")
            with self.subTest(trace=trace), self.assertRaises(ValueError):
                market.replay(guest, 2, steps, trace)

    def test_receipt_belongs_to_this_worker(self):
        labels = [
            "ORDER CONFIRMED",
            "For Mara",
            "2 garden boxes",
            "Delivery · 2–5 pm",
            "$54",
        ]
        frames = [{"step": n} for n in (0, 1, 2, 3, 6)]
        frames[-1]["tree"] = [{"children": [{"title": s} for s in labels]}]
        market.check_receipt({"frames": frames}, "Mara")
        with self.assertRaises(ValueError):
            market.check_receipt({"frames": frames}, "Guest 2")
        frames[-1]["tree"][0]["children"][-1]["title"] = "$57"
        with self.assertRaises(ValueError):
            market.check_receipt({"frames": frames}, "Mara")
