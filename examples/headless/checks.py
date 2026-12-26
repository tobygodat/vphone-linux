#!/usr/bin/env python3
"""Verify the independent app's output, not its implementation."""
import json
from pathlib import Path


bill = json.loads(Path("app.log").read_text())
shares = bill["shares"]
expected, actual = bill["total"], sum(shares)
print(f"Split {expected} cents into {shares}")
if actual != expected:
    raise SystemExit(f"Wrong total: expected {expected} cents, got {actual}")
if len(shares) != 3 or max(shares) - min(shares) > 1:
    raise SystemExit("Expected three shares no more than one cent apart")
print("All cents accounted for")
