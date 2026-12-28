@_spi(Resources) import SwiftUI

extension Toggle {
    public init(_ key: LocalizedStringKey, isOn: Binding<Bool>) { self.init(title: key.text(), isOn: isOn) }
}
