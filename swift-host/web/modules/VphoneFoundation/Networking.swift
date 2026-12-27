import Foundation
import FoundationNetworking

public typealias NSInteger = Int
public func CFDataCreateMutable(_ allocator: CFAllocator?, _ capacity: Int) -> CFMutableData! { NSMutableData() }

public protocol NSDiscardableContent: AnyObject {
    func beginContentAccess() -> Bool
    func endContentAccess()
    func discardContentIfPossible()
    func isContentDiscarded() -> Bool
}

extension URLError {
    public enum NetworkUnavailableReason: Int, Sendable { case cellular, expensive, constrained }
    /// Linux does not say why a network is unavailable.
    public var networkUnavailableReason: NetworkUnavailableReason? { nil }
}
extension URLRequest {
    /// There is one network here, neither expensive nor constrained.
    public var allowsConstrainedNetworkAccess: Bool { get { true } set {} }
    public var allowsExpensiveNetworkAccess: Bool { get { true } set {} }
}
extension URL {
    public func checkPromisedItemIsReachable() throws -> Bool { try checkResourceIsReachable() }
}
extension Stream {
    public class func getBoundStreams(withBufferSize bufferSize: Int, inputStream: UnsafeMutablePointer<InputStream?>?,
                                      outputStream: UnsafeMutablePointer<OutputStream?>?) {
        fatalError("vphone: bound streams are not available")
    }
}

/// Requests never reach a server, so no challenge about its certificate arrives.
public let _vphoneServerTrustMethod = "NSURLAuthenticationMethodServerTrust"
public let _vphoneClientCertificateMethod = "NSURLAuthenticationMethodClientCertificate"

public let NSEC_PER_SEC: UInt64 = 1_000_000_000
public let NSEC_PER_MSEC: UInt64 = 1_000_000
public let NSEC_PER_USEC: UInt64 = 1_000
public func CGPointMake(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
public func CGSizeMake(_ width: CGFloat, _ height: CGFloat) -> CGSize { CGSize(width: width, height: height) }
public func CGRectMake(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGRect { CGRect(x: x, y: y, width: width, height: height) }
