import FoundationEssentials
import SwiftUI

extension Link {
    public init(_ key: LocalizedStringKey, destination: URL) { self.init(destination: destination) { key.text() } }
}
