// Labels of any views. A file of its own, because the linker takes whole files, and most apps only have controls with a title.

extension Node {
    /// A control whose label shows any views. Checks find it by the joined texts, or by a symbol's name without any.
    /// A button's label may hold other controls, which take the touches on them, as recorded in ButtonInside.
    @MainActor static func control(_ kind: String, holding nodes: [Node], isWhole: Bool = false) -> Node? {
        let holdsOthers = !isWhole && nodes.contains { $0.holdsControl }
        guard kind == "button" || !holdsOthers else {
            Host.unsupported = "A \(kind) label can't hold another control. Put the two next to each other."
            return nil
        }
        let shown = nodes.flatMap { $0.leaves() }.filter { !holdsOthers || !$0.isControl || $0.isGesture }
        let texts = shown.filter { !$0.isSymbol && ($0.title ?? $0.label) != nil }
        let symbols = shown.filter(\.isSymbol)
        var control = Node(kind: kind, title: symbols.first?.title ?? "", ordered: true)
        if !texts.isEmpty {
            control.title = texts.compactMap { $0.title ?? $0.label }.joined(separator: ", ")
            if texts.count == 1, symbols.count == 1 { control.value = symbols[0].title }
        }
        let named = texts.isEmpty ? shown : texts
        if named.contains(where: { $0.label != nil }) {
            control.label = named.compactMap { $0.label ?? $0.title }.joined(separator: ", ")
        }
        let names = nodes.flatMap(\.identifiers)
        if names.count == 1 { control.identifier = names[0] }
        control.isSymbol = false
        control.content = nodes
        if holdsOthers { control.setText("holdsOthers", "true") }
        return control
    }

    /// A row with one text and one symbol, which a tap gesture has always made one button here.
    fileprivate var isIconRow: Bool {
        guard kind == "row", let children, children.allSatisfy({ ["text", "spacer"].contains($0.kind) && $0.tap == nil }) else { return false }
        let shown = children.filter { $0.kind == "text" }
        return shown.count == 2 && shown.contains(where: \.isSymbol) && !shown.allSatisfy(\.isSymbol)
    }

    private var inside: [Node] {
        steps.reduce(into: children ?? []) { all, step in
            switch step {
            case .behind(let nodes, _), .front(let nodes, _): all += nodes
            default: break
            }
        }
    }
    var taps: [() -> Void] { (tap.map { [$0] } ?? []) + inside.flatMap(\.taps) }
    var holdsControl: Bool { isControl || tap != nil || inside.contains { $0.holdsControl } }
    private var identifiers: [String] { (identifier.map { [$0] } ?? []) + inside.flatMap(\.identifiers) }
}

extension Group {
    /// A tap on anything inside runs the action, unless a control there takes it. The views stay elements of their own.
    func tapped(_ action: @escaping () -> Void) -> Group {
        map { nodes in
            if nodes.count == 1 {
                if var button = nodes[0].shortControl("button", tap: action) {
                    (button.isGesture, button.ordered) = (true, true)
                    return [button]
                }
                if nodes[0].isIconRow, var button = Node.control("button", holding: nodes) {
                    (button.tap, button.labelSteps, button.isGesture) = (action, 0, true)
                    return [button]
                }
            }
            return nodes.map { node in
                // A button takes the touch from a gesture on it, as recorded. A field shares it.
                if ["button", "field"].contains(node.kind) { return node }
                guard !node.isControl else {
                    Host.unsupported = "Two actions on one \(node.kind) are unsupported. Keep one, or put onTapGesture on a view in its label."
                    return node
                }
                var node = node
                guard node.tap == nil else { return node }
                node.tap = action
                node.labelSteps = node.steps.count
                node.ordered = true
                return node
            }
        }
    }
}

extension LabelMaker {
    /// For labels of any views.
    static let anyViews = LabelMaker { Node.control($0, holding: $1) }
}

extension Button {
    public init(action: @escaping () -> Void, @ViewBuilder label: () -> Group) {
        self.init(body: Self.styled(role: nil, label: label(), .anyViews, action: action))
    }
}

extension Toggle {
    public init(isOn: Binding<Bool>, @ViewBuilder label: () -> Group) { self.init(label(), .anyViews, isOn: isOn) }
}

extension NavigationLink {
    public init(@ViewBuilder destination: () -> Group, @ViewBuilder label: () -> Group) {
        let screen = destination()
        self.init(label(), .anyViews, opens: { screen })
    }
    public init(destination: some View, @ViewBuilder label: () -> Group) {
        self.init(label(), .anyViews, opens: { destination.group })
    }
    public init<P: Hashable>(value: P?, @ViewBuilder label: () -> Group) {
        self.init(label(), .anyViews, value: value.map { AnyHashable($0) })
    }
    public init(isActive: Binding<Bool>, @ViewBuilder destination: () -> Group, @ViewBuilder label: () -> Group) {
        let screen = destination()
        self.init(label(), .anyViews, isActive, opens: { screen })
    }
    public init(destination: some View, isActive: Binding<Bool>, @ViewBuilder label: () -> Group) {
        self.init(label(), .anyViews, isActive, opens: { destination.group })
    }
    public init<V: Hashable>(
        tag: V, selection: Binding<V?>, @ViewBuilder destination: () -> Group, @ViewBuilder label: () -> Group
    ) {
        let screen = destination()
        self.init(label(), .anyViews, Self.isOn(tag, selection), opens: { screen })
    }
    public init<V: Hashable>(destination: some View, tag: V, selection: Binding<V?>, @ViewBuilder label: () -> Group) {
        self.init(label(), .anyViews, Self.isOn(tag, selection), opens: { destination.group })
    }
}

extension Picker {
    public init(selection: Binding<Selection>, @ViewBuilder content: () -> Group, @ViewBuilder label: () -> Group) {
        self.init(label(), .anyViews, selection, content())
    }
    @_disfavoredOverload public init(selection: Binding<Selection>, label: some View, @ViewBuilder content: () -> Group) {
        self.init(label.group, .anyViews, selection, content())
    }
    public init(
        selection: Binding<Selection>, @ViewBuilder content: () -> Group, @ViewBuilder label: () -> Group, @ViewBuilder currentValueLabel: () -> Group
    ) {
        self.init(label(), .anyViews, selection, content(), current: currentValueLabel())
    }
}
