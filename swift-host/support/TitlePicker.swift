@_spi(Resources) import SwiftUI

extension Picker {
    public init(_ key: LocalizedStringKey, selection: Binding<Selection>, @ViewBuilder content: () -> Group) {
        self.init(key.text().plain, selection: selection, content: content)
    }
    public init(
        _ key: LocalizedStringKey, selection: Binding<Selection>, @ViewBuilder content: () -> Group, @ViewBuilder currentValueLabel: () -> Group
    ) {
        self.init(key.text().plain, selection: selection, content: content, currentValueLabel: currentValueLabel)
    }
}
