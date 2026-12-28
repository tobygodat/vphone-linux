import SwiftUI

extension Menu {
    public init(_ key: LocalizedStringKey, @ViewBuilder content: () -> Group) { self.init(content: content) { Text(key) } }
    public init(_ key: LocalizedStringKey, @ViewBuilder content: () -> Group, primaryAction: @escaping () -> Void) {
        self.init(content: content, label: { Text(key) }, primaryAction: primaryAction)
    }
    public init(_ key: LocalizedStringKey, systemImage: String, @ViewBuilder content: () -> Group) {
        self.init(content: content) { Label(key, systemImage: systemImage) }
    }
}
