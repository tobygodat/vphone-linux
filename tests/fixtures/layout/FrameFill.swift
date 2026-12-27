import SwiftUI

struct Box: View {
    let name: String
    init(_ name: String) { self.name = name }
    var body: some View { Color.gray.accessibilityElement().accessibilityLabel(name) }
}

struct FrameFill: View {
    var body: some View {
        VStack(spacing: 0) {
            Text("top").frame(maxHeight: .infinity, alignment: .top)
            Text("bottom").frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            Box("max 100").frame(maxHeight: 100)
            Box("min 150").frame(minHeight: 150)
            Spacer()
            Box("fixed").frame(height: 30)
        }
    }
}
