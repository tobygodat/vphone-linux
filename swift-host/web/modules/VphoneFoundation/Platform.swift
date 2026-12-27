@_exported import Foundation
@_exported import FoundationNetworking
import Synchronization

public typealias _WebObjectBase = NSObject
public let NSOSStatusErrorDomain = "NSOSStatusErrorDomain"

public enum _SecurityHost {
    public struct Store {
        public let load: (String) -> String?
        public let save: (String, String?) -> Void
    }
    nonisolated(unsafe) public static var store: Store?
}

public enum _WebNetworkStatus {
    public static let online = false
    public static func addObserver(_ observer: @escaping () -> Void) -> Int { 0 }
    public static func removeObserver(_ id: Int) {}
}
