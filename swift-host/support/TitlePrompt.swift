@_spi(Resources) import SwiftUI

extension SecureField {
    public init(_ key: LocalizedStringKey, text: Binding<String>, prompt: Text? = nil) { self.init(key.text().plain, text: text, prompt: prompt) }
}

extension TextField where Label == Text {
    public init(_ key: LocalizedStringKey, text: Binding<String>, prompt: Text?) { self.init(key.text().plain, text: text, prompt: prompt) }
    public init(_ key: LocalizedStringKey, text: Binding<String>, prompt: Text? = nil, axis: Axis) {
        self.init(key.text().plain, text: text, prompt: prompt, axis: axis)
    }
}
