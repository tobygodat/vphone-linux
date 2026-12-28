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
    @State private var expanded = false
    private var title: String
    /// Other labels than a plain title. Pickers show only the words, as on iOS.
    private var label: Group?
    private let selection: Binding<Selection>
    private let content: Group

    @_disfavoredOverload public init(_ title: some StringProtocol, selection: Binding<Selection>, @ViewBuilder content: () -> Group) {
        self.title = String(title)
        self.selection = selection
        self.content = content()
    }
    public init(selection: Binding<Selection>, label: Text, @ViewBuilder content: () -> Group) {
        self.init(label.title, selection: selection, content: content)
    }
    public init(selection: Binding<Selection>, @ViewBuilder content: () -> Group, @ViewBuilder label: () -> Group) {
        self.init("", selection: selection, content: content)
        self.label = label()
    }

    private func titled(in tree: ViewTree) -> Picker {
        guard let label else { return self }
        var copy = self
        copy.title = tree.render(label, id: "label").flatMap { $0.leaves() }.filter { !$0.isSymbol }.compactMap(\.title).joined(separator: ", ")
        copy.label = nil
        return copy
    }

    /// Only a segment can be a symbol.
    private func options(in tree: ViewTree, symbols: Bool) -> [(Selection, Node)] {
        tree.namesRows = true
        defer { tree.namesRows = false }
        return tree.render(content, id: "options").compactMap { node in
            guard symbols || node.leaves().contains(where: { !$0.isSymbol }), let label = node.controlLabel(for: "button") else {
                Host.unsupported = "Picker needs one Text per ForEach option."
                return nil
            }
            guard let tag = node.tag, let id = tag.base as? Selection else {
                Host.unsupported = node.tag == nil ? "Give each Picker option a tag." : "Picker selection must match the type of its tags or ForEach IDs."
                return nil
            }
            return (id, label)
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
        let buttons = options.map { id, label in
            var option = label
            option.kind = "button"
            option.isSelected = id == selected
            option.labelSteps = option.steps.count
            option.tap = { selection.wrappedValue = id }
            return option
        }
        if look == "inline", let section = tree.section {
            return section(tree.environment.hidesLabels ? nil : Node(kind: "text", title: title), buttons.map { button in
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
        Group { tree in titled(in: tree).shown(in: tree) }
    }

    private func shown(in tree: ViewTree) -> [Node] {
        guard tree.environment.menu == nil else { return menuItems(options(in: tree, symbols: false)) }
        let style: String = tree.environment[.pickerStyle, default: "automatic"]
        let options = options(in: tree, symbols: style == "segmented")
        let selected = selection.wrappedValue
        if ["segmented", "inline", "wheel"].contains(style) {
            return tree.render(beside: Group([open(options, selected, as: style, in: tree)]))
        }
        return tree.render(beside: closed(options, selected, style, hidesLabel: tree.environment.hidesLabels))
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

    private func closed(_ options: [(Selection, Node)], _ selected: Selection, _ style: String, hidesLabel: Bool) -> Group {
        var label = Node(kind: "text", title: title, value: options.first { $0.0 == selected }?.1.title)
        label.picker = style == "navigationLink" ? "link" : "menu"
        (label.ordered, label.hidesLabel) = (style == "menu", hidesLabel)
        guard style == "navigationLink" else {
            return VStack(alignment: .leading) {
                Button(body: Button.styled(role: nil, label: Group([label])) { expanded.toggle() })
                if expanded { choices(options, selected) { expanded = false } }
            }.body
        }
        return Group { tree in
            let pop = tree.screen?.pop
            return tree.link(Group([label]), opens: {
                VStack {
                    choices(options, selected) { pop?() }
                }.padding().navigationTitle(title).group
            })
        }
    }
}
