import SwiftUI

extension ProgressView {
    public init(_ key: LocalizedStringKey) { self.init { key.text() } }
    public init<V: BinaryFloatingPoint>(_ key: LocalizedStringKey, value: V?, total: V = 1.0) {
        self.init(value: value, total: total) { key.text() }
    }
}
