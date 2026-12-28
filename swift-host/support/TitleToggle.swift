import SwiftUI

extension Toggle {
    public init(_ key: LocalizedStringKey, isOn: Binding<Bool>) { self.init(isOn: isOn) { key.text() } }
}
