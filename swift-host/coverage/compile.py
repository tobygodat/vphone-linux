"""Type-check every probe against the host's SwiftUI module. Runs beside the compiler, on PATH or in the pinned image."""

import json
import os
import re
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

HOST = Path(__file__).resolve().parents[1]
FLAGS = ["-swift-version", "6", "-parse-as-library", "-load-plugin-executable", f"{HOST / 'preview_macro.py'}#VPhonePreviews"]


def main(folder):
    module = folder / "module"
    module.mkdir()
    for name, files in ("Combine", sorted(HOST.glob("Combine/*.swift"))), ("SwiftUI", sorted(HOST.glob("*.swift"))), \
            ("VPhoneStorage", [HOST / "support/Storage.swift"]), ("CoreGraphics", sorted(HOST.glob("CoreGraphics/*.swift"))), \
            ("VPhoneAssets", [HOST / "support/Assets.swift"]), ("UIKit", sorted(HOST.glob("UIKit/*.swift"))), \
            ("VPhoneAsyncImage", [HOST / "support/AsyncImage.swift"]):
        subprocess.run(
            ["swiftc", *FLAGS, "-D", "VPHONE_COMBINE", "-Onone", "-wmo", "-I", module, "-module-name", name, "-emit-module", "-emit-module-path",
             module / f"{name}.swiftmodule", *files], check=True, cwd=module)
    shared = sorted(folder.glob("shared*.swift"))
    probes = sorted(folder.glob("p*.swift"))
    jobs = len(os.sched_getaffinity(0))
    size = max(1, min(400, -(-len(probes) // jobs)))

    # swiftc can give up part way through a batch. The last file never compiles, so its error proves the batch finished.
    last = folder / "zlast.swift"
    last.write_text('let last: Int = ""\n')

    def once(files):
        # An app that names @AppStorage or one of its assets gets these modules without an import of its own.
        support = [flag for name in ("VPhoneStorage", "VPhoneAssets", "VPhoneAsyncImage") for flag in ("-Xfrontend", "-import-module", "-Xfrontend", name)]
        result = subprocess.run(["swiftc", *FLAGS, "-typecheck", "-wmo", "-suppress-warnings", "-I", module, *support, *shared, *files, last],
                                capture_output=True, text=True, check=False)
        found = re.findall(r"^([^:\n]+\.swift):\d+:\d+: error: ([^\n]+)", result.stderr, re.M)
        if result.returncode != 1 or not found:
            raise SystemExit(f"swiftc exited {result.returncode}\n{result.stderr[-3000:]}")
        return found

    def check(files):
        everything = []
        while files:
            found = once(files)
            everything += found
            names = {Path(path).name for path, _ in found}
            if last.name in names:
                break
            left = [file for file in files if file.name not in names]
            if len(left) == len(files):
                raise SystemExit("swiftc stopped without naming a probe")
            files = left
        return everything

    errors = {}
    with ThreadPoolExecutor(jobs) as pool:
        for found in pool.map(check, [probes[i:i + size] for i in range(0, len(probes), size)]):
            for path, message in found:
                errors.setdefault(Path(path).stem, []).append(message)
    (folder / "errors.json").write_text(json.dumps(errors))


if __name__ == "__main__":
    main(Path(sys.argv[1]))
