extension Node {
    /// A control whose label shows any views. Checks find it by the joined texts, or by a symbol's name without any.
    @MainActor static func control(_ kind: String, holding nodes: [Node], isWhole: Bool = false) -> Node? {
        guard isWhole || !nodes.contains(where: { $0.holdsControl }) else {
            Host.unsupported = "A \(kind) label can't hold another control. Put the two next to each other."
            return nil
        }
        let shown = nodes.flatMap { $0.leaves() }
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
        return control
    }

    /// Sets what checks read. A button with a short label keeps the name of its symbol in `value`, so its label becomes views first.
    mutating func hold(_ text: String) {
        if kind == "button", content == nil, !isSymbol {
            var title = Node(kind: "text", title: self.title, ordered: true)
            (title.parts, parts) = (parts, nil)
            if let value {
                let picture = Node(kind: "text", title: value, isSymbol: true, symbol: symbol, look: look, ordered: true)
                title = Node(kind: "row", children: symbol?.leading == false ? [title, picture] : [picture, title], ordered: true)
                (symbol, look) = (nil, nil)
            }
            (content, ordered) = ([title], true)
        }
        value = text
    }

    /// A row with one text and one symbol, which a tap gesture has always made one button here.
    fileprivate var isIconRow: Bool {
        guard kind == "row", let children, children.allSatisfy({ ["text", "spacer"].contains($0.kind) && $0.tap == nil }) else { return false }
        let shown = children.filter { $0.kind == "text" }
        return shown.count == 2 && shown.contains(where: \.isSymbol) && !shown.allSatisfy(\.isSymbol)
    }

    var isControl: Bool { ["button", "toggle", "field"].contains(kind) }

    private var inside: [Node] {
        steps.reduce(into: children ?? []) { all, step in
            switch step {
            case .behind(let nodes, _), .front(let nodes, _): all += nodes
            default: break
            }
        }
    }
    var taps: [() -> Void] { (tap.map { [$0] } ?? []) + inside.flatMap(\.taps) }
    private var holdsControl: Bool { isControl || tap != nil || inside.contains { $0.holdsControl } }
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
                // A button takes the touch from a gesture on it, as recorded.
                if node.kind == "button" { return node }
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

enum ButtonLook: String { case bordered, borderedProminent, plain, borderless }

/// Turns a button's parts into its views. An object, so that views inside are skipped while it stays the same.
@MainActor final class ButtonMaker {
    let make: (_ role: ButtonRole?, _ label: Group, _ isLink: Bool, _ action: @escaping () -> Void) -> Group
    init(_ make: @escaping (_ role: ButtonRole?, _ label: Group, _ isLink: Bool, _ action: @escaping () -> Void) -> Group) { self.make = make }
}

extension Button {
    /// The button in the style around it.
    static func styled(role: ButtonRole?, label: Group, isLink: Bool = false, action: @escaping () -> Void) -> Group {
        Group { tree in
            if let maker = tree.environment.buttonMaker { return tree.render(maker.make(role, label, isLink, action)) }
            return tree.render(label.control("button", navigationLink: isLink, tap: action)).map { node in
                var node = node
                node.role = role
                if role == .destructive { node.tint = node.tint ?? .red }
                return node
            }
        }
    }
}

extension Group {
    /// Keeps the place of the views inside, so that `--hot` can load an edit that adds a built-in style.
    var withoutButtonMaker: Group {
        guard case .deferred = content else { return self }
        return Group { tree in
            var values = tree.environment
            guard values.buttonMaker != nil else { return tree.render(self) }
            values.buttonMaker = nil
            return tree.with(values) { tree.render(self) }
        }
    }
}

enum FieldForm: String { case secure, editor, tall }

final class OpenMenu {
    let close: @MainActor () -> Void
    init(close: @escaping @MainActor () -> Void) { self.close = close }
}
