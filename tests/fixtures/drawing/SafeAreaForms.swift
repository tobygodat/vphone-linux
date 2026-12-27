import SwiftUI

struct Box: View {
    let name: String
    init(_ name: String) { self.name = name }
    var body: some View { Color.gray.accessibilityElement().accessibilityLabel(name) }
}

struct SafeAreaForms: View {
    @State private var page = 0

    var body: some View {
        switch page {
        case 0:
            ZStack { Box("a all").ignoresSafeArea(); Button("Next") { page += 1 } }
        case 1:
            ZStack { Box("b top").ignoresSafeArea(edges: .top); Button("Next") { page += 1 } }
        case 2:
            ZStack { Box("c container bottom").ignoresSafeArea(.container, edges: .bottom); Button("Next") { page += 1 } }
        case 3:
            ZStack { Box("d keyboard").ignoresSafeArea(.keyboard); Button("Next") { page += 1 } }
        case 4:
            VStack(spacing: 0) {
                Box("e head").frame(height: 100).ignoresSafeArea(edges: .top)
                Button("Next") { page += 1 }
                Box("e rest")
                Text("e text").frame(maxWidth: .infinity).background(Box("e grows").ignoresSafeArea())
            }
        case 5:
            VStack(spacing: 0) {
                Box("f head").ignoresSafeArea(edges: .top)
                Button("Next") { page += 1 }
                Box("f fixed").frame(height: 40).ignoresSafeArea()
            }
        case 6:
            VStack(spacing: 0) { Box("g one"); Button("Next") { page += 1 }; Box("g two") }.ignoresSafeArea()
        default:
            Text("h text").frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.gray).overlay(Box("h over").ignoresSafeArea())
        }
    }
}
