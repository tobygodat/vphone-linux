extension ViewTree {
    /// A tap gives the keyboard to any field, also one without `.focused`. As recorded in PlainFields, it stays until the field goes away,
    /// another one takes it, or something ends the editing.
    func typing(_ node: Node) -> [Node] {
        keep({ $0 ?? FieldFocus(Source(), in: self, isPlain: true) }) { field in
            var node = node
            field.hold(&node)
            return [node]
        }
    }
}

public struct TextField: View, Primitive {
    private let node: () -> Node
    init(node: @escaping () -> Node) { self.node = node }
    public init(text: Binding<String>, label: () -> Text) {
        self.init(label().title, text: text)
    }
    @_disfavoredOverload public init(_ title: some StringProtocol, text: Binding<String>) {
        let title = String(title)
        node = { Node(kind: "field", title: title, value: text.wrappedValue, enter: Reading.again(after: { text.wrappedValue = $0 })) }
    }
    init(_ title: String, shown: @escaping () -> String, submit: (() -> Void)? = nil, enter: @escaping (String) -> Void) {
        node = { Node(kind: "field", title: title, value: shown(), enter: Reading.again(after: enter), extras: submit.map { NodeExtrasBox(NodeExtras(submit: $0)) }) }
    }
    public var body: Group { Group { tree in tree.typing(node()) } }
}
