import Foundation
@_spi(Resources) import SwiftUI

extension TextField {
    public init(_ key: LocalizedStringKey, text: Binding<String>) { self.init(text: text) { key.text() } }
    public init(_ key: LocalizedStringKey, value: Binding<Double>, format: FloatingPointFormatStyle<Double>.Currency) {
        self.init(key.text().plain, value: value, format: format)
    }
}
