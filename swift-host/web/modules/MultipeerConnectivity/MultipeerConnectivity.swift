import Foundation
import UIKit

@_silgen_name("vphone_report") private func report(_ call: String, _ note: String)

public final class MCPeerID: NSObject, Sendable {
    public let displayName: String
    public init(displayName: String) { self.displayName = displayName }
}

public enum MCSessionState: Int, Sendable { case notConnected, connecting, connected }
public enum MCSessionSendDataMode: Int, Sendable { case reliable, unreliable }
public enum MCEncryptionPreference: Int, Sendable { case optional, required, none }

public protocol MCSessionDelegate: AnyObject {
    func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState)
    func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID)
    func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID)
    func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID,
                 with progress: Progress)
    func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID,
                 at localURL: URL?, withError error: Error?)
}

public final class MCSession: NSObject {
    public let myPeerID: MCPeerID
    public let encryptionPreference: MCEncryptionPreference
    public weak var delegate: (any MCSessionDelegate)?
    public var connectedPeers: [MCPeerID] { [] }

    public init(peer: MCPeerID, securityIdentity: [Any]? = nil, encryptionPreference: MCEncryptionPreference = .required) {
        myPeerID = peer
        self.encryptionPreference = encryptionPreference
    }

    public func send(_ data: Data, toPeers peers: [MCPeerID], with mode: MCSessionSendDataMode) throws {
        report("MCSession.send", "there are no nearby peers")
        throw URLError(.notConnectedToInternet)
    }
    public func disconnect() {}
}

public protocol MCNearbyServiceAdvertiserDelegate: AnyObject {
    func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer peerID: MCPeerID,
                    withContext context: Data?, invitationHandler: @escaping (Bool, MCSession?) -> Void)
    func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didNotStartAdvertisingPeer error: Error)
}

extension MCNearbyServiceAdvertiserDelegate {
    public func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didNotStartAdvertisingPeer error: Error) {}
}

public final class MCNearbyServiceAdvertiser: NSObject {
    public let myPeerID: MCPeerID
    public let discoveryInfo: [String: String]?
    public let serviceType: String
    public weak var delegate: (any MCNearbyServiceAdvertiserDelegate)?

    public init(peer: MCPeerID, discoveryInfo: [String: String]?, serviceType: String) {
        myPeerID = peer
        self.discoveryInfo = discoveryInfo
        self.serviceType = serviceType
    }

    public func startAdvertisingPeer() {
        report("MCNearbyServiceAdvertiser", "there are no nearby peers")
        delegate?.advertiser(self, didNotStartAdvertisingPeer: URLError(.notConnectedToInternet))
    }
    public func stopAdvertisingPeer() {}
}

@MainActor public protocol MCBrowserViewControllerDelegate: AnyObject {
    func browserViewControllerDidFinish(_ browserViewController: MCBrowserViewController)
    func browserViewControllerWasCancelled(_ browserViewController: MCBrowserViewController)
}

public final class MCBrowserViewController: UIViewController {
    public weak var delegate: (any MCBrowserViewControllerDelegate)?
    public let session: MCSession

    public init(serviceType: String, session: MCSession) {
        self.session = session
        super.init(nibName: nil, bundle: nil)
    }
    public required init?(coder: NSCoder) { return nil }
    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        report("MCBrowserViewController", "there are no nearby peers")
        delegate?.browserViewControllerWasCancelled(self)
    }
}
