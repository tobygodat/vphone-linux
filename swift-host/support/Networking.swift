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

extension URLCache {
    public convenience init(memoryCapacity: Int, diskCapacity: Int) {
        self.init(memoryCapacity: memoryCapacity, diskCapacity: diskCapacity, diskPath: nil)
    }
}
