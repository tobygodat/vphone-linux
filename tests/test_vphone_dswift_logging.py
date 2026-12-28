"""Check apps that import os or OSLog on Linux."""

import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
with patch.object(sys, "path", [str(ROOT / "swift-host"), *sys.path]):
    from support import Support, rewrite


class Choice(unittest.TestCase):
    def test_only_apps_that_import_them_get_them(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "App.swift"
            for line, modules in (("// os OSLog", set()), ("import os.log", {"os"}), ("import OSLog", {"os", "OSLog"})):
                path.write_text(f"import SwiftUI\n{line}\n")
                self.assertEqual(set(Support([path]).modules) & {"os", "OSLog"}, modules, line)

    def test_parts_of_os_keep_their_place(self):
        self.assertEqual(rewrite("import os.log; import os.signpost"), "import os    ; import os         ")


@unittest.skipUnless(shutil.which("swiftc") and sys.platform == "linux", "Swift on Linux")
class Apps(unittest.TestCase):
    def test_messages_reach_the_app_log(self):
        with tempfile.TemporaryDirectory() as temp:
            work = Path(temp)
            (work / "Root.swift").write_text("""import SwiftUI
import os.log
import OSLog
let logger = Logger(subsystem: "app", category: "ui")
let count = OSAllocatedUnfairLock(initialState: 1)
struct Root: View {
    var body: some View { Text("ready").onAppear {
        let name: String? = nil
        logger.info("Hi \\("Ann", privacy: .private) \\(3) \\(1.5) \\(1.256, format: .fixed(precision: 2)) \\(true) \\(name) \\(255, format: .hex(includePrefix: true)) \\(CGFloat(2))")
        logger.error("Bad")
        os_log("%{public}@ is %.1f%% of %d", log: OSLog(subsystem: "app", category: "old"), type: .debug, "This", 12.34, 7)
        os_log("Plain")
        OSLog.disabled.isEnabled(type: .info) ? print("on") : print("off")
        count.withLock { $0 += 1 }
        print(count.withLock { $0 }, OSSignposter().withIntervalSignpost("work") { 5 })
        os_signpost(.begin, log: .default, name: "work")
    } }
}""")
            (work / "check.json").write_text(json.dumps({"check": [["expect", "ready"]]}))
            result = subprocess.run(
                [ROOT / "vphone", "swift", "Root.swift", "--view", "Root", "--checks", "check.json", "--output", "out"],
                cwd=work, env=dict(os.environ, XDG_CACHE_HOME=str(work / "cache")), capture_output=True, text=True, timeout=300)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            lines = (work / "out/swift-host/0001/app.log").read_text().splitlines()
        self.assertEqual([line for line in lines if line[0] == "["], [
            "[ui info] Hi Ann 3 1.500000 1.26 true nil 0xff 2.000000", "[ui error] Bad", "[old debug] This is 12.3% of 7", "[notice] Plain"])
        self.assertEqual([line for line in lines if line[0] != "["], ["off", "2 5"])


if __name__ == "__main__":
    unittest.main()
