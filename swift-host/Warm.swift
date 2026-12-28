import Foundation
import Glibc

/// A small app of the host's own. `--compact` builds it before the first fork, so that sessions share what Swift
/// and Foundation set up when an app first uses them. It has nothing of the packed app in it.
private struct Sample: View {
    private struct Item: Identifiable, Equatable {
        let id: Int
        var name: String
    }

    private struct Detail: View {
        let item: Item
        @Binding var name: String

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                Text(item.name).font(.title).bold()
                TextField("Name", text: $name)
            }
            .navigationTitle(item.name)
        }
    }

    @State private var count = 0
    @State private var isOn = false
    @State private var name = ""
    @State private var items = [Item(id: 1, name: "One"), Item(id: 2, name: "Two")]

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Count \(count)").font(.headline)
                    Spacer()
                    Image(systemName: "star")
                }
                if isOn { Text("On").foregroundStyle(.secondary) } else { Text("Off") }
                Divider()
                ForEach(items) { item in
                    NavigationLink(item.name) { Detail(item: item, name: $name) }
                }
                Toggle("Switch", isOn: $isOn)
                TextField("Name", text: $name).accessibilityIdentifier("name")
                Button("More") { count += 1; items[0].name = "Item \(count)" }.disabled(count > 5)
                Button("Last") { isOn.toggle() }.buttonStyle(.borderedProminent).tint(.green)
            }
            .padding(20)
            .frame(maxWidth: .infinity)
            .background(.yellow)
            .cornerRadius(18)
            .navigationTitle("Sample")
        }
    }
}

@_cdecl("swift_host_warm")
func warm() {
    MainActor.assumeIsolated {
        Host.buildingRoot = true
        let view = Sample()
        Host.buildingRoot = false
        let tree = ViewTree(view)
        for (step, title) in ["More", "Last", "Switch", "name", "One", nil].enumerated() {
            let nodes = tree.nodes
            _ = try? Frame(step: step, tree: nodes)
            guard let control = nodes.flatMap({ $0.leaves() }).first(where: { $0.title == title || $0.identifier == title }) else { continue }
            control.tap?()
            control.enter?("é")
        }
        _ = try? quoted("é\n")
        let output = FileHandle(fileDescriptor: open("/dev/null", O_WRONLY | O_CLOEXEC), closeOnDealloc: true)
        try? output.write(contentsOf: Data("é\n".utf8))
        _ = try? JSONDecoder().decode([String].self, from: Data("[\"tap\",\"é\"]".utf8))
    }
}
