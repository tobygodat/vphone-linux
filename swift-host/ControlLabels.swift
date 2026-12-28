extension Node {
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

    var isControl: Bool { ["button", "toggle", "field"].contains(kind) }
}

/// Makes a control from the views in its label. Controls with a title have none, so that apps with no others don't link that code.
struct LabelMaker {
    let make: @MainActor (_ kind: String, _ nodes: [Node]) -> Node?
}

enum ButtonLook: String { case bordered, borderedProminent, plain, borderless }

/// Turns a button's parts into its views. An object, so that views inside are skipped while it stays the same.
@MainActor final class ButtonMaker {
    let make: (_ role: ButtonRole?, _ label: Group, _ isLink: Bool, _ action: @escaping () -> Void) -> Group
    init(_ make: @escaping (_ role: ButtonRole?, _ label: Group, _ isLink: Bool, _ action: @escaping () -> Void) -> Group) { self.make = make }
}

/// Turns a menu's parts into its views. It sits here because every app links this file, and one without menus shouldn't link those.
@MainActor final class MenuMaker {
    let make: (_ label: Group, _ items: Group, _ primary: (() -> Void)?) -> Group
    init(_ make: @escaping (_ label: Group, _ items: Group, _ primary: (() -> Void)?) -> Group) { self.make = make }
}

extension Button {
    /// The button in the style around it.
    static func styled(role: ButtonRole?, label: Group, _ views: LabelMaker? = nil, isLink: Bool = false, action: @escaping () -> Void) -> Group {
        Group { tree in
            if let maker = tree.environment.buttonMaker { return tree.render(maker.make(role, label, isLink, action)) }
            return tree.render(label.control("button", views, navigationLink: isLink, tap: action)).map { node in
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

enum FieldForm: String { case secure, editor, tall, search }

final class OpenMenu {
    let close: @MainActor () -> Void
    init(close: @escaping @MainActor () -> Void) { self.close = close }
}

/// A search field for the navigation stack inside the view that has it.
final class SearchBar {
    let item: BarItem
    init(item: BarItem) { self.item = item }
}
