@_spi(Resources) import SwiftUI

/// A method by name. The host knows only `resignFirstResponder`, which `#selector` in an app becomes when it is built.
public struct Selector: Hashable, Sendable, ExpressibleByStringLiteral {
    let name: String
    public init(_ name: String) { self.name = name }
    public init(stringLiteral name: String) { self.name = name }
}

@preconcurrency @MainActor open class UIEvent: NSObject {}

extension UIResponder {
    @discardableResult @MainActor @preconcurrency public func resignFirstResponder() -> Bool { Launch.endEditing() }
}

extension UIApplication {
    /// Sends an action to whatever has the focus. Only `resignFirstResponder` works, which ends editing.
    @discardableResult
    public func sendAction(_ action: Selector, to target: Any?, from sender: Any?, for event: UIEvent?) -> Bool {
        guard action.name == "resignFirstResponder" else {
            Launch.fail("UIApplication.sendAction: the host can only send resignFirstResponder, not \(action.name).")
            return false
        }
        return Launch.endEditing()
    }
}
