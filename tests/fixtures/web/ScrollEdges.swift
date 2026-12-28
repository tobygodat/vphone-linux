import SwiftUI

@main struct ScrollEdges: App {
    @State private var rows = true

    var body: some Scene {
        WindowGroup {
            NavigationStack {
                ScrollViewReader { proxy in
                    Group {
                        if rows {
                            List {
                                ForEach(0..<40, id: \.self) { i in Text("Row \(i)").id(i) }
                            }
                        } else {
                            ScrollView {
                                VStack(spacing: 0) {
                                    ForEach(0..<40, id: \.self) { i in
                                        Text("Item \(i)").frame(height: 56).id(i)
                                    }
                                }
                            }
                        }
                    }
                    .padding(.top, 30)
                    .navigationTitle("Edges")
                    .toolbar {
                        Button("Switch") { rows.toggle() }
                        Button("Last") { proxy.scrollTo(39, anchor: .bottom) }
                    }
                }
            }
        }
    }
}
