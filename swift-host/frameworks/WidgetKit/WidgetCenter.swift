import Foundation
@_spi(Resources) import SwiftUI

public struct WidgetInfo: Hashable, Identifiable, Sendable {
    public let kind: String
    public var id: WidgetInfo { self }
}

/// The home screen has no widgets, so a request to reload them does nothing. A check sees it with ["did", "widgets", kind],
/// where the kind is "all" for a reload of every widget.
public final class WidgetCenter: Sendable {
    public static let shared = WidgetCenter()

    public func reloadAllTimelines() { reload("all") }
    public func reloadTimelines(ofKind kind: String) { reload(kind) }
    public func invalidateConfigurationRecommendations() {}
    public func getCurrentConfigurations(_ completion: @escaping @Sendable (Result<[WidgetInfo], any Error>) -> Void) {
        DispatchQueue.main.async { completion(.success([])) }
    }
    public func currentConfigurations() async throws -> [WidgetInfo] { [] }

    private func reload(_ kind: String) {
        @MainActor func note() {
            SideEffects.reached("WidgetCenter", "the home screen has no widgets to reload")
            SideEffects.record("widgets", kind)
        }
        if Thread.isMainThread { MainActor.assumeIsolated { note() } } else { DispatchQueue.main.async { note() } }
    }
}
