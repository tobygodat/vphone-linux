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
        Group { _ in
            var node = Node(kind: "field", title: title, value: text.wrappedValue, enter: { text.wrappedValue = $0 }, ordered: true)
            node.fieldForm = .secure
            return [node]
        }
    }
}

public struct TextEditor: View, Primitive {
    private let text: Binding<String>
    public init(text: Binding<String>) { self.text = text }
    /// It has no title of its own, so checks find it by an accessibility label or identifier.
    public var body: Group {
        Group { _ in
            var node = Node(kind: "field", title: "", value: text.wrappedValue, enter: { text.wrappedValue = $0 }, ordered: true)
            node.fieldForm = .editor
            return [node]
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
    /// Checks have no return key and no moment of editing, so neither action runs, as with `onSubmit`.
    @_disfavoredOverload public init(
        _ title: some StringProtocol, text: Binding<String>, onEditingChanged: @escaping (Bool) -> Void, onCommit: @escaping () -> Void
    ) {
        self.init(title, text: text)
    }
    @_disfavoredOverload public init(_ title: some StringProtocol, text: Binding<String>, onEditingChanged: @escaping (Bool) -> Void) {
        self.init(title, text: text)
    }
    @_disfavoredOverload public init(_ title: some StringProtocol, text: Binding<String>, onCommit: @escaping () -> Void) {
        self.init(title, text: text)
    }
    /// A vertical field grows with its lines.
    @_disfavoredOverload public init(_ title: some StringProtocol, text: Binding<String>, prompt: Text? = nil, axis: Axis) {
        let title = prompt?.title ?? String(title)
        self.init(node: {
            var node = Node(kind: "field", title: title, value: text.wrappedValue, enter: { text.wrappedValue = $0 }, ordered: axis == .vertical)
            if axis == .vertical { node.fieldForm = .tall }
            return node
        })
    }
}
