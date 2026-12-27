import SwiftUI

struct Box: View {
    let name: String
    init(_ name: String) { self.name = name }
    var body: some View { Color.gray.accessibilityElement().accessibilityLabel(name) }
}

struct ZStackLayout: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                ZStack { Box("a big").frame(width: 60, height: 40); Box("a small").frame(width: 20, height: 10) }
                ZStack(alignment: .topLeading) { Box("b big").frame(width: 60, height: 40); Box("b small").frame(width: 20, height: 10) }
                ZStack(alignment: .bottomTrailing) { Box("c small").frame(width: 20, height: 10); Box("c big").frame(width: 60, height: 40) }
                ZStack(alignment: .bottom) { Box("d wide").frame(width: 60, height: 10); Box("d tall").frame(width: 10, height: 40) }
            }
            ZStack { Box("e fill"); Text("e text") }.frame(width: 200, height: 40)
            ZStack(alignment: .trailing) { Box("f fill"); Text("f one"); Text("f three words") }.frame(height: 40)
            ZStack(alignment: .leading) {
                Text("g first").padding(12)
                HStack { Text("g row"); Spacer(); Text("g end") }
            }
            ZStack { }
            Box("h after empty").frame(width: 20, height: 10)
            ZStack { Box("i safe area ignored").ignoresSafeArea(); Text("i text") }
        }
    }
}
