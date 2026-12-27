import FoundationEssentials

public enum VerticalAlignment: String, Sendable { case top, center, bottom, firstTextBaseline, lastTextBaseline }

public struct Alignment: Hashable, Sendable {
    public let horizontal: HorizontalAlignment
    public let vertical: VerticalAlignment

    public init(horizontal: HorizontalAlignment, vertical: VerticalAlignment) {
        self.horizontal = horizontal
        self.vertical = vertical
    }

    public static let topLeading = Alignment(horizontal: .leading, vertical: .top)
    public static let top = Alignment(horizontal: .center, vertical: .top)
    public static let topTrailing = Alignment(horizontal: .trailing, vertical: .top)
    public static let leading = Alignment(horizontal: .leading, vertical: .center)
    public static let center = Alignment(horizontal: .center, vertical: .center)
    public static let trailing = Alignment(horizontal: .trailing, vertical: .center)
    public static let bottomLeading = Alignment(horizontal: .leading, vertical: .bottom)
    public static let bottom = Alignment(horizontal: .center, vertical: .bottom)
    public static let bottomTrailing = Alignment(horizontal: .trailing, vertical: .bottom)
}

/// One modifier that changes layout or paint. A node lists them from the inside out, in the order the app wrote them.
enum LayoutStep {
    case padding([Double])
    case frame(Double?, Double?, Alignment)
    /// Minimum, ideal and maximum width, then the same for height.
    case limits([Double?], Alignment)
    case fill(Color, radius: Double, shadow: Double)
    case border(Color, Double)
    case corners(Double)
    case aspect(Double?, ContentMode)
    case fixed(width: Bool, height: Bool)
    case behind([Node], Alignment)
    case safeArea(Edge.Set)
    case priority(Double)
    case front([Node], Alignment)
    case mask([Node], Alignment)
    /// A step that needs nothing from the host but its JSON for `layout.py`.
    case effect(String)
    /// Changes nothing. Tells the object where the view is. See Measure.swift.
    case place(PlaceMark)
}

/// Something that wants to know where a view is. The content of a GeometryReader waits for it.
@MainActor class PlaceMark: Source {
    var isReady = false
    weak var waiting: Record?
    /// The steps that a gesture on the view hears. See Touch.swift.
    nonisolated var touches: [String] { [] }
}
@MainActor protocol Settling: AnyObject {
    /// Places the screen. Returns whether views have to be built again for it.
    func settle(_ nodes: [Node]) -> Bool
    func rest()
}

public enum Axis: String, Sendable, CaseIterable {
    case horizontal, vertical

    public struct Set: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let horizontal = Set(rawValue: 1)
        public static let vertical = Set(rawValue: 2)
    }
}

/// The outline of a fill node. Its color, gradient or line width are on the node.
struct Outline: Hashable {
    enum Kind: String { case rectangle, rounded, circle, capsule, ellipse, uneven }
    var kind: Kind
    var radius: Double = 0
    var line: Double?
    var isInset = false
    /// More JSON keys, each after a comma: `corners`, `cornerSize`, `inset`, `trim` and `dash`.
    var detail = ""
}

extension Node {
    /// Whether the flat drawing of older screens cannot show this node, so that the screen needs the ordered layout.
    var needsOrder: Bool {
        if ordered || font?.hasEqualDigits == true { return true }
        guard let children else { return false }
        if kind == "layers", flatBackdrop == nil || background != nil { return true }
        for (index, child) in children.enumerated() where !(kind == "layers" && index == 0) {
            if child.needsOrder { return true }
        }
        return false
    }

    /// The color or gradient of a centered two-layer ZStack, which the flat drawing supports.
    var flatBackdrop: Node? {
        guard kind == "layers", let children, children.count == 2, layerAlignment == .center,
              let back = children.first, back.kind == "fill", back.shape == nil, back.paint == nil, children[1].kind != "fill" else { return nil }
        return back.steps.allSatisfy { if case .safeArea(.all) = $0 { true } else { false } } ? back : nil
    }

    /// Records a step that the flat drawing has no field for.
    mutating func order(_ step: LayoutStep) {
        steps.append(step)
        ordered = true
    }
}

extension View {
    /// Views with a higher priority choose their size in a stack first. The others keep their minimum.
    public func layoutPriority(_ value: Double) -> some View {
        modify {
            guard abs(value) <= 100_000 else {
                Host.unsupported = "Use a layout priority from -100000 to 100000."
                return
            }
            $0.order(.priority(value))
        }
    }

    public func frame(width: Double? = nil, height: Double? = nil, alignment: Alignment = .center) -> some View {
        modify {
            guard width != nil || height != nil else { return }
            guard [width, height].compactMap({ $0 }).allSatisfy({ $0 >= 0 && $0 <= 100_000 }) else {
                Host.unsupported = "Use a frame size from 0 to 100000."
                return
            }
            $0.steps.append(.frame(width, height, alignment))
            guard alignment == .center, width != 0, height != 0, !$0.isList || height == nil,
                  ["row", "column", "text", "button", "field"].contains($0.kind) else {
                $0.ordered = true
                return
            }
            $0.frameWidth = width ?? $0.frameWidth
            $0.frameHeight = height ?? $0.frameHeight
        }
    }

    /// Swift does not convert an optional CGFloat to an optional Double by itself. Compiled into the app, like `aspectRatio`.
    @_disfavoredOverload @_alwaysEmitIntoClient
    public func frame(width: CGFloat?, height: CGFloat? = nil, alignment: Alignment = .center) -> some View {
        frame(width: width.map { Double($0) }, height: height.map { Double($0) }, alignment: alignment)
    }

    public func frame(
        minWidth: Double? = nil, idealWidth: Double? = nil, maxWidth: Double? = nil,
        minHeight: Double? = nil, idealHeight: Double? = nil, maxHeight: Double? = nil, alignment: Alignment = .center
    ) -> some View {
        let sizes = [minWidth, idealWidth, maxWidth, minHeight, idealHeight, maxHeight]
        return modify {
            guard sizes.contains(where: { $0 != nil }) else { return }
            for limits in [sizes[..<3], sizes[3...]] {
                let given = limits.compactMap { $0 }
                guard given.allSatisfy({ $0 >= 0 }), given == given.sorted() else {
                    Host.unsupported = "Use nonnegative frame limits with minimum <= ideal <= maximum, such as maxHeight: 200."
                    return
                }
            }
            $0.steps.append(.limits(sizes, alignment))
            // The flat drawing knows a full-width frame, alone or with a height cap, and a width hint on a field.
            let onlyMaximums = [minWidth, idealWidth, minHeight, idealHeight].allSatisfy { $0 == nil }
            guard alignment == .center, onlyMaximums, !$0.isList || maxHeight == nil, let maxWidth, maxWidth == .infinity || ($0.kind == "field" && maxHeight == nil),
                  maxHeight != .infinity else {
                $0.ordered = true
                return
            }
            $0.maxWidth = maxWidth
            if let maxHeight { $0.maxHeight = maxHeight }
        }
    }

    public func aspectRatio(_ aspectRatio: Double? = nil, contentMode: ContentMode) -> some View {
        modify {
            if let aspectRatio, !(aspectRatio.isFinite && aspectRatio > 0) {
                Host.unsupported = "Use a finite, positive aspect ratio."
                return
            }
            $0.steps.append(.aspect(aspectRatio, contentMode))
            if aspectRatio == nil, $0.symbol?.file != nil { $0.symbol?.fit = contentMode == .fill ? .fill : nil }
            else { $0.ordered = true }
        }
    }
    /// Compiled into the app, so that only apps with a CGSize load full Foundation.
    @_alwaysEmitIntoClient public func aspectRatio(_ size: CGSize, contentMode: ContentMode) -> some View {
        aspectRatio(Double(size.width / size.height), contentMode: contentMode)
    }
    public func scaledToFit() -> some View { aspectRatio(contentMode: .fit) }
    public func scaledToFill() -> some View { aspectRatio(contentMode: .fill) }

    public func fixedSize(horizontal: Bool = true, vertical: Bool = true) -> some View {
        modify { $0.order(.fixed(width: horizontal, height: vertical)) }
    }

    public func ignoresSafeArea(edges: Edge.Set = .all) -> some View { modify { $0.order(.safeArea(edges)) } }
    public func edgesIgnoringSafeArea(_ edges: Edge.Set) -> some View { ignoresSafeArea(edges: edges) }

    @_disfavoredOverload public func background(_ background: some View, alignment: Alignment = .center) -> some View {
        layer(background.group, alignment)
    }
    public func background(alignment: Alignment = .center, @ViewBuilder content: () -> Group) -> some View {
        layer(content(), alignment)
    }
    private func layer(_ back: Group, _ alignment: Alignment) -> Group {
        ViewBuilder.pair(group, back) { nodes, back in
            nodes.map { node in
                var node = node
                node.order(.behind(back, alignment))
                return node
            }
        }
    }
}

public struct ZStack: View, Primitive {
    public let body: Group
    public init(alignment: Alignment = .center, @ViewBuilder content: () -> Group) {
        body = content().map { [Node(kind: "layers", children: $0, layerAlignment: alignment)] }
    }
}
