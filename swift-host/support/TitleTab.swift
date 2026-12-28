import SwiftUI

extension Tab {
    public init(_ key: LocalizedStringKey, systemImage: String, value: Value, @ViewBuilder content: @escaping () -> Group) {
        self.init(value: value, content: content) { Label(key, systemImage: systemImage) }
    }
}

extension Tab where Value == Never {
    public init(_ key: LocalizedStringKey, systemImage: String, @ViewBuilder content: @escaping () -> Group) {
        self.init(content: content) { Label(key, systemImage: systemImage) }
    }
}
