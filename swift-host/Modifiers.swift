@MainActor public protocol ViewModifier {
    associatedtype Body: View
    typealias Content = ModifiedViewContent
    @ViewBuilder func body(content: Content) -> Body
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

extension Modified: StateHolder {
    var stateHolder: Any { modifier }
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

extension ModifiedContent: View where Content: View, Modifier: ViewModifier {
    public var body: some View { content.modifier(modifier) }
}

extension ModifiedContent: ViewModifier where Content: ViewModifier, Modifier: ViewModifier {
    public func body(content: ModifiedViewContent) -> some View { content.modifier(self.content).modifier(modifier) }
}

extension ViewModifier {
    public func concat<Other: ViewModifier>(_ modifier: Other) -> ModifiedContent<Self, Other> {
        ModifiedContent(content: self, modifier: modifier)
    }
}

extension View {
    public func modifier(_ modifier: some ViewModifier) -> some View { Modified(content: group, modifier: modifier) }

    /// A new ID makes this a new view: its state starts again, and it appears again.
    public func id(_ id: some Hashable) -> some View {
        let group = group
        return Group { $0.render(group, id: id) }
    }
}
