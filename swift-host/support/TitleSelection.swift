@_spi(Resources) import SwiftUI

extension TextField {
    public init(_ key: LocalizedStringKey, text: Binding<String>, selection: Binding<TextSelection?>, prompt: Text? = nil, axis: Axis? = nil) {
        self.init(key.text().plain, text: text, selection: selection, prompt: prompt, axis: axis)
    }
}
