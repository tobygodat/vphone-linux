/// One of several options. The style around it decides how they look.
public struct Picker<Selection: Hashable>: View, Primitive {
    public let body: Group

    public init(selection: Binding<Selection>, @ViewBuilder content: () -> Group, @ViewBuilder label: () -> Group) {
        let (options, label) = (content(), label())
        body = Group { tree in
            let parts = PickerParts(selection: selection, options: options, label: label, in: tree)
            let kind = tree.environment.menu == nil ? tree.environment[ChosenPickerStyle.self]._kind : "items"
            return tree.render(beside: parts.group(kind, in: tree))
        }
    }
    @_disfavoredOverload public init(_ title: some StringProtocol, selection: Binding<Selection>, @ViewBuilder content: () -> Group) {
        self.init(selection: selection, content: content) { Text(String(title)) }
    }
    public init(selection: Binding<Selection>, label: Text, @ViewBuilder content: () -> Group) {
        self.init(selection: selection, content: content) { label }
    }
}

public protocol PickerStyle: Sendable { var _kind: String { get } }
public struct DefaultPickerStyle: PickerStyle { public init() {}; public var _kind: String { "menu" } }
public struct MenuPickerStyle: PickerStyle { public init() {}; public var _kind: String { "menu" } }
public struct SegmentedPickerStyle: PickerStyle { public init() {}; public var _kind: String { "segmented" } }
public struct InlinePickerStyle: PickerStyle { public init() {}; public var _kind: String { "inline" } }
public struct NavigationLinkPickerStyle: PickerStyle { public init() {}; public var _kind: String { "navigationLink" } }
public struct WheelPickerStyle: PickerStyle { public init() {}; public var _kind: String { "wheel" } }

extension PickerStyle where Self == DefaultPickerStyle { public static var automatic: Self { Self() } }
extension PickerStyle where Self == MenuPickerStyle { public static var menu: Self { Self() } }
extension PickerStyle where Self == SegmentedPickerStyle { public static var segmented: Self { Self() } }
extension PickerStyle where Self == InlinePickerStyle { public static var inline: Self { Self() } }
extension PickerStyle where Self == NavigationLinkPickerStyle { public static var navigationLink: Self { Self() } }
extension PickerStyle where Self == WheelPickerStyle { public static var wheel: Self { Self() } }

private enum ChosenPickerStyle: EnvironmentKey { static var defaultValue: any PickerStyle { DefaultPickerStyle() } }

extension View {
    public func pickerStyle(_ style: some PickerStyle) -> some View { group.environment { $0[ChosenPickerStyle.self] = style } }
}

@MainActor private struct PickerParts<Selection: Hashable> {
    let selection: Binding<Selection>
    let options: [(id: Selection, node: Node)]
    let label: Group
    let name: String
    let chosen: String

    init(selection: Binding<Selection>, options: Group, label: Group, in tree: ViewTree) {
        tree.namesRows = true
        let nodes = tree.render(options, id: "options")
        tree.namesRows = false
        let selected = selection.wrappedValue
        self.selection = selection
        self.options = nodes.compactMap { node in
            guard var option = node.shortControl("button", tap: {}) else {
                Host.unsupported = "Picker needs one Text per ForEach option."
                return nil
            }
            guard let tag = node.tag, let id = tag.base as? Selection else {
                Host.unsupported = node.tag == nil ? "Give each Picker option a tag." : "Picker selection must match the type of its tags or ForEach IDs."
                return nil
            }
            option.isSelected = id == selected
            option.tap = { selection.wrappedValue = id }
            return (id, option)
        }
        self.label = label
        name = tree.render(label, id: "label").flatMap { $0.leaves() }.filter { !$0.isSymbol }.compactMap { $0.label ?? $0.title }.joined(separator: ", ")
        chosen = self.options.first { $0.node.isSelected }.map { $0.node.label ?? $0.node.title ?? "" } ?? ""
    }

    func group(_ kind: String, in tree: ViewTree) -> Group {
        let inList = tree.environment.inList
        switch kind {
        case "items": return Group([Node(kind: "divider")] + options.map(\.node) + [Node(kind: "divider")])
        case "segmented":
            var row = Node(kind: "row", children: options.map { option in
                var node = option.node
                node.choice = node.isSelected ? "selected" : nil
                return node
            }, gap: 0, isSpaced: true, ordered: true)
            row.isSegments = true
            return Group([row])
        case "inline":
            guard inList else { break }
            return tree.environment.hidesLabels || name.isEmpty ? Section { rows() }.group : Section { rows() } header: { label }.group
        case "navigationLink":
            guard inList || tree.screen != nil else { break }
            let path = tree.screen?.selections
            let (label, name, chosen) = (label, name, chosen)
            let link = NavigationLink {
                List { rows { path?.wrappedValue.removeLast() } }.navigationTitle(name)
            } label: {
                HStack { label; Spacer(); Text(chosen).foregroundStyle(.secondary) }
            }
            return link.group.modify { node in
                guard node.kind == "button" else { return }
                (node.title, node.label, node.value) = (name, nil, chosen)
            }.group
        case "menu":
            let (label, name, chosen) = (label, name, chosen)
            let showsLabel = inList && !tree.environment.hidesLabels
            let items = Group(options.map(\.node))
            let value = HStack(spacing: 5) {
                Text(chosen)
                Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.medium))
            }
            return Menu { items } label: {
                HStack(spacing: 5) {
                    if showsLabel {
                        label.foregroundStyle(.primary)
                        Spacer()
                    }
                    if inList { value.foregroundStyle(.secondary) } else { value }
                }.padding(.vertical, 7).padding(.horizontal, showsLabel ? 0 : 12)
            }.padding(.vertical, inList ? -6.2 : 0).group.modify { node in
                guard node.kind == "button" else { return }
                (node.title, node.label, node.value, node.choice) = (name, name.isEmpty ? chosen : name + ", " + chosen, nil, chosen)
                if inList { node.style = .plain }
            }.group
        default: break
        }
        Host.unsupported = kind == "navigationLink" ? "A Picker with the style navigationLink needs a NavigationStack or NavigationView."
            : "iOS shows this Picker as a wheel, which is unsupported. Use the style .menu or .segmented" + (kind == "inline" ? ", or put it in a Form or List." : ".")
        return Group([])
    }

    /// The options as rows, with a checkmark at the selected one.
    private func rows(then: @escaping () -> Void = {}) -> Group {
        Group(options.map { option in
            var text = option.node
            (text.kind, text.tap, text.isSelected) = ("text", nil, false)
            text.foreground = text.foreground ?? .primary
            var parts = [text, Node(kind: "spacer")]
            if option.node.isSelected {
                parts.append(Node(kind: "text", title: "checkmark", isSymbol: true))
            }
            var row = Node(kind: "button", title: text.title, ordered: true)
            row.label = text.label
            row.content = [Node(kind: "row", children: parts, ordered: true)]
            row.value = option.node.isSelected ? "selected" : nil
            row.tag = AnyHashable(option.id)
            row.tap = {
                option.node.tap?()
                then()
            }
            return row
        })
    }
}
