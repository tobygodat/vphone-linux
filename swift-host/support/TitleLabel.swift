import SwiftUI

extension Label {
    public init(_ key: LocalizedStringKey, systemImage: String) { self.init { key.text() } icon: { Image(systemName: systemImage) } }
}
