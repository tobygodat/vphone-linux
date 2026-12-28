import MultipeerConnectivity
import SwiftUI

@main struct Peers: App {
    @State private var message = "Idle"

    var body: some Scene {
        WindowGroup {
            VStack {
                Text(message)
                Button("Browse") {
                    let local = MCPeerID(displayName: "Local")
                    let session = MCSession(peer: local, securityIdentity: nil, encryptionPreference: .required)
                    let advertiser = MCNearbyServiceAdvertiser(peer: local, discoveryInfo: nil, serviceType: "table")
                    advertiser.startAdvertisingPeer()
                    precondition(session.myPeerID === local && session.connectedPeers.isEmpty)
                    do {
                        try session.send(Data([1]), toPeers: [MCPeerID(displayName: "Remote")], with: .reliable)
                        message = "Sent"
                    } catch {
                        message = "\(session.myPeerID.displayName) only"
                    }
                    advertiser.stopAdvertisingPeer()
                    session.disconnect()
                }
            }
        }
    }
}
