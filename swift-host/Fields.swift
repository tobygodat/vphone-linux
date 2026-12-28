extension ViewTree {
    /// A tap gives the keyboard to any field, also one without `.focused`. As recorded in PlainFields, it stays until the field goes away,
    /// another one takes it, or something ends the editing.
    fileprivate func typing(_ node: Node) -> [Node] {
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

public struct SecureField: View, Primitive {
    private let title: String
    private let text: Binding<String>

    @_disfavoredOverload public init(_ title: some StringProtocol, text: Binding<String>, prompt: Text? = nil) {
        (self.title, self.text) = (prompt?.title ?? String(title), text)
    }
    public init(text: Binding<String>, prompt: Text? = nil, label: () -> Text) {
        self.init(label().title, text: text, prompt: prompt)
    }
    /// Traces hold the text itself, and only the drawing hides it.
    public var body: Group {
        Group { tree in
            var node = Node(kind: "field", title: title, value: text.wrappedValue, enter: Reading.again(after: { text.wrappedValue = $0 }), ordered: true)
            node.fieldForm = .secure
            return tree.typing(node)
        }
    }
}

public struct TextEditor: View, Primitive {
    private let text: Binding<String>
    public init(text: Binding<String>) { self.text = text }
    /// It has no title of its own, so checks find it by an accessibility label or identifier.
    public var body: Group {
        Group { tree in
            var node = Node(kind: "field", title: "", value: text.wrappedValue, enter: Reading.again(after: { text.wrappedValue = $0 }), ordered: true)
            node.fieldForm = .editor
            return tree.typing(node)
        }
    }
}

extension TextField {
    public init(text: Binding<String>, prompt: Text?, label: () -> Text) {
        self.init(label().title, text: text, prompt: prompt)
    }
    @_disfavoredOverload public init(_ title: some StringProtocol, text: Binding<String>, prompt: Text?) {
        self.init(prompt?.title ?? String(title), text: text)
    }
    /// A vertical field grows with its lines.
    @_disfavoredOverload public init(_ title: some StringProtocol, text: Binding<String>, prompt: Text? = nil, axis: Axis) {
        let title = prompt?.title ?? String(title)
        self.init(node: {
            var node = Node(kind: "field", title: title, value: text.wrappedValue, enter: Reading.again(after: { text.wrappedValue = $0 }), ordered: axis == .vertical)
            if axis == .vertical { node.fieldForm = .tall }
            return node
        })
    }
}
