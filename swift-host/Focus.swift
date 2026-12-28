/// A text field that can have the keyboard, for one value of one `@FocusState`.
@MainActor final class FieldFocus {
    /// Hears when this field gets or loses the focus.
    let state: Source
    private let drafts = Source()
    private var text: (text: String, value: Double)?
    fileprivate weak var tree: ViewTree?

    fileprivate init(_ state: Source, in tree: ViewTree?) { (self.state, self.tree) = (state, tree) }

    var draft: (text: String, value: Double)? {
        get {
            drafts.read()
            return text
        }
        set {
            if text == nil && newValue == nil { return }
            text = newValue
            drafts.changed()
        }
    }

    var active: Bool {
        get {
            state.read()
            return tree?.focus === self
        }
        set {
            if newValue { tree?.focus = self }
            else if active { tree?.focus = nil }
        }
    }
}

/// The fields of one `@FocusState`, by the value that means each of them.
@MainActor private final class FocusFields<Value: Hashable>: Source {
    /// The value while none of the fields has the focus: `false` or `nil`.
    let none: Value
    weak var tree: ViewTree?
    private var fields: [Value: FieldFocus] = [:]

    init(none: Value) { self.none = none }

    func field(_ value: Value) -> FieldFocus {
        if let field = fields[value] { return field }
        let field = FieldFocus(self, in: tree)
        fields[value] = field
        return field
    }

    var value: Value {
        get {
            read()
            guard let focus = tree?.focus, focus.state === self else { return none }
            return fields.first { $0.value === focus }?.key ?? none
        }
        set {
            if newValue != none { tree?.focus = field(newValue) }
            else if let focus = tree?.focus, focus.state === self { tree?.focus = nil }
        }
    }
}

/// Which text field has the keyboard: a `Bool` for one field, or an optional value that names one of several.
@preconcurrency @MainActor @propertyWrapper public final class FocusState<Value: Hashable>: StateProperty {
    private let none: Value
    private let fields: State<FocusFields<Value>>

    private init(none: Value) {
        self.none = none
        fields = State(wrappedValue: FocusFields(none: none))
    }
    public convenience init() where Value == Bool { self.init(none: false) }
    public convenience init<Name: Hashable>() where Value == Name? { self.init(none: nil) }

    func fresh() -> FocusState { FocusState(none: none) }
    var isTaken: Bool { fields.isTaken }

    func attach(to previous: AnyObject?, in tree: ViewTree) -> AnyObject {
        let cell = fields.attach(to: previous, in: tree)
        fields.wrappedValue.tree = tree
        return cell
    }

    public var wrappedValue: Value {
        get { fields.wrappedValue.value }
        set { fields.wrappedValue.value = newValue }
    }

    @preconcurrency @MainActor @propertyWrapper public struct Binding {
        fileprivate let fields: FocusFields<Value>

        public var wrappedValue: Value {
            get { fields.value }
            nonmutating set { fields.value = newValue }
        }
        public var projectedValue: Binding { self }
    }

    public var projectedValue: Binding { Binding(fields: fields.wrappedValue) }
}

extension View {
    public func focused(_ condition: FocusState<Bool>.Binding) -> some View { focused(condition, equals: true) }

    public func focused<Value: Hashable>(_ binding: FocusState<Value>.Binding, equals value: Value) -> some View {
        let content = group
        return Group { tree in
            var found = 0
            // A style of the app's own can wrap the field in other views.
            @MainActor func find(_ nodes: [Node]) -> [Node] {
                nodes.map { node in
                    var node = node
                    if let enter = node.enter {
                        found += 1
                        mark(&node, enter)
                    } else {
                        node.children = node.children.map(find)
                    }
                    return node
                }
            }
            @MainActor func mark(_ node: inout Node, _ enter: @escaping (String) -> Void) {
                guard node.focus == nil else {
                    Host.unsupported = "Apply focused to a TextField only once."
                    return
                }
                let field = binding.fields.field(value)
                let number = node.number
                if let draft = field.draft {
                    if draft.value == number?() { node.value = draft.text }
                    else { field.draft = nil }
                }
                node.focus = field
                if field.active { node.text.append(TextSetting(key: "keyboard", value: "true")) }
                node.tap = { field.active = true }
                node.enter = { input in
                    field.active = true
                    enter(input)
                    if field.active, let value = number?() { field.draft = (input, value) }
                }
            }
            let nodes = find(tree.render(content))
            guard found == 1 else {
                Host.unsupported = "Apply focused to a single TextField."
                return []
            }
            return nodes
        }
    }
}

/// Here and not beside `onSubmit`, because every app that is checked links it, and that file brings the shapes with it.
extension Node {
    /// Whether Return submits this field. In a text editor or a field that grows, it adds a line.
    var submits: Bool { kind == "field" && enter != nil && fieldForm != .editor && fieldForm != .tall }

    /// Presses Return. The field still has the focus while the app's actions run and loses it afterwards, unless one of them chose where it goes.
    @MainActor func pressReturn(in tree: ViewTree) {
        if let focus, !focus.active { focus.active = true }
        tree.choseFocus = false
        submit?()
        if let focus, !tree.choseFocus { focus.active = false }
    }
}
