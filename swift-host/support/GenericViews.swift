import SwiftUI

// The host's own types take every view as a Group. A package that names what they are made of, or extends them for some views only, gets
// these in their place. They draw what the host's own types do.

@preconcurrency @MainActor public protocol DynamicViewContent<Data>: View {
    associatedtype Data: Collection
    var data: Data { get }
}

/// A ViewBuilder of which a single view always keeps its type. The host's may also make a Group of it, and inside other closures Swift
/// settles on that before it knows which of the two is asked for.
@preconcurrency @MainActor @resultBuilder public enum _TypedViewBuilder {
    public static func buildExpression<Content: View>(_ view: Content) -> Content { view }
    public static func buildBlock<Content: View>(_ view: Content) -> Content { view }
    public static func buildBlock(_ first: some View, _ second: some View, _ others: any View...) -> Group {
        others.reduce(joined(first, second)) { joined($0, $1) }
    }
    public static func buildBlock() -> EmptyView { EmptyView() }
    public static func buildOptional<Content: View>(_ view: Content?) -> _OptionalView<Content> { _OptionalView(view: view) }
    public static func buildEither(first: some View) -> Group { ViewBuilder.buildEither(first: ViewBuilder.buildExpression(first)) }
    public static func buildEither(second: some View) -> Group { ViewBuilder.buildEither(second: ViewBuilder.buildExpression(second)) }
    public static func buildLimitedAvailability(_ view: some View) -> Group { Group { view } }

    private static func joined(_ first: some View, _ second: some View) -> Group {
        ViewBuilder.buildBlock(ViewBuilder.buildExpression(first), ViewBuilder.buildExpression(second))
    }
}
/// What an `if` without an `else` makes in a `_TypedViewBuilder`.
public struct _OptionalView<Content: View>: View {
    let view: Content?
    public var body: Group { ViewBuilder.buildOptional(view.map { ViewBuilder.buildExpression($0) }) }
}

public struct _ForEach<Data: RandomAccessCollection, ID: Hashable, Content> {
    public var data: Data
    public var content: (Data.Element) -> Content
    private let id: KeyPath<Data.Element, ID>
}
extension _ForEach: View, DynamicViewContent where Content: View {
    public init(_ data: Data, id: KeyPath<Data.Element, ID>, @_TypedViewBuilder content: @escaping (Data.Element) -> Content) {
        (self.data, self.id, self.content) = (data, id, content)
    }
    public init(_ data: Data, @_TypedViewBuilder content: @escaping (Data.Element) -> Content) where Data.Element: Identifiable, ID == Data.Element.ID {
        self.init(data, id: \.id, content: content)
    }
    public var body: ForEach { ForEach(data, id: id) { (element: Data.Element) -> Content in content(element) } }
}
extension _ForEach where Data == Range<Int>, ID == Int, Content: View {
    public init(_ data: Range<Int>, @_TypedViewBuilder content: @escaping (Int) -> Content) { self.init(data, id: \.self, content: content) }
}

extension Never: View {}

public struct _NavigationLink<Label: View, Destination: View>: View {
    private let link: NavigationLink
    public var body: NavigationLink { link }
    /// Only matters where a split view shows two columns.
    public func isDetailLink(_ isDetailLink: Bool) -> some View { self }

    public init(@ViewBuilder destination: () -> Destination, @ViewBuilder label: () -> Label) {
        self.init(destination: destination(), label: label)
    }
    public init(destination: Destination, @ViewBuilder label: () -> Label) {
        let label = label()
        link = NavigationLink(destination: destination) { Group { label } }
    }
    public init(isActive: Binding<Bool>, @ViewBuilder destination: () -> Destination, @ViewBuilder label: () -> Label) {
        self.init(destination: destination(), isActive: isActive, label: label)
    }
    public init(destination: Destination, isActive: Binding<Bool>, @ViewBuilder label: () -> Label) {
        let label = label()
        link = NavigationLink(destination: destination, isActive: isActive) { Group { label } }
    }
}
extension _NavigationLink where Destination == Never {
    public init<Value: Hashable>(value: Value?, @ViewBuilder label: () -> Label) {
        let label = label()
        link = NavigationLink(value: value) { Group { label } }
    }
}
extension _NavigationLink where Label == Text {
    public init(_ title: some StringProtocol, @ViewBuilder destination: () -> Destination) {
        self.init(destination: destination) { Text(title) }
    }
}
extension _NavigationLink where Label == Text, Destination == Never {
    public init<Value: Hashable>(_ title: some StringProtocol, value: Value?) { self.init(value: value) { Text(title) } }
}

public struct _NavigationStack<Data, Root: View>: View {
    private let stack: NavigationStack
    public var body: NavigationStack { stack }

    public init(@_TypedViewBuilder root: () -> Root) where Data == NavigationPath {
        let root = root()
        stack = NavigationStack { root }
    }
    public init(path: Binding<NavigationPath>, @_TypedViewBuilder root: () -> Root) where Data == NavigationPath {
        let root = root()
        stack = NavigationStack(path: path) { root }
    }
    public init(path: Binding<Data>, @_TypedViewBuilder root: () -> Root)
    where Data: MutableCollection & RandomAccessCollection & RangeReplaceableCollection, Data.Element: Hashable {
        let root = root()
        stack = NavigationStack(path: path) { root }
    }
}

extension ViewBuilder {
    @_disfavoredOverload public static func buildEither(first: some View) -> Group { buildEither(first: buildExpression(first)) }
    @_disfavoredOverload public static func buildEither(second: some View) -> Group { buildEither(second: buildExpression(second)) }
}

extension View {
    /// `modifier`, for a package that names its type.
    public func _modifier<Modifier: ViewModifier>(_ modifier: Modifier) -> ModifiedContent<Self, Modifier> {
        ModifiedContent(content: self, modifier: modifier)
    }

    @_disfavoredOverload public func alert<Value, Actions: View>(
        _ title: Text, isPresented: Binding<Bool>, presenting data: Value?, @ViewBuilder actions: (Value) -> Actions
    ) -> some View {
        let actions = data.map(actions)
        return alert(title, isPresented: isPresented) { () -> Group in Group { actions } }
    }
    @_disfavoredOverload public func alert<Value, Actions: View, Message: View>(
        _ title: Text, isPresented: Binding<Bool>, presenting data: Value?, @ViewBuilder actions: (Value) -> Actions, @ViewBuilder message: (Value) -> Message
    ) -> some View {
        let actions = data.map(actions), message = data.map(message)
        return alert(title, isPresented: isPresented) { () -> Group in Group { actions } } message: { () -> Group in Group { message } }
    }
    @_disfavoredOverload public func confirmationDialog<Value, Actions: View>(
        _ title: Text, isPresented: Binding<Bool>, titleVisibility: Visibility = .automatic, presenting data: Value?,
        @ViewBuilder actions: (Value) -> Actions
    ) -> some View {
        let actions = data.map(actions)
        return confirmationDialog(title, isPresented: isPresented, titleVisibility: titleVisibility) { () -> Group in Group { actions } }
    }
    @_disfavoredOverload public func confirmationDialog<Value, Actions: View, Message: View>(
        _ title: Text, isPresented: Binding<Bool>, titleVisibility: Visibility = .automatic, presenting data: Value?,
        @ViewBuilder actions: (Value) -> Actions, @ViewBuilder message: (Value) -> Message
    ) -> some View {
        let actions = data.map(actions), message = data.map(message)
        return confirmationDialog(title, isPresented: isPresented, titleVisibility: titleVisibility) { () -> Group in Group { actions } }
            message: { () -> Group in Group { message } }
    }
}
