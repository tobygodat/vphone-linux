import Foundation
@_spi(Resources) import SwiftUI
import UIKit

/// An App Store that sells nothing: no products load, nothing was bought and no sheet opens.
func reached(_ call: String, _ note: String) {
    if Thread.isMainThread { MainActor.assumeIsolated { SideEffects.reached(call, note) } } else {
        DispatchQueue.main.async { SideEffects.reached(call, note) }
    }
}
/// Waits until the task is cancelled, as iOS does for news that never comes.
func forever() async {
    while !Task.isCancelled { try? await Task.sleep(nanoseconds: 3_600_000_000_000) }
}
/// Checks see it, as they see the same request through the environment.
@MainActor func askForReview() { EnvironmentValues().requestReview() }

public enum ProductIconPhase: Sendable {
    case loading, unavailable
    case success(Image)
    case failure(any Error)
}
