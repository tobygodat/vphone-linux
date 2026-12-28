@_spi(Resources) import SwiftUI

extension TextField {
    public init(_ key: LocalizedStringKey, text: Binding<String>) { self.init(text: text) { key.text() } }
}
