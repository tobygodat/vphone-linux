@preconcurrency @MainActor public protocol ViewModifier {
    associatedtype Body: View
    typealias Content = ModifiedViewContent
    @ViewBuilder func body(content: Content) -> Body
    func _apply(to content: Group) -> Group
}

extension ViewModifier {
    public func _apply(to content: Group) -> Group { Modified(content: content, modifier: self).group }
}

/// The view a modifier was applied to.
public struct ModifiedViewContent: View, Primitive {
    public let body: Group
}

/// A modifier is a view of its own, so its @State stays while it is applied.
struct Modified<Modifier: ViewModifier>: View {
    let content: Group
    let modifier: Modifier
    var body: Group { modifier.body(content: ModifiedViewContent(body: content)).group }
}

public struct EmptyModifier: ViewModifier {
    public static let identity = EmptyModifier()
    public nonisolated init() {}
    public func body(content: Content) -> some View { content }
}

public struct ModifiedContent<Content, Modifier> {
    public var content: Content
    public var modifier: Modifier
    public init(content: Content, modifier: Modifier) {
        self.content = content
        self.modifier = modifier
    }
}

extension ModifiedContent: View, Primitive where Content: View, Modifier: ViewModifier {
    public var body: Group { modifier._apply(to: content.group) }
}

extension ModifiedContent: ViewModifier where Content: ViewModifier, Modifier: ViewModifier {
    public func body(content: ModifiedViewContent) -> Group { _apply(to: content.group) }
    /// Each of the two is a view of its own with its own state.
    public func _apply(to content: Group) -> Group { modifier._apply(to: self.content._apply(to: content)) }
}

extension ViewModifier {
    public func concat<Other: ViewModifier>(_ modifier: Other) -> ModifiedContent<Self, Other> {
        ModifiedContent(content: self, modifier: modifier)
    }
}

extension View {
    public func modifier(_ modifier: some ViewModifier) -> some View { modifier._apply(to: group) }

    /// A new ID makes this a new view: its state starts again, and it appears again.
    public func id(_ id: some Hashable) -> some View {
        let group = group
        return Group { $0.render(group, id: id) }
    }
}
