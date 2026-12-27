@_exported import struct FoundationEssentials.Locale
import FoundationInternationalization
import func Glibc.getenv
import Observation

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
    public static func buildExpression(_ image: Image?) -> Group { image?.body ?? Group([]) }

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
    init(_ render: @escaping (ViewTree) -> [Node]) { content = .deferred(render) }
    fileprivate init(_ children: [Node]) { content = .ready(children) }
    public init(@ViewBuilder content: () -> Group) { self = content() }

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
    case screen(Int)
    case receiver
}

#if VPHONE_COMBINE
struct Place {
    private let path: [Identity]
    private let depth: Int

    fileprivate init(_ path: [Identity]) {
        self.path = path
        depth = path.count { if case .view = $0 { true } else { false } }
    }

    /// Whether this view's action runs before that of a view built later. A parent's body goes before its child
    /// views' bodies. In one body the last of several siblings goes first, and a view before its container.
    func runsBefore(later: Place) -> Bool {
        if depth != later.depth { return depth < later.depth }
        return path.count > later.path.count && path.starts(with: later.path)
    }
}
#endif

@MainActor private protocol StateProperty {
    func attach(to previous: AnyObject?) -> AnyObject
}

@MainActor private protocol ModelProperty: StateProperty {
    func install()
}

@MainActor func installRootModels(_ root: any View) {
    guard !(root is any CustomReflectable) else { return }
    for property in Mirror(reflecting: root).children {
        (property.value as? any ModelProperty)?.install()
    }
}

@MainActor final class ViewTree {
    private let root: any View
    private var path: [Identity] = []
    private var previous: [[Identity]: AnyObject] = [:]
    private var current: [[Identity]: AnyObject] = [:]
    fileprivate private(set) var screen: NavigationScreen?
    weak var focus: FieldFocus? {
        didSet { if oldValue !== focus { oldValue?.draft = nil } }
    }

    init(_ root: any View) { self.root = root }

    #if VPHONE_COMBINE
    let receivers = Receivers()

    /// Where the view being built is, for running view actions in Apple's order.
    var place: Place { Place(path) }

    var nodes: [Node] {
        receivers.deliver()
        var nodes = build()
        for _ in 0..<100 {
            guard receivers.subscribe(to: nodes) else { return nodes }
            nodes = build()
        }
        Host.unsupported = "onReceive gets a new value each time the view is built, so the view never settles."
        return nodes
    }
    #else
    var nodes: [Node] { build() }
    #endif

    private func build() -> [Node] {
        Host.buildingBody = true
        defer { Host.buildingBody = false }
        var nodes = rebuild()
        if let focus, !Self.contains(focus, in: nodes) {
            self.focus = nil
            nodes = rebuild()
        }
        return nodes
    }

    private func rebuild() -> [Node] {
        #if VPHONE_COMBINE
        receivers.reset()
        #endif
        let nodes = render(root.body.group)
        previous = current
        current = [:]
        return nodes
    }

    private static func contains(_ field: FieldFocus, in nodes: [Node]) -> Bool {
        nodes.contains { $0.focus === field || contains(field, in: $0.children ?? []) }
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

    /// Renders the group at its own place and keeps the object that belongs there while the view stays.
    func keep<T: AnyObject>(beside group: Group, _ update: (T?) -> T) -> [Node] {
        path.append(.receiver)
        defer { path.removeLast() }
        current[path] = update(previous[path] as? T)
        return render(group)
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

@MainActor @propertyWrapper public final class StateObject<Object: ObservableObject>: ModelProperty {
    private nonisolated(unsafe) let make: () -> Object
    private var state: State<Object?>?

    public nonisolated init(wrappedValue make: @autoclosure @escaping () -> Object) { self.make = make }

    fileprivate func install() {
        state = State(wrappedValue: make())
    }

    fileprivate func attach(to previous: AnyObject?) -> AnyObject {
        let state = state ?? State(wrappedValue: nil)
        self.state = state
        let cell = state.attach(to: previous)
        if state.wrappedValue == nil { state.wrappedValue = make() }
        return cell
    }

    public var wrappedValue: Object {
        if let object = state?.wrappedValue { return object }
        Host.unsupported = "Use @StateObject only as a stored view property after initialization."
        return make()
    }
}

@MainActor @propertyWrapper public struct Binding<Value> {
    private let getValue: () -> Value
    private let setValue: (Value) -> Void

    public init(get: @escaping () -> Value, set: @escaping (Value) -> Void) {
        getValue = get
        setValue = set
    }

    public static func constant(_ value: Value) -> Self {
        Self(get: { value }, set: { _ in })
    }

    public var wrappedValue: Value {
        get { getValue() }
        nonmutating set { setValue(newValue) }
    }
    public var projectedValue: Self { self }
}

public struct Font: RawRepresentable, Sendable, Hashable, Encodable {
    public enum Weight: Int, Sendable { case regular = 400, medium = 500, semibold = 600, bold = 700, heavy = 800, black = 900 }
    public enum Design: Sendable { case `default` }
    public static let largeTitle = Font("largeTitle")
    public static let title = Font("title")
    public static let title2 = Font("title2")
    public static let headline = Font("headline")
    public static let body = Font("body")
    public static let subheadline = Font("subheadline")
    public static let caption = Font("caption")

    public let rawValue: String
    let size: Double?
    let weight: Weight?

    private init(_ name: String, size: Double? = nil, weight: Weight? = nil) {
        rawValue = name
        self.size = size
        self.weight = weight
    }

    public init?(rawValue: String) {
        let styles: [Self] = [.largeTitle, .title, .title2, .headline, .body, .subheadline, .caption]
        guard let style = styles.first(where: { $0.rawValue == rawValue }) else { return nil }
        self = style
    }

    public static func system(size: Double, weight: Weight, design: Design = .default) -> Font {
        Font(system(size: size).rawValue, size: size, weight: weight)
    }

    public static func system(size: Double) -> Font {
        switch size {
        case ..<13: .caption
        case ..<15: .subheadline
        case ..<17: .body
        case ..<20: .headline
        case ..<25: .title2
        case ..<30: .title
        default: .largeTitle
        }
    }
}
public enum PreviewLayout: Sendable { case fixed(width: Double, height: Double) }
public enum HorizontalAlignment: String, Sendable, Encodable { case leading, center, trailing }
public enum ButtonStyle: String, Sendable, Encodable { case bordered, borderedProminent }
public struct Color: Hashable, Sendable {
    let rawValue: String
    private init(_ name: String) { rawValue = name }
    @_spi(Resources) public init(hex: String) { rawValue = hex }

    public static let primary = Color("primary")
    public static let secondary = Color("secondary")
    public static let white = Color("white")
    public static let black = Color("black")
    public static let blue = Color("blue")
    public static let red = Color("red")
    public static let orange = Color("orange")
    public static let green = Color("green")
    public static let purple = Color("purple")
    public static let yellow = Color("yellow")
    public static let indigo = Color("indigo")
    public static let mint = Color("mint")

    @MainActor public func edgesIgnoringSafeArea(_ edges: Edge.Set) -> Color {
        if edges != .all { Host.unsupported = "Color supports only edgesIgnoringSafeArea(.all)." }
        return self
    }

    public func cornerRadius(_ radius: Double) -> RoundedColor {
        RoundedColor(color: self, radius: radius)
    }
}

extension Color: Encodable {
    public func encode(to encoder: any Encoder) throws {
        var value = encoder.singleValueContainer()
        try value.encode(rawValue)
    }
}

public struct RoundedColor: Sendable {
    fileprivate let color: Color
    fileprivate let radius: Double
    fileprivate var shadowRadius: Double = 0

    public func shadow(radius: Double) -> Self {
        RoundedColor(color: color, radius: self.radius, shadowRadius: radius)
    }
}

public struct RoundedRectangle: Sendable {
    fileprivate let radius: Double
    public init(cornerRadius: Double) { radius = cornerRadius }
}

public enum UnitPoint: String, Sendable, Encodable {
    case topLeading, top, topTrailing, leading, center, trailing, bottomLeading, bottom, bottomTrailing
}

public struct Gradient: Sendable {
    fileprivate let colors: [Color]
    public init(colors: [Color]) { self.colors = colors }
}

public struct LinearGradient: Sendable, Encodable {
    fileprivate let colors: [Color]
    fileprivate let startPoint: UnitPoint
    fileprivate let endPoint: UnitPoint

    public init(gradient: Gradient, startPoint: UnitPoint, endPoint: UnitPoint) {
        colors = gradient.colors
        self.startPoint = startPoint
        self.endPoint = endPoint
    }

    @MainActor public func edgesIgnoringSafeArea(_ edges: Edge.Set) -> Self {
        if edges != .all { Host.unsupported = "LinearGradient supports only edgesIgnoringSafeArea(.all)." }
        return self
    }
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
    var identifier: String?
    var gap: Double?
    var alignment: HorizontalAlignment?
    var disabled: Bool?
    var font: Font?
    var bold: Bool?
    var isSymbol = false
    var symbol: SymbolBox?
    var isList = false
    var isNavigationLink = false
    var foreground: Color?
    var background: Color?
    var gradient: LinearGradient?
    var padding: Double?
    var labelBackground: Color?
    var radius: Double?
    var border: (color: Color, width: Double)?
    var style: ButtonStyle?
    var tint: Color?
    var shadowRadius: Double = 0
    var navigationTitle: String?
    var titleDisplayMode: NavigationBarItem.TitleDisplayMode?
    var navigationBar: NavigationBarItem.TitleDisplayMode?
    var keyboardType: UIKeyboardType?
    var textFieldStyle: RoundedBorderTextFieldStyle?
    var autocapitalization: UITextAutocapitalizationType?
    var maxWidth: Double?
    var maxHeight: Double?
    var frameWidth: Double?
    var frameHeight: Double?
    var edgePadding: [String: Double]?
    var tap: (() -> Void)?
    var enter: ((String) -> Void)?
    var number: (() -> Double)?
    var focus: FieldFocus?
}

extension View {
    var group: Group {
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
    public func font(_ font: Font) -> some View {
        modify {
            if let size = font.size, !(1...1024).contains(size) {
                Host.unsupported = "Use a system font size from 1 to 1024."
                return
            }
            $0.font = font
        }
    }
    public func fontWeight(_ weight: Font.Weight) -> some View {
        modify { $0.bold = weight != .regular && weight != .medium }
    }
    public func bold() -> some View { modify { $0.bold = true } }
    public func foregroundStyle(_ color: Color) -> some View { modify { $0.foreground = color } }
    public func foregroundColor(_ color: Color) -> some View { foregroundStyle(color) }
    public func background(_ color: Color) -> some View { modify { $0.background = color } }
    public func background(_ color: Color, in shape: RoundedRectangle) -> some View {
        background(color.cornerRadius(shape.radius))
    }
    public func border(_ color: Color, width: Double = 1) -> some View {
        modify { $0.border = (color, width) }
    }
    public func background(_ fill: RoundedColor) -> some View {
        modify {
            $0.background = fill.color
            $0.radius = fill.radius
            $0.shadowRadius = fill.shadowRadius
        }
    }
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
    @_disfavoredOverload public func navigationTitle(_ title: String) -> some View { modify { $0.navigationTitle = title } }
    public func navigationTitle(_ title: Text) -> some View { navigationTitle(title.title) }
    public func navigationBarTitle(_ title: Text) -> some View { navigationTitle(title) }
    @_disfavoredOverload public func navigationBarTitle(_ title: String) -> some View { navigationTitle(title) }
    public func keyboardType(_ type: UIKeyboardType) -> some View { modify { $0.keyboardType = type } }
    public func textFieldStyle(_ style: RoundedBorderTextFieldStyle) -> some View {
        modify { $0.textFieldStyle = style }
    }
    public func autocapitalization(_ type: UITextAutocapitalizationType) -> some View {
        modify { $0.autocapitalization = type }
    }
    public func frame(width: Double? = nil, height: Double? = nil) -> some View {
        modify {
            guard width != nil || height != nil,
                  [width, height].compactMap({ $0 }).allSatisfy({ $0 > 0 && $0 <= 100_000 }),
                  ["row", "column", "text", "button", "field"].contains($0.kind) else {
                Host.unsupported = "Use a positive frame up to 100000 on a stack, text, button or field."
                return
            }
            $0.frameWidth = width ?? $0.frameWidth
            $0.frameHeight = height ?? $0.frameHeight
        }
    }
    public func frame(maxWidth: Double, maxHeight: Double? = nil) -> some View {
        modify {
            $0.maxWidth = maxWidth
            if let maxHeight {
                guard maxHeight.isFinite && maxHeight >= 0 else {
                    Host.unsupported = "Use a finite, nonnegative maxHeight."
                    return
                }
                $0.maxHeight = maxHeight
            }
        }
    }
    public func previewLayout(_ layout: PreviewLayout) -> some View { self }
    public func onTapGesture(perform action: @escaping () -> Void) -> some View {
        group.control("button", tap: action)
    }
}

public struct Text: View, Primitive {
    fileprivate let title: String
    @_disfavoredOverload public init(_ title: String) { self.title = title }
    public init(verbatim title: String) { self.title = title }
    public var body: Group { return Group([Node(kind: "text", title: title)]) }
}

@_spi(Resources) @MainActor public func rejectResource(_ problem: String) {
    Host.unsupported = Host.unsupported ?? problem
}

public enum ContentMode: Sendable { case fit, fill }

public struct Image: View, Primitive {
    public enum TemplateRenderingMode: Sendable { case template, original }

    fileprivate let name: String
    fileprivate var picture: SymbolBox?
    public init(systemName: String) { name = systemName }

    @_spi(Resources) public init(name: String, file: String, width: Double, height: Double, template: Bool) {
        self.name = name
        picture = SymbolBox(width: width, height: height, file: file, template: template ? true : nil)
    }

    public func resizable() -> ResizableImage { ResizableImage(image: self) }
    public func renderingMode(_ mode: TemplateRenderingMode?) -> Image {
        var image = self
        if let mode { image.picture?.template = mode == .template ? true : nil }
        return image
    }
    public var body: Group { return Group([Node(kind: "text", title: name, isSymbol: true, symbol: picture)]) }
}

public enum SymbolRenderingMode: String, Sendable, Encodable { case monochrome, multicolor }

struct SymbolBox: Encodable {
    var width: Double
    var height: Double
    var mode: SymbolRenderingMode = .monochrome
    var leading = true
    var file: String?
    var fit: Fit?
    var template: Bool?

    enum Fit: String, Encodable { case fill, stretch }
}

public struct ResizableImage: View, Primitive {
    fileprivate let image: Image
    fileprivate var fit: ContentMode?

    public func aspectRatio(contentMode: ContentMode) -> Self { ResizableImage(image: image, fit: contentMode) }
    public func scaledToFit() -> Self { aspectRatio(contentMode: .fit) }
    public func scaledToFill() -> Self { aspectRatio(contentMode: .fill) }
    public func renderingMode(_ mode: Image.TemplateRenderingMode?) -> Self {
        ResizableImage(image: image.renderingMode(mode), fit: fit)
    }

    public func frame(width: Double? = nil, height: Double? = nil) -> SizedImage {
        guard var box = image.picture else {
            return SizedImage(name: image.name, box: SymbolBox(width: width ?? height ?? 0, height: height ?? width ?? 0))
        }
        let ratio = fit == nil ? nil : box.width / box.height
        box.fit = fit == nil ? .stretch : fit == .fill ? .fill : nil
        (box.width, box.height) = (
            width ?? height.flatMap { h in ratio.map { h * $0 } } ?? box.width,
            height ?? width.flatMap { w in ratio.map { w / $0 } } ?? box.height
        )
        return SizedImage(name: image.name, box: box)
    }

    public var body: Group {
        guard let box = image.picture else {
            Host.unsupported = "Give a resizable symbol a width and height with frame."
            return Group([])
        }
        return frame(width: 390, height: fit == nil ? nil : 390 * box.height / box.width).body
    }
}

public struct SizedImage: View, Primitive {
    fileprivate let name: String
    fileprivate var box: SymbolBox

    public func symbolRenderingMode(_ mode: SymbolRenderingMode) -> Self {
        var image = self
        image.box.mode = mode
        return image
    }

    public var body: Group {
        guard box.width > 0, box.height > 0, box.width <= 100_000, box.height <= 100_000 else {
            Host.unsupported = "Use a positive \(box.file == nil ? "symbol" : "image") frame up to 100000."
            return Group([])
        }
        return Group([Node(kind: "text", title: name, isSymbol: true, symbol: box,
                           frameWidth: box.width, frameHeight: box.height)])
    }
}

extension View {
    public func aspectRatio(contentMode: ContentMode) -> some View {
        modify { if $0.symbol?.file != nil { $0.symbol?.fit = contentMode == .fill ? .fill : nil } }
    }
    public func scaledToFit() -> some View { aspectRatio(contentMode: .fit) }
    public func scaledToFill() -> some View { aspectRatio(contentMode: .fill) }
}

public struct Label: View, Primitive {
    public let body: Group
    @_disfavoredOverload public init(_ title: String, systemImage: String) {
        self.init { Text(title) } icon: { Image(systemName: systemImage) }
    }
    public init(title: () -> Text, icon: () -> Image) {
        let (title, icon) = (title(), icon())
        body = HStack {
            icon
            title
        }.body
    }
}

private extension Node {
    func controlLabel(for control: String) -> Node? {
        if kind == "text" { return isSymbol && control != "button" ? nil : self }
        guard control == "button", kind == "row", let children else { return nil }
        var label = self
        var symbol: String?
        var text: Node?
        for child in children where child.kind != "spacer" {
            guard child.kind == "text" else { return nil }
            if child.isSymbol {
                guard symbol == nil else { return nil }
                symbol = child.title
                label.symbol = child.symbol
                label.symbol?.leading = label.title == nil
            } else {
                guard label.title == nil else { return nil }
                label.title = child.title
                text = child
            }
            if child.disabled == true { label.disabled = true }
            if identifier == nil, let id = child.identifier {
                guard label.identifier == nil else { return nil }
                label.identifier = id
            }
        }
        if label.symbol != nil, let text {
            label.font = text.font ?? label.font
            label.bold = text.bold ?? label.bold
            label.foreground = text.foreground ?? label.foreground
        }
        if label.title == nil { label.title = symbol }
        else { label.value = symbol }
        guard label.title != nil else { return nil }
        label.children = nil
        label.gap = nil
        return label
    }
}

private extension Group {
    func control(_ kind: String, value: String? = nil, navigationLink: Bool = false, tap: @escaping () -> Void) -> Group {
        map { children in
            guard children.count == 1, var label = children.first?.controlLabel(for: kind) else {
                Host.unsupported = kind == "button"
                    ? "Use Text, Image or a simple HStack of those as the button or tap label."
                    : "Use a single Text as the \(kind) label."
                return []
            }
            label.kind = kind
            label.isNavigationLink = navigationLink
            if kind == "button" {
                label.labelBackground = label.background
                label.background = nil
            }
            if let value { label.value = value }
            label.tap = tap
            return [label]
        }
    }
}

public struct Button: View, Primitive {
    public let body: Group
    @_disfavoredOverload public init(_ title: String, action: @escaping () -> Void) {
        self.init(action: action) { Text(title) }
    }
    public init(action: @escaping () -> Void, @ViewBuilder label: () -> Group) {
        body = label().control("button", tap: action)
    }
}

public struct Toggle: View, Primitive {
    public let body: Group
    @_disfavoredOverload public init(_ title: String, isOn: Binding<Bool>) {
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
    public init(text: Binding<String>, label: () -> Text) {
        self.init(label().title, text: text)
    }
    @_disfavoredOverload public init(_ title: String, text: Binding<String>) {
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

public struct ZStack: View, Primitive {
    @MainActor @resultBuilder public enum Layers {
        public static func buildBlock(_ background: Color, _ foreground: some View) -> Group {
            overlay(Node(kind: "overlay", background: background), foreground)
        }

        public static func buildBlock(_ gradient: LinearGradient, _ foreground: some View) -> Group {
            guard (2...16).contains(gradient.colors.count), gradient.startPoint != gradient.endPoint else {
                Host.unsupported = "Use 2 to 16 colors and distinct endpoints for a linear gradient."
                return Group([])
            }
            return overlay(Node(kind: "overlay", gradient: gradient), foreground)
        }

        private static func overlay(_ layer: Node, _ foreground: some View) -> Group {
            foreground.group.map { nodes in
                guard nodes.count == 1 else {
                    Host.unsupported = "ZStack needs a Color or LinearGradient behind a single foreground view."
                    return []
                }
                var result = layer
                result.children = nodes
                return [result]
            }
        }
    }

    public let body: Group
    public init(@Layers content: () -> Group) { body = content() }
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
    fileprivate let rows: [(AnyHashable, Group)]
    fileprivate var tagsAreOffsets = false

    public var body: Group {
        return Group { tree in
            rows.flatMap { key, row in tree.render(row, at: .item(key)) }
        }
    }

    public init(_ data: Range<Int>, @ViewBuilder content: (Int) -> Group) {
        self.init(data, id: \.self, content: content)
        tagsAreOffsets = true
    }

    public init<Data: RandomAccessCollection>(
        _ data: Data, @ViewBuilder content: (Data.Element) -> Group
    ) where Data.Element: Identifiable {
        self.init(data, id: \.id, content: content)
    }

    public init<Data: RandomAccessCollection, ID: Hashable>(
        _ data: Data, id: KeyPath<Data.Element, ID>, @ViewBuilder content: (Data.Element) -> Group
    ) {
        var seen: Set<ID> = []
        var rows: [(AnyHashable, Group)] = []
        for element in data {
            let key = element[keyPath: id]
            guard key == key, seen.insert(key).inserted else {
                Host.unsupported = "ForEach has a duplicate or invalid ID. Use stable, unique IDs."
                self.rows = []
                return
            }
            rows.append((AnyHashable(key), content(element)))
        }
        self.rows = rows
    }
}

public struct List: View, Primitive {
    public let body: Group

    public init(@ViewBuilder content: () -> Group) {
        body = content().map { [Node(kind: "column", children: $0, gap: 8, alignment: .leading, isList: true)] }
    }

    public init(_ data: Range<Int>, @ViewBuilder rowContent: (Int) -> Group) {
        self.init { ForEach(data, content: rowContent) }
    }

    public init<Data: RandomAccessCollection>(
        _ data: Data, @ViewBuilder rowContent: (Data.Element) -> Group
    ) where Data.Element: Identifiable {
        self.init { ForEach(data, content: rowContent) }
    }

    public init<Data: RandomAccessCollection, ID: Hashable>(
        _ data: Data, id: KeyPath<Data.Element, ID>, @ViewBuilder rowContent: (Data.Element) -> Group
    ) {
        self.init { ForEach(data, id: id, content: rowContent) }
    }
}

public enum NavigationBarItem {
    public enum TitleDisplayMode: Sendable { case automatic, inline, large }
}

extension View {
    public func navigationBarTitleDisplayMode(_ mode: NavigationBarItem.TitleDisplayMode) -> some View {
        modify { $0.titleDisplayMode = mode }
    }
}

private struct NavigationScreen {
    let selections: Binding<[[Identity]]>
    let selection: [Identity]?
    var destination: (() -> Group)?
    var hasLinks = false
}

private extension ViewTree {
    func link(_ label: Group, destination: @escaping () -> Group) -> [Node] {
        guard let selections = screen?.selections else {
            Host.unsupported = "NavigationLink needs a NavigationStack or NavigationView."
            return []
        }
        let key = path
        screen?.hasLinks = true
        if screen?.selection == key {
            screen?.destination = destination
        }
        return render(label.control("button", navigationLink: true) { selections.wrappedValue.append(key) })
    }

    func stack(_ root: Group, selections: Binding<[[Identity]]>, legacy: Bool = false) -> [Node] {
        guard screen == nil else {
            Host.unsupported = "Nested navigation containers are unsupported."
            return []
        }
        defer { screen = nil }
        let keys = selections.wrappedValue
        var content = root
        var depth = 0
        while true {
            let selection = depth < keys.count ? keys[depth] : nil
            screen = NavigationScreen(selections: selections, selection: selection)
            let nodes = render(content, at: .screen(depth))
            if legacy && depth == 0 && nodes.count != 1 {
                Host.unsupported = "NavigationView needs a single root. Multiple columns are unsupported."
                return []
            }
            if selection == nil {
                if legacy && depth == 0 && screen?.hasLinks == false { return nodes }
                return [navigationColumn(for: nodes, selections: selections)]
            }
            guard let destination = screen?.destination else {
                Host.unsupported = "The selected NavigationLink disappeared. Keep its identity stable until Back."
                return []
            }
            depth += 1
            content = destination()
        }
    }

    func navigationColumn(for nodes: [Node], selections: Binding<[[Identity]]>) -> Node {
        var title: String?
        var mode: NavigationBarItem.TitleDisplayMode?
        func readTitles(_ nodes: [Node]) {
            for node in nodes {
                if let text = node.navigationTitle {
                    if let title, title != text {
                        Host.unsupported = "Use one navigation title per screen."
                    }
                    title = text
                }
                if let style = node.titleDisplayMode {
                    if let mode, mode != style {
                        Host.unsupported = "Use one title display mode per screen."
                    }
                    mode = style
                }
                if let children = node.children { readTitles(children) }
            }
        }
        readTitles(nodes)
        var header: [Node] = []
        let isRoot = selections.wrappedValue.isEmpty
        if !isRoot {
            header.append(Node(kind: "button", title: "Back", identifier: "vphone.back", tap: {
                selections.wrappedValue.removeLast()
            }))
        }
        if let title, !title.isEmpty {
            let font: Font = switch mode ?? .automatic {
            case .automatic: isRoot ? .title : .headline
            case .inline: .headline
            case .large: .largeTitle
            }
            header.append(Node(kind: "text", title: title, font: font, bold: true))
        }
        var column = Node(kind: "column", children: nodes, gap: 18, alignment: .leading)
        if !header.isEmpty {
            header.append(Node(kind: "spacer"))
            column.children = [Node(kind: "row", children: header, gap: 14)] + nodes
            column.navigationBar = mode ?? .automatic
        }
        return column
    }
}

public struct NavigationStack: View {
    @State private var selections: [[Identity]] = []
    private let root: () -> Group

    public init(@ViewBuilder root: @escaping () -> Group) { self.root = root }

    public var body: Group {
        return Group { $0.stack(root(), selections: $selections) }
    }
}

public struct NavigationView: View {
    @State private var selections: [[Identity]] = []
    private let content: () -> Group

    public init(@ViewBuilder content: @escaping () -> Group) { self.content = content }

    public var body: Group {
        return Group { $0.stack(content(), selections: $selections, legacy: true) }
    }
}

public struct NavigationLink: View, Primitive {
    public let body: Group

    public init(@ViewBuilder destination: @escaping () -> Group, @ViewBuilder label: () -> Group) {
        let label = label()
        body = Group { $0.link(label, destination: destination) }
    }

    @_disfavoredOverload public init(_ title: String, @ViewBuilder destination: @escaping () -> Group) {
        self.init(destination: destination) { Text(title) }
    }

    public init(destination: some View, @ViewBuilder label: () -> Group) {
        self.init(destination: { destination }, label: label)
    }

    @_disfavoredOverload public init(_ title: String, destination: some View) {
        self.init(destination: destination) { Text(title) }
    }
}

public enum ToolbarItemPlacement: Sendable { case navigationBarLeading, navigationBarTrailing }

@MainActor public struct ToolbarItemGroup {
    fileprivate let placement: ToolbarItemPlacement
    fileprivate let content: Group

    public init(placement: ToolbarItemPlacement, @ViewBuilder content: () -> Group) {
        self.placement = placement
        self.content = content()
    }
}

@MainActor @resultBuilder public enum ToolbarContentBuilder {
    public static func buildExpression(_ group: ToolbarItemGroup) -> [ToolbarItemGroup] { [group] }
    public static func buildExpression(_ button: Button) -> [ToolbarItemGroup] {
        [ToolbarItemGroup(placement: .navigationBarTrailing) { button.padding(8) }]
    }
    public static func buildOptional(_ groups: [ToolbarItemGroup]?) -> [ToolbarItemGroup] { groups ?? [] }
    public static func buildBlock(_ groups: [ToolbarItemGroup]...) -> [ToolbarItemGroup] { groups.flatMap { $0 } }

    public static func buildFinalResult(_ groups: [ToolbarItemGroup]) -> Group {
        Group { tree in
            var leading: [Node] = []
            var trailing: [Node] = []
            for (index, group) in groups.enumerated() {
                let nodes = tree.render(group.content, at: .position(index))
                switch group.placement {
                case .navigationBarLeading: leading += nodes
                case .navigationBarTrailing: trailing += nodes
                }
            }
            return leading + [Node(kind: "spacer")] + trailing
        }
    }
}

extension View {
    public func toolbar(@ToolbarContentBuilder content: () -> Group) -> some View {
        VStack(alignment: .leading) {
            HStack(content: content)
            self
        }
    }
}

public struct Form: View, Primitive {
    public let body: Group

    public init(@ViewBuilder content: () -> Group) {
        body = content().map { [Node(kind: "column", children: $0, gap: 24, alignment: .leading, isList: true)] }
    }
}

public struct Section: View, Primitive {
    public let body: Group

    @_disfavoredOverload public init(_ title: String? = nil, @ViewBuilder content: () -> Group) {
        body = content().map { rows in
            var children: [Node] = []
            if let title {
                children.append(Node(kind: "text", title: title, font: .subheadline, bold: true, foreground: .secondary))
            }
            for (index, row) in rows.enumerated() {
                if index > 0 { children.append(Node(kind: "divider")) }
                children.append(row)
            }
            return [Node(kind: "column", children: children, gap: 10, alignment: .leading)]
        }
    }
}

private extension Locale {
    func resolved(for category: String) -> Locale {
        guard self == .autoupdatingCurrent else { return self }
        for key in ["LC_ALL", category, "LANG"] {
            if let bytes = getenv(key), let name = String(validatingCString: bytes), !name.isEmpty {
                return Locale(identifier: name)
            }
        }
        return .current
    }
}

extension Text {
    public init(_ value: Double, format: FloatingPointFormatStyle<Double>.Currency) {
        self.init(format.locale(format.locale.resolved(for: "LC_MONETARY")).format(value))
    }

    public init(_ value: Int, format: IntegerFormatStyle<Int>.Percent) {
        self.init(format.locale(format.locale.resolved(for: "LC_NUMERIC")).format(value))
    }
}

extension TextField {
    @_disfavoredOverload public init(_ title: String, value: Binding<Double>, format: FloatingPointFormatStyle<Double>.Currency) {
        let locale = format.locale.resolved(for: "LC_MONETARY")
        let currency = format.locale(locale)
        node = Node(kind: "field", title: title, value: currency.format(value.wrappedValue), enter: { input in
            let number = input.wholeMatch(of: FloatingPointFormatStyle<Double>(locale: locale))?.output
                ?? input.wholeMatch(of: currency)?.output
            if let number, number.isFinite { value.wrappedValue = number }
        }, number: { value.wrappedValue })
    }
}

@MainActor final class FieldFocus {
    weak var tree: ViewTree?
    var draft: (text: String, value: Double)?

    var active: Bool {
        get { tree?.focus === self }
        set {
            if newValue { tree?.focus = self }
            else if active { tree?.focus = nil }
        }
    }
}

@MainActor @propertyWrapper public final class FocusState: StateProperty {
    private let field = State(wrappedValue: FieldFocus())

    public init() {}

    fileprivate func attach(to previous: AnyObject?) -> AnyObject {
        field.attach(to: previous)
    }

    public var wrappedValue: Bool {
        get { field.wrappedValue.active }
        set { field.wrappedValue.active = newValue }
    }

    public struct Binding {
        fileprivate let field: FieldFocus
    }

    public var projectedValue: Binding { Binding(field: field.wrappedValue) }
}

extension View {
    public func focused(_ binding: FocusState.Binding) -> some View {
        let content = group
        return Group { tree in
            let fields = tree.render(content)
            guard fields.count == 1, var node = fields.first, let enter = node.enter else {
                Host.unsupported = "Apply focused to a single TextField."
                return []
            }
            let field = binding.field
            field.tree = tree
            let number = node.number
            if let draft = field.draft {
                if draft.value == number?() { node.value = draft.text }
                else { field.draft = nil }
            }
            node.focus = field
            node.tap = { field.active = true }
            node.enter = { input in
                field.active = true
                enter(input)
                if field.active, let value = number?() { field.draft = (input, value) }
            }
            return [node]
        }
    }
}

public enum PickerStyle: Sendable { case automatic, segmented, navigationLink }

public struct Picker<Selection: Hashable>: View {
    @State private var expanded = false
    private let title: String
    private let selection: Binding<Selection>
    private let options: [(Selection, Node)]
    private var style = PickerStyle.automatic

    @_disfavoredOverload public init(_ title: String, selection: Binding<Selection>, content: () -> ForEach) {
        self.title = title
        self.selection = selection
        let choices = content()
        options = choices.rows.enumerated().compactMap { offset, row in
            let (key, group) = row
            let tag = choices.tagsAreOffsets ? AnyHashable(offset) : key
            guard let id = tag.base as? Selection else {
                Host.unsupported = "Picker selection must match the ForEach ID type."
                return nil
            }
            guard case .ready(let nodes) = group.content, nodes.count == 1,
                  let label = nodes.first?.controlLabel(for: "picker") else {
                Host.unsupported = "Picker needs one Text per ForEach option."
                return nil
            }
            return (id, label)
        }
    }

    public func pickerStyle(_ style: PickerStyle) -> Self {
        var picker = self
        picker.style = style
        return picker
    }

    private func choices(_ selected: Selection, dismiss: @escaping () -> Void) -> Group {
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

    public var body: Group {
        let selected = selection.wrappedValue
        let value = options.first { $0.0 == selected }?.1.title
        let label = Group([Node(kind: "text", title: title, value: value)])
        switch style {
        case .automatic:
            return VStack(alignment: .leading) {
                Button { expanded.toggle() } label: { label }
                if expanded { choices(selected) { expanded = false } }
            }.body
        case .segmented:
            return VStack(alignment: .leading) {
                Text(title).font(.subheadline)
                HStack(spacing: 4) { choices(selected) {} }
            }.body
        case .navigationLink:
            return Group { tree in
                let path = tree.screen?.selections
                return tree.link(label) {
                    VStack {
                        choices(selected) { path?.wrappedValue.removeLast() }
                    }.padding().navigationTitle(title).group
                }
            }
        }
    }
}
