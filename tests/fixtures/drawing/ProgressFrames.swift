import SwiftUI

struct Box: View {
    let name: String
    init(_ name: String) { self.name = name }
    var body: some View { Color.gray.accessibilityElement().accessibilityLabel(name) }
}

struct ProgressFrames: View {
    @State private var page = 0
    @State private var done = 0.25

    var body: some View {
        VStack(spacing: 12) {
            Button("Next") { page += 1 }
            Button("More") { done += 0.5 }
            switch page {
            case 0:
                ProgressView().background(Box("a spinner"))
                ProgressView("Loading").background(Box("b titled"))
                ProgressView(value: done).background(Box("c bar"))
                ProgressView(value: done, total: 2).background(Box("d of two"))
                ProgressView("Copying", value: done).background(Box("e titled bar"))
                ProgressView(value: done) { Text("Files") } currentValueLabel: { Text("one of four") }.background(Box("f labels"))
                HStack { Text("Row"); ProgressView().background(Box("g in a row")); ProgressView(value: done).background(Box("g bar")) }
                ProgressView(value: done).frame(width: 100).background(Box("h narrow"))
            default:
                ProgressView().controlSize(.large).background(Box("a large"))
                ProgressView().scaleEffect(2).background(Box("b scaled"))
                ProgressView(value: Double?.none).background(Box("c no value"))
                ProgressView(value: done).progressViewStyle(.circular).background(Box("d circular"))
                ProgressView().progressViewStyle(.linear).background(Box("e linear"))
                ProgressView(value: 3, total: 2).background(Box("f too much"))
                ProgressView { Text("Wait") }.tint(.red).background(Box("g label"))
                ProgressView().frame(maxWidth: .infinity, maxHeight: 60).background(Box("h frame"))
            }
        }
    }
}
