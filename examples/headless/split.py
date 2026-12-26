#!/usr/bin/env python3
"""Split a bill in cents, alternating exact and uneven totals between workers."""
import json
import os


total = 1200 if int(os.environ["VPHONE_INDEX"]) % 2 else 1000
share, remainder = divmod(total, 3)
if os.environ.get("SPLIT_DEMO_BUG") == "1":
    remainder = 0
print(json.dumps({"total": total, "shares": [share + int(i < remainder) for i in range(3)]}))
