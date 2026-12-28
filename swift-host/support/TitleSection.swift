import SwiftUI

extension Section {
    public init(_ key: LocalizedStringKey, @ViewBuilder content: () -> Group) { self.init(key.text(), content: content) }
}
