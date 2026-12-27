// What swiftui-web's runtime asks of Combine, answered by vphone's module.
import Foundation

private func onMain(_ action: @escaping @MainActor () -> Void) {
    if Thread.isMainThread { MainActor.assumeIsolated(action) } else { DispatchQueue.main.async(execute: action) }
}

extension Publisher where Failure == Never {
    /// Delivers on the main thread, where the engine's views live.
    public func _subscribe(_ receive: @escaping @MainActor (Output) -> Void) -> AnyCancellable {
        sink { value in
            nonisolated(unsafe) let value = value
            onMain { receive(value) }
        }
    }
}

public func _vphoneObserve<Object: ObservableObject>(_ object: Object, _ changed: @escaping @MainActor () -> Void) -> AnyCancellable {
    object.objectWillChange.sink { _ in onMain(changed) }
}
