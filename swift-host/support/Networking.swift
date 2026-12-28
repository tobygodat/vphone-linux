import Foundation
import FoundationNetworking

// Foundation on Linux lets no one set the first and has no short form of the second.

extension URLSessionConfiguration {
    /// Checks never wait for a network, so the value is not kept.
    @_disfavoredOverload public var waitsForConnectivity: Bool {
        get { false }
        set {}
    }
}

/// Foundation on Linux has only the forms with a delegate, so `session.data(from:)` as a value finds nothing.
extension URLSession {
    @_disfavoredOverload public func data(from url: URL) async throws -> (Data, URLResponse) { try await data(from: url, delegate: nil) }
    @_disfavoredOverload public func data(for request: URLRequest) async throws -> (Data, URLResponse) { try await data(for: request, delegate: nil) }
}

extension URLCache {
    public convenience init(memoryCapacity: Int, diskCapacity: Int) {
        self.init(memoryCapacity: memoryCapacity, diskCapacity: diskCapacity, diskPath: nil)
    }
}
