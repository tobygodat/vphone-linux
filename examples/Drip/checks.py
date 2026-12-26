#!/usr/bin/env python3
"""Check the emulated labels, saved preferences, and pixels independently."""

import os
import plistlib
from pathlib import Path

from PIL import Image, ImageChops

out = Path(os.environ["VPHONE_ARTIFACTS"])
direction = 1 if int(os.environ["VPHONE_INDEX"]) % 2 else -1
dose, ratio = 18 + direction, 16 + direction
states = [(18, 16), (18 - direction, 16), (18, 16), (dose, 16), (dose, ratio)]
expected = [f"Drip[0] Drip: {d} g at 1:{r} -> {d * r} g" for d, r in states]
log = (out / "touchHLE.log").read_text()
if 'Loading armv6 slice for "Drip"' not in log or "User requested quit" not in log:
    raise SystemExit("Missing ARMv6 launch or clean shutdown")
actual = [line for line in log.splitlines() if line.startswith("Drip[")]
if actual != expected:
    raise SystemExit(f"Expected {expected}, got {actual}")

prefs = plistlib.loads((out / "preferences.plist").read_bytes())
if prefs != {"dose": dose, "ratio": ratio}:
    raise SystemExit(f"Wrong final preferences: {prefs}")


def frame(name, dose, ratio):
    image = Image.open(out / name).convert("RGB")
    if image.size != (320, 480):
        raise SystemExit(f"Wrong frame size in {name}")
    orange = (255, 150, 98)
    for i in range(35):
        color = orange if i * 15 < dose * ratio else (86, 80, 71)
        if image.getpixel((24 + i * 8, 205)) != color:
            raise SystemExit(f"Wrong water gauge at tick {i} in {name}")
    for i in range(3):
        color = orange if i + 15 == ratio else (237, 230, 218)
        if image.getpixel((66 + i * 94, 410)) != color:
            raise SystemExit(f"Wrong ratio selection in {name}")
    return image


before = frame("before.png", 18, 16)
after = frame("after.png", dose, ratio)
delta = ImageChops.difference(before, after)
for label, rect in [("water", (0, 85, 320, 179)), ("coffee", (77, 284, 243, 340))]:
    if not delta.crop(rect).getbbox():
        raise SystemExit(f"The {label} label didn't change on screen")
print(f"Verified five UIKit states, {dose} g at 1:{ratio} = {dose * ratio} g water, and both frames")
