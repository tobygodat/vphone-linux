@MainActor public protocol View {
    associatedtype Body: View
    @ViewBuilder var body: Body { get }
}

@MainActor public protocol PreviewProvider {
    associatedtype Previews: View
    @ViewBuilder static var previews: Previews { get }
}

@freestanding(declaration)
public macro Preview(_ name: String? = nil, @ViewBuilder body: @MainActor () -> Group) =
    #externalMacro(module: "VPhonePreviews", type: "Preview")

@MainActor @resultBuilder public enum ViewBuilder {
    public static func buildExpression(_ view: some View) -> Group { view.group }

    public static func buildBlock(_ groups: Group...) -> Group {
        if groups.count == 1 { return groups[0] }
        var nodes: [Node] = []
        for group in groups {
            guard case .ready(let children) = group.content else {
                return Group { tree in
                    groups.enumerated().flatMap { index, child in tree.render(child, at: .position(index)) }
                }
            }
            nodes.append(contentsOf: children)
        }
        return Group(nodes)
    }

    public static func buildOptional(_ view: Group?) -> Group { view ?? Group([]) }
    public static func buildEither(first: Group) -> Group { first.branch(true) }
    public static func buildEither(second: Group) -> Group { second.branch(false) }
}

protocol Primitive: View where Body == Group {}

public struct Group: View, Primitive {
    fileprivate enum Content {
        case ready([Node])
        case deferred((ViewTree) -> [Node])
    }

    fileprivate let content: Content
    fileprivate init(_ render: @escaping (ViewTree) -> [Node]) { content = .deferred(render) }
    fileprivate init(_ children: [Node]) { content = .ready(children) }

    fileprivate func branch(_ first: Bool) -> Group {
        if case .ready = content { return self }
        return Group { $0.render(self, at: .branch(first)) }
    }

    fileprivate func map(_ transform: @escaping ([Node]) -> [Node]) -> Group {
        switch content {
        case .ready(let children): Group(transform(children))
        case .deferred(let render): Group { transform(render($0)) }
        }
    }

    public var body: Group { return self }
}

private enum Identity: Hashable {
    case position(Int)
    case branch(Bool)
    case item(AnyHashable)
    case view(ObjectIdentifier)
    case property(Int)
}

@MainActor private protocol StateProperty {
    func attach(to previous: AnyObject?) -> AnyObject
}

@MainActor final class ViewTree {
    private let root: any View
    private var path: [Identity] = []
    private var previous: [[Identity]: AnyObject] = [:]
    private var current: [[Identity]: AnyObject] = [:]

    init(_ root: any View) { self.root = root }

    var nodes: [Node] {
        Host.buildingBody = true
        defer { Host.buildingBody = false }
        let nodes = render(root.body.group)
        previous = current
        current = [:]
        return nodes
    }

    fileprivate func render(_ group: Group, at identity: Identity? = nil) -> [Node] {
        switch group.content {
        case .ready(let nodes): return nodes
        case .deferred(let build):
            guard let identity else { return build(self) }
            path.append(identity)
            defer { path.removeLast() }
            return build(self)
        }
    }

    fileprivate func child<V: View>(_ view: V) -> [Node] {
        path.append(.view(ObjectIdentifier(V.self)))
        defer { path.removeLast() }
        guard !(view is any CustomReflectable) else {
            Host.unsupported = "Cannot identify @State properties of a child with a custom mirror."
            return []
        }
        for (index, property) in Mirror(reflecting: view).children.enumerated() {
            guard let state = property.value as? any StateProperty else { continue }
            let key = path + [.property(index)]
            current[key] = state.attach(to: previous[key])
        }
        return render(view.body.group)
    }
}

@MainActor @propertyWrapper public final class State<Value>: StateProperty {
    private final class Cell {
        var value: Value
        init(_ value: Value) { self.value = value }
    }

    private var cell: Cell
    private var attached: Bool

    public init(wrappedValue: Value) {
        cell = Cell(wrappedValue)
        attached = Host.buildingRoot
        if !attached && !Host.buildingBody {
            Host.unsupported = "Declare @State on the root View or a child built in its body."
        }
    }

    public convenience init(initialValue: Value) {
        self.init(wrappedValue: initialValue)
    }

    fileprivate func attach(to previous: AnyObject?) -> AnyObject {
        guard !attached else {
            Host.unsupported = "Cannot reuse a child with @State. Construct a fresh view at each position."
            return cell
        }
        attached = true
        if let previous {
            guard let stored = previous as? Cell else {
                Host.unsupported = "Inconsistent @State type for a child view."
                return cell
            }
            cell = stored
        }
        return cell
    }

    private var storage: Cell {
        if !attached {
            Host.unsupported = "Use @State only as a stored view property after initialization."
        }
        return cell
    }

    public var wrappedValue: Value {
        get { storage.value }
        set { storage.value = newValue }
    }

    public var projectedValue: Binding<Value> {
        Binding(get: { self.wrappedValue }, set: { self.wrappedValue = $0 })
    }
}

@MainActor @propertyWrapper public struct Binding<Value> {
    private let getValue: () -> Value
    private let setValue: (Value) -> Void

    public init(get: @escaping () -> Value, set: @escaping (Value) -> Void) {
        getValue = get
        setValue = set
    }

    public var wrappedValue: Value {
        get { getValue() }
        nonmutating set { setValue(newValue) }
    }
    public var projectedValue: Self { self }
}

public enum Font: String, Sendable, Encodable { case largeTitle, title, title2, headline, body, subheadline, caption }
public enum HorizontalAlignment: String, Sendable, Encodable { case leading, center, trailing }
public enum ButtonStyle: String, Sendable, Encodable { case bordered, borderedProminent }
public enum Color: String, Sendable, Encodable {
    case primary, secondary, white, black, blue, red, orange, green, purple, yellow, indigo, mint
}
public enum UIKeyboardType: String, Sendable, Encodable { case `default`, numberPad, decimalPad }
public enum UITextAutocapitalizationType: String, Sendable, Encodable { case none, words, sentences, allCharacters }
public struct RoundedBorderTextFieldStyle: Sendable {
    public init() {}
    public static var roundedBorder: Self { Self() }
}
public enum Edge: String, Sendable {
    case top, bottom, leading, trailing
    public typealias Set = Swift.Set<Edge>
}

extension Set where Element == Edge {
    public static var top: Self { [.top] }
    public static var bottom: Self { [.bottom] }
    public static var leading: Self { [.leading] }
    public static var trailing: Self { [.trailing] }
    public static var horizontal: Self { [.leading, .trailing] }
    public static var vertical: Self { [.top, .bottom] }
    public static var all: Self { [.top, .bottom, .leading, .trailing] }
}

struct Node {
    var kind: String
    var title: String?
    var value: String?
    var children: [Node]?
    var gap: Double?
    var alignment: HorizontalAlignment?
    var identifier: String?
    var disabled: Bool?
    var font: Font?
    var bold: Bool?
    var foreground: Color?
    var background: Color?
    var padding: Double?
    var radius: Double?
    var style: ButtonStyle?
    var tint: Color?
    var navigationTitle: String?
    var keyboardType: UIKeyboardType?
    var textFieldStyle: RoundedBorderTextFieldStyle?
    var autocapitalization: UITextAutocapitalizationType?
    var maxWidth: Double?
    var edgePadding: [String: Double]?
    var tap: (() -> Void)?
    var enter: ((String) -> Void)?
}

extension View {
    fileprivate var group: Group {
        if let group = self as? Group { return group }
        if let primitive = self as? any Primitive { return primitive.body }
        return Group { $0.child(self) }
    }

    private func modify(_ change: @escaping (inout Node) -> Void) -> Group {
        group.map { nodes in
            var result = nodes
            for i in result.indices { change(&result[i]) }
            return result
        }
    }

    public func accessibilityIdentifier(_ id: String) -> some View { modify { $0.identifier = id } }
    public func disabled(_ flag: Bool) -> some View { modify { $0.disabled = flag || $0.disabled == true } }
    public func font(_ font: Font) -> some View { modify { $0.font = font } }
    public func bold() -> some View { modify { $0.bold = true } }
    public func foregroundStyle(_ color: Color) -> some View { modify { $0.foreground = color } }
    public func foregroundColor(_ color: Color) -> some View { foregroundStyle(color) }
    public func background(_ color: Color) -> some View { modify { $0.background = color } }
    public func padding(_ length: Double = 16) -> some View { modify { $0.padding = length } }
    public func padding(_ edges: Edge.Set, _ length: Double = 16) -> some View {
        modify { node in
            var padding = node.edgePadding ?? [:]
            for edge in edges { padding[edge.rawValue] = length }
            node.edgePadding = padding
        }
    }
    public func cornerRadius(_ radius: Double) -> some View { modify { $0.radius = radius } }
    public func buttonStyle(_ style: ButtonStyle) -> some View { modify { $0.style = style } }
    public func tint(_ color: Color) -> some View { modify { $0.tint = color } }
    public func navigationTitle(_ title: String) -> some View { modify { $0.navigationTitle = title } }
    public func navigationTitle(_ title: Text) -> some View { navigationTitle(title.title) }
    public func navigationBarTitle(_ title: Text) -> some View { navigationTitle(title) }
    public func navigationBarTitle(_ title: String) -> some View { navigationTitle(title) }
    public func keyboardType(_ type: UIKeyboardType) -> some View { modify { $0.keyboardType = type } }
    public func textFieldStyle(_ style: RoundedBorderTextFieldStyle) -> some View {
        modify { $0.textFieldStyle = style }
    }
    public func autocapitalization(_ type: UITextAutocapitalizationType) -> some View {
        modify { $0.autocapitalization = type }
    }
    public func frame(maxWidth: Double) -> some View { modify { $0.maxWidth = maxWidth } }
}

public struct Text: View, Primitive {
    fileprivate let title: String
    public init(_ title: String) { self.title = title }
    public var body: Group { return Group([Node(kind: "text", title: title)]) }
}

private extension Group {
    func control(_ kind: String, value: String? = nil, tap: @escaping () -> Void) -> Group {
        map { children in
            guard children.count == 1, var label = children.first, label.kind == "text" else {
                Host.unsupported = "Use a single Text as the \(kind) label."
                return []
            }
            label.kind = kind
            label.value = value
            label.tap = tap
            return [label]
        }
    }
}

public struct Button: View, Primitive {
    public let body: Group
    public init(_ title: String, action: @escaping () -> Void) {
        self.init(action: action) { Text(title) }
    }
    public init(action: @escaping () -> Void, @ViewBuilder label: () -> Group) {
        body = label().control("button", tap: action)
    }
}

public struct Toggle: View, Primitive {
    public let body: Group
    public init(_ title: String, isOn: Binding<Bool>) {
        self.init(isOn: isOn) { Text(title) }
    }
    public init(isOn: Binding<Bool>, @ViewBuilder label: () -> Group) {
        body = label().control("toggle", value: isOn.wrappedValue ? "on" : "off") {
            isOn.wrappedValue.toggle()
        }
    }
}

public struct TextField: View, Primitive {
    private let node: Node
    public init(_ title: String, text: Binding<String>) {
        node = Node(kind: "field", title: title, value: text.wrappedValue, enter: { text.wrappedValue = $0 })
    }
    public var body: Group { return Group([node]) }
}

public struct VStack: View, Primitive {
    public let body: Group
    public init(alignment: HorizontalAlignment = .center, spacing: Double = 8, @ViewBuilder content: () -> Group) {
        body = content().map { [Node(kind: "column", children: $0, gap: spacing, alignment: alignment)] }
    }
}

public struct HStack: View, Primitive {
    public let body: Group
    public init(spacing: Double = 8, @ViewBuilder content: () -> Group) {
        body = content().map { [Node(kind: "row", children: $0, gap: spacing)] }
    }
}

public struct Spacer: View, Primitive {
    public init() {}
    public var body: Group { return Group([Node(kind: "spacer")]) }
}

public struct Divider: View, Primitive {
    public init() {}
    public var body: Group { return Group([Node(kind: "divider")]) }
}

public struct ForEach: View, Primitive {
    public let body: Group

    public init<Data: RandomAccessCollection>(
        _ data: Data, @ViewBuilder content: (Data.Element) -> Group
    ) where Data.Element: Identifiable {
        self.init(data, id: \.id, content: content)
    }

    public init<Data: RandomAccessCollection, ID: Hashable>(
        _ data: Data, id: KeyPath<Data.Element, ID>, @ViewBuilder content: (Data.Element) -> Group
    ) {
        var seen: Set<ID> = []
        var rows: [(ID, Group)] = []
        for element in data {
            let key = element[keyPath: id]
            guard key == key, seen.insert(key).inserted else {
                Host.unsupported = "ForEach has a duplicate or invalid ID. Use stable, unique IDs."
                body = Group([])
                return
            }
            rows.append((key, content(element)))
        }
        body = Group { tree in
            rows.flatMap { key, row in tree.render(row, at: .item(AnyHashable(key))) }
        }
    }
}
