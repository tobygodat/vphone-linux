"""A stack should not measure the same children again to place them."""

import math
import sys
import unittest
from pathlib import Path
from unittest.mock import patch

with patch.object(sys, "path", [str(Path(__file__).resolve().parents[1] / "swift-host"), *sys.path]):
    import layout
    import text
    import typeset


class Measurements(unittest.TestCase):
    def test_stack_keeps_the_sizes_it_asked_for(self):
        for axis in (0, 1):
            first, second = layout.View(), layout.View()
            stack = layout.Stack(axis, [first, second], 4, 0.5)
            with patch.object(first, "size", wraps=first.size) as ask:
                self.assertEqual(stack.size(100, 100), (100, 100))
                asked = ask.call_count
                stack.place(0, 0, 100, 100, None)
                self.assertEqual(ask.call_count, asked)
                stack.size(*stack.split((150, 100)))
                self.assertEqual(ask.call_count, asked + 1)
                self.assertEqual(stack.size(180, 180), (180, 180))

    def test_single_line_keeps_its_size_until_it_no_longer_fits(self):
        font = text.Font(17, style="body")
        title = "Out on the road"
        env = {"lines": [2, 3], "baselineOffset": -4}
        label = typeset.Setting([typeset.Run(title, env, font)], env)
        natural = text.up(text.width(title, font)), text.height(2, font) + 4
        with patch.object(label, "fit", wraps=label.fit) as fit:
            for width, height in ((None, None), (300, 0), (natural[0], math.inf)):
                self.assertEqual(label.size(width, height), natural)
                self.assertEqual(label.set(width, height)[1], [[(0, title)]])
            fit.assert_not_called()
            self.assertLess(label.size(60, 200)[0], natural[0])
            self.assertGreater(len(label.set(60, 200)[1]), 1)
            self.assertEqual(label.size(300, 0), natural)
