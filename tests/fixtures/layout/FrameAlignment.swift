import SwiftUI

struct Box: View {
    let name: String
    init(_ name: String) { self.name = name }
    var body: some View { Color.gray.accessibilityElement().accessibilityLabel(name) }
}

struct FrameAlignment: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 0) {
                Box("a center").frame(width: 20, height: 10).frame(width: 60, height: 40)
                Box("a topLeading").frame(width: 20, height: 10).frame(width: 60, height: 40, alignment: .topLeading)
                Box("a bottomTrailing").frame(width: 20, height: 10).frame(width: 60, height: 40, alignment: .bottomTrailing)
                Box("a overflow leading").frame(width: 90, height: 10).frame(width: 60, height: 40, alignment: .leading)
            }
            Box("b fills").frame(maxWidth: .infinity).frame(height: 10)
            Box("b fixed leading").frame(width: 30, height: 10).frame(maxWidth: .infinity, alignment: .leading)
            Box("b fixed trailing").frame(width: 30, height: 10).frame(maxWidth: .infinity, alignment: .trailing)
            HStack(spacing: 0) {
                Box("c max 50 of fixed 30").frame(width: 30, height: 10).frame(maxWidth: 50, alignment: .trailing)
                Box("c marker").frame(width: 10, height: 10)
            }
            HStack(spacing: 0) {
                Box("d min 50 of fixed 30").frame(width: 30, height: 10).frame(minWidth: 50, alignment: .trailing)
                Box("d marker").frame(width: 10, height: 10)
            }
            HStack(spacing: 0) {
                Box("e min 20 of fixed 30").frame(width: 30, height: 10).frame(minWidth: 20)
                Box("e min 40 max 60").frame(minWidth: 40, maxWidth: 60, minHeight: 10, maxHeight: 10)
                Box("e ideal 25").frame(idealWidth: 25, idealHeight: 10).fixedSize()
                Box("e marker").frame(width: 10, height: 10)
            }
            HStack(spacing: 0) {
                Box("f half").frame(maxWidth: .infinity)
                Box("f half 2").frame(maxWidth: .infinity)
                Box("f fixed").frame(width: 40)
            }.frame(height: 10)
            Text("g text").frame(maxWidth: .infinity, alignment: .leading)
            Text("h text").frame(minHeight: 50, alignment: .bottom)
            Text("i text").padding(10).frame(width: 120, height: 60, alignment: .topTrailing)
            Text("j text").frame(width: 120, height: 60, alignment: .topTrailing).padding(10)
        }
    }
}
