import SwiftUI

extension NavigationLink {
    public init(_ key: LocalizedStringKey, @ViewBuilder destination: @escaping () -> Group) {
        self.init(destination: destination) { key.text() }
    }
    public init(_ key: LocalizedStringKey, destination: some View) { self.init(destination: destination) { key.text() } }
}
