@_spi(Resources) import SwiftUI

extension Button {
    public init(_ key: LocalizedStringKey, action: @escaping () -> Void) { self.init(title: key.text(), action: action) }
}
