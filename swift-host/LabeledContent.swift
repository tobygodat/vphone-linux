/// A label with its value at the trailing edge. Both are one element, unless one of them holds a control. Several texts in the
/// value are an element each, with the label in front, as recorded in TapForms.
public struct LabeledContent: View, Primitive {
    public let body: Group

    public init(@ViewBuilder content: () -> Group, @ViewBuilder label: () -> Group) {
        let row = HStack {
            label()
            Spacer()
            content().foregroundStyle(.secondary)
        }
        body = row.group.map { nodes in
            if !nodes.contains(where: \.holdsControl), nodes.count == 1, var parts = nodes[0].children, let gap = parts.firstIndex(where: { $0.kind == "spacer" }) {
                let title = parts[..<gap].compactMap(\.title).joined(separator: ", "), values = parts[(gap + 1)...]
                if values.count > 1, values.allSatisfy({ $0.kind == "text" && $0.title != nil && $0.children == nil }) {
                    for index in parts.indices where index < gap { parts[index].isUnspoken = true }
                    for index in parts.indices where index > gap && parts[index].label == nil { parts[index].label = "\(title), \(parts[index].title!)" }
                    var row = nodes[0]
                    row.children = parts
                    return [row]
                }
            }
            guard !nodes.contains(where: \.holdsControl), var element = Node.control("text", holding: nodes) else { return nodes }
            element.value = nil
            return [element]
        }
    }
    @_disfavoredOverload public init(_ title: some StringProtocol, @ViewBuilder content: () -> Group) {
        self.init(content: content) { Text(String(title)) }
    }
    @_disfavoredOverload public init(_ title: some StringProtocol, value: some StringProtocol) {
        self.init { Text(String(value)) } label: { Text(String(title)) }
    }
}

/// A row that shows or hides the views under it.
public struct DisclosureGroup: View {
    @State private var isOpen = false
    private let isExpanded: Binding<Bool>?
    private let label: Group
    private let content: () -> Group

    public init(isExpanded: Binding<Bool>, @ViewBuilder content: @escaping () -> Group, @ViewBuilder label: () -> Group) {
        (self.isExpanded, self.label, self.content) = (isExpanded, label(), content)
    }
    public init(@ViewBuilder content: @escaping () -> Group, @ViewBuilder label: () -> Group) {
        (isExpanded, self.label, self.content) = (nil, label(), content)
    }
    @_disfavoredOverload public init(_ title: some StringProtocol, isExpanded: Binding<Bool>, @ViewBuilder content: @escaping () -> Group) {
        self.init(isExpanded: isExpanded, content: content) { Text(String(title)) }
    }
    @_disfavoredOverload public init(_ title: some StringProtocol, @ViewBuilder content: @escaping () -> Group) {
        self.init(content: content) { Text(String(title)) }
    }

    public var body: Group {
        let isExpanded = isExpanded ?? $isOpen
        let isOpen = isExpanded.wrappedValue
        let row = HStack {
            label
            Spacer()
            Image(systemName: isOpen ? "chevron.down" : "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Color.accentColor)
        }
        let button = row.group.map { nodes in
            guard var button = Node.control("button", holding: nodes) else { return [] }
            // In a row its label has the color of text, as in a navigation link.
            (button.value, button.isDisclosure) = (nil, true)
            button.tap = { isExpanded.wrappedValue.toggle() }
            return [button]
        }
        let views = Group {
            button
            if isOpen { content() }
        }
        return views.group.map { nodes in
            var column = Node(kind: "column", children: nodes, gap: 0, isSpaced: true, ordered: true)
            column.isDisclosure = true
            return [column]
        }
    }
}
