@_spi(Resources) import SwiftUI

@preconcurrency @MainActor open class UIEvent: NSObject {
    public let timestamp: TimeInterval = 0
    public var allTouches: Set<UITouch>? { nil }
}

extension UIApplication {
    /// Without a target, only `resignFirstResponder` works, which ends editing.
    @discardableResult
    public func sendAction(_ action: Selector, to target: Any?, from sender: Any?, for event: UIEvent?) -> Bool {
        if let target {
            action.perform(on: target as AnyObject, with: sender)
            return true
        }
        guard action.name == "resignFirstResponder" else {
            Launch.fail("UIApplication.sendAction: the host can send only resignFirstResponder without a target, not \(action.name).")
            return false
        }
        return Launch.endEditing()
    }
}
