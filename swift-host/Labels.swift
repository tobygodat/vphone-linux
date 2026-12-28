/// A title with an icon. The style around it decides what to show and where.
public struct Label: View, Primitive {
    public let body: Group
    @_disfavoredOverload public init(_ title: some StringProtocol, systemImage: String) {
        self.init { Text(String(title)) } icon: { Image(systemName: systemImage) }
    }
    public init(@ViewBuilder title: () -> Group, @ViewBuilder icon: () -> Group) {
        self.init(LabelStyleConfiguration(title: .init(body: title()), icon: .init(body: icon())))
    }
    /// The label that a style was given, in the style outside of that one.
    public init(_ configuration: LabelStyleConfiguration) {
        body = Group { tree in
            guard let chosen = tree.environment[ChosenLabelStyle.self] else {
                return tree.render(tree.isInBar ? IconOnlyLabelStyle().group(configuration) : configuration.row)
            }
            return tree.render(chosen.style.group(configuration).environment { $0[ChosenLabelStyle.self] = chosen.outer }, at: .beside)
        }
    }
}

public struct LabelStyleConfiguration {
    public struct Title: View, Primitive { public let body: Group }
    public struct Icon: View, Primitive { public let body: Group }
    public let title: Title
    public let icon: Icon

    @MainActor fileprivate var row: Group {
        Group { [body = HStack { icon; title }.body] tree in
            let nodes = tree.render(body)
            guard tree.namesRows else { return nodes }
            return nodes.map { node in
                var node = node
                node.text.set("isLabel", "true")
                return node
            }
        }
    }
}

@preconcurrency @MainActor public protocol LabelStyle {
    associatedtype Body: View
    typealias Configuration = LabelStyleConfiguration
    @ViewBuilder func makeBody(configuration: Configuration) -> Body
}

private extension LabelStyle {
    func group(_ configuration: Configuration) -> Group { makeBody(configuration: configuration).group }
}

private final class ChosenStyle {
    let style: any LabelStyle
    let outer: ChosenStyle?
    init(_ style: any LabelStyle, outer: ChosenStyle?) { (self.style, self.outer) = (style, outer) }
}
private enum ChosenLabelStyle: EnvironmentKey { static var defaultValue: ChosenStyle? { nil } }

public struct TitleAndIconLabelStyle: LabelStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View { configuration.row }
}
public struct DefaultLabelStyle: LabelStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        Group { tree in tree.render(tree.isInBar ? IconOnlyLabelStyle().group(configuration) : configuration.row) }
    }
}
public struct TitleOnlyLabelStyle: LabelStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View { configuration.title }
}
public struct IconOnlyLabelStyle: LabelStyle {
    public init() {}
    /// The title still names the icon for accessibility.
    public func makeBody(configuration: Configuration) -> some View {
        ViewBuilder.pair(configuration.icon.body, configuration.title.body) { icons, titles in
            let title = titles.lazy.compactMap { $0.label ?? $0.title }.first
            return icons.map { icon in
                var icon = icon
                icon.label = title ?? icon.label
                return icon
            }
        }
    }
}

extension LabelStyle where Self == DefaultLabelStyle { public static var automatic: Self { Self() } }
extension LabelStyle where Self == TitleAndIconLabelStyle { public static var titleAndIcon: Self { Self() } }
extension LabelStyle where Self == TitleOnlyLabelStyle { public static var titleOnly: Self { Self() } }
extension LabelStyle where Self == IconOnlyLabelStyle { public static var iconOnly: Self { Self() } }

extension View {
    public func labelStyle(_ style: some LabelStyle) -> some View {
        group.environment { $0[ChosenLabelStyle.self] = ChosenStyle(style, outer: $0[ChosenLabelStyle.self]) }
    }
}
