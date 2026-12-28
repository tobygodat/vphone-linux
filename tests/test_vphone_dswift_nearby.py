"""Check the stand-ins for Bluetooth, nearby devices and mail on Linux."""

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

APP = """import SwiftUI
import CoreBluetooth
import MessageUI
import MultipeerConnectivity

@MainActor final class Radio: NSObject, ObservableObject, @preconcurrency CBCentralManagerDelegate, @preconcurrency MCNearbyServiceAdvertiserDelegate {
    @Published var bluetooth = "asking"
    @Published var peers = "nobody asked"
    private var manager: CBCentralManager?
    private let session = MCSession(peer: MCPeerID(displayName: "Me"), securityIdentity: nil, encryptionPreference: .required)

    func scan() {
        manager = CBCentralManager(delegate: self, queue: nil)
        manager?.scanForPeripherals(withServices: [CBUUID(string: "180D")])
    }
    func centralManagerDidUpdateState(_ central: CBCentralManager) { bluetooth = central.state == .unsupported ? "unsupported" : "other" }

    func advertise() {
        let advertiser = MCNearbyServiceAdvertiser(peer: session.myPeerID, discoveryInfo: nil, serviceType: "game")
        advertiser.delegate = self
        advertiser.startAdvertisingPeer()
    }
    func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer peerID: MCPeerID,
                    withContext context: Data?, invitationHandler: @escaping (Bool, MCSession?) -> Void) {}
    func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didNotStartAdvertisingPeer error: Error) {
        do { try session.send(Data(), toPeers: session.connectedPeers, with: .reliable) } catch { peers = "\\(session.connectedPeers.count) peers" }
    }
}
struct Root: View {
    @StateObject private var radio = Radio()
    var body: some View {
        VStack {
            Text(radio.bluetooth)
            Text(radio.peers)
            Text(verbatim: "mail \\(MFMailComposeViewController.canSendMail()) \\(MFMessageComposeViewController.canSendText())")
            Button("Scan") { radio.scan() }
            Button("Advertise") { radio.advertise() }
        }
    }
}
"""


class Choice(unittest.TestCase):
    def test_only_apps_that_import_them_get_them(self):
        for name in ("CoreBluetooth", "MessageUI", "MultipeerConnectivity"):
            self.assertIn(name, needed(f"import {name}"))
            self.assertNotIn(name, needed(f"// {name}"))


@unittest.skipUnless(shutil.which("swiftc") and sys.platform == "linux", "Swift on Linux")
class Apps(unittest.TestCase):
    def test_nothing_is_nearby(self):
        steps = [["expect", "mail false false"], ["tap", "Scan"], ["eventually", "unsupported", "5000"], ["tap", "Advertise"], ["expect", "0 peers"]]
        with tempfile.TemporaryDirectory() as temp:
            temp = Path(temp)
            (temp / "Root.swift").write_text(APP)
            (temp / "checks.json").write_text(json.dumps({"nearby": steps}))
            result = subprocess.run([ROOT / "vphone", "swift", temp / "Root.swift", "--view", "Root", "--checks", temp / "checks.json",
                                     "--output", temp / "out"], capture_output=True, text=True, timeout=900)
        output = result.stdout + result.stderr
        self.assertEqual(result.returncode, 0, output)
        for call in ("CBCentralManager", "MCNearbyServiceAdvertiser", "MCSession.send"):
            self.assertIn(f"Not real: {call}: ", output)


if __name__ == "__main__":
    unittest.main()
