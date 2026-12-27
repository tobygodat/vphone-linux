@_exported import Foundation
import FoundationInternationalization
import func Glibc.getenv
@_exported import Observation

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

private enum Identity: Hashable {
    case position(Int)
    case branch(Bool)
    case item(AnyHashable)
    case view(ObjectIdentifier)
    case property(Int)
    case screen(Int)
    case receiver
    case appear
    case id(AnyHashable)
    case beside
    case presented(AnyHashable)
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

/// A property that belongs to a view's place. The tree connects it just before the view's body.
@MainActor protocol StateProperty {
    func attach(to previous: AnyObject?, in tree: ViewTree) -> AnyObject
}

/// A view of the host whose properties are those of a value from the app.
@MainActor protocol StateHolder {
    var stateHolder: Any { get }
}

/// What a view asks to happen once the screen is built.
struct Report {
    /// Handed to `update` on the next screen, if the view is still there.
    var value: Any?
    var appear: (() -> Void)?
    var disappear: (() -> Void)?
    var update: ((Any?) -> (() -> Void)?)?
    /// Of several around the same view, the outer one goes first. Otherwise the inner one does.
    var outerFirst = false
}

private struct Reporter {
    let place: [Identity]
    let report: Report

    /// Whether this view hears of a change before the other. What an `if` or a `ForEach` holds goes last. Before
    /// that, a view goes after what it holds, and the last of several siblings goes first.
    func updates(before other: Reporter) -> Bool {
        func choices(_ place: [Identity]) -> Int {
            place.count { if case .branch = $0 { true } else if case .item = $0 { true } else { false } }
        }
        let (mine, others) = (choices(place), choices(other.place))
        if mine != others { return mine < others }
        for (a, b) in zip(place, other.place) where a != b {
            if case .position(let a) = a, case .position(let b) = b { return a > b }
            return false
        }
        return report.outerFirst && other.report.outerFirst ? place.count < other.place.count : place.count > other.place.count
    }
}

@MainActor final class ViewTree {
    private let root: any View
    private var path: [Identity] = []
    private var previous: [[Identity]: AnyObject] = [:]
    private var current: [[Identity]: AnyObject] = [:]
    /// Views with `.onAppear` or `.onDisappear`, in the reverse of the order in which they appear.
    private var appearing: [Reporter] = []
    private var shown: [Reporter] = []
    private var choices = 0
    private(set) var environment = EnvironmentValues()
    var preferences = PreferenceValues()
    let tasks = RunningTasks()
    /// Screens that the views being built show over this one.
    var presented: [Node] = []
    /// What the views being built put in the bars of their navigation screen. Nil outside of one.
    var bars: [BarItem]?
    /// The `TabView` whose tabs are being built, and the tag of the view being built.
    var tabs: TabState?
    var tag: AnyHashable?
    /// Whether a `ForEach` gives its rows their IDs as tags, for a `Picker`.
    var namesRows = false
    private(set) var level = PresentationSlot()
    fileprivate private(set) var screen: NavigationScreen?
    weak var focus: FieldFocus? {
        didSet { if oldValue !== focus { oldValue?.draft = nil } }
    }

    init(_ root: any View) { self.root = root }

    #if VPHONE_COMBINE
    let receivers = Receivers()

    /// Where the view being built is, for running view actions in Apple's order.
    var place: Place { Place(path) }
    #endif

    var nodes: [Node] {
        #if VPHONE_COMBINE
        receivers.deliver()
        #endif
        var nodes = build()
        var cause = ""
        for _ in 0..<100 {
            var again = false
            #if VPHONE_COMBINE
            if receivers.subscribe(to: nodes) {
                again = true
                cause = "onReceive gets a new value each time the view is built"
            }
            #endif
            if runAppearing(), !again {
                again = true
                cause = "onAppear, onDisappear, onChange or onPreferenceChange changes the views each time it runs"
            }
            if tasks.rest(), !again {
                again = true
                cause = "A task changes the views each time they are built"
            }
            guard again else { return nodes }
            nodes = build()
        }
        Host.unsupported = cause + ", so the view never settles."
        return nodes
    }

    /// Runs the actions of views that were not on the previous screen, then of those that left it.
    private func runAppearing() -> Bool {
        guard !appearing.isEmpty || !shown.isEmpty else { return false }
        var before: [[Identity]: Report] = [:]
        for view in shown { before[view.place] = view.report }
        let now = Set(appearing.map(\.place))
        var changes: [(view: Reporter, action: () -> Void)] = []
        var actions: [() -> Void] = []
        for view in appearing.reversed() {
            if let last = before[view.place] {
                if let action = view.report.update?(last.value) { changes.append((view, action)) }
            } else if view.report.outerFirst {
                if let action = view.report.appear { changes.append((view, action)) }
            } else if let action = view.report.appear {
                actions.append(action)
            }
        }
        if changes.count > 1 {
            // Preferences come before anything else.
            changes = [true, false].flatMap { first in
                changes.filter { $0.view.report.outerFirst == first }.sorted { $0.view.updates(before: $1.view) }
            }
        }
        actions = changes.map(\.action) + actions + shown.filter { !now.contains($0.place) }.compactMap(\.report.disappear)
        shown = appearing
        for action in actions { action() }
        return !actions.isEmpty
    }

    /// Later siblings report first, and a view after what it holds, unless that includes an `if` or a `ForEach`.
    func render(_ group: Group, onAppear appear: (() -> Void)? = nil, onDisappear disappear: (() -> Void)? = nil) -> [Node] {
        report { render(group) } as: { Report(appear: appear, disappear: disappear) }
    }

    /// `first` puts the report before those of the content, so that it hears first that both are gone.
    func report(first: Bool = false, _ content: () -> [Node], as report: () -> Report) -> [Node] {
        path.append(.appear)
        defer { path.removeLast() }
        let (start, before) = (appearing.count, choices)
        let nodes = content()
        let report = report()
        var index = first || choices == before ? start : appearing.count
        if index > start, !report.outerFirst {
            // The same view's inner modifiers go first.
            while index > start, appearing[index - 1].place.starts(with: path),
                  appearing[index - 1].place.dropFirst(path.count).allSatisfy({ $0 == .appear }) { index -= 1 }
        }
        appearing.insert(Reporter(place: path, report: report), at: index)
        return nodes
    }

    /// Builds a screen of its own. Returns the screens that it shows over itself.
    func separately(_ slot: PresentationSlot, _ id: AnyHashable, _ environment: EnvironmentValues, _ content: () -> Void) -> [Node] {
        let outer = (level, screen, preferences, presented, self.environment, bars, tabs, tag)
        (level, screen, preferences, presented, self.environment, bars, tabs, tag) = (slot, nil, PreferenceValues(), [], environment, nil, nil, nil)
        path.append(.presented(id))
        defer {
            path.removeLast()
            (level, screen, preferences, presented, self.environment, bars, tabs, tag) = outer
        }
        content()
        return presented
    }

    /// Builds views that keep their state but are not on show unless `isShown` says so afterwards.
    func hiding(unless isShown: () -> Bool, _ content: () -> [Node]) -> [Node] {
        let start = appearing.count
        let outer = (preferences, presented, bars)
        let nodes = content()
        if isShown() { return nodes }
        appearing.removeSubrange(start...)
        (preferences, presented, bars) = outer
        return []
    }

    func with(_ environment: EnvironmentValues, _ content: () -> [Node]) -> [Node] {
        let outer = self.environment
        self.environment = environment
        defer { self.environment = outer }
        return content()
    }

    func render(_ group: Group, id: some Hashable) -> [Node] { render(group, at: .id(AnyHashable(id))) }
    func render(beside group: Group) -> [Node] { render(group, at: .beside) }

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
        appearing = []
        preferences = PreferenceValues()
        presented = []
        #if VPHONE_COMBINE
        receivers.reset()
        #endif
        let nodes = Presentation.stack(render(root.group), presented)
        previous = current
        current = [:]
        return nodes
    }

    private static func contains(_ field: FieldFocus, in nodes: [Node]) -> Bool {
        nodes.contains { $0.focus === field || contains(field, in: $0.children ?? []) }
    }

    fileprivate func render(_ group: Group, at identity: Identity? = nil) -> [Node] {
        switch identity {
        case .branch, .item: choices += 1
        default: break
        }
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
        let holder = (view as? any StateHolder)?.stateHolder ?? view
        guard !(holder is any CustomReflectable) else {
            Host.unsupported = "Cannot identify @State properties of a child with a custom mirror."
            return []
        }
        for (index, property) in Mirror(reflecting: holder).children.enumerated() {
            guard let state = property.value as? any StateProperty else { continue }
            let key = path + [.property(index)]
            current[key] = state.attach(to: previous[key], in: self)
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
        attached = false
        if !Host.buildingRoot && !Host.buildingBody {
            Host.unsupported = "Declare @State on the root View or a child built in its body."
        }
    }

    public convenience init(initialValue: Value) {
        self.init(wrappedValue: initialValue)
    }

    func attach(to previous: AnyObject?, in tree: ViewTree) -> AnyObject {
        guard !attached || previous === cell else {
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

@MainActor @propertyWrapper public final class StateObject<Object: ObservableObject>: StateProperty {
    private nonisolated(unsafe) let make: () -> Object
    private var state: State<Object?>?

    public nonisolated init(wrappedValue make: @autoclosure @escaping () -> Object) { self.make = make }

    func attach(to previous: AnyObject?, in tree: ViewTree) -> AnyObject {
        let state = state ?? State(wrappedValue: nil)
        self.state = state
        let cell = state.attach(to: previous, in: tree)
        if state.wrappedValue == nil { state.wrappedValue = make() }
        return cell
    }

    public var wrappedValue: Object {
        if let object = state?.wrappedValue { return object }
        Host.unsupported = "Use @StateObject only as a stored view property after initialization."
        return make()
    }

    public var projectedValue: ObservedObject<Object>.Wrapper { ObservedObject<Object>.Wrapper(object: wrappedValue) }
}

@MainActor @dynamicMemberLookup @propertyWrapper public struct Binding<Value> {
    private let getValue: () -> Value
    private let setValue: (Value) -> Void

    public init(get: @escaping () -> Value, set: @escaping (Value) -> Void) {
        getValue = get
        setValue = set
    }

    public init(projectedValue: Binding<Value>) { self = projectedValue }

    public static func constant(_ value: Value) -> Self {
        Self(get: { value }, set: { _ in })
    }

    public var wrappedValue: Value {
        get { getValue() }
        nonmutating set { setValue(newValue) }
    }
    public var projectedValue: Self { self }

    public subscript<Subject>(dynamicMember path: WritableKeyPath<Value, Subject>) -> Binding<Subject> {
        Binding<Subject>(get: { wrappedValue[keyPath: path] }, set: { wrappedValue[keyPath: path] = $0 })
    }
}

public enum PreviewLayout: Sendable { case fixed(width: Double, height: Double) }
public enum HorizontalAlignment: String, Sendable, Encodable { case leading, center, trailing }
public enum ButtonStyle: String, Sendable, Encodable { case bordered, borderedProminent }
public struct RoundedColor: Sendable {
    let color: Color
    let radius: Double
    var shadowRadius: Double = 0

    public func shadow(radius: Double) -> Self {
        RoundedColor(color: color, radius: self.radius, shadowRadius: radius)
    }
}

public enum UnitPoint: String, Sendable, Encodable {
    case topLeading, top, topTrailing, leading, center, trailing, bottomLeading, bottom, bottomTrailing
}

public struct Gradient: Sendable {
    let colors: [Color]
    public init(colors: [Color]) { self.colors = colors }
}

public struct LinearGradient: Sendable, Encodable {
    let colors: [Color]
    let startPoint: UnitPoint
    let endPoint: UnitPoint

    public init(gradient: Gradient, startPoint: UnitPoint, endPoint: UnitPoint) {
        colors = gradient.colors
        self.startPoint = startPoint
        self.endPoint = endPoint
    }

    public init(colors: [Color], startPoint: UnitPoint, endPoint: UnitPoint) {
        self.init(gradient: Gradient(colors: colors), startPoint: startPoint, endPoint: endPoint)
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
    /// The accessibility label, if the app gave one.
    var label: String?
    var gap: Double?
    var alignment: HorizontalAlignment?
    var disabled: Bool?
    var font: Font?
    var bold: Bool?
    var isSymbol = false
    var symbol: SymbolBox?
    var isList = false
    var isSection = false
    var isToolbar = false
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
    var role: ButtonRole?
    /// A dialog points at this view.
    var isAnchor = false
    var tag: AnyHashable?
    var isTabs = false
    /// Whether the last child is a tool bar at the bottom.
    var isDocked = false
    var isSelected = false
    /// Where a group of items goes in its bar.
    var slot: String?
    var isProminent = false
    var hiddenBars: Set<ToolbarPlacement> = []
    var sheetOptions: SheetOptions?
    var presentation: Presentation?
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
    public func fontWeight(_ weight: Font.Weight) -> some View {
        modify { $0.bold = weight.rawValue >= Font.Weight.semibold.rawValue }
    }
    public func bold() -> some View { modify { $0.bold = true } }
    public func foregroundStyle(_ color: Color) -> some View { modify { $0.foreground = $0.foreground ?? color } }
    @ViewBuilder public func foregroundColor(_ color: Color?) -> some View {
        if let color { foregroundStyle(color) } else { self }
    }
    public func background(_ color: Color) -> some View {
        modify {
            $0.steps.append(.fill(color, radius: 0, shadow: 0))
            $0.background = color
        }
    }
    public func background(_ color: Color, in shape: RoundedRectangle) -> some View {
        background(color.cornerRadius(shape.radius))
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
            for edge in edges { padding[edge.rawValue] = length }
            node.edgePadding = padding
        }
    }
    public func cornerRadius(_ radius: Double) -> some View {
        modify {
            $0.steps.append(.corners(radius))
            $0.radius = radius
        }
    }
    public func buttonStyle(_ style: ButtonStyle) -> some View { modify { $0.style = style } }
    public func tint(_ color: Color) -> some View { modify { $0.tint = color } }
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
    public func onTapGesture(perform action: @escaping () -> Void) -> some View {
        group.control("button", tap: action)
    }
}

public struct Text: View, Primitive {
    let title: String
    @_disfavoredOverload public init(_ title: String) { self.title = title }
    public init(verbatim title: String) { self.title = title }
    public var body: Group { return Group([Node(kind: "text", title: title)]) }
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
        let steps: [LayoutStep] = fit.map { [.aspect(nil, $0)] } ?? []
        guard let box = image.picture else {
            return Group([Node(kind: "text", title: image.name, isSymbol: true, stretch: (20.67, 20), steps: steps, ordered: true)])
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
            label.label = label.label ?? child.label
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

extension Group {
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
            label.labelSteps = label.steps.count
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
    init(body: Group) { self.body = body }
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
            rows.enumerated().flatMap { offset, item in
                let (key, row) = item
                var nodes = tree.render(row, at: .item(key))
                if tree.namesRows {
                    if nodes.count != 1 { Host.unsupported = "Picker needs one Text per ForEach option." }
                    let tag = tagsAreOffsets ? AnyHashable(offset) : key
                    for i in nodes.indices { nodes[i].tag = nodes[i].tag ?? tag }
                }
                return nodes
            }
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
        let outerBars = bars
        defer { (screen, bars) = (nil, outerBars) }
        var inherited = NavigationBarItem.TitleDisplayMode.automatic
        let keys = selections.wrappedValue
        var content = root
        var depth = 0
        while true {
            let selection = depth < keys.count ? keys[depth] : nil
            screen = NavigationScreen(selections: selections, selection: selection)
            bars = []
            let covered = appearing.count
            var environment = environment
            if depth > 0 {
                let below = Array(keys.prefix(depth - 1))
                environment.close = { selections.wrappedValue = below }
            }
            let nodes = with(environment) { render(content, at: .screen(depth)) }
            if legacy && depth == 0 && nodes.count != 1 {
                Host.unsupported = "NavigationView needs a single root. Multiple columns are unsupported."
                return []
            }
            if selection == nil {
                if legacy && depth == 0 && screen?.hasLinks == false && bars?.isEmpty != false { return nodes }
                return [navigationColumn(for: nodes, selections: selections, inherited: inherited)]
            }
            inherited = displayMode(of: nodes) ?? inherited
            guard let destination = screen?.destination else {
                Host.unsupported = "The selected NavigationLink disappeared. Keep its identity stable until Back."
                return []
            }
            // Only the top screen is on show, so going Back makes the one below appear again.
            appearing.removeSubrange(covered...)
            depth += 1
            content = destination()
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
        for nodes: [Node], selections: Binding<[[Identity]]>, inherited: NavigationBarItem.TitleDisplayMode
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
        let items = bars ?? []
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
            return [Node(kind: "column", children: children, gap: 10, alignment: .leading, isSection: true)]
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

    @_disfavoredOverload public init(_ title: String, selection: Binding<Selection>, @ViewBuilder content: () -> Group) {
        self.title = title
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
