@_exported import Foundation
@_spi(Resources) import SwiftUI

open class BGTaskRequest: NSObject, @unchecked Sendable {
    public let identifier: String
    open var earliestBeginDate: Date?
    init(name: String) { identifier = name }
}
open class BGAppRefreshTaskRequest: BGTaskRequest, @unchecked Sendable {
    public init(identifier: String) { super.init(name: identifier) }
}
open class BGProcessingTaskRequest: BGTaskRequest, @unchecked Sendable {
    open var requiresNetworkConnectivity = false
    open var requiresExternalPower = false
    public init(identifier: String) { super.init(name: identifier) }
}

/// Never made, because no task is started.
open class BGTask: NSObject, @unchecked Sendable {
    public let identifier = ""
    open var expirationHandler: (() -> Void)?
    override init() {}
    open func setTaskCompleted(success: Bool) {}
}
open class BGAppRefreshTask: BGTask, @unchecked Sendable {}
open class BGProcessingTask: BGTask, @unchecked Sendable {}

/// Keeps what an app asks for. The app is never in the background here, so nothing is started.
open class BGTaskScheduler: NSObject, @unchecked Sendable {
    public static let errorDomain = "BGTaskSchedulerErrorDomain"
    public struct Error: CustomNSError, Hashable, Sendable {
        public enum Code: Int, Sendable {
            case unavailable = 1, tooManyPendingTaskRequests, notPermitted, immediateRunIneligible
            public static func ~= (code: Code, error: any Swift.Error) -> Bool { (error as? BGTaskScheduler.Error)?.code == code }
        }
        public let code: Code
        public init(_ code: Code) { self.code = code }
        public static var errorDomain: String { BGTaskScheduler.errorDomain }
        public var errorCode: Int { code.rawValue }
        public static var unavailable: Code { .unavailable }
        public static var tooManyPendingTaskRequests: Code { .tooManyPendingTaskRequests }
        public static var notPermitted: Code { .notPermitted }
    }

    public static let shared = BGTaskScheduler()
    private let lock = NSLock()
    private var names: Set<String> = []
    private var pending: [BGTaskRequest] = []
    private override init() {}

    @discardableResult open func register(forTaskWithIdentifier identifier: String, using queue: DispatchQueue?,
                                          launchHandler: @escaping (BGTask) -> Void) -> Bool {
        lock.withLock { names.insert(identifier).inserted }
    }
    /// One refresh and ten longer tasks may wait at a time. A request replaces an earlier one with its name.
    open func submit(_ request: BGTaskRequest) throws {
        let say: @MainActor @Sendable () -> Void = { SideEffects.reached("BGTaskScheduler.submit", "the request waits, and its task never starts") }
        if Thread.isMainThread { MainActor.assumeIsolated(say) } else { DispatchQueue.main.async(execute: say) }
        try lock.withLock {
            let refresh = request is BGAppRefreshTaskRequest, others = pending.filter { $0.identifier != request.identifier }
            guard others.filter({ ($0 is BGAppRefreshTaskRequest) == refresh }).count < (refresh ? 1 : 10) else { throw Error(.tooManyPendingTaskRequests) }
            pending = others + [request]
        }
    }
    open func cancel(taskRequestWithIdentifier identifier: String) { lock.withLock { pending.removeAll { $0.identifier == identifier } } }
    open func cancelAllTaskRequests() { lock.withLock { pending = [] } }
    open func pendingTaskRequests() async -> [BGTaskRequest] { lock.withLock { pending } }
    open func getPendingTaskRequests(completionHandler: @escaping @Sendable ([BGTaskRequest]) -> Void) {
        let found = lock.withLock { pending }
        DispatchQueue.global().async { completionHandler(found) }
    }
}
