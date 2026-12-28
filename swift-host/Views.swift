@_exported import Foundation
import FoundationInternationalization
import func Glibc.getenv
@_exported import Observation

@preconcurrency @MainActor public protocol View {
    associatedtype Body: View
    @ViewBuilder var body: Body { get }
}

@preconcurrency @MainActor public protocol PreviewProvider {
    associatedtype Previews: View
    @ViewBuilder static var previews: Previews { get }
}

@freestanding(declaration)
public macro Preview(_ name: String? = nil, @ViewBuilder body: @MainActor () -> Group) =
    #externalMacro(module: "VPhonePreviews", type: "Preview")

@preconcurrency @MainActor @resultBuilder public enum ViewBuilder {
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

    /// Combines two groups, each at its own place in the tree.
    static func pair(_ first: Group, _ second: Group, _ combine: @escaping ([Node], [Node]) -> [Node]) -> Group {
        if case .ready(let a) = first.content, case .ready(let b) = second.content { return Group(combine(a, b)) }
        return Group { tree in combine(tree.render(first, at: .position(0)), tree.render(second, at: .position(1))) }
    }

    public static func buildOptional(_ view: Group?) -> Group { (view ?? Group([])).branch(view != nil) }
    public static func buildEither(first: Group) -> Group { first.branch(true) }
    public static func buildEither(second: Group) -> Group { second.branch(false) }
}

protocol Primitive: View where Body == Group {}

public struct Group: View, Primitive {
    enum Content {
        case ready([Node])
        case deferred((ViewTree) -> [Node])
    }

    let content: Content
    var tag: AnyHashable?
    init(_ render: @escaping (ViewTree) -> [Node]) { content = .deferred(render) }
    init(_ children: [Node]) { content = .ready(children) }
    public init(@ViewBuilder content: () -> Group) { self = content() }

    fileprivate func branch(_ first: Bool) -> Group {
        Group { $0.render(self, at: .branch(first)) }
    }

    func map(_ transform: @escaping ([Node]) -> [Node]) -> Group {
        switch content {
        case .ready(let children): Group(transform(children))
        case .deferred(let render): Group { transform(render($0)) }
        }
    }

    public var body: Group { return self }
}

public enum PreviewLayout: Sendable { case device, sizeThatFits, fixed(width: Double, height: Double) }
public enum HorizontalAlignment: String, Sendable, Encodable { case leading, center, trailing }
public struct RoundedColor: Sendable {
    let color: Color
    let radius: Double
    var shadowRadius: Double = 0

    public func shadow(radius: Double) -> Self {
        RoundedColor(color: color, radius: self.radius, shadowRadius: radius)
    }
}

public enum UIKeyboardType: String, Sendable, Encodable { case `default`, numberPad, decimalPad }
public enum UITextAutocapitalizationType: String, Sendable, Encodable { case none, words, sentences, allCharacters }
public struct RoundedBorderTextFieldStyle: Sendable {
    public init() {}
    public static var roundedBorder: Self { Self() }
}
public enum Edge: Int8, Hashable, Sendable, CaseIterable {
    case top, leading, bottom, trailing

    public struct Set: OptionSet, Hashable, Sendable {
        public let rawValue: Int8
        public init(rawValue: Int8) { self.rawValue = rawValue }
        public init(_ edge: Edge) { rawValue = 1 << edge.rawValue }
        public static let top = Set(.top)
        public static let leading = Set(.leading)
        public static let bottom = Set(.bottom)
        public static let trailing = Set(.trailing)
        public static let horizontal: Set = [.leading, .trailing]
        public static let vertical: Set = [.top, .bottom]
        public static let all: Set = [.horizontal, .vertical]

        func contains(_ edge: Edge) -> Bool { contains(Set(edge)) }
        var names: [String] { Edge.allCases.filter(contains).map { "\($0)" } }
    }
}

struct Node {
    var kind: String
    var title: String?
    var value: String?
    var children: [Node]?
    var identifier: String?
    /// The accessibility label, if the app gave one.
    var label: String?
    var gap: Double?
    var alignment: HorizontalAlignment?
    var disabled: Bool?
    var font: Font?
    var bold: Bool?
    var isSymbol = false
    var symbol: SymbolBox?
    /// How to draw the symbols in this view. See Symbols.swift.
    var look: Note?
    var isList = false
    var isSection = false
    var isNavigationLink = false
    var foreground: Color?
    var background: Color?
    /// A gradient as JSON, in the form that the drawing of older screens reads.
    var gradient: String?
    /// Any other style as JSON, for `layout.py`.
    var paint: String?
    var padding: Double?
    var labelBackground: Color?
    var radius: Double?
    var border: (color: Color, width: Double)?
    var style: ButtonLook?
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
    var shape: Outline?
    var layerAlignment: Alignment?
    var scrollAxes: Axis.Set?
    var rowAlignment: VerticalAlignment?
    /// The app gave this stack a spacing. Otherwise `gap` is the host's default and Apple's depends on the children.
    var isSpaced = false
    /// The natural size of a resizable image that has no frame of its own.
    var stretch: (width: Double, height: Double)?
    /// Steps up to this index style a control's label. Later ones apply to the control.
    var labelSteps: Int?
    var steps: [LayoutStep] = []
    var ordered = false
    /// A button only for checks: it looks like the views that the gesture is on.
    var isGesture = false
    var role: ButtonRole?
    /// A dialog points at this view.
    var isAnchor = false
    var tag: AnyHashable?
    var isTabs = false
    /// Whether the last child is a tool bar at the bottom.
    var isDocked = false
    /// Whether that bar belongs to no navigation stack, which moves it up a little.
    var isFree = false
    var isSelected = false
    /// Where a group of items goes in its bar.
    var slot: String?
    var isProminent = false
    var hiddenBars: Set<ToolbarPlacement> = []
    var sheetOptions: SheetOptions?
    var presentation: Presentation?
    var isHidden = false
    /// Settings that the texts inside inherit.
    var text: [TextSetting] = []
    var weight: Font.Weight?
    var hasCase = false
    /// The label and the value label of a progress view, or one list with the parts of a joined text.
    var parts: [[Node]]?
    /// The views in a control's label, unless its title and symbol say it all.
    var content: [Node]?
    /// What Lists.swift knows about a list and its rows.
    var row: Note?
    var list: Note?
    /// How a check changes the value of a slider, stepper or picker.
    var adjust: Note?
    /// How far this list or scroll view is scrolled.
    var spot: ScrollSpot?
    /// The IDs that name this view, for `scrollTo` and for building only the rows in view.
    var cell: Cell?
    /// The `onAppear` and similar modifiers around this view.
    var appears: AppearMark?
}

/// A row of a `ForEach`, or a view with an `.id`.
final class Cell {
    let id: AnyHashable
    let rows: RowShowing?
    let outer: Cell?
    init(_ id: AnyHashable, of rows: RowShowing?, in outer: Cell?) { (self.id, self.rows, self.outer) = (id, rows, outer) }
}

final class AppearMark {
    let place: [Identity]
    let next: AppearMark?
    init(_ place: [Identity], _ next: AppearMark?) { (self.place, self.next) = (place, next) }
}

/// How far a list or scroll view is scrolled, in points.
final class ScrollSpot {
    var x = 0.0, y = 0.0
}

/// The rows of one `ForEach` in a list or lazy stack. Windows.swift decides which of them to build.
@MainActor protocol RowShowing: AnyObject {
    /// Takes the IDs of all rows and says which to build, or nil for all of them.
    func shown(of ids: [AnyHashable]) -> Set<AnyHashable>?
    #if VPHONE_HOT
    /// New code has to reach rows out of view too, and be refused if it would lose their state.
    func wantKnown()
    #endif
    /// One node in the place of rows that are not built.
    func skip(_ ids: ArraySlice<AnyHashable>) -> Node
    /// Whether this row is there but not built, so that its state has to stay.
    func isSkipped(_ id: AnyHashable) -> Bool
}
@MainActor protocol Windowing: AnyObject {
    func rows(at path: [Identity]) -> RowShowing
    /// The screen without the views out of view, and the places of those. nil if rows have to be built first.
    func settle(_ nodes: [Node]) -> (nodes: [Node], hidden: Set<[Identity]>)?
    /// Whether something scrolled since `settle`.
    var isDue: Bool { get }
    /// How far the largest list or scroll view is scrolled. nil without one.
    var place: Double? { get }
    func perform(_ step: [String], on tree: ViewTree) -> String?
}

/// Something rare about a node, kept outside it so that other nodes stay small. Core files name only these three types,
/// so that apps without a list do not link Lists.swift.
class Note {
    /// JSON keys, each after a comma.
    func json() throws -> String { "" }
}
protocol RowMarking: AnyObject { func mark(_ nodes: [Node], _ offset: Int, at place: [Identity]) -> [Node] }
@MainActor protocol Touching: AnyObject {
    /// Runs one step. Returns why it can't, or nil if no view with that name has a gesture.
    func perform(_ step: [String], in tree: [Node], on root: ViewTree) -> String??
    /// Whether the text or control had a gesture and took the tap.
    func tap(_ leaf: Node, on root: ViewTree) -> Bool
    /// The name of the only symbol beside a text with the same gesture.
    func value(of target: String, in tree: [Node]) -> String?
}
@MainActor protocol Adjusting: AnyObject {
    func perform(_ step: [String], in tree: [Node]) -> String?
    /// The value of a control, or nil if there isn't exactly one with that name.
    func value(of target: String, in tree: [Node]) -> String??
}
@MainActor protocol RowActing: AnyObject {
    func close()
    func perform(_ step: [String], in tree: [Node]) -> String?
}

extension View {
    var group: Group {
        if let group = self as? Group { return group }
        if let primitive = self as? any Primitive { return primitive.body }
        return Group { $0.child(self) }
    }

    func modify(_ change: @escaping (inout Node) -> Void) -> Group {
        group.map { nodes in
            var result = nodes
            for i in result.indices { change(&result[i]) }
            return result
        }
    }

    public func accessibilityIdentifier(_ id: String) -> some View { modify { $0.identifier = id } }
    @_disfavoredOverload public func accessibilityLabel(_ label: String) -> some View { modify { $0.label = label } }
    public func accessibilityLabel(_ label: Text) -> some View { accessibilityLabel(label.title) }
    /// Only an accessibility service reads hints, so nothing shows them.
    @_disfavoredOverload public func accessibilityHint(_ hint: some StringProtocol) -> some View { self }
    public func accessibilityHint(_ hint: Text) -> some View { self }
    /// Every view is in the trace either way, so this changes nothing there.
    public func accessibilityElement(children: AccessibilityChildBehavior = .ignore) -> some View { self }
    public func disabled(_ flag: Bool) -> some View {
        group.environment { $0.isEnabled = $0.isEnabled && !flag }.modify { $0.disabled = flag || $0.disabled == true }
    }
    public func font(_ font: Font) -> some View {
        modify {
            if let size = font.exact?.size, !(1...1024).contains(size) {
                Host.unsupported = "Use a system font size from 1 to 1024."
                return
            }
            $0.font = $0.font ?? font
        }
    }
    /// The choice closest to the text wins, whether it is a weight, `nil` or `bold`.
    public func fontWeight(_ weight: Font.Weight?) -> some View {
        modify {
            guard $0.bold == nil else { return }
            ($0.bold, $0.weight) = (weight.isBold, weight)
            if weight.needsOrder { $0.ordered = true }
        }
    }
    public func bold() -> some View { modify { $0.bold = $0.bold ?? true } }
    @ViewBuilder public func foregroundColor(_ color: Color?) -> some View {
        if let color {
            modify { if $0.foreground == nil, $0.paint == nil { $0.foreground = color } }
        } else { self }
    }
    public func background(_ color: Color) -> some View {
        modify {
            $0.steps.append(.fill(color, radius: 0, shadow: 0))
            $0.background = color
        }
    }
    public func border(_ color: Color, width: Double = 1) -> some View {
        modify {
            $0.steps.append(.border(color, width))
            $0.border = (color, width)
        }
    }
    public func background(_ fill: RoundedColor) -> some View {
        modify {
            $0.steps.append(.fill(fill.color, radius: fill.radius, shadow: fill.shadowRadius))
            $0.background = fill.color
            $0.radius = fill.radius
            $0.shadowRadius = fill.shadowRadius
        }
    }
    public func padding(_ length: Double = 16) -> some View {
        modify {
            $0.steps.append(.padding([length, length, length, length]))
            $0.padding = length
        }
    }
    public func padding(_ edges: Edge.Set, _ length: Double = 16) -> some View {
        modify { node in
            node.steps.append(.padding([Edge.top, .leading, .bottom, .trailing].map { edges.contains($0) ? length : 0 }))
            var padding = node.edgePadding ?? [:]
            for edge in edges.names { padding[edge] = length }
            node.edgePadding = padding
        }
    }
    public func cornerRadius(_ radius: Double, antialiased: Bool = true) -> some View {
        let radius = min(radius, 10_000)
        return modify {
            $0.steps.append(.corners(radius))
            $0.radius = radius
        }
    }
    /// The inner of two tints wins. A nil one goes back to the control's own color, whatever is around it.
    public func tint(_ color: Color?) -> some View { modify { $0.tint = $0.tint ?? color ?? Color(hex: "automatic") } }
    /// What `Color.accentColor` and controls without a tint are drawn in. The inner one wins, and nil is blue again.
    public func accentColor(_ color: Color?) -> some View {
        modify { $0.order(.effect("[\"accent\",\"\(color?.rawValue ?? "accentColor")\"]")) }
    }
    @_disfavoredOverload public func navigationTitle(_ title: String) -> some View { modify { $0.navigationTitle = title } }
    public func navigationTitle(_ title: Text) -> some View { navigationTitle(title.title) }
    public func navigationBarTitle(_ title: Text) -> some View { navigationTitle(title) }
    @_disfavoredOverload public func navigationBarTitle(_ title: String) -> some View { navigationTitle(title) }
    public func navigationBarTitle(_ title: Text, displayMode: NavigationBarItem.TitleDisplayMode) -> some View {
        navigationTitle(title).navigationBarTitleDisplayMode(displayMode)
    }
    @_disfavoredOverload public func navigationBarTitle(_ title: String, displayMode: NavigationBarItem.TitleDisplayMode) -> some View {
        navigationTitle(title).navigationBarTitleDisplayMode(displayMode)
    }
    public func keyboardType(_ type: UIKeyboardType) -> some View { modify { $0.keyboardType = type } }
    public func textFieldStyle(_ style: RoundedBorderTextFieldStyle) -> some View {
        modify { $0.textFieldStyle = style }
    }
    public func autocapitalization(_ type: UITextAutocapitalizationType) -> some View {
        modify { $0.autocapitalization = type }
    }
    public func previewLayout(_ layout: PreviewLayout) -> some View { self }
}

@_spi(Resources) @MainActor public func rejectResource(_ problem: String) {
    Host.unsupported = Host.unsupported ?? problem
}

public enum ContentMode: Sendable { case fit, fill }

public enum AccessibilityChildBehavior: Hashable, Sendable { case ignore, contain, combine }

public struct Image: View, Primitive {
    public enum TemplateRenderingMode: Sendable { case template, original }

    fileprivate let name: String
    fileprivate var picture: SymbolBox?
    fileprivate var look: SymbolLook?
    public init(systemName: String) { name = systemName }

    @_spi(Resources) public init(name: String, file: String, width: Double, height: Double, template: Bool) {
        self.name = name
        picture = SymbolBox(width: width, height: height, file: file, template: template ? true : nil)
    }

    public func resizable() -> ResizableImage { ResizableImage(image: self) }
    public func renderingMode(_ mode: TemplateRenderingMode?) -> Image {
        var image = self
        if let mode {
            if picture == nil { image.look = SymbolLook(mode: mode == .template ? .monochrome : .multicolor) }
            else { image.picture?.template = mode == .template ? true : nil }
        }
        return image
    }
    public var body: Group {
        if name.isEmpty { return Image.nothing([.frame(0, 0, .center)]) }
        return Group([Node(kind: "text", title: name, isSymbol: true, symbol: picture, look: look, ordered: picture == nil)])
    }

    /// An image with an empty name takes its place in a stack and shows nothing.
    fileprivate static func nothing(_ steps: [LayoutStep]) -> Group {
        Group([Node(kind: "fill", foreground: Color(hex: "clear"), steps: steps, ordered: true)])
    }
}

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
            var symbol = SizedImage(name: image.name, box: SymbolBox(width: width ?? height ?? 0, height: height ?? width ?? 0))
            symbol.steps = (fit.map { [.aspect(nil, $0)] } ?? []) + [.frame(width, height, .center)]
            if image.name.isEmpty { symbol.steps = [.limits([nil, 0, nil, nil, 0, nil], .center), .frame(width, height, .center)] }
            symbol.look = image.look
            return symbol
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
        if image.name.isEmpty { return Image.nothing([.limits([nil, 0, nil, nil, 0, nil], .center)]) }
        let steps: [LayoutStep] = fit.map { [.aspect(nil, $0)] } ?? []
        guard let box = image.picture else {
            return Group([Node(kind: "text", title: image.name, isSymbol: true, look: image.look, stretch: (0, 0), steps: steps, ordered: true)])
        }
        return frame(width: 390, height: fit == nil ? nil : 390 * box.height / box.width).body.map { nodes in
            nodes.map { node in
                var node = node
                node.stretch = (box.width, box.height)
                node.steps = steps
                return node
            }
        }
    }
}

public struct SizedImage: View, Primitive {
    fileprivate let name: String
    fileprivate var box: SymbolBox
    fileprivate var steps: [LayoutStep]?
    fileprivate var look: SymbolLook?

    public var body: Group {
        if name.isEmpty { return Image.nothing(steps ?? []) }
        guard box.width > 0, box.height > 0, box.width <= 100_000, box.height <= 100_000 else {
            Host.unsupported = "Use a positive \(box.file == nil ? "symbol" : "image") frame up to 100000."
            return Group([])
        }
        if let steps {
            return Group([Node(kind: "text", title: name, isSymbol: true, symbol: box, look: look, stretch: (0, 0), steps: steps, ordered: true)])
        }
        return Group([Node(kind: "text", title: name, isSymbol: true, symbol: box,
                           frameWidth: box.width, frameHeight: box.height)])
    }
}

private extension Node {
    func controlLabel(for control: String) -> Node? {
        if kind == "text" { return isSymbol && control != "button" ? nil : self }
        guard control == "button", kind == "row", !isSpaced, let children else { return nil }
        var label = self
        var symbol: String?
        var symbolFont: Font?
        var text: Node?
        for child in children {
            guard child.kind == "text", child.steps.isEmpty, child.tap == nil else { return nil }
            if child.isSymbol {
                guard symbol == nil, text == nil else { return nil }
                (symbol, symbolFont) = (child.title, child.font)
                label.symbol = child.symbol
                label.look = child.look ?? label.look
                label.ordered = label.ordered || child.ordered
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
            label.label = label.label ?? child.label
        }
        if symbol != nil, let text {
            guard symbolFont == nil || symbolFont == text.font else { return nil }
            label.font = text.font ?? label.font
            label.bold = text.bold ?? label.bold
            label.weight = text.weight ?? label.weight
            label.text += text.text
            label.parts = text.parts
            if text.foreground != nil || text.paint != nil { (label.foreground, label.paint) = (text.foreground, text.paint) }
        }
        if label.title == nil { label.title = symbol }
        else { label.value = symbol }
        guard label.title != nil else { return nil }
        label.children = nil
        label.gap = nil
        return label
    }
}

extension Node {
    /// A control with this node's title and symbol, if those are all that its label shows.
    func shortControl(_ kind: String, tap: @escaping () -> Void) -> Node? {
        guard self.tap == nil, var label = controlLabel(for: kind) else { return nil }
        label.kind = kind
        if kind == "button" {
            label.labelBackground = label.background
            label.background = nil
        }
        label.labelSteps = label.steps.count
        label.tap = tap
        return label
    }
}

extension Group {
    func control(_ kind: String, value: String? = nil, navigationLink: Bool = false, tap: @escaping () -> Void) -> Group {
        map { children in
            let short = children.count == 1 ? children[0].shortControl(kind, tap: tap) : nil
            guard var control = short ?? Node.control(kind, holding: children) else { return [] }
            control.isNavigationLink = navigationLink
            if let value { control.value = value }
            control.tap = tap
            return [control]
        }
    }
}

public struct Button: View, Primitive {
    public let body: Group
    @_disfavoredOverload public init(_ title: some StringProtocol, action: @escaping () -> Void) {
        self.init(action: action) { Text(String(title)) }
    }
    public init(action: @escaping () -> Void, @ViewBuilder label: () -> Group) {
        body = Self.styled(role: nil, label: label(), action: action)
    }
    init(body: Group) { self.body = body }
}

public struct Toggle: View, Primitive {
    public let body: Group
    @_disfavoredOverload public init(_ title: some StringProtocol, isOn: Binding<Bool>) {
        self.init(isOn: isOn) { Text(String(title)) }
    }
    public init(isOn: Binding<Bool>, @ViewBuilder label: () -> Group) {
        let label = label()
        // Read when placed, so that a change redraws the toggle and not the body it is written in.
        body = Group { tree in
            let nodes = tree.render(label.control("toggle", value: isOn.wrappedValue ? "on" : "off") { isOn.wrappedValue.toggle() })
            guard tree.environment.hidesLabels else { return nodes }
            return nodes.map { node in
                var node = node
                node.text.append(TextSetting(key: "labelHidden", value: "true"))
                node.ordered = true
                return node
            }
        }
    }
}

public struct TextField: View, Primitive {
    private let node: () -> Node
    public init(text: Binding<String>, label: () -> Text) {
        self.init(label().title, text: text)
    }
    @_disfavoredOverload public init(_ title: some StringProtocol, text: Binding<String>) {
        let title = String(title)
        node = { Node(kind: "field", title: title, value: text.wrappedValue, enter: { text.wrappedValue = $0 }) }
    }
    public var body: Group { return Group { _ in [node()] } }
}

public struct VStack: View, Primitive {
    public let body: Group
    public init(alignment: HorizontalAlignment = .center, spacing: Double? = nil, @ViewBuilder content: () -> Group) {
        body = content().map {
            [Node(kind: "column", children: $0, gap: spacing ?? 8, alignment: alignment, isSpaced: spacing != nil)]
        }
    }
}

public struct HStack: View, Primitive {
    public let body: Group
    public init(alignment: VerticalAlignment = .center, spacing: Double? = nil, @ViewBuilder content: () -> Group) {
        body = content().map {
            [Node(kind: "row", children: $0, gap: spacing ?? 8, rowAlignment: alignment, isSpaced: spacing != nil,
                  ordered: alignment != .center)]
        }
    }
}

public struct Spacer: View, Primitive {
    let minLength: Double?
    public init(minLength: Double? = nil) { self.minLength = minLength }
    public var body: Group {
        var node = Node(kind: "spacer")
        if let minLength { (node.gap, node.isSpaced, node.ordered) = (minLength, true, true) }
        return Group([node])
    }
}

public struct EmptyView: View, Primitive {
    public init() {}
    public var body: Group { return Group([]) }
}

public struct Divider: View, Primitive {
    public init() {}
    public var body: Group { return Group([Node(kind: "divider")]) }
}

public struct ForEach: View, Primitive {
    fileprivate let rows: [(AnyHashable, Group)]
    fileprivate var tagsAreOffsets = false
    var edits: RowMarking?

    public var body: Group {
        return Group { tree in
            guard tree.windows, !tree.namesRows, tree.tabs == nil, let window = tree.windowing?.rows(at: tree.path) else {
                return rows.enumerated().flatMap { row($0, $1, in: tree) }
            }
            let ids = rows.map(\.0)
            #if VPHONE_HOT
            if tree.isRedrawing { window.wantKnown() }
            #endif
            let shown = window.shown(of: ids)
            tree.skips(window)
            var (nodes, start): ([Node], Int) = ([], 0)
            for (offset, item) in rows.enumerated() where shown?.contains(item.0) != false {
                if start < offset { nodes.append(window.skip(ids[start..<offset])) }
                start = offset + 1
                nodes += row(offset, item, in: tree).map {
                    var node = $0
                    node.cell = Cell(item.0, of: window, in: node.cell)
                    return node
                }
            }
            if start < ids.count { nodes.append(window.skip(ids[start...])) }
            return nodes
        }
    }

    private func row(_ offset: Int, _ item: (AnyHashable, Group), in tree: ViewTree) -> [Node] {
        var nodes = tree.render(item.1, at: .item(item.0))
        nodes = edits?.mark(nodes, offset, at: tree.path + [.item(item.0)]) ?? nodes
        if tree.namesCells { for index in nodes.indices { nodes[index].cell = Cell(item.0, of: nil, in: nodes[index].cell) } }
        if tree.namesRows {
            if nodes.count != 1 { Host.unsupported = "Picker needs one Text per ForEach option." }
            let tag = tagsAreOffsets ? AnyHashable(offset) : item.0
            for i in nodes.indices { nodes[i].tag = nodes[i].tag ?? tag }
        }
        return nodes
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

    /// A closure with a `return` is no `ViewBuilder`, so it gives the view itself.
    @_disfavoredOverload public init(_ data: Range<Int>, content: (Int) -> some View) { self.init(data) { content($0).group } }
    @_disfavoredOverload public init<Data: RandomAccessCollection>(
        _ data: Data, content: (Data.Element) -> some View
    ) where Data.Element: Identifiable { self.init(data, id: \.id) { content($0).group } }
    @_disfavoredOverload public init<Data: RandomAccessCollection, ID: Hashable>(
        _ data: Data, id: KeyPath<Data.Element, ID>, content: (Data.Element) -> some View
    ) { self.init(data, id: id) { content($0).group } }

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

public enum NavigationBarItem {
    public enum TitleDisplayMode: Sendable { case automatic, inline, large }
}

extension View {
    public func navigationBarTitleDisplayMode(_ mode: NavigationBarItem.TitleDisplayMode) -> some View {
        modify { $0.titleDisplayMode = mode }
    }
}

struct NavigationScreen {
    let selections: Binding<[[Identity]]>
}

/// A pushed or presented screen. It runs the app's closure in its own body, so that only what the closure reads runs it
/// again.
struct Destination: View {
    let content: () -> Group
    var body: Group { content() }
}

private extension ViewTree {
    func link(_ label: Group, destination: @escaping () -> Group) -> [Node] {
        guard let selections = screen?.selections else {
            Host.unsupported = "NavigationLink needs a NavigationStack or NavigationView."
            return []
        }
        let key = path
        report(link: destination)
        return render(Button.styled(role: nil, label: label, isLink: true) { selections.wrappedValue.append(key) })
    }

    func stack(_ root: Group, selections: Binding<[[Identity]]>, legacy: Bool = false) -> [Node] {
        guard screen == nil else {
            Host.unsupported = "Nested navigation containers are unsupported."
            return []
        }
        let outerBars = hasBars
        defer { (screen, hasBars) = (nil, outerBars) }
        (screen, hasBars) = (NavigationScreen(selections: selections), true)
        var inherited = NavigationBarItem.TitleDisplayMode.automatic
        let keys = selections.wrappedValue
        var content = root
        var depth = 0
        while true {
            let start = reports.end
            let nodes = render(content, at: .screen(depth))
            let links = reports.removeLinks(since: start)
            let items = reports.removeBars(since: start)
            if legacy && depth == 0 && nodes.count != 1 {
                Host.unsupported = "NavigationView needs a single root. Multiple columns are unsupported."
                return []
            }
            guard depth < keys.count else {
                return [navigationColumn(for: nodes, items, selections: selections, inherited: inherited)]
            }
            inherited = displayMode(of: nodes) ?? inherited
            guard let link = links.last(where: { $0.key == keys[depth] }) else {
                Host.unsupported = "The selected NavigationLink disappeared. Keep its identity stable until Back."
                return []
            }
            // Only the top screen is on show, so going Back makes the one below appear again.
            reports.removeAppearing(since: start)
            depth += 1
            let below = Array(keys.prefix(depth - 1))
            content = Destination(content: link.destination).group.closing { selections.wrappedValue = below }
        }
    }

    /// A screen without a mode of its own has that of the one below.
    func displayMode(of nodes: [Node]) -> NavigationBarItem.TitleDisplayMode? {
        for node in nodes {
            if let mode = node.titleDisplayMode, mode != .automatic { return mode }
            if let mode = displayMode(of: node.children ?? []) { return mode }
        }
        return nil
    }

    func navigationColumn(
        for nodes: [Node], _ items: [BarItem], selections: Binding<[[Identity]]>, inherited: NavigationBarItem.TitleDisplayMode
    ) -> Node {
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
        if mode ?? .automatic == .automatic, inherited == .inline { mode = .inline }
        let isHidden = nodes.contains { $0.hides(.navigationBar) }
        var header: [Node] = []
        let isRoot = selections.wrappedValue.isEmpty
        if !isRoot, !isHidden, !nodes.contains(where: { $0.hides(.backButton) }) {
            header.append(Node(kind: "button", title: "Back", identifier: "vphone.back", tap: {
                selections.wrappedValue.removeLast()
            }))
        }
        let slots = isHidden ? [] : Node.bar(items, [.leading, .title, .trailing])
        if let title, !title.isEmpty, !isHidden, !(mode == .inline && slots.contains { $0.slot == "title" }) {
            let font: Font = switch mode ?? .automatic {
            case .automatic: isRoot ? .title : .headline
            case .inline: .headline
            case .large: .largeTitle
            }
            header.append(Node(kind: "text", title: title, font: font, bold: true))
        }
        var column = Node(kind: "column", children: nodes, gap: 18, alignment: .leading)
        header += slots
        if !header.isEmpty {
            header.append(Node(kind: "spacer"))
            column.children = [Node(kind: "row", children: header, gap: 14)] + nodes
            column.navigationBar = mode ?? .automatic
        }
        if !slots.isEmpty { column.ordered = true }
        let bottom = nodes.contains { $0.hides(.bottomBar) } ? [] : Node.bar(items, [.bottom, .keyboard])
        if !bottom.isEmpty {
            column = Node(kind: "column", children: [column, Node(kind: "row", children: bottom)])
            column.isDocked = true
            column.ordered = true
        }
        return column
    }
}

public struct NavigationStack: View {
    @State private var selections: [[Identity]] = []
    private let root: Group

    public init(@ViewBuilder root: () -> Group) { self.root = root() }

    public var body: Group {
        return Group { $0.stack(root, selections: $selections) }
    }
}

public struct NavigationView: View {
    @State private var selections: [[Identity]] = []
    private let content: Group

    public init(@ViewBuilder content: () -> Group) { self.content = content() }

    public var body: Group {
        return Group { $0.stack(content, selections: $selections, legacy: true) }
    }
}

public struct NavigationLink: View, Primitive {
    public let body: Group

    public init(@ViewBuilder destination: @escaping () -> Group, @ViewBuilder label: () -> Group) {
        let label = label()
        body = Group { $0.link(label, destination: destination) }
    }

    @_disfavoredOverload public init(_ title: some StringProtocol, @ViewBuilder destination: @escaping () -> Group) {
        self.init(destination: destination) { Text(String(title)) }
    }

    public init(destination: some View, @ViewBuilder label: () -> Group) {
        self.init(destination: { destination }, label: label)
    }

    @_disfavoredOverload public init(_ title: some StringProtocol, destination: some View) {
        self.init(destination: destination) { Text(String(title)) }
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
    @_disfavoredOverload public init(_ title: some StringProtocol, value: Binding<Double>, format: FloatingPointFormatStyle<Double>.Currency) {
        let title = String(title)
        let locale = format.locale.resolved(for: "LC_MONETARY")
        let currency = format.locale(locale)
        node = { Node(kind: "field", title: title, value: currency.format(value.wrappedValue), enter: { input in
            let number = input.wholeMatch(of: FloatingPointFormatStyle<Double>(locale: locale))?.output
                ?? input.wholeMatch(of: currency)?.output
            if let number, number.isFinite { value.wrappedValue = number }
        }, number: { value.wrappedValue }) }
    }
}

@MainActor final class FieldFocus: Source {
    weak var tree: ViewTree?
    private let drafts = Source()
    private var text: (text: String, value: Double)?

    var draft: (text: String, value: Double)? {
        get {
            drafts.read()
            return text
        }
        set {
            if text == nil && newValue == nil { return }
            text = newValue
            drafts.changed()
        }
    }

    var active: Bool {
        get {
            read()
            return tree?.focus === self
        }
        set {
            if newValue { tree?.focus = self }
            else if active { tree?.focus = nil }
        }
    }
}

@preconcurrency @MainActor @propertyWrapper public final class FocusState: StateProperty {
    private let field = State(wrappedValue: FieldFocus())

    public init() {}
    func fresh() -> FocusState { FocusState() }

    func attach(to previous: AnyObject?, in tree: ViewTree) -> AnyObject {
        field.attach(to: previous, in: tree)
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
    private let content: Group
    private var style = PickerStyle.automatic

    @_disfavoredOverload public init(_ title: some StringProtocol, selection: Binding<Selection>, @ViewBuilder content: () -> Group) {
        self.title = String(title)
        self.selection = selection
        self.content = content()
    }
    public init(selection: Binding<Selection>, label: Text, @ViewBuilder content: () -> Group) {
        self.init(label.title, selection: selection, content: content)
    }
    public init(selection: Binding<Selection>, @ViewBuilder content: () -> Group, label: () -> Text) {
        self.init(label().title, selection: selection, content: content)
    }

    private func options(in tree: ViewTree) -> [(Selection, Node)] {
        tree.namesRows = true
        defer { tree.namesRows = false }
        return tree.render(content, id: "options").compactMap { node in
            guard let label = node.controlLabel(for: "picker") else {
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

    public func pickerStyle(_ style: PickerStyle) -> Self {
        var picker = self
        picker.style = style
        return picker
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

    public var body: Group {
        return Group { tree in tree.render(beside: shown(options(in: tree))) }
    }

    private func shown(_ options: [(Selection, Node)]) -> Group {
        let selected = selection.wrappedValue
        let value = options.first { $0.0 == selected }?.1.title
        let label = Group([Node(kind: "text", title: title, value: value)])
        switch style {
        case .automatic:
            return VStack(alignment: .leading) {
                Button { expanded.toggle() } label: { label }
                if expanded { choices(options, selected) { expanded = false } }
            }.body
        case .segmented:
            return VStack(alignment: .leading) {
                Text(title).font(.subheadline)
                HStack(spacing: 4) { choices(options, selected) {} }
            }.body
        case .navigationLink:
            return Group { tree in
                let path = tree.screen?.selections
                return tree.link(label) {
                    VStack {
                        choices(options, selected) { path?.wrappedValue.removeLast() }
                    }.padding().navigationTitle(title).group
                }
            }
        }
    }
}
