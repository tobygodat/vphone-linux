import SwiftUI

extension Tab {
    public init(_ key: LocalizedStringKey, systemImage: String, @ViewBuilder content: @escaping () -> Group) {
        self.init(content: content) { Label(key, systemImage: systemImage) }
    }
    public init(_ key: LocalizedStringKey, systemImage: String, value: some Hashable, @ViewBuilder content: @escaping () -> Group) {
        self.init(value: value, content: content) { Label(key, systemImage: systemImage) }
    }
}
