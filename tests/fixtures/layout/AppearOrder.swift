import SwiftUI

struct Mark: View {
    let name: String
    init(_ name: String) { self.name = name }
    var body: some View {
        let _ = print("body \(name)")
        Text(name).onAppear { print("appear \(name)") }.onDisappear { print("disappear \(name)") }
    }
}

struct Loader: View {
    @State private var text = "empty"
    var body: some View {
        let _ = print("body loader \(text)")
        Text("loader \(text)").onAppear { print("load"); text = "loaded" }
    }
}

struct Detail: View {
    var body: some View {
        VStack { Mark("detail") }.onAppear { print("appear detail screen") }.onDisappear { print("disappear detail screen") }
    }
}

struct AppearOrder: View {
    @State private var shown = false
    @State private var numbers = [1, 2, 3]
    @State private var renders = 0
    @State private var label = "one"

    var body: some View {
        NavigationStack {
            VStack {
                Button("Show") { shown.toggle() }
                Button("Append") { numbers.append(4) }
                Button("Reorder") { numbers.reverse() }
                Button("Redraw") { renders += 1 }
                Button("Relabel") { label = "two" }
                Text("renders \(renders)")
                NavigationLink("Open") { Detail() }
                HStack { Mark("a"); Mark("b") }.onAppear { print("appear row") }
                ZStack { Mark("back"); Mark("front") }
                ForEach(numbers, id: \.self) { Mark("item \($0)") }
                if shown { Mark("yes") } else { Mark("no") }
                Loader()
                Mark(label)
                Text("twice").onAppear { print("inner") }.onAppear { print("outer") }
                Group { Text("g1"); Text("g2") }.onAppear { print("appear group") }
                ScrollView { Mark("scrolled"); Color.clear.frame(height: 2000); Mark("far") }.frame(height: 60)
            }.onAppear { print("appear root") }.onDisappear { print("disappear root") }
        }
    }
}
