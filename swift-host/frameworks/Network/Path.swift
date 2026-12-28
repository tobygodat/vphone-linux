@_exported import Foundation
@_spi(Resources) import SwiftUI

/// A network interface a path can use.
public struct NWInterface: Hashable, Sendable, CustomDebugStringConvertible {
    /// The kinds of interface.
    public enum InterfaceType: Hashable, Sendable {
        case other, wifi, cellular, wiredEthernet, loopback
    }

    public let type: InterfaceType
    public let name: String
    public let index: Int

    public var debugDescription: String { name }
}

/// The state of the network, as a path monitor reports it.
public struct NWPath: Equatable, Sendable, CustomDebugStringConvertible {
    /// Whether a path can be used.
    public enum Status: Equatable, Sendable {
        case satisfied, unsatisfied, requiresConnection
    }

    /// Why a path is unsatisfied.
    public enum UnsatisfiedReason: Equatable, Sendable {
        case notAvailable, cellularDenied, wifiDenied, localNetworkDenied, vpnInactive
    }

    public let status: Status
    public let availableInterfaces: [NWInterface]
    public let isExpensive: Bool
    public let isConstrained: Bool
    public let supportsIPv4: Bool
    public let supportsIPv6: Bool
    public let supportsDNS: Bool

    public var unsatisfiedReason: UnsatisfiedReason { .notAvailable }

    init(online: Bool) {
        let interface = NWInterface(type: .wifi, name: "en0", index: 1)
        status = online ? .satisfied : .unsatisfied
        availableInterfaces = online ? [interface] : []
        isExpensive = false
        isConstrained = false
        supportsIPv4 = online
        supportsIPv6 = online
        supportsDNS = online
    }

    /// Whether the path uses an interface of `type`.
    public func usesInterfaceType(_ type: NWInterface.InterfaceType) -> Bool {
        availableInterfaces.contains { $0.type == type }
    }

    public var debugDescription: String { status == .satisfied ? "satisfied (en0)" : "unsatisfied" }
}

/// Reports one path that never changes. Requests get local answers, so the phone is on Wi-Fi.
public final class NWPathMonitor: @unchecked Sendable {
    private let online: Bool
    public private(set) var queue: DispatchQueue?
    /// Called on the monitor's queue.
    @preconcurrency public var pathUpdateHandler: (@Sendable (NWPath) -> Void)?

    public init() { online = true }
    public init(requiredInterfaceType: NWInterface.InterfaceType) { online = requiredInterfaceType == .wifi }
    public init(prohibitedInterfaceTypes: [NWInterface.InterfaceType]) { online = !prohibitedInterfaceTypes.contains(.wifi) }

    public var currentPath: NWPath { NWPath(online: online) }

    public func start(queue: DispatchQueue) {
        guard self.queue == nil else { return }
        self.queue = queue
        say("NWPathMonitor", "the phone is always on Wi-Fi")
        queue.async { [weak self] in
            guard let self, self.queue != nil else { return }
            self.pathUpdateHandler?(self.currentPath)
        }
    }
    public func cancel() { queue = nil }
}

extension NWPathMonitor: AsyncSequence {
    public struct AsyncIterator: AsyncIteratorProtocol {
        var stream: AsyncStream<NWPath>.Iterator
        public mutating func next() async -> NWPath? { await stream.next() }
    }
    /// The path, and then nothing more, without an end.
    public func makeAsyncIterator() -> AsyncIterator {
        let path = currentPath
        return AsyncIterator(stream: AsyncStream { $0.yield(path) }.makeAsyncIterator())
    }
}

/// Tells the check what an app got instead of the network.
func say(_ call: String, _ what: String) {
    let said: @MainActor @Sendable () -> Void = { SideEffects.reached(call, what) }
    if Thread.isMainThread { MainActor.assumeIsolated(said) } else { DispatchQueue.main.async(execute: said) }
}
