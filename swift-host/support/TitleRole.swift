import SwiftUI

extension Button {
    public init(_ key: LocalizedStringKey, role: ButtonRole?, action: @escaping () -> Void) {
        self.init(role: role, action: action) { Text(key) }
    }
    public init(_ key: LocalizedStringKey, systemImage: String, role: ButtonRole? = nil, action: @escaping () -> Void) {
        self.init(role: role, action: action) { Label(key, systemImage: systemImage) }
    }
}
