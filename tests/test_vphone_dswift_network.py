"""Check the stand-in for the network on Linux."""

import json
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
with patch.object(sys, "path", [str(ROOT / "swift-host"), *sys.path]):
    from support import needed

APP = """import Network
import SwiftUI

@MainActor final class Monitor: ObservableObject {
    @Published var path = "no path"
    private let monitor = NWPathMonitor()
    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let text = "\\(path.status) \\(path.usesInterfaceType(.wifi)) \\(path.isExpensive)"
            DispatchQueue.main.async { self?.path = text }
        }
        monitor.start(queue: DispatchQueue(label: "monitor"))
    }
}

struct Root: View {
    @StateObject private var monitor = Monitor()
    @State private var states: [String] = []
    @State private var link: NWConnection?
    @State private var listener: NWListener?
    @State private var browser: NWBrowser?
    nonisolated private func add(_ state: String) { DispatchQueue.main.async { states.append(state) } }

    var body: some View {
        VStack {
            Text(monitor.path)
            Text(states.joined(separator: ", "))
            Button("Connect") {
                let link = NWConnection(host: "example.com", port: 443, using: .tls)
                link.stateUpdateHandler = { add("\\($0 == .waiting(.posix(.ENETDOWN)) ? "down" : "\\($0)")") }
                link.start(queue: .main)
                link.send(content: Data([1]), completion: .contentProcessed { add("sent \\($0 == nil)") })
                self.link = link
            }
            Button("Cancel") { link?.cancel() }
            Button("Listen") {
                listener = try? NWListener(using: .tcp, on: 8080)
                listener?.stateUpdateHandler = { if case .failed = $0 { add("no listener") } }
                listener?.start(queue: .main)
            }
            Button("Browse") {
                browser = NWBrowser(for: .bonjour(type: "_http._tcp", domain: nil), using: NWParameters())
                browser?.stateUpdateHandler = { add("browser \\($0)") }
                browser?.start(queue: .main)
            }
        }
    }
}
"""


class Choice(unittest.TestCase):
    def test_only_apps_that_import_it_get_it(self):
        self.assertIn("Network", needed("import Network"))
        self.assertNotIn("Network", needed("import NetworkExtension // Network"))


@unittest.skipUnless(shutil.which("swiftc") and sys.platform == "linux", "Swift on Linux")
class Apps(unittest.TestCase):
    def test_wifi_without_sockets(self):
        steps = [["eventually", "satisfied true false", "5000"], ["tap", "Connect"], ["eventually", "preparing, down", "5000"],
                 ["tap", "Cancel"], ["eventually", "preparing, down, sent false, cancelled", "5000"],
                 ["tap", "Listen"], ["eventually", "preparing, down, sent false, cancelled, no listener", "5000"], ["tap", "Browse"], ["eventually", "preparing, down, sent false, cancelled, no listener, browser ready", "5000"]]
        with tempfile.TemporaryDirectory() as temp:
            temp = Path(temp)
            (temp / "Root.swift").write_text(APP)
            (temp / "checks.json").write_text(json.dumps({"network": steps}))
            result = subprocess.run([ROOT / "vphone", "swift", temp / "Root.swift", "--view", "Root", "--checks", temp / "checks.json",
                                     "--output", temp / "out"], capture_output=True, text=True, timeout=900)
        output = result.stdout + result.stderr
        self.assertEqual(result.returncode, 0, output)
        for call in ("NWPathMonitor", "NWConnection", "NWListener", "NWBrowser"):
            self.assertIn(f"Not real: {call}: ", output)


if __name__ == "__main__":
    unittest.main()
