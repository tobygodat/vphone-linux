import SwiftUI

extension Button {
    public init(_ key: LocalizedStringKey, action: @escaping () -> Void) { self.init(action: action) { key.text() } }
}
