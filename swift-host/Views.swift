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
    public static func buildBlock(_ views: any View...) -> Group {
        Group(views.flatMap { $0.nodes })
    }

    public static func buildOptional(_ view: Group?) -> Group { view ?? Group([]) }
    public static func buildEither(first: Group) -> Group { first }
    public static func buildEither(second: Group) -> Group { second }
}

protocol Primitive {}

public struct Group: View, Primitive {
    let children: [Node]
    init(_ children: [Node]) { self.children = children }
    public var body: Group { self }
}

@MainActor @propertyWrapper public final class State<Value> {
    public var wrappedValue: Value

    public init(wrappedValue: Value) {
        if !Host.buildingRoot {
            Host.unsupported = "Declare @State on the root View. Pass a Binding to child views."
        }
        self.wrappedValue = wrappedValue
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
    var nodes: [Node] {
        if let group = self as? Group { return group.children }
        return body.nodes
    }

    private func modify(_ change: (inout Node) -> Void) -> Group {
        var result = nodes
        for i in result.indices { change(&result[i]) }
        return Group(result)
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
    public var body: some View { Group([Node(kind: "text", title: title)]) }
}

private extension Group {
    func control(_ kind: String, value: String? = nil, tap: @escaping () -> Void) -> Group {
        guard children.count == 1, var label = children.first, label.kind == "text" else {
            Host.unsupported = "Use a single Text as the \(kind) label."
            return Group([])
        }
        label.kind = kind
        label.value = value
        label.tap = tap
        return Group([label])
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
    public var body: some View { Group([node]) }
}

public struct VStack: View, Primitive {
    private let node: Node
    public init(alignment: HorizontalAlignment = .center, spacing: Double = 8, @ViewBuilder content: () -> Group) {
        node = Node(kind: "column", children: content().children, gap: spacing, alignment: alignment)
    }
    public var body: some View { Group([node]) }
}

public struct HStack: View, Primitive {
    private let node: Node
    public init(spacing: Double = 8, @ViewBuilder content: () -> Group) {
        node = Node(kind: "row", children: content().children, gap: spacing)
    }
    public var body: some View { Group([node]) }
}

public struct Spacer: View, Primitive {
    public init() {}
    public var body: some View { Group([Node(kind: "spacer")]) }
}

public struct Divider: View, Primitive {
    public init() {}
    public var body: some View { Group([Node(kind: "divider")]) }
}

public struct ForEach: View, Primitive {
    private let group: Group
    public init<Data: RandomAccessCollection, ID: Hashable>(
        _ data: Data, id: KeyPath<Data.Element, ID>, @ViewBuilder content: (Data.Element) -> Group
    ) {
        group = Group(data.flatMap { content($0).children })
    }
    public var body: some View { group }
}
