"""Check apps that ask for Face ID or a passcode, on Linux."""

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
    from support import Support


class Choice(unittest.TestCase):
    def test_only_apps_that_import_it_get_it(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "App.swift"
            for line, needed in (("// LocalAuthentication", False), ("import LocalAuthentication", True), ("@preconcurrency import LocalAuthentication", True)):
                path.write_text(f"import SwiftUI\n{line}\n")
                self.assertEqual("LocalAuthentication" in Support([path]).modules, needed, line)


@unittest.skipUnless(shutil.which("swiftc") and sys.platform == "linux", "Swift on Linux")
class Apps(unittest.TestCase):
    def test_neither_is_set_up(self):
        source = """import SwiftUI
import LocalAuthentication
struct Root: View {
    @State private var said = "ready"
    private let context = LAContext()
    private func can(_ policy: LAPolicy) -> String {
        var error: NSError?
        let able = context.canEvaluatePolicy(policy, error: &error)
        return "\\(able) \\(error!.domain) \\(error!.code) \\(error!.localizedDescription)"
    }
    var body: some View { VStack {
        Text(said)
        Button("Kind") { said = "\\(context.biometryType) \\(context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)) \\(context.biometryType)" }
        Button("Face") { said = can(.deviceOwnerAuthenticationWithBiometrics) }
        Button("Code") { said = can(.deviceOwnerAuthentication) }
        Button("Unlock") {
            context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: "Unlock") { done, error in
                let missing = (error as? LAError)?.code == .biometryNotEnrolled
                DispatchQueue.main.async { said = "unlocked \\(done) \\(missing)" }
            }
        }
        Button("Wait") { Task {
            do { said = "\\(try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Unlock"))" }
            catch LAError.passcodeNotSet { said = "no passcode" }
            catch { said = "other \\(error)" }
        } }
    } }
}
"""
        steps = [["tap", "Kind"], ["expect", "none false faceID"],
                 ["tap", "Face"], ["expect", "false com.apple.LocalAuthentication -7 No identities are enrolled."],
                 ["tap", "Code"], ["expect", "false com.apple.LocalAuthentication -5 Passcode not set."],
                 ["tap", "Unlock"], ["eventually", "unlocked false true", "5000"], ["tap", "Wait"], ["eventually", "no passcode", "5000"]]
        with tempfile.TemporaryDirectory() as temp:
            work = Path(temp)
            (work / "Root.swift").write_text(source)
            (work / "check.json").write_text(json.dumps({"check": steps}))
            result = subprocess.run(
                [ROOT / "vphone", "swift", "Root.swift", "--view", "Root", "--checks", "check.json", "--output", "out"],
                cwd=work, env=dict(os.environ, XDG_CACHE_HOME=str(work / "cache")), capture_output=True, text=True, timeout=300)
            output = result.stdout + result.stderr
            self.assertEqual(result.returncode, 0, output)
        for call in ("canEvaluatePolicy", "evaluatePolicy"):
            self.assertIn(f"Not real: LAContext.{call}: no Face ID or passcode is set up, so it fails", output)


if __name__ == "__main__":
    unittest.main()
