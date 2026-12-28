public protocol PickerStyle: Sendable { var _name: String { get } }
public struct DefaultPickerStyle: PickerStyle { public init() {}; public var _name: String { "automatic" } }
public struct InlinePickerStyle: PickerStyle { public init() {}; public var _name: String { "inline" } }
public struct MenuPickerStyle: PickerStyle { public init() {}; public var _name: String { "menu" } }
public struct NavigationLinkPickerStyle: PickerStyle { public init() {}; public var _name: String { "navigationLink" } }
public struct PalettePickerStyle: PickerStyle { public init() {}; public var _name: String { "segmented" } }
public struct SegmentedPickerStyle: PickerStyle { public init() {}; public var _name: String { "segmented" } }
public struct WheelPickerStyle: PickerStyle { public init() {}; public var _name: String { "wheel" } }

extension PickerStyle where Self == DefaultPickerStyle { public static var automatic: Self { Self() } }
extension PickerStyle where Self == InlinePickerStyle { public static var inline: Self { Self() } }
extension PickerStyle where Self == MenuPickerStyle { public static var menu: Self { Self() } }
extension PickerStyle where Self == NavigationLinkPickerStyle { public static var navigationLink: Self { Self() } }
extension PickerStyle where Self == PalettePickerStyle { public static var palette: Self { Self() } }
extension PickerStyle where Self == SegmentedPickerStyle { public static var segmented: Self { Self() } }
extension PickerStyle where Self == WheelPickerStyle { public static var wheel: Self { Self() } }

extension View {
    public func pickerStyle(_ style: some PickerStyle) -> some View {
        let name = style._name
        return group.environment { $0[.pickerStyle, default: name] = name }
    }
}

public struct Picker<Selection: Hashable>: View {
    private let title: String
    private let selection: Binding<Selection>
    private let content: Group
    /// Any views in place of the title, and of the chosen option.
    private var label: Group?
    private var maker = LabelMaker.anyViews
    private var current: Group?

    init(_ label: Group, _ maker: LabelMaker, _ selection: Binding<Selection>, _ content: Group, current: Group? = nil) {
        (title, self.selection, self.content, self.label, self.maker, self.current) = ("", selection, content, label, maker, current)
    }
    @_disfavoredOverload public init(
        _ title: some StringProtocol, selection: Binding<Selection>, @ViewBuilder content: () -> Group, @ViewBuilder currentValueLabel: () -> Group
    ) {
        self.init(title, selection: selection, content: content)
        current = currentValueLabel()
    }
    @_disfavoredOverload public init(_ title: some StringProtocol, selection: Binding<Selection>, @ViewBuilder content: () -> Group) {
        self.title = String(title)
        self.selection = selection
        self.content = content()
    }
    public init(selection: Binding<Selection>, label: Text, @ViewBuilder content: () -> Group) {
        self.init(label.title, selection: selection, content: content)
    }

    /// The options in sections follow each other without the sections' titles or lines between them.
    private func options(in nodes: [Node]) -> [Node] {
        nodes.flatMap { node in
            guard node.isSection else { return [node] }
            return options(in: (node.children ?? []).filter { $0.rowTraits?.part == nil })
        }
    }

    /// What each style shows of an option is recorded in LabelPicks: a menu its first text and first image, a segmented
    /// picker one segment for a label and else one for each text and image, and a wheel or a list everything.
    private func options(in tree: ViewTree, for style: String) -> [(Selection, Node)] {
        tree.namesRows = true
        defer { tree.namesRows = false }
        return options(in: tree.render(content, id: "options")).flatMap { node -> [(Selection, Node)] in
            var node = node
            let isLabel = node.text.contains { $0.key == "isLabel" }
            node.text.removeAll { $0.key == "isLabel" }
            guard !node.holdsControl else {
                Host.unsupported = "Picker needs one Text, Image, Label or stack of them per option, and no controls inside."
                return []
            }
            guard let tag = node.tag, let id = tag.base as? Selection else {
                Host.unsupported = node.tag == nil ? "Give each Picker option a tag." : "Picker selection must match the type of its tags or ForEach IDs."
                return []
            }
            let whole = node.controlLabel(for: "button")
            if style == "segmented" {
                if var whole, isLabel || whole.value == nil {
                    if whole.value != nil { (whole.value, whole.symbol) = (nil, nil) }
                    return [(id, whole)]
                }
                return node.shown.map { (id, $0) }
            }
            if let whole { return [(id, whole)] }
            if style == "inline" || style == "wheel" { return Node.control("button", holding: [node]).map { [(id, $0)] } ?? [] }
            let shown = node.shown, symbol = shown.first(where: \.isSymbol)
            guard var option = shown.first(where: { !$0.isSymbol }) else { return [(id, symbol ?? Node(kind: "text", title: ""))] }
            if let symbol { (option.value, option.symbol, option.ordered) = (symbol.title, symbol.symbol, true) }
            return [(id, option)]
        }
    }

    private func choices(_ options: [(Selection, Node)], _ selected: Selection, dismiss: @escaping () -> Void) -> Group {
        Group(options.map { id, label in
            var option = label
            option.kind = "button"
            option.style = id == selected ? .borderedProminent : .bordered
            option.maxWidth = .infinity
            option.tap = {
                selection.wrappedValue = id
                dismiss()
            }
            return option
        })
    }

    /// Every option at once, with the chosen one marked.
    private func open(_ options: [(Selection, Node)], _ selected: Selection, as look: String, in tree: ViewTree) -> Node {
        var isFound = false
        let buttons = options.map { id, label in
            var option = label
            option.kind = "button"
            // Of an option with several segments, only the first is marked.
            option.isSelected = id == selected && !(isFound && look == "segmented")
            isFound = isFound || option.isSelected
            option.labelSteps = option.steps.count
            option.tap = { selection.wrappedValue = id }
            return option
        }
        if look == "inline", let section = tree.section {
            return section(tree.environment.hidesLabels ? nil : named(in: tree), buttons.map { button in
                var row = button
                row.picker = "row"
                return row
            })
        }
        var node = Node(kind: look == "segmented" ? "row" : "column", children: buttons, ordered: true)
        node.picker = look == "segmented" ? look : "wheel"
        return node
    }

    public var body: Group {
        return Group { tree in
            guard tree.environment.menu == nil else { return menuItems(options(in: tree, for: "menu")) }
            let style: String = tree.environment[.pickerStyle, default: "automatic"]
            let options = options(in: tree, for: style)
            let selected = selection.wrappedValue
            if ["segmented", "inline", "wheel"].contains(style) {
                return tree.render(beside: Group([open(options, selected, as: style, in: tree)]))
            }
            var label = named(in: tree)
            let shown = options.first { $0.0 == selected }?.1
            label.value = shown?.title
            if var icon = shown, icon.isSymbol || icon.value != nil {
                (icon.kind, icon.title, icon.isSymbol, icon.value) = ("text", icon.value ?? icon.title, true, nil)
                label.parts = [[icon]]
                label.ordered = true
            }
            if let current {
                label.value = tree.render(current, id: "current").flatMap { $0.leaves() }.compactMap(\.title).joined(separator: ", ")
                label.parts = nil
            }
            return tree.render(beside: closed(options, selected, label, style, hidesLabel: tree.environment.hidesLabels))
        }
    }

    private func named(in tree: ViewTree) -> Node {
        label.map { tree.pickerLabel($0, maker) } ?? Node(kind: "text", title: title)
    }

    private func menuItems(_ options: [(Selection, Node)]) -> [Node] {
        let selected = selection.wrappedValue
        let items = options.map { id, label in
            var item = label
            (item.kind, item.isSelected, item.tap) = ("button", id == selected, { selection.wrappedValue = id })
            return item
        }
        return [Node(kind: "divider")] + items + [Node(kind: "divider")]
    }

    private func closed(_ options: [(Selection, Node)], _ selected: Selection, _ label: Node, _ style: String, hidesLabel: Bool) -> Group {
        var label = label
        label.picker = style == "navigationLink" ? "link" : "menu"
        (label.ordered, label.hidesLabel) = (label.ordered || style == "menu" || label.content != nil, hidesLabel)
        guard style == "navigationLink" else {
            return Menu { Group { _ in menuItems(options) } } label: { Group([label]) }.group
        }
        return Group { tree in
            let pop = tree.screen?.pop
            return tree.link(Group([label]), opens: {
                VStack {
                    choices(options, selected) { pop?() }
                }.padding().navigationTitle(label.title ?? "").group
            })
        }
    }
}

private extension Node {
    /// Its texts and images without the views around them.
    var shown: [Node] {
        leaves().filter { $0.kind == "text" }.map { leaf in
            var leaf = leaf
            (leaf.steps, leaf.tap) = ([], nil)
            return leaf
        }
    }
}

private extension ViewTree {
    /// The label as one text. Texts after the first are smaller and paler.
    func pickerLabel(_ label: Group, _ maker: LabelMaker) -> Node {
        var nodes = render(label, id: "label")
        if nodes.count > 1, nodes.allSatisfy({ $0.kind == "text" && !$0.isSymbol }) {
            let first = Group([nodes[0]])
            let rest: Group = Group(Array(nodes.dropFirst())).font(.subheadline).foregroundStyle(.secondary).group
            nodes = render(VStack(alignment: .leading, spacing: 4) { first; rest }.group, id: "titles")
        }
        guard var text = maker.make("text", nodes) else { return Node(kind: "text", title: "") }
        if nodes.count == 1, nodes[0].kind == "text", !nodes[0].isSymbol, nodes[0].steps.isEmpty { text.content = nil }
        return text
    }
}
